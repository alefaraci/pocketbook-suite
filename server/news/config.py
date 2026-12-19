"""The service's settings: one JSON file, read once at start.

Missing fields get the defaults below; `token`, `data_dir`, `prompts_dir`, `claude.command`
and `claude.home` must be given. `add_token`, the key of the Shortcut that sends links, can be
left out, and then no link is taken; it is never the same as `token`, the reader's. A
ConfigError names the field, never its value, so a token cannot reach the log through it. A
field nobody reads is not an error: `unknown` names it, for a line in the log at start.
"""
import json
import re

MIN_TOKEN = 32
EFFORTS = ("low", "medium", "high", "xhigh", "max")
MODEL_NAME = re.compile(r"[a-z0-9][a-z0-9.\[\]-]{0,63}")  # as in magic_lens/engines.py
SCHEDULE_TIME = re.compile(r"([01][0-9]|2[0-3]):[0-5][0-9]")
REQUIRED = ("token", "data_dir", "prompts_dir", "claude")
OPTIONAL = ("add_token",)
CLAUDE_REQUIRED = ("command", "home")
# A field's name that can be shown: what a setting is called, misspelt or not. Shorter than
# any token (MIN_TOKEN), in case a value was typed where a name goes.
FIELD_NAME = re.compile(r"[a-z][a-z0-9_]{0,29}")
MAX_UNKNOWN = 20

DEFAULTS = {
    "listen": "0.0.0.0",
    "port": 8791,
    "language": "Italian",
    "window_hours": 24,
    "max_per_source": 30,
    "max_items": 800,
    "max_stories": 30,
    "max_per_theme": 6,
    "theme_articles": 15,
    "max_briefs": 12,
    "writers": 3,
    "min_text": 600,
    "article_max_chars": 4500,
    "photo_width": 1200,
    "keep_editions": 2,
    "rewrite_percent": 35,
    "cache_days": 3,
    "schedule": ["06:30", "17:30"],
    "retry_minutes": 30,
    "user_agent": "Mozilla/5.0 (compatible; NewsReader/1.0)",
}
CLAUDE_DEFAULTS = {"model": "haiku", "effort": "medium", "timeout": 600}

# Smallest value each integer field accepts, and the largest of those that have one.
MINIMUMS = {
    "port": 0, "window_hours": 1, "max_per_source": 1, "max_items": 1, "max_stories": 1,
    "max_per_theme": 1, "theme_articles": 1, "max_briefs": 0, "writers": 1, "min_text": 0,
    "article_max_chars": 1, "photo_width": 1, "keep_editions": 2,
    "rewrite_percent": 1, "cache_days": 0, "retry_minutes": 1,
}
MAXIMUMS = {"rewrite_percent": 100}


class ConfigError(ValueError):
    """The message names the field, never its value."""


def _int(value, name, minimum, maximum=None):
    if isinstance(value, bool) or not isinstance(value, int) or value < minimum or (
            maximum is not None and value > maximum):
        accepted = ">= %d" % minimum if maximum is None else "from %d to %d" % (minimum, maximum)
        raise ConfigError("config field '%s' must be an integer %s" % (name, accepted))


def _text(value, name):
    if not isinstance(value, str) or not value:
        raise ConfigError("config field '%s' is missing or not a string" % name)


def unknown(config):
    """(names, others): the fields of a loaded config that the service does not know, the
    ones in the `claude` block as "claude.<name>", sorted; a misspelt name is one of them,
    and the setting it meant has its default. Only names that look like a setting's are
    given, MAX_UNKNOWN at most: `others` counts the rest. Never a value."""
    found = [name for name in config
             if name not in DEFAULTS and name not in REQUIRED and name not in OPTIONAL]
    block = config.get("claude")
    if isinstance(block, dict):
        found += ["claude." + name if isinstance(name, str) else name for name in block
                  if name not in CLAUDE_DEFAULTS and name not in CLAUDE_REQUIRED]
    shown = sorted(name for name in found if isinstance(name, str) and all(
        FIELD_NAME.fullmatch(part) for part in name.split(".", 1)))[:MAX_UNKNOWN]
    return shown, len(found) - len(shown)


def load_config(path):
    try:
        with open(path, encoding="utf-8") as f:
            config = json.load(f)
    except OSError as e:
        raise ConfigError("cannot read the config file (%s)" % type(e).__name__)
    except ValueError:  # the decoder's message quotes the file: never pass it on
        raise ConfigError("the config file is not valid JSON")
    if not isinstance(config, dict):
        raise ConfigError("the config file must hold a JSON object")

    for field in ("token", "data_dir", "prompts_dir"):
        _text(config.get(field), field)
    for field in ("token", "add_token"):
        if field in config:
            _text(config[field], field)
            if len(config[field]) < MIN_TOKEN:
                raise ConfigError("config field '%s' must have at least %d characters"
                                  % (field, MIN_TOKEN))
    if config.get("add_token") == config["token"]:
        raise ConfigError("config field 'add_token' must not be the same as 'token'")

    for field, value in DEFAULTS.items():
        config.setdefault(field, list(value) if isinstance(value, list) else value)
    for field in ("listen", "language", "user_agent"):
        _text(config[field], field)
    for field, minimum in MINIMUMS.items():
        _int(config[field], field, minimum, MAXIMUMS.get(field))
    schedule = config["schedule"]
    if not isinstance(schedule, list) or not all(
            isinstance(t, str) and SCHEDULE_TIME.fullmatch(t) for t in schedule):
        raise ConfigError("config field 'schedule' must be a list of \"HH:MM\" times")

    claude = config.get("claude")
    if not isinstance(claude, dict):
        raise ConfigError("config block 'claude' is missing")
    for field in ("command", "home"):
        _text(claude.get(field), "claude." + field)
    for field, value in CLAUDE_DEFAULTS.items():
        claude.setdefault(field, value)
    if not isinstance(claude["model"], str) or not MODEL_NAME.fullmatch(claude["model"]):
        raise ConfigError("config field 'claude.model' must be a short model name")
    if claude["effort"] not in EFFORTS:
        raise ConfigError("config field 'claude.effort' must be one of: " + ", ".join(EFFORTS))
    _int(claude["timeout"], "claude.timeout", 1)
    return config
