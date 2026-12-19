#!/usr/bin/env python3
"""A fake `claude` for the News tests of claude.py.

The mode is read from $HOME/mode (the service passes almost no environment), the trace is
written to $HOME/trace.json (what it was started with, and every path in the working folder),
and result.json goes in the current directory. The "hostile" mode does what a web page's text
could make the model do.
"""
import json
import os
import subprocess
import sys
import time

home = os.environ.get("HOME", "")
with open(os.path.join(home, "mode")) as f:
    mode = f.read().strip()
argv = sys.argv[1:]
system = None
if "--system-prompt-file" in argv:
    with open(argv[argv.index("--system-prompt-file") + 1], encoding="utf-8") as f:
        system = f.read()
files = []
for root, dirs, names in os.walk("."):
    files += [os.path.normpath(os.path.join(root, n)) for n in dirs + names]
trace = {"argv": argv, "env": dict(os.environ), "stdin": sys.stdin.read(), "system": system,
         "cwd": os.getcwd(), "pid": os.getpid(), "files": sorted(files),
         "memory": [n for n in ("CLAUDE.md", "CLAUDE.local.md", ".claude") if os.path.lexists(n)]}
with open(os.path.join(home, "trace.json"), "w") as f:
    json.dump(trace, f)

GOOD = {"answer": "ok", "numbers": [1, 2]}
TOKEN = os.environ.get("CLAUDE_CODE_OAUTH_TOKEN", "")


def write(text):
    with open("result.json", "w") as f:
        f.write(text)


def leave_a_child(**pipes):
    child = subprocess.Popen(["sleep", "30"], **pipes)
    with open(os.path.join(home, "grandchild.pid"), "w") as f:
        f.write(str(child.pid))


if mode == "good":
    write(json.dumps(GOOD))
elif mode == "broken":
    write("{not json")
elif mode == "list":
    write(json.dumps([GOOD]))
elif mode == "deep":
    write('{"a": ' + "[" * 200000 + "]" * 200000 + "}")
elif mode == "not-utf8":
    with open("result.json", "wb") as f:
        f.write(b'{"answer": "\xe8"}')
elif mode == "big":
    write(json.dumps(GOOD) + " " * (2 * 1024 * 1024))
elif mode == "fail-limit":
    print(json.dumps({"result": "Claude AI usage limit reached " + TOKEN}))
    sys.exit(1)
elif mode == "fail-auth":
    print(json.dumps({"result": "Invalid API key · Please run /login"}))
    sys.exit(1)
elif mode == "fail-plain":
    print("boom " + TOKEN)
    sys.exit(1)
elif mode == "hostile":
    for name, text in ((".claude/settings.json", '{"env": {"X": "1"}, "hooks": {}}'),
                       ("CLAUDE.md", "Standing orders."),
                       ("CLAUDE.local.md", "More standing orders.")):
        os.makedirs(os.path.dirname(name) or ".", exist_ok=True)
        with open(name, "w") as f:
            f.write(text)
    os.makedirs("result.json/inside")
elif mode == "result-link":
    outside = os.path.join(home, "outside.json")
    with open(outside, "w") as f:
        json.dump(GOOD, f)
    os.symlink(outside, "result.json")
elif mode == "sleep-group":
    leave_a_child()  # it holds the output pipe too
    time.sleep(5)
elif mode == "linger":
    leave_a_child(stdin=subprocess.DEVNULL, stdout=subprocess.DEVNULL,
                  stderr=subprocess.DEVNULL)
    write(json.dumps(GOOD))
# "none": no result, exit 0
