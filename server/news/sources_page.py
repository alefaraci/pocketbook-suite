"""The sources page, /fonti: where the owner keeps the list of sources and themes.

The only HTML the service makes, and the only place where what a person types makes the
service look a name up and fetch an address. GET shows the page; a POST of one of its forms
changes the sources file, or tries a source, or is answered with the question asked before
a removal; nothing else is answered here.

- Who: `Authorization: Basic`, any user name, the service's token as the password. The
  reader's `Bearer` header is not taken here, and this one is not taken under /v1/.
- From where: a POST must say it comes from a page of this site. `Origin` (or `Referer`, when
  there is no `Origin`) must name the host and port of `Host`. A GET never changes anything.
- What: a form of a few short fields, urlencoded, UTF-8. Anything else is refused whole.
- The file: read again and changed under one lock, written by sources.save (a new file
  renamed over the old one). A file that cannot be read or is not valid is never written:
  the page then shows why and no form.
- Removing: a source or a theme is removed only by a form that says `confirm=yes`. A
  button of the list does not say it, and gets the page with a question, whose own button
  does. No script asks (the page has none): asking is a POST, checked like any other, and
  it writes nothing.
- An address is saved only if fetch.check_url takes it (http or https, public addresses
  only), and fetched only by the `get` given, which checks again by itself.
- The page: every value goes through `_e`, in text and in attributes. No script, nothing
  loaded from elsewhere, and the headers say so. Its style is Tailwind's, compiled on the Mac
  (strumenti/fonti-css) into sources_css.py and written in the page: a class new here has no
  style until that is run again. A form posts to /fonti with the place of the page it is
  about after a `#`, which a browser keeps through the answer's redirect: the page comes back
  where it was, and no header says where. Nothing typed, saved or fetched goes into a
  header.
- Beside a source that could not be read at the last update of the paper, the page says why,
  from what `last_failures` gives (the state's `source_failures`, written by jobs.py); what
  comes from there is not trusted either.

The token is compared and never shown, logged or put in an exception.
"""
import base64
import errno
import hmac
import html
import itertools
import logging
import re
import threading
import time
import unicodedata
from urllib.parse import parse_qsl, urlsplit

from . import feeds, fetch, sources
from .sources_css import STYLE

log = logging.getLogger(__name__)

PATH = "/fonti"
HTML = "text/html; charset=utf-8"
FORM = "application/x-www-form-urlencoded"
# On every answer of the page: no script, nothing from elsewhere, no frame, and no referrer
# to any other site. Not "no-referrer": with that policy a browser sends `Origin: null`, and
# no Referer, with the page's own forms, and `_same_site` would refuse every one of them.
# "same-origin" says where a request comes from to this site alone.
HEADERS = (
    ("Content-Security-Policy", "default-src 'none'; style-src 'unsafe-inline'; "
                                "form-action 'self'; base-uri 'none'; frame-ancestors 'none'"),
    ("X-Frame-Options", "DENY"),
    ("Referrer-Policy", "same-origin"),
)
CHALLENGE = (("WWW-Authenticate", 'Basic realm="News"'),)
ALLOW = (("Allow", "GET, HEAD, POST"),)
MOVED = (("Location", PATH),)

MAX_AUTH = 4096  # characters of an Authorization header that is looked at
MAX_BODY = 16 * 1024  # bytes of a form
MAX_FIELDS = 12  # the largest form of the page has nine
MAX_FIELD_NAME = 40
MAX_VALUE = sources.MAX_URL + 100  # characters of one field: the longest is an address
MAX_TITLES = 10  # what a test shows
MAX_FEEDS = 10
MAX_TITLE = 300
MAX_MESSAGE = 500
MAX_FAILED = 500  # entries of the last update's failures that are looked at
CODE = re.compile(r"[a-z0-9_]{1,40}")  # an error code, as fetch and feeds make them

# --- what the page says ----------------------------------------------------------------------

DENIED = "Per aprire questa pagina serve la password del servizio."
CROSS_SITE = ("Richiesta rifiutata: non arriva da questa pagina. Riapri la pagina delle fonti "
              "e riprova; niente è stato cambiato.")
NOT_ALLOWED = "Questa pagina si legge e si cambia solo con i suoi moduli."
BAD_FORM = "Il modulo non si riesce a leggere: niente è stato cambiato."
DONE = "Fatto."
UNREADABLE = ("Il file delle fonti sul server non si può leggere (%s). Finché resta così la "
              "pagina non lo tocca e non salva niente: va corretto a mano sul server, o rimesso "
              "da una copia.")
NOT_SAVED = "Non è stato possibile scrivere il file delle fonti: niente è stato cambiato."
UNKNOWN = "Azione non riconosciuta: niente è stato cambiato."
GONE_SOURCE = "Questa fonte non c'è più."
GONE_THEME = "Questo tema non c'è più."
NO_ID = "Scrivi un nome con almeno una lettera (a–z) o una cifra."
THEME_EXISTS = "C'è già un tema con questo nome."
# Asked before an item is removed, by the action that removes it: the list the item is in,
# and the question, with its name
REMOVALS = {
    "source-delete": ("sources", "Rimuovere la fonte «%s»? Non si può annullare."),
    "theme-delete": ("themes", "Rimuovere il tema «%s»? Le sue fonti passano a Generale. "
                               "Non si può annullare."),
}
NOT_VALID = "Questi dati non vanno bene: niente è stato cambiato."
# By the field sources.validate refuses
FIELDS = {
    "name": "Il nome deve avere da 1 a 80 caratteri, tutti su una riga.",
    "url": ("L'indirizzo deve essere un indirizzo http o https completo, senza spazi, lungo "
            "al più 500 caratteri."),
    "kind": "Il tipo della fonte non va bene: scegli feed o sito.",
    "lang": "La lingua si scrive con due lettere, come it, en, nl.",
    "theme": "Il tema scelto non c'è più: scegline un altro.",
}
# By the code of fetch.check_url, when a source is saved
ADDRESSES = {
    "bad_url": ("L'indirizzo non va bene: deve essere un indirizzo http o https completo, "
                "senza nome utente né password. La fonte non è stata salvata."),
    "private_address": ("L'indirizzo porta a una rete privata o di casa, dove il servizio non "
                        "va: la fonte non è stata salvata."),
    "network": ("Il nome del sito non si trova in questo momento, quindi l'indirizzo non si "
                "può controllare: la fonte non è stata salvata. Guarda che sia scritto bene, "
                "o riprova tra poco."),
}
# By the code of a test that failed
PROBLEMS = {
    "bad_url": "l'indirizzo non va bene",
    "private_address": "l'indirizzo porta a una rete privata o di casa",
    "timeout": "il sito non ha risposto in tempo",
    "too_big": "la risposta è troppo grande",
    "too_many_redirects": "il sito rimanda da un indirizzo all'altro troppe volte",
    "network": "il sito non si raggiunge",
    "not_a_feed": "a questo indirizzo non c'è un feed ma una pagina",
    "parse_error": "la risposta non si riesce a leggere",
}
HTTP_PROBLEM = "il sito ha risposto con un errore"
OTHER_PROBLEM = "qualcosa è andato storto"
# Beside a source the last update could not read: the same words, and the code
LAST_FAILED = "All'ultimo aggiornamento non ha funzionato: %s (%s)."
NAME_HINT = ("Scrivi il nome come lo scrivono i giornali («Bloomberg», non «Bloomberg "
             "Europe»): serve a riconoscere e scartare un articolo che nomina la testata da "
             "cui viene. Se il nome, tolto l'articolo, è una parola comune nelle notizie (La "
             "Repubblica, La Stampa, Le Scienze, L'Unità), vengono scartati anche gli articoli "
             "che usano quella parola.")
KINDS = (("feed", "feed"), ("site", "sito"))


# --- the request ------------------------------------------------------------------------------

def _password(header):
    """The password of a Basic `Authorization` header, as bytes; None for anything else: not
    Basic, too long, not ASCII, not base64, not UTF-8 behind the base64, without a colon."""
    if not isinstance(header, str) or len(header) > MAX_AUTH or not header.isascii():
        return None
    scheme, _, given = header.partition(" ")
    if scheme.lower() != "basic":
        return None
    try:
        pair = base64.b64decode(given.strip(" "), validate=True)
        pair.decode("utf-8")
    except ValueError:  # binascii.Error and UnicodeDecodeError are both ValueErrors
        return None
    _, colon, password = pair.partition(b":")  # a user name has no colon, a password may
    return password if colon else None


def _same_site(headers):
    """True when the request says a page of this very site sent it: its `Origin`, or its
    `Referer` when there is no `Origin` at all, is an http(s) address whose host and port are
    those of `Host`, letter case aside. One of each, or it is refused; `Origin: null` and an
    `Origin` that does not match are refused whatever the `Referer`.

    The scheme is not compared: TLS ends at the proxy in front, so the service does not know
    which one the browser used. The port is: the proxy passes `Host` as the browser sent it,
    and a browser leaves the scheme's own port out of both headers."""
    hosts = headers.get_all("Host") or []
    origins = headers.get_all("Origin")
    if origins is None:
        origins = headers.get_all("Referer") or []
    if len(hosts) != 1 or len(origins) != 1:
        return False
    host = hosts[0].strip().lower()
    try:
        parts = urlsplit(origins[0].strip())
    except ValueError:
        return False
    if parts.scheme not in ("http", "https") or "@" in parts.netloc:
        return False
    return host != "" and parts.netloc.lower() == host


def _form(body):
    """The fields of an urlencoded form as {name: value}; None unless it is %XX-encoded
    UTF-8 in ASCII, of at most MAX_FIELDS fields, each written `name=value`, each once, no
    name over MAX_FIELD_NAME and no value over MAX_VALUE characters."""
    try:
        pairs = parse_qsl(body.decode("ascii"), keep_blank_values=True, strict_parsing=True,
                          encoding="utf-8", errors="strict", max_num_fields=MAX_FIELDS)
    except ValueError:  # UnicodeError too
        return None
    form = {}
    for name, value in pairs:
        if name in form or len(name) > MAX_FIELD_NAME or len(value) > MAX_VALUE:
            return None
        form[name] = value
    return form


# --- the changes ------------------------------------------------------------------------------

def _find(items, item_id):
    for item in items:
        if item["id"] == item_id:
            return item
    return None


def _typed(form):
    """The source a form describes, as it would be saved (its id aside)."""
    return {"id": form.get("id", ""), "name": form.get("name", ""),
            "url": form.get("url", "").strip(), "kind": form.get("kind", ""),
            "lang": form.get("lang", "").strip().lower(), "theme": form.get("theme", "") or None,
            "own": form.get("own") == "1", "on": form.get("on") == "1"}


def _new_id(name, items):
    """An id for a new item called `name` that none of `items` has: sources.slug(name), with
    -2, -3… after it when taken. Empty when the name has nothing to make an id from."""
    base = sources.slug(name)
    taken = {item["id"] for item in items}
    found, n = base, 1
    while found and found in taken:
        n += 1
        ending = "-%d" % n
        found = base[:sources.MAX_ID - len(ending)].rstrip("-") + ending
    return found


def _source_save(data, form):
    source = _typed(form)
    if source["id"]:
        if _find(data["sources"], source["id"]) is None:
            return None, GONE_SOURCE
    else:  # two sources may have one name (two feeds of one newspaper)
        source["id"] = _new_id(source["name"], data["sources"])
        if not source["id"]:
            return None, NO_ID
    return sources.put_source(data, source), None


def _source_delete(data, form):
    if _find(data["sources"], form.get("id", "")) is None:
        return None, GONE_SOURCE
    return sources.drop_source(data, form["id"]), None


def _source_toggle(data, form):
    source = _find(data["sources"], form.get("id", ""))
    if source is None:
        return None, GONE_SOURCE
    return sources.put_source(data, dict(source, on=not source["on"])), None


def _theme_save(data, form):
    theme = {"id": form.get("id", ""), "name": form.get("name", "")}
    if theme["id"]:
        if _find(data["themes"], theme["id"]) is None:
            return None, GONE_THEME
    else:
        theme["id"] = sources.slug(theme["name"])
        if not theme["id"]:
            return None, NO_ID
        if _find(data["themes"], theme["id"]) is not None:
            return None, THEME_EXISTS
    return sources.put_theme(data, theme), None


def _theme_delete(data, form):
    if _find(data["themes"], form.get("id", "")) is None:
        return None, GONE_THEME
    return sources.drop_theme(data, form["id"]), None


def _theme_move(delta):
    def move(data, form):
        if _find(data["themes"], form.get("id", "")) is None:
            return None, GONE_THEME
        return sources.move_theme(data, form["id"], delta), None
    return move


def _removal(data, form):
    """(the item, the question to ask first) when `form` removes an item that is there; None
    for any other form, and for an item that is not there (any more)."""
    where, question = REMOVALS.get(form.get("action", ""), (None, None))
    item = _find(data[where], form.get("id", "")) if where else None
    return None if item is None else (item, question)


CHANGES = {
    "source-save": _source_save, "source-delete": _source_delete,
    "source-toggle": _source_toggle, "theme-save": _theme_save, "theme-delete": _theme_delete,
    "theme-up": _theme_move(-1), "theme-down": _theme_move(1),
}


def apply(data, form):
    """What `form` ({name: value}, its `action` one of CHANGES) makes of `data` (valid
    sources data, as sources.load gives it): (new data, None), or (`data`, why not) when it
    is refused. Pure: neither argument is changed, nothing is read, written or looked up
    (whether an address points inside the house is not asked here, nor whether a removal
    was confirmed). Total: any dict of strings gets an answer, and the data that comes back
    is always valid."""
    change = CHANGES.get(form.get("action", ""))
    if change is None:
        return data, UNKNOWN
    new, message = change(data, form)
    if message is not None:
        return data, message
    clean, why = sources.validate(new)
    if why is not None:  # as "sources[3].url": the item just put in, the rest was valid
        return data, FIELDS.get(why.rpartition(".")[2], NOT_VALID)
    return clean, None


def _address_problem(url):
    """None when fetch.check_url takes `url`, else why not, in the page's words. Looks the
    name up and connects to nothing."""
    try:
        fetch.check_url(url)
    except fetch.FetchError as e:
        return ADDRESSES.get(e.code, ADDRESSES["bad_url"])
    return None


# --- the test ---------------------------------------------------------------------------------

def _short(text, limit):
    """Text from the web, to show: no control character, at most `limit` characters."""
    text = "".join(" " if unicodedata.category(c) == "Cc" else c for c in str(text))
    return text if len(text) <= limit else text[:limit - 1] + "…"


def _code(value):
    return value if isinstance(value, str) and CODE.fullmatch(value) else "network"


def try_source(source, get, config, now):
    """Download a source's address, once, as the collection does (`get` has fetch.get's
    signature and is called with the address and the service's User-Agent alone, so with its
    limits), and say what is there: {"kind", "titles", "feeds", "error"}.

    A feed: `kind` "feed" and the titles of its entries of the last `window_hours`. A page:
    `kind` "site", the titles feeds.links finds in it and the addresses of the feeds it
    declares; for a source that should be a feed, no titles and the error "not_a_feed". At
    most MAX_TITLES titles of at most MAX_TITLE characters, at most MAX_FEEDS addresses, none
    longer than a source's may be; nothing is fetched from them. `error` is None or a code:
    a FetchError's, "http_<status>", "not_a_feed", "parse_error". Never raises: whatever
    `get` or a parser raises becomes a code ("network", "timeout", "parse_error")."""
    out = {"kind": source["kind"], "titles": [], "feeds": [], "error": None}
    try:
        response = get(source["url"], config["user_agent"])
        if response.status != 200:
            raise fetch.FetchError("http_%d" % response.status)
        body, url = response.body, response.url
    except fetch.FetchError as e:
        out["error"] = _code(e.code)
        return out
    except TimeoutError:
        out["error"] = "timeout"
        return out
    except Exception:  # a socket's own error, an answer that is not one: a code, never out
        out["error"] = "network"
        return out
    try:
        try:
            items = feeds.entries(source, body, now, config, base_url=url)
            kind, declared, error = "feed", [], None
        except feeds.NotAFeed:
            kind, declared = "site", feeds.feed_links(body, url)
            if source["kind"] == "feed":
                items, error = [], "not_a_feed"
            else:
                items, error = feeds.links(source, body, url, set(), now, config), None
        titles = [_short(item["title"], MAX_TITLE) for item in items[:MAX_TITLES]]
    except Exception:  # a parser's bug on a body nobody vouches for
        out["error"] = "parse_error"
        return out
    out.update(kind=kind, titles=titles, error=error,
               feeds=[url for url in declared if len(url) <= sources.MAX_URL][:MAX_FEEDS])
    return out


# --- the page ---------------------------------------------------------------------------------

def _e(value):
    """A value as HTML text: every value of the page, in text and in attributes alike."""
    return html.escape(str(value), quote=True)


def _is_web(url):
    """True for an address that may be a link: http or https, with a host."""
    if not isinstance(url, str) or not url.lower().startswith(("http://", "https://")):
        return False
    try:
        return bool(urlsplit(url).netloc)
    except ValueError:
        return False


def _hidden(name, value):
    return '<input type="hidden" name="%s" value="%s">' % (_e(name), _e(value))


def _place(kind, item_id):
    """The id in the page of an item's part: `item_id` is one sources.validate takes, or it
    is left out."""
    return kind + "-" + (item_id if sources.ID.fullmatch(str(item_id)) else "")


def _form_tag(place="", css=""):
    """The start of a form; `place` is the id of the part of the page to come back to."""
    return '<form method="post" action="/fonti%s"%s>' % (
        "#" + _e(place) if place else "", ' class="%s"' % css if css else "")


def _button(action, item_id, label, disabled=False, confirmed=False, place="", css="btn"):
    """A form that is one button; `confirmed` for the one that answers a question."""
    return ('%s%s%s%s<button class="%s"%s>%s</button></form>'
            % (_form_tag(place), _hidden("action", action), _hidden("id", item_id),
               _hidden("confirm", "yes") if confirmed else "", css,
               " disabled" if disabled else "", _e(label)))


def _switch(source, place):
    """The button that switches a source on or off, drawn as a switch; its words are for
    who does not see it."""
    on = source["on"] is True
    return ('%s%s%s<button class="switch" role="switch" aria-checked="%s" title="%s">'
            '<span class="sr-only">%s</span></button></form>'
            % (_form_tag(place, "flex"), _hidden("action", "source-toggle"),
               _hidden("id", source["id"]), "true" if on else "false",
               "Attiva: il giornale la legge" if on else "Disattivata: il giornale la salta",
               "Disattiva" if on else "Attiva"))


def _select(name, options, chosen):
    """`options` are (value, label); the one whose value is `chosen` is marked."""
    return '<select class="input" name="%s">%s</select>' % (_e(name), "".join(
        '<option value="%s"%s>%s</option>'
        % (_e(value), " selected" if value == chosen else "", _e(label))
        for value, label in options))


def _checkbox(name, checked, label):
    return ('<label class="check"><input type="checkbox" name="%s" value="1"%s> '
            '<span>%s</span></label>'
            % (_e(name), " checked" if checked is True else "", _e(label)))


def _source_form(themes, source, label, place):
    """The form that adds a source (an empty id) or changes the one with this id."""
    theme_options = [("", "Generale")] + [(theme["id"], theme["name"]) for theme in themes]
    return "".join((
        _form_tag(place, "grid gap-4 sm:grid-cols-6"),
        _hidden("action", "source-save"), _hidden("id", source["id"]),
        '<div class="sm:col-span-6"><label class="label">Nome <input class="input" name="name" '
        'value="%s" maxlength="80" required></label>' % _e(source["name"]),
        '<p class="hint mt-1.5">%s</p></div>' % _e(NAME_HINT),
        '<label class="label sm:col-span-6">Indirizzo <input class="input" type="url" name="url" '
        'value="%s" maxlength="500" required></label>' % _e(source["url"]),
        '<label class="label sm:col-span-2">Tipo %s</label>'
        % _select("kind", KINDS, source["kind"]),
        '<label class="label sm:col-span-2">Lingua (due lettere) <input class="input" '
        'name="lang" value="%s" maxlength="2" size="2" required></label>' % _e(source["lang"]),
        '<label class="label sm:col-span-2">Tema suggerito %s</label>'
        % _select("theme", theme_options, source["theme"] or ""),
        '<div class="space-y-2 sm:col-span-6">',
        _checkbox("own", source["own"], "sua: pubblica notizie proprie (comunicati, studi, "
                                        "sondaggi), e il suo nome può comparire negli articoli"),
        _checkbox("on", source["on"], "attiva"),
        '</div><div class="sm:col-span-6"><button class="btn btn-main">%s</button></div></form>'
        % _e(label)))


def _problem(code):
    """A failure's code in the page's words."""
    return PROBLEMS.get(code, HTTP_PROBLEM if code.startswith("http_") else OTHER_PROBLEM)


def last_failed(value):
    """{source id: code} from what the state keeps of the sources the last update could
    not read ({"at", "sources": {id: code}}, see jobs.py). Whatever else `value` is, and
    whatever in it is not an id with a code, is nothing to show."""
    found = value.get("sources") if isinstance(value, dict) else None
    if not isinstance(found, dict):
        return {}
    return {source: code for source, code in itertools.islice(found.items(), MAX_FAILED)
            if isinstance(source, str) and sources.ID.fullmatch(source)
            and isinstance(code, str) and CODE.fullmatch(code)}


def _source_item(themes, source, typed, failed=None):
    """One source of the list; `typed` is what a refused form wanted it to be, or None;
    `failed` the code it failed with at the last update, or None."""
    url, place = source["url"], _place("fonte", source["id"])
    css = "block truncate text-sm text-stone-500 dark:text-stone-400"
    if _is_web(url):
        address = ('<a class="%s hover:text-teal-700 hover:underline dark:hover:text-teal-400" '
                   'href="%s" title="%s" rel="noopener noreferrer">%s</a>'
                   % (css, _e(url), _e(url), _e(url)))
    else:
        address = '<span class="%s">%s</span>' % (css, _e(url))
    on = source["on"] is True
    tags = [dict(KINDS).get(source["kind"], str(source["kind"])), str(source["lang"]).upper()]
    if source["own"] is True:
        tags.append("sua")
    if not on:
        tags.append("disattivata")
    # «Modifica» stands at the row's top right, over the form it opens below the row: the
    # row leaves it the room (pr-24)
    return "".join((
        '<li id="%s" class="relative px-4 py-3.5 target:bg-teal-50 sm:px-5 '
        'dark:target:bg-teal-950/50">' % _e(place),
        '<div class="sm:flex sm:items-start sm:gap-4 sm:pr-24">'
        '<div class="min-w-0 flex-1%s">' % ("" if on else " opacity-75"),
        '<div class="flex flex-wrap items-center gap-x-2 gap-y-1 pr-24 sm:pr-0">'
        '<b class="font-semibold">%s</b>' % _e(source["name"]),
        "".join('<span class="tag">%s</span>' % _e(tag) for tag in tags), "</div>",
        address,
        '<p class="mt-2 rounded-lg bg-amber-50 px-3 py-1.5 text-sm text-amber-900 '
        'dark:bg-amber-950 dark:text-amber-200">%s</p>'
        % _e(LAST_FAILED % (_problem(failed), failed)) if failed else "",
        "</div>",
        '<div class="mt-3 flex items-center gap-3 sm:mt-0">', _switch(source, place),
        _button("test", source["id"], "Prova", place="prova"), "</div></div>",
        "<details%s>" % (" open" if typed else ""),
        '<summary class="btn absolute top-3.5 right-4 sm:right-5">Modifica</summary>'
        '<div class="mt-4 border-t border-stone-200 pt-4 dark:border-stone-800">',
        _source_form(themes, typed or source, "Salva", place),
        '<div class="mt-4 flex items-center justify-between gap-4 border-t border-stone-200 pt-4 '
        'dark:border-stone-800"><span class="hint">Per fermarla senza '
        "perderla, disattivala.</span>",
        _button("source-delete", source["id"], "Rimuovi", place="domanda", css="btn btn-drop"),
        "</div></div></details></li>"))


def _theme_item(theme, name, first, last):
    """One theme of the list; `name` is what its field holds."""
    return "".join((
        '<li class="flex flex-wrap items-center gap-2 px-4 py-3 sm:px-5">',
        _form_tag("temi", "flex min-w-64 flex-1 items-center gap-2"),
        _hidden("action", "theme-save"), _hidden("id", theme["id"]),
        '<input class="input mt-0" name="name" aria-label="Nome del tema" value="%s" '
        'maxlength="80" required><button class="btn">Rinomina</button></form>' % _e(name),
        '<div class="flex gap-2">',
        _button("theme-up", theme["id"], "Su", disabled=first, place="temi"),
        _button("theme-down", theme["id"], "Giù", disabled=last, place="temi"),
        _button("theme-delete", theme["id"], "Rimuovi", place="domanda", css="btn btn-drop"),
        "</div></li>"))


def _test_block(data, test):
    """What a test found. Titles and addresses come from the web: shown as text, bounded."""
    source = _find(data["sources"], test.get("source"))
    found, error = test.get("kind"), test.get("error")
    parts = ['<section id="prova" class="card space-y-3 p-5 text-sm"><h2 class="heading">%s</h2>'
             % _e("Prova di «%s»" % source["name"] if source else "Prova")]
    if error:
        code = _short(error, 60)
        parts.append('<p class="font-medium text-amber-800 dark:text-amber-300">%s</p>'
                     % _e("Non ha funzionato: %s (%s)." % (_problem(code), code)))
    elif found == "feed":
        parts.append("<p>A questo indirizzo c'è un feed.</p>")
        if source and source["kind"] == "site":
            parts.append("<p>La fonte però è segnata come sito, e un feed letto come una "
                         "pagina non dà notizie: conviene cambiarla in feed.</p>")
    else:
        parts.append("<p>A questo indirizzo c'è una pagina: i titoli sono quelli dei "
                     "collegamenti che sembrano articoli.</p>")
    titles = [_short(title, MAX_TITLE) for title in (test.get("titles") or [])[:MAX_TITLES]]
    if titles:
        parts.append('<h3 class="font-semibold">Titoli trovati</h3>'
                     '<ol class="list-decimal space-y-1 pl-5">%s</ol>'
                     % "".join("<li>%s</li>" % _e(title) for title in titles))
    elif not error:
        parts.append("<p>Nessun titolo trovato tra le voci recenti.</p>")
    declared = [_short(url, sources.MAX_URL) for url in (test.get("feeds") or [])[:MAX_FEEDS]]
    if declared:
        parts.append('<h3 class="font-semibold">Feed trovati</h3>'
                     "<p>La pagina dichiara questi feed. Per usarne uno, "
                     "copia il suo indirizzo in quello della fonte e scegli il tipo feed.</p>"
                     '<ul class="space-y-1">%s</ul>' % "".join('<li><code class="break-all">%s</code></li>' % _e(url)
                                             for url in declared))
    parts.append("</section>")
    return "".join(parts)


def _confirm_block(data, form):
    """The question asked before `form` removes an item: the item's name, the one button
    that removes it, and the way back, a link that changes nothing. Empty when there is
    nothing to ask."""
    found = _removal(data, form)
    if found is None:
        return ""
    item, question = found
    return ('<section id="domanda" class="card p-5 ring-2 ring-red-600 dark:ring-red-500">'
            '<p class="font-medium">%s</p><div class="mt-4 flex items-center gap-3">%s'
            '<a class="btn" href="/fonti">Annulla</a></div></section>'
            % (_e(question % (item["name"],)),
               _button(form["action"], item["id"], "Rimuovi", confirmed=True,
                       css="btn btn-sure")))


def _shell(body, beside=""):
    """The whole page: its head, the bar at its top (`beside` at the bar's right) and `body`."""
    return ('<!DOCTYPE html>\n<html lang="it"><head><meta charset="utf-8">'
            '<meta name="viewport" content="width=device-width, initial-scale=1">'
            '<meta name="color-scheme" content="light dark">'
            "<title>Fonti e temi</title><style>%s</style></head><body>"
            '<header class="sticky top-0 z-30 border-b border-stone-200 bg-stone-100/95 '
            'backdrop-blur dark:border-stone-800 dark:bg-stone-950/95">'
            '<div class="mx-auto flex h-16 max-w-6xl items-center justify-between gap-4 px-4 sm:px-6">'
            '<h1 class="font-serif text-xl font-semibold tracking-tight">Notizie '
            '<span class="font-normal text-stone-500 dark:text-stone-400">fonti e temi</span></h1>'
            "%s</div></header>%s</body></html>\n"
            % (STYLE, beside, body))


def _message(text):
    """What the page has to say: kept in sight under the bar while the page is scrolled."""
    return ('<p role="alert" class="sticky top-20 z-20 rounded-xl bg-stone-900 px-5 py-3.5 '
            'font-medium text-white shadow-lg dark:bg-stone-100 dark:text-stone-900">%s</p>'
            % _e(_short(text, MAX_MESSAGE)))


def notice(message):
    """A page that says one thing and has no form."""
    return _shell('<main class="mx-auto max-w-xl px-4 py-16">%s</main>' % _message(message))


def _jump(place, label, count=None):
    """A link to a part of the page."""
    return ('<li><a class="jump" href="#%s">%s%s</a></li>'
            % (_e(place), _e(label), "" if count is None else
               ' <span class="text-xs tabular-nums opacity-70">%d</span>' % count))


def render(data, message=None, test=None, form=None, failed=None, confirm=None):
    """The page, in Italian: `data`'s sources under the theme each suggests ("Generale" for
    none), each with its buttons and the form that changes it; the form that adds one; the
    themes in their order, and the form that adds one. `message` is shown at the top; `test`
    is what try_source returned, with the id of the source tried as "source"; `form` is a
    form that was refused, whose fields are put back where they were typed; `failed` is
    {source id: code} for the sources the last update could not read (`last_failed`), each
    said in one line beside its source; `confirm` is a form that removes a source or a
    theme and is asked about, at the top, before it is done. Every value goes through `_e`;
    only an http(s) address is a link, and the way out of a question, to the page itself."""
    form = form if form is not None else {}
    failed = failed if isinstance(failed, dict) else {}
    themes, listed = data["themes"], data["sources"]
    saving = form.get("action")
    typed = _typed(form) if saving == "source-save" else None
    blank = {"id": "", "name": "", "url": "", "kind": "feed", "lang": "it", "theme": None,
             "own": False, "on": True}
    parts = []
    if message:
        parts.append(_message(message))
    if test:
        parts.append(_test_block(data, test))
    if confirm:
        parts.append(_confirm_block(data, confirm))

    theme_ids = [theme["id"] for theme in themes]
    groups = [("tema-", "Generale", [s for s in listed if s["theme"] not in theme_ids])]
    groups += [(_place("tema", theme["id"]), theme["name"],
                [s for s in listed if s["theme"] == theme["id"]]) for theme in themes]
    groups = [group for group in groups if group[2]]
    on = sum(source["on"] is True for source in listed)
    broken = [source for source in listed if source["id"] in failed]

    parts.append('<section id="fonti" class="space-y-6"><div><h2 class="heading">Fonti</h2>'
                 '<p class="mt-1 text-sm text-stone-600 dark:text-stone-400">%s</p></div>'
                 % _e("In elenco: %d. Attive: %d." % (len(listed), on)))
    if broken:
        parts.append('<p class="rounded-xl bg-amber-50 px-5 py-3 text-sm text-amber-900 '
                     'dark:bg-amber-950 dark:text-amber-200">Da controllare: %s</p>'
                     % ", ".join('<a class="font-medium underline" href="#%s">%s</a>'
                                 % (_e(_place("fonte", source["id"])), _e(source["name"]))
                                 for source in broken))
    for place, name, members in groups:
        parts.append('<div id="%s"><h3 class="mb-2 px-1 text-sm font-semibold">%s</h3>'
                     '<ul class="card divide-y divide-stone-200 overflow-hidden '
                     'dark:divide-stone-800">%s</ul></div>' % (_e(place), _e(name), "".join(
                         _source_item(themes, source,
                                      typed if typed and typed["id"] == source["id"] else None,
                                      failed.get(source["id"]))
                         for source in members)))
    parts.append('</section><section id="aggiungi" class="card p-5 sm:p-6">'
                 '<h2 class="heading mb-4">Aggiungi una fonte</h2>%s</section>'
                 % _source_form(themes, typed if typed and not typed["id"] else blank,
                                "Aggiungi", "aggiungi"))

    parts.append('<section id="temi" class="space-y-4"><div><h2 class="heading">Temi</h2>'
                 '<p class="mt-1 text-sm text-stone-600 dark:text-stone-400">Nell\'ordine in cui '
                 "compaiono nel giornale. Rimuovendo un tema, le sue fonti passano a Generale."
                 '</p></div><div class="card divide-y divide-stone-200 dark:divide-stone-800">')
    renaming = form.get("name", "") if saving == "theme-save" else None
    if themes:
        parts.append('<ol class="divide-y divide-stone-200 dark:divide-stone-800">%s</ol>'
                     % "".join(_theme_item(
                         theme, renaming if renaming is not None and form.get("id") == theme["id"]
                         else theme["name"], i == 0, i == len(themes) - 1)
                         for i, theme in enumerate(themes)))
    parts.append("".join((
        _form_tag("temi", "flex items-center gap-2 px-4 py-4 sm:px-5"),
        _hidden("action", "theme-save"), _hidden("id", ""),
        '<input class="input mt-0" name="name" aria-label="Nome del tema nuovo" value="%s" '
        'maxlength="80" required><button class="btn btn-main">Aggiungi tema</button></form>'
        "</div></section>"
        % _e(renaming if renaming is not None and not form.get("id") else ""))))

    jumps = "".join([_jump(place, name, len(members)) for place, name, members in groups]
                    + [_jump("temi", "Ordina i temi")])
    return _shell(
        '<div class="mx-auto max-w-6xl px-4 pb-24 sm:px-6 lg:grid lg:grid-cols-[13rem_1fr] '
        'lg:gap-10"><nav aria-label="Temi" class="-mx-4 overflow-x-auto px-4 pt-4 lg:sticky '
        'lg:top-16 lg:mx-0 lg:max-h-[calc(100vh-4rem)] lg:self-start lg:overflow-y-auto lg:px-0 '
        'lg:pt-8"><ul class="-mx-3 flex gap-1 lg:block lg:space-y-0.5">%s</ul></nav>'
        '<main class="min-w-0 space-y-12 pt-6 lg:pt-8">%s</main></div>' % (jumps, "".join(parts)),
        '<a class="btn btn-main" href="#aggiungi">Aggiungi fonte</a>')


# --- the service's hook ----------------------------------------------------------------------

class _Unreadable(Exception):
    """The sources file cannot be read or is not valid; `why` may be shown."""

    def __init__(self, why):
        super().__init__(why)
        self.why = why


def _send(handler, status, page, headers=(), close=False):
    # "replace": a lone surrogate (a file typed by hand can hold one) is shown as "?"
    handler.send_bytes(status, HTML, page.encode("utf-8", "replace"), HEADERS + tuple(headers),
                       close)


class SourcesPage:
    def __init__(self, config, sources_path, get=fetch.get, clock=time.time,
                 last_failures=None):
        """`get` has fetch.get's signature and is what a test of a source downloads with;
        `clock` gives seconds since the epoch. `last_failures`, if given, is called for each
        page shown and returns what the state keeps as `source_failures` (or anything else:
        then no source is said to have failed). Nothing is read or written here."""
        self._config = config
        self._path = sources_path
        self._get = get
        self._clock = clock
        self._last_failures = last_failures
        self._token = config["token"].encode("utf-8")
        self._lock = threading.Lock()  # reading, changing and writing the file: one at a time

    def handle(self, handler):
        """For app.make_server's `pages`: answer the request if its path is /fonti, whatever
        its query (nothing is read from it), and say whether it was. /fonti/, /FONTI and
        every other path are not this page."""
        if handler.path.partition("?")[0] != PATH:
            return False
        if not self._authorized(handler.headers):
            _send(handler, 401, notice(DENIED), CHALLENGE, close=True)
            return True
        try:
            if handler.command in ("GET", "HEAD"):
                _send(handler, 200, self._render(self._load()))
            elif handler.command == "POST":
                self._post(handler)
            else:
                _send(handler, 405, notice(NOT_ALLOWED), ALLOW)
        except _Unreadable as e:  # raised before anything is sent, and before any change
            _send(handler, 500, notice(UNREADABLE % e.why))
        return True

    def _authorized(self, headers):
        given = headers.get_all("Authorization") or []
        password = _password(given[0]) if len(given) == 1 else None
        return password is not None and hmac.compare_digest(password, self._token)

    def _render(self, data, **more):
        """`render`, with what the last update could not read; nothing of it when nobody
        was given to ask, or when asking fails."""
        failed = {}
        if self._last_failures is not None:
            try:
                failed = last_failed(self._last_failures())
            except Exception as e:
                log.error("last failures not read: %s", type(e).__name__)
        return render(data, failed=failed, **more)

    def _load(self):
        try:
            return sources.load(self._path)
        except ValueError as e:
            # sources.load's own words: that it is not JSON, or the place of the bad field
            # ("sources[3].url"); never what the file holds
            raise _Unreadable(str(e)) from None
        except OSError as e:  # its text has the path: the code only
            raise _Unreadable(errno.errorcode.get(e.errno) or type(e).__name__) from None

    def _post(self, handler):
        headers = handler.headers
        if not _same_site(headers):
            return _send(handler, 403, notice(CROSS_SITE))
        if len(headers.get_all("Content-Type") or []) != 1 or headers.get_content_type() != FORM:
            return _send(handler, 415, notice(BAD_FORM))
        body = handler.read_body(MAX_BODY)
        if body is None:  # answered by the service (too large, no plain length), or dropped
            return None
        form = _form(body)
        if form is None:
            return _send(handler, 400, notice(BAD_FORM))
        data = self._load()
        if form.get("action") == "test":
            return self._try(handler, data, form)
        if form.get("confirm") != "yes" and _removal(data, form) is not None:
            # Asked first. Nothing is written, so the file as it was read will do, and no
            # lock; what is not there to remove is refused below, as any other change.
            return _send(handler, 200, self._render(data, confirm=form))
        status, data, message = self._change(data, form)
        if message is None:
            return _send(handler, 303, notice(DONE), MOVED)
        return _send(handler, status, self._render(data, message=message, form=form))

    def _try(self, handler, data, form):
        source = _find(data["sources"], form.get("id", ""))
        if source is None:
            return _send(handler, 400, self._render(data, message=GONE_SOURCE))
        result = try_source(source, self._get, self._config, self._clock())
        result["source"] = source["id"]
        return _send(handler, 200, self._render(data, test=result))

    def _change(self, data, form):
        """Make the change `form` asks for: (303, the new data, None), or (the status to
        answer with, the data as it is, why it was not made)."""
        # First on the file as it was read, so that no name is looked up for a form that is
        # refused anyway; and the look-up, which can take a while, is outside the lock.
        _, message = apply(data, form)
        if message is None and form["action"] == "source-save":
            # An address that is the one already saved was checked when it was saved, and
            # is checked again each time it is fetched: with the name service down, a
            # source can still be renamed, moved to another theme or switched off.
            typed = _typed(form)
            saved = _find(data["sources"], typed["id"])
            if saved is None or saved["url"] != typed["url"]:
                message = _address_problem(typed["url"])
        if message is not None:
            return 400, data, message
        with self._lock:  # then on the file as it is now: another change is not lost
            data = self._load()
            new, message = apply(data, form)
            if message is not None:
                return 400, data, message
            if new != data:
                try:
                    sources.save(self._path, new)
                except (OSError, ValueError) as e:  # ValueError: text UTF-8 cannot hold
                    log.error("sources file not written: %s", type(e).__name__)
                    return 500, data, NOT_SAVED
        return 303, new, None
