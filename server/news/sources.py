"""The sources and themes file: which sites are read, and the order of the paper's themes.

Shape: {"themes": [{"id", "name"}],
        "sources": [{"id", "name", "url", "kind", "lang", "theme", "own", "on"}]}
`theme` is a theme id or null; `own` marks a source that publishes its own news (a company,
an institute), whose name may then appear in the articles; `on` says whether it is read.

`validate` checks a whole file and returns a clean copy; the edit functions never change
their argument and return new data, which `save` validates before writing. Whether an
address points inside the home network is checked where it is fetched, not here.
"""
import copy
import json
import os
import re
import tempfile
import unicodedata
from urllib.parse import urlsplit

ID = re.compile(r"[a-z0-9-]{1,40}")
LANG = re.compile(r"[a-z]{2}")
KINDS = ("feed", "site")
SCHEMES = ("http", "https")
MAX_ID = 40
MAX_NAME = 80
MAX_URL = 500


def _empty():
    return {"themes": [], "sources": []}


def _has_control(text):
    return any(unicodedata.category(c) == "Cc" for c in text)


def _id(value):
    return value if isinstance(value, str) and ID.fullmatch(value) else None


def _name(value):
    if not isinstance(value, str):
        return None
    value = value.strip()
    if not 1 <= len(value) <= MAX_NAME or _has_control(value):
        return None
    return value


def _url(value):
    if not isinstance(value, str) or not 1 <= len(value) <= MAX_URL:
        return None
    if any(c.isspace() for c in value) or _has_control(value):
        return None
    try:
        parts = urlsplit(value)
    except ValueError:
        return None
    if parts.scheme not in SCHEMES or not parts.netloc:
        return None
    return value


def _lang(value):
    return value if isinstance(value, str) and LANG.fullmatch(value) else None


def _theme(value, index, theme_ids):
    """(clean theme, None) or (None, where it is wrong); `theme_ids` are the ids seen before."""
    if not isinstance(value, dict):
        return None, "themes[%d]" % index
    clean = {"id": _id(value.get("id")), "name": _name(value.get("name"))}
    if clean["id"] is None or clean["id"] in theme_ids:
        return None, "themes[%d].id" % index
    if clean["name"] is None:
        return None, "themes[%d].name" % index
    return clean, None


def _source(value, index, source_ids, theme_ids):
    """(clean source, None) or (None, where it is wrong); `source_ids` are the ids seen
    before, `theme_ids` all the themes."""
    where = "sources[%d]" % index
    if not isinstance(value, dict):
        return None, where
    kind = value.get("kind")
    clean = {
        "id": _id(value.get("id")),
        "name": _name(value.get("name")),
        "url": _url(value.get("url")),
        "kind": kind if isinstance(kind, str) and kind in KINDS else None,
        "lang": _lang(value.get("lang")),
    }
    if clean["id"] in source_ids:
        clean["id"] = None
    for field in ("id", "name", "url", "kind", "lang"):
        if clean[field] is None:
            return None, "%s.%s" % (where, field)
    theme = value.get("theme", "")  # a missing theme is an error, null is not
    if theme is not None and (not isinstance(theme, str) or theme not in theme_ids):
        return None, where + ".theme"
    clean["theme"] = theme
    for field in ("own", "on"):
        if not isinstance(value.get(field), bool):
            return None, "%s.%s" % (where, field)
        clean[field] = value[field]
    return clean, None


def validate(data):
    """(clean copy, None), or (None, the path of the first bad field, as "sources[3].url").
    The copy keeps only the known fields, with names trimmed; `data` is left as it was."""
    if not isinstance(data, dict):
        return None, "data"
    for key in ("themes", "sources"):
        if not isinstance(data.get(key), list):
            return None, key
    out = _empty()
    theme_ids = set()
    for i, value in enumerate(data["themes"]):
        theme, why = _theme(value, i, theme_ids)
        if why:
            return None, why
        theme_ids.add(theme["id"])
        out["themes"].append(theme)
    source_ids = set()
    for i, value in enumerate(data["sources"]):
        source, why = _source(value, i, source_ids, theme_ids)
        if why:
            return None, why
        source_ids.add(source["id"])
        out["sources"].append(source)
    return out, None


def slug(name):
    """An id made from a name: lowercase ASCII letters and digits, accents dropped, anything
    else a single hyphen, at most 40 characters ("Il Sole 24 Ore" -> "il-sole-24-ore").
    Empty when the name has no letter or digit to keep."""
    text = unicodedata.normalize("NFKD", name).encode("ascii", "ignore").decode("ascii")
    text = re.sub(r"[^a-z0-9]+", "-", text.lower()).strip("-")
    return text[:MAX_ID].rstrip("-")


def load(path):
    """The validated file, or empty lists when there is no file. Raises ValueError for a
    file that is not valid JSON or not valid data (naming the field), OSError if unreadable."""
    try:
        with open(path, encoding="utf-8") as f:
            data = json.load(f)
    except FileNotFoundError:
        return _empty()
    except (ValueError, RecursionError):  # the decoder's message quotes the file: not passed on
        raise ValueError("the sources file is not valid JSON")
    clean, why = validate(data)
    if why:
        raise ValueError("the sources file has a bad field: " + why)
    return clean


def save(path, data):
    """Validate, then write to a temporary file beside `path` and rename it over `path`:
    the file is either the old one or the new one, also after a power loss (the new file
    is on the disk before the rename, and the rename is then made to last where the system
    allows it). Bad data raises ValueError naming the field and leaves the file as it
    was."""
    clean, why = validate(data)
    if why:
        raise ValueError("bad sources data: " + why)
    text = json.dumps(clean, ensure_ascii=False, indent=2) + "\n"
    folder = os.path.dirname(os.path.abspath(path))
    fd, tmp = tempfile.mkstemp(dir=folder, prefix=".tmp-")
    try:
        with os.fdopen(fd, "w", encoding="utf-8") as f:
            f.write(text)
            f.flush()
            os.fsync(f.fileno())
        os.replace(tmp, path)
    except BaseException:
        if os.path.exists(tmp):
            os.unlink(tmp)
        raise
    _sync_folder(folder)


def _sync_folder(folder):
    """Make a rename in `folder` last through a power loss. The file is already the new
    one: a system that cannot do this does not undo the save."""
    try:
        fd = os.open(folder, os.O_RDONLY)
    except OSError:
        return
    try:
        os.fsync(fd)
    except OSError:
        pass
    finally:
        os.close(fd)


def _put(data, key, item):
    out = copy.deepcopy(data)
    item = copy.deepcopy(item)
    items = out[key]
    for i, old in enumerate(items):
        if old.get("id") == item.get("id"):
            items[i] = item
            return out
    items.append(item)
    return out


def _drop(data, key, item_id):
    out = copy.deepcopy(data)
    out[key] = [item for item in out[key] if item.get("id") != item_id]
    return out


def put_source(data, source):
    """New data with `source` in place of the one with its id, or added at the end."""
    return _put(data, "sources", source)


def drop_source(data, source_id):
    return _drop(data, "sources", source_id)


def put_theme(data, theme):
    """New data with `theme` in place of the one with its id, or added at the end."""
    return _put(data, "themes", theme)


def drop_theme(data, theme_id):
    """New data without the theme; the sources that had it are kept, with theme null."""
    out = _drop(data, "themes", theme_id)
    for source in out["sources"]:
        if source.get("theme") == theme_id:
            source["theme"] = None
    return out


def move_theme(data, theme_id, delta):
    """New data with the theme moved `delta` places (-1: one up), stopping at either end."""
    out = copy.deepcopy(data)
    themes = out["themes"]
    for i, theme in enumerate(themes):
        if theme.get("id") == theme_id:
            j = max(0, min(len(themes) - 1, i + delta))
            themes.insert(j, themes.pop(i))
            break
    return out
