"""The shape of the replay's answer: JSON Schema, validation and extraction.

Python port of the plugin's ReplayResult.schema/validate (merge stays in the plugin).
"""
import json

SECTIONS = ("characters", "places", "themes", "timeline")


def _str():
    return {"type": "string"}


def _object(properties):
    return {
        "type": "object",
        "properties": properties,
        "required": list(properties),
        "additionalProperties": False,
    }


def schema():
    entry = _object({
        "name": _str(),
        "aliases": {"type": "array", "items": _str()},
        "summary": _str(),
        "details": _str(),
        "links": {"type": "array", "items": _object({"name": _str(), "relation": _str()})},
    })
    entries = {"type": "array", "items": entry}
    return _object({
        "recap": _object({"so_far": _str(), "where_you_left_off": _str()}),
        "xray": _object({
            "characters": entries,
            "places": entries,
            "themes": entries,
            "timeline": {"type": "array",
                         "items": _object({"event": _str(), "where": _str()})},
        }),
    })


def _clean(s):
    return s.strip() if isinstance(s, str) else None


def _text(s):
    return _clean(s) or ""


def _strings(items):
    out = []
    if isinstance(items, list):
        for s in items:
            c = _clean(s)
            if c:
                out.append(c)
    return out


def _entry(e):
    if not isinstance(e, dict):
        return None
    name = _clean(e.get("name"))
    if not name:
        return None
    links = []
    if isinstance(e.get("links"), list):
        for link in e["links"]:
            ln = _clean(link.get("name")) if isinstance(link, dict) else None
            if ln:
                links.append({"name": ln, "relation": _text(link.get("relation"))})
    return {"name": name, "aliases": _strings(e.get("aliases")),
            "summary": _text(e.get("summary")), "details": _text(e.get("details")),
            "links": links}


def _event(e):
    if not isinstance(e, dict):
        return None
    event = _clean(e.get("event"))
    if not event:
        return None
    return {"event": event, "where": _text(e.get("where"))}


def validate(obj):
    """Return (cleaned result, None) or (None, "missing_<field>")."""
    recap = obj.get("recap") if isinstance(obj, dict) else None
    xray = obj.get("xray") if isinstance(obj, dict) else None
    so_far = _clean(recap.get("so_far")) if isinstance(recap, dict) else None
    if not so_far:
        return None, "missing_so_far"
    where = _clean(recap.get("where_you_left_off"))
    if not where:
        return None, "missing_where_you_left_off"
    result = {"recap": {"so_far": so_far, "where_you_left_off": where}, "xray": {}}
    for section in SECTIONS:
        items = xray.get(section) if isinstance(xray, dict) else None
        if isinstance(items, dict) and not items:
            items = []  # Lua's JSON encoders write an empty table as {}
        if not isinstance(items, list):
            return None, "missing_" + section
        convert = _event if section == "timeline" else _entry
        result["xray"][section] = [c for c in map(convert, items) if c]
    return result, None


def extract(text):
    """Decode the JSON between the first "{" and the last "}" and validate it."""
    if not isinstance(text, str):
        return None, "bad_json"
    start, end = text.find("{"), text.rfind("}")
    if start < 0 or end < start:
        return None, "bad_json"
    try:
        obj = json.loads(text[start:end + 1])
    except (ValueError, RecursionError):
        return None, "bad_json"
    return validate(obj)
