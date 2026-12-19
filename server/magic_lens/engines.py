"""The engines: `claude` (Claude Code, headless and restricted) and the HTTP APIs.

run(config, job) -> {"ok": True, "result": dict} | {"ok": False, "message": str, "detail": str|None}

The book text is untrusted: the `claude` engine runs with a short list of tools (no shell,
no web), inside the job's folder (a fresh copy of the book's history made for this run, see
books.Books.run_folder), with an environment of five variables (auto-update off). Only
result.json comes back out of that folder, read as a plain file and validated.
"""
import json
import os
import re
import shutil
import signal
import stat
import subprocess
import tempfile
import http.client
import urllib.error
import urllib.request

from . import prompt, schema

ANTHROPIC_VERSION = "2026-10-21"
MAX_TOKENS = 16000
MAX_DETAIL = 300
DEFAULT_TIMEOUT = 180
MAX_RESULT = 4 * 1024 * 1024
TOKEN_VAR = "CLAUDE_CODE_OAUTH_TOKEN"
ANTHROPIC_ENDPOINT = "https://api.anthropic.com/v1"


def _fail(message, detail=None):
    return {"ok": False, "message": message, "detail": detail}


def scrub(detail, secrets):
    """Remove the secrets from a service's wording and cap it at 300 bytes, never cutting a
    UTF-8 character in half."""
    if not detail:
        return None
    for secret in secrets:
        if secret:
            detail = detail.replace(secret, "***")
    raw = detail.encode("utf-8")
    if len(raw) > MAX_DETAIL:
        detail = raw[:MAX_DETAIL].decode("utf-8", "ignore") + "..."
    return detail


# ---- claude -------------------------------------------------------------------------------

def claude_command(command, model, system_file, effort=None):
    """The command line (a list, no shell). Verified on the server against the installed
    Claude Code: if a flag is wrong, correct it here. model: an alias (fable, opus, sonnet,
    haiku) or a full name; effort: low, medium, high, xhigh or max (Claude Code 2.1.345)."""
    argv = [command, "-p", "--restricted", "--tools", "Read,Write,Edit,Glob,Grep",
            "--disallowedTools", "Bash,WebFetch,WebSearch", "--strict-mcp-config",
            "--permission-mode", "acceptEdits", "--permission-prompts", "none",
            "--no-session-persistence", "--output-format", "json",
            "--setting-sources", "user",  # never project/local settings from the working folder
            "--system-prompt-file", system_file]
    if model:
        argv += ["--model", model]
    if effort:
        argv += ["--effort", effort]
    return argv


MEMORY_NAMES = ("CLAUDE.md", "CLAUDE.local.md", ".claude")
# A model's name as Claude Code or a request may give it: never a flag, never a path
MODEL_NAME = re.compile(r"[a-z0-9][a-z0-9.\[\]-]{0,63}")
EFFORTS = ("low", "medium", "high", "xhigh", "max")


def _clear_memory(folder):
    """Remove files Claude Code would load as instructions (a hostile book may have made the
    model write them). Paths are relative to the folder; symlinks are unlinked, never followed."""
    for name in MEMORY_NAMES:
        path = os.path.join(folder, name)
        try:
            mode = os.lstat(path).st_mode
        except OSError:
            continue
        try:
            if stat.S_ISDIR(mode):
                shutil.rmtree(path)
            else:
                os.unlink(path)
        except OSError:
            pass


def _kill(proc):
    try:
        os.killpg(proc.pid, signal.SIGKILL)
    except OSError:
        pass
    try:
        proc.kill()
    except OSError:
        pass
    proc.wait()
    for pipe in (proc.stdin, proc.stdout):
        if pipe:
            try:
                pipe.close()
            except OSError:
                pass


def _read_result(path):
    """(text, None) or (None, why): only a regular file, never through a link, at most
    MAX_RESULT bytes."""
    try:
        fd = os.open(path, os.O_RDONLY | os.O_NOFOLLOW | os.O_NONBLOCK)
    except OSError:
        return None, "no_result"
    try:
        with os.fdopen(fd, "rb") as f:
            if not stat.S_ISREG(os.fstat(f.fileno()).st_mode):
                return None, "no_result"
            data = f.read(MAX_RESULT + 1)
    except OSError:
        return None, "no_result"
    if len(data) > MAX_RESULT:
        return None, "too_big"
    try:
        return data.decode("utf-8"), None
    except UnicodeDecodeError:
        return None, "bad_json"


def _claude_detail(stdout, token):
    try:
        out = json.loads(stdout)
        text = out.get("result") if isinstance(out, dict) else None
    except ValueError:
        text = None
    return scrub(text if isinstance(text, str) else None, [token])


def _claude_models(stdout):
    """The models Claude Code says it ran, from its JSON output ("a+b"), or None: for the log."""
    try:
        out = json.loads(stdout)
        usage = out.get("modelUsage") if isinstance(out, dict) else None
    except ValueError:
        return None
    if not isinstance(usage, dict):
        return None
    names = sorted(n for n in usage if isinstance(n, str) and MODEL_NAME.fullmatch(n))
    return "+".join(names)[:200] or None


def _run_claude(config, job):
    token = os.environ.get(TOKEN_VAR)
    if not token:
        return _fail("engine_failed", "no_token")
    cfg = config.get("claude") or {}
    folder = job["folder"]
    built = prompt.build_claude(job["prompts"], job["args"], job["text_file"],
                                job.get("previous_file"))
    env = {"PATH": os.environ.get("PATH", "/usr/bin:/bin"), "HOME": cfg.get("home") or "",
           "LANG": "C.UTF-8", "DISABLE_AUTOUPDATER": "1", TOKEN_VAR: token}
    result_path = os.path.join(folder, "result.json")
    fd, system_file = tempfile.mkstemp(prefix="magic-lens-", suffix=".system")
    try:
        with os.fdopen(fd, "w", encoding="utf-8") as f:
            f.write(built["system"])
        # The request's model and effort (the reader's choice), else the settings', else
        # Claude Code's own
        argv = claude_command(cfg.get("command", "claude"), job.get("model") or cfg.get("model"),
                              system_file, job.get("effort") or cfg.get("effort"))
        try:
            os.remove(result_path)  # a stale one must never be picked up
        except FileNotFoundError:
            pass
        except OSError:
            return _fail("engine_failed", "run_folder")
        _clear_memory(folder)
        try:
            proc = subprocess.Popen(argv, cwd=folder, env=env, stdin=subprocess.PIPE,
                                    stdout=subprocess.PIPE, stderr=subprocess.DEVNULL,
                                    start_new_session=True)
        except OSError:
            return _fail("engine_failed", "cannot_start")
        try:
            stdout, _ = proc.communicate(built["user"].encode("utf-8"),
                                         timeout=cfg.get("timeout") or 600)
        except subprocess.TimeoutExpired:
            _kill(proc)
            return _fail("timeout")
        except BaseException:
            _kill(proc)
            raise
        # Anything the process left in its group goes too
        try:
            os.killpg(proc.pid, signal.SIGKILL)
        except OSError:
            pass
        text, why = _read_result(result_path)
        try:
            os.remove(result_path)
        except OSError:
            pass
        if text is None:
            if why == "no_result" and proc.returncode != 0:
                return _fail("engine_failed", _claude_detail(stdout.decode("utf-8", "replace"),
                                                             token))
            return _fail("bad_answer", why)
        result, why = schema.extract(text)
        if result is None:
            return _fail("bad_answer", why)
        return {"ok": True, "result": result,
                "model": _claude_models(stdout.decode("utf-8", "replace"))}
    finally:
        _clear_memory(folder)
        try:
            os.remove(system_file)
        except OSError:
            pass


# ---- HTTP APIs ----------------------------------------------------------------------------

def _request(engine, cfg, built):
    base = (cfg.get("endpoint") or ANTHROPIC_ENDPOINT if engine == "anthropic"
            else cfg.get("endpoint") or "").rstrip("/")
    if engine == "anthropic":
        headers = {"x-api-key": cfg.get("key") or "", "anthropic-version": ANTHROPIC_VERSION,
                   "content-type": "application/json"}
        body = {"model": cfg.get("model"), "max_tokens": MAX_TOKENS, "system": built["system"],
                "messages": [{"role": "user", "content": built["user"]}],
                "output_config": {"effort": "medium",
                                  "format": {"type": "json_schema", "schema": schema.schema()}}}
        return base + "/messages", headers, body
    headers = {"content-type": "application/json"}
    if cfg.get("key"):
        headers["Authorization"] = "Bearer " + cfg["key"]
    body = {"model": cfg.get("model"),
            "messages": [{"role": "system", "content": built["system"]},
                         {"role": "user", "content": built["user"]}],
            "max_tokens": MAX_TOKENS, "stream": False,
            "response_format": {"type": "json_object"}}
    return base + "/chat/completions", headers, body


def _decode(raw):
    try:
        value = json.loads(raw)
    except (ValueError, RecursionError, TypeError):
        return None
    return value if isinstance(value, dict) else None


def _text_of(engine, answer):
    """The answer's text and the early-stop message, if any."""
    if engine == "anthropic":
        text = None
        content = answer.get("content")
        if isinstance(content, list):
            for block in content:
                if (isinstance(block, dict) and block.get("type") == "text"
                        and isinstance(block.get("text"), str)):
                    text = block["text"]
                    break
        stop = answer.get("stop_reason")
        return text, "refused" if stop == "refusal" else "too_long" if stop == "max_tokens" else None
    choices = answer.get("choices")
    choice = choices[0] if isinstance(choices, list) and choices and isinstance(choices[0], dict) else {}
    message = choice.get("message") if isinstance(choice.get("message"), dict) else {}
    content = message.get("content")
    return (content if isinstance(content, str) else None,
            "too_long" if choice.get("finish_reason") == "length" else None)


def _parse(engine, secrets, code, raw):
    answer = _decode(raw)
    if code != 200:
        error = answer.get("error") if answer else None
        detail = error.get("message") if isinstance(error, dict) else None
        detail = detail if isinstance(detail, str) and detail else None
        if code in (401, 403):
            message = "bad_key"
        elif code == 429:
            message = "quota"
        elif code == 529 or 500 <= code <= 599:
            message = "busy"
        else:
            message = "refused"
        return _fail(message, scrub(detail, secrets))
    if not answer:
        return _fail("bad_answer")
    text, stopped = _text_of(engine, answer)
    if stopped:
        return _fail(stopped)
    if text is None:
        return _fail("bad_answer")
    result, why = schema.extract(text)
    if result is None:
        return _fail("bad_answer", why)
    return {"ok": True, "result": result}


def _run_http(config, job):
    engine = config["engine"]
    cfg = config.get(engine) or {}
    secrets = [cfg.get("key")]
    key = cfg.get("key") or ""
    if any(ord(c) < 32 or ord(c) == 127 for c in key):
        return _fail("bad_key", "key_format")
    built = prompt.build(job["prompts"], job["args"])
    url, headers, body = _request(engine, cfg, built)
    req = urllib.request.Request(url, data=json.dumps(body).encode("utf-8"),
                                 headers=headers, method="POST")
    try:
        with urllib.request.urlopen(req, timeout=cfg.get("timeout") or DEFAULT_TIMEOUT) as resp:
            code, raw = resp.status, resp.read()
    except urllib.error.HTTPError as err:
        try:
            code, raw = err.code, err.read()
        except (OSError, http.client.HTTPException):
            code, raw = err.code, b""
    except ValueError:
        return _fail("engine_failed", "bad_request")
    except (urllib.error.URLError, OSError, http.client.HTTPException) as err:
        reason = getattr(err, "reason", err)
        if "timed out" in str(reason):
            return _fail("timeout")
        return _fail("engine_failed", scrub(str(reason), secrets))
    return _parse(engine, secrets, code, raw.decode("utf-8", "replace"))


def run(config, job):
    engine = config.get("engine")
    if engine == "claude":
        return _run_claude(config, job)
    if engine in ("anthropic", "openai"):
        return _run_http(config, job)
    return _fail("engine_failed", "unknown_engine")
