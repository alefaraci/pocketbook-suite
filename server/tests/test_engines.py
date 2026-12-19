import json
import os
import shutil
import tempfile
import threading
import time
import unittest
from http.server import BaseHTTPRequestHandler, HTTPServer

from magic_lens import engines, prompt, schema
from magic_lens.books import Books
from magic_lens.jobs import Jobs

HERE = os.path.dirname(os.path.abspath(__file__))
FAKE = os.path.join(HERE, "finto-claude.py")
TOKEN = "tok-SECRET-123"
GOOD = {"recap": {"so_far": "a", "where_you_left_off": "b"},
        "xray": {"characters": [], "places": [], "themes": [], "timeline": []}}
PROMPTS = {"replay": "Replay {language}", "update": "Update {language}"}


def make_job(folder):
    os.makedirs(os.path.join(folder, "requests"), exist_ok=True)
    return {"folder": folder, "args": {"text": "hello", "language": "English"},
            "prompts": PROMPTS, "text_file": "requests/001-text.md", "previous_file": None}


class ClaudeTest(unittest.TestCase):
    def setUp(self):
        self.tmp = tempfile.mkdtemp()
        self.home = os.path.join(self.tmp, "home")
        self.folder = os.path.join(self.tmp, "book")
        os.makedirs(self.home)
        os.makedirs(self.folder)
        self.config = {"engine": "claude", "claude": {
            "command": FAKE, "model": None, "timeout": 10, "home": self.home}}
        self.old = dict(os.environ)
        os.environ["CLAUDE_CODE_OAUTH_TOKEN"] = TOKEN
        os.environ["SEGRETO"] = "x"
        self.tmpfiles = set(os.listdir(tempfile.gettempdir()))

    def tearDown(self):
        os.environ.clear()
        os.environ.update(self.old)
        shutil.rmtree(self.tmp)
        left = set(os.listdir(tempfile.gettempdir())) - self.tmpfiles
        self.assertEqual([n for n in left if n.startswith("magic-lens")], [])

    def run_mode(self, mode):
        with open(os.path.join(self.home, "mode"), "w") as f:
            f.write(mode)
        return engines.run(self.config, make_job(self.folder))

    def trace(self):
        with open(os.path.join(self.home, "trace.json")) as f:
            return json.load(f)

    def test_good_result(self):
        out = self.run_mode("good")
        self.assertTrue(out["ok"], out)
        self.assertEqual(out["result"]["recap"]["so_far"], "a")
        self.assertFalse(os.path.exists(os.path.join(self.folder, "result.json")))

    def test_command_line_and_environment(self):
        self.run_mode("good")
        t = self.trace()
        argv = t["argv"]
        self.assertIn("--restricted", argv)
        self.assertEqual(argv[argv.index("--tools") + 1], "Read,Write,Edit,Glob,Grep")
        self.assertEqual(argv[argv.index("--disallowedTools") + 1], "Bash,WebFetch,WebSearch")
        self.assertNotIn("Bash", argv[argv.index("--tools") + 1].split(","))
        spf = argv[argv.index("--system-prompt-file") + 1]
        self.assertFalse(os.path.abspath(spf).startswith(os.path.realpath(self.folder)))
        self.assertEqual(os.path.realpath(t["cwd"]), os.path.realpath(self.folder))
        self.assertEqual(argv[argv.index("--setting-sources") + 1], "user")
        wanted = {"PATH", "HOME", "LANG", "CLAUDE_CODE_OAUTH_TOKEN", "DISABLE_AUTOUPDATER"}
        # On macOS the python3 shim adds a few variables of its own (SDKROOT and the like)
        shim = {"LC_CTYPE", "__CF_USER_TEXT_ENCODING", "MANPATH", "CPATH", "SDKROOT",
                "LIBRARY_PATH", "DEVELOPER_DIR", "PWD", "SHLVL", "_", "OLDPWD"}
        self.assertTrue(wanted <= set(t["env"]))
        self.assertEqual(set(t["env"]) - wanted - shim, set())
        self.assertNotIn("SEGRETO", t["env"])
        self.assertEqual(t["env"]["HOME"], self.home)
        self.assertEqual(t["env"]["DISABLE_AUTOUPDATER"], "1")
        self.assertIn("requests/001-text.md", t["stdin"])
        self.assertFalse(os.path.exists(spf))

    def test_model_flag(self):
        self.config["claude"]["model"] = "m1"
        self.run_mode("good")
        argv = self.trace()["argv"]
        self.assertEqual(argv[argv.index("--model") + 1], "m1")
        self.assertNotIn("--effort", argv)

    def test_request_model_and_effort_win(self):
        # the reader's choice, then the settings', then Claude Code's own (no flag)
        self.config["claude"].update(model="m1", effort="low")
        with open(os.path.join(self.home, "mode"), "w") as f:
            f.write("good")
        engines.run(self.config, dict(make_job(self.folder), model="opus", effort="high"))
        argv = self.trace()["argv"]
        self.assertEqual(argv[argv.index("--model") + 1], "opus")
        self.assertEqual(argv[argv.index("--effort") + 1], "high")
        engines.run(self.config, dict(make_job(self.folder), model=None, effort=None))
        argv = self.trace()["argv"]
        self.assertEqual(argv[argv.index("--model") + 1], "m1")
        self.assertEqual(argv[argv.index("--effort") + 1], "low")
        self.config["claude"].update(model=None, effort=None)
        engines.run(self.config, make_job(self.folder))
        argv = self.trace()["argv"]
        self.assertNotIn("--model", argv)
        self.assertNotIn("--effort", argv)

    def test_models_run_read_from_the_output(self):
        self.assertEqual(engines._claude_models(json.dumps(
            {"result": "x", "modelUsage": {"claude-opus-5-5": {}, "claude-haiku-5-5": {}}})),
            "claude-haiku-5-5+claude-opus-5-5")
        for bad in ("not json", "[]", json.dumps({"modelUsage": []}),
                    json.dumps({"modelUsage": {"--flag": {}, "a b": {}}}), json.dumps({})):
            self.assertIsNone(engines._claude_models(bad))

    def test_broken_result(self):
        out = self.run_mode("broken")
        self.assertFalse(out["ok"])
        self.assertEqual(out["message"], "bad_answer")
        self.assertEqual(out["detail"], "bad_json")

    def test_stale_result_not_picked_up(self):
        with open(os.path.join(self.folder, "result.json"), "w") as f:
            json.dump(GOOD, f)
        out = self.run_mode("none")
        self.assertEqual(out["message"], "bad_answer")

    def test_missing_result_exit_zero(self):
        out = self.run_mode("none")
        self.assertEqual(out["message"], "bad_answer")

    def test_failure_scrubs_token(self):
        out = self.run_mode("fail")
        self.assertEqual(out["message"], "engine_failed")
        self.assertIn("boom", out["detail"])
        self.assertNotIn(TOKEN, out["detail"])

    def test_no_token(self):
        del os.environ["CLAUDE_CODE_OAUTH_TOKEN"]
        out = self.run_mode("good")
        self.assertEqual(out, {"ok": False, "message": "engine_failed", "detail": "no_token"})
        self.assertFalse(os.path.exists(os.path.join(self.home, "trace.json")))

    def test_timeout_kills_group(self):
        self.config["claude"]["timeout"] = 1
        start = time.time()
        out = self.run_mode("sleep-group")
        self.assertLess(time.time() - start, 3)
        self.assertEqual(out["message"], "timeout")
        pid = self.trace()["pid"]
        with self.assertRaises(OSError):
            os.kill(pid, 0)
        with open(os.path.join(self.home, "grandchild.pid")) as f:
            grandchild = int(f.read())
        # Killed, then reaped by init once its parent is gone: allow a moment for that
        for _ in range(100):
            try:
                os.kill(grandchild, 0)
            except OSError:
                break
            time.sleep(0.02)
        else:
            os.kill(grandchild, 9)
            self.fail("the grandchild outlived the timeout")

    def test_memory_files_removed(self):
        outside = os.path.join(self.tmp, "outside")
        os.makedirs(outside)
        open(os.path.join(outside, "keep"), "w").close()
        open(os.path.join(self.folder, "CLAUDE.md"), "w").close()
        os.symlink(outside, os.path.join(self.folder, "CLAUDE.local.md"))
        os.makedirs(os.path.join(self.folder, ".claude", "sub"))
        self.run_mode("good")
        self.assertEqual(self.trace()["memory"], [])
        for n in ("CLAUDE.md", "CLAUDE.local.md", ".claude"):
            self.assertFalse(os.path.lexists(os.path.join(self.folder, n)))
        self.assertTrue(os.path.exists(os.path.join(outside, "keep")))

    def test_result_dir_is_no_result(self):
        out = self.run_mode("hostile")
        self.assertEqual((out["message"], out["detail"]), ("bad_answer", "no_result"))

    def test_result_symlink_not_followed(self):
        out = self.run_mode("result-link")
        self.assertEqual((out["message"], out["detail"]), ("bad_answer", "no_result"))
        self.assertFalse(os.path.lexists(os.path.join(self.folder, "result.json")))

    def test_result_too_big(self):
        out = self.run_mode("big")
        self.assertEqual((out["message"], out["detail"]), ("bad_answer", "too_big"))

    def test_stale_result_that_cannot_go_fails_closed(self):
        os.makedirs(os.path.join(self.folder, "result.json", "inside"))
        out = self.run_mode("good")
        self.assertEqual(out, {"ok": False, "message": "engine_failed", "detail": "run_folder"})
        self.assertFalse(os.path.exists(os.path.join(self.home, "trace.json")))

    def test_missing_command(self):
        self.config["claude"]["command"] = os.path.join(self.tmp, "nope")
        out = self.run_mode("good")
        self.assertEqual(out["message"], "engine_failed")


class RunFolderTest(unittest.TestCase):
    """The `claude` engine through the job queue: Claude Code only ever sees a fresh copy."""
    ID = "0123456789abcdef0123456789abcdef"

    def setUp(self):
        self.tmp = os.path.realpath(tempfile.mkdtemp())
        self.addCleanup(shutil.rmtree, self.tmp, True)
        self.home = os.path.join(self.tmp, "home")
        prompts = os.path.join(self.tmp, "prompts")
        os.makedirs(self.home)
        os.makedirs(prompts)
        for name in ("replay.md", "replay-update.md"):
            with open(os.path.join(prompts, name), "w") as f:
                f.write("instructions")
        self.data = os.path.join(self.tmp, "data")
        self.config = {"engine": "claude", "data_dir": self.data, "prompts_dir": prompts,
                       "max_queue": 3, "claude": {"command": FAKE, "model": None,
                                                  "timeout": 10, "home": self.home}}
        old = dict(os.environ)
        self.addCleanup(lambda: (os.environ.clear(), os.environ.update(old)))
        os.environ["CLAUDE_CODE_OAUTH_TOKEN"] = TOKEN
        self.books = Books(self.data)
        self.jobs = Jobs(self.config, self.books)
        self.addCleanup(self.jobs.close)
        self.book = os.path.join(self.data, "books", self.ID)
        self.run_dir = os.path.join(self.data, "run")

    def replay(self, mode, previous=None):
        with open(os.path.join(self.home, "mode"), "w") as f:
            f.write(mode)
        try:
            os.remove(os.path.join(self.home, "trace.json"))
        except FileNotFoundError:
            pass
        job = self.jobs.submit({
            "book": {"id": self.ID, "title": "T", "authors": "A"}, "text": "the text " + mode,
            "position": None, "truncated": False, "covers": None, "language_hint": None,
            "language_forced": None, "previous": previous})
        for _ in range(500):
            got = self.jobs.get(job)
            if got["state"] in ("done", "error"):
                return got
            time.sleep(0.02)
        self.fail("job did not finish")

    def trace(self):
        with open(os.path.join(self.home, "trace.json")) as f:
            return json.load(f)

    def book_files(self):
        out = []
        for root, dirs, files in os.walk(self.book):
            out += [os.path.relpath(os.path.join(root, n), self.book) for n in dirs + files]
        return sorted(out)

    def test_runs_in_a_fresh_copy(self):
        got = self.replay("good")
        self.assertEqual(got["state"], "done", got)
        t = self.trace()
        self.assertEqual(os.path.realpath(t["cwd"]), os.path.join(self.run_dir, self.ID))
        self.assertEqual(t["files"], ["requests", "requests/001-text.md", "results"])
        self.assertEqual(os.listdir(self.run_dir), [])
        self.assertEqual(self.book_files(), [
            "latest.json", "requests", "requests/001-request.json", "requests/001-text.md",
            "results", "results/001.json"])
        got = self.replay("good", previous=GOOD)
        self.assertEqual(got["state"], "done", got)
        self.assertEqual(self.trace()["files"], [
            "previous.json", "requests", "requests/001-text.md", "requests/002-text.md",
            "results", "results/001.json"])
        self.assertIn("previous.json", self.trace()["stdin"])

    def test_hostile_writes_stay_in_the_copy(self):
        self.assertEqual(self.replay("good")["state"], "done")
        with open(os.path.join(self.book, "requests", "001-text.md")) as f:
            first = f.read()
        before = self.book_files()
        got = self.replay("hostile")
        self.assertEqual(got["state"], "error")
        self.assertEqual(got["error"], {"message": "bad_answer", "detail": "no_result"})
        self.assertEqual(os.listdir(self.run_dir), [])
        after = self.book_files()
        self.assertEqual(sorted(set(after) - set(before)),
                         ["requests/002-request.json", "requests/002-text.md"])
        with open(os.path.join(self.book, "requests", "001-text.md")) as f:
            self.assertEqual(f.read(), first)
        # The next request works, and sees none of what the hostile run wrote
        got = self.replay("good")
        self.assertEqual(got["state"], "done", got)
        files = self.trace()["files"]
        self.assertEqual(self.trace()["memory"], [])
        for planted in ("requests/CLAUDE.md", ".claude", ".git", "CLAUDE.md",
                        "results/999.json", "result.json"):
            self.assertNotIn(planted, files)
        self.assertEqual(os.listdir(self.run_dir), [])

    def test_symlink_in_book_folder_not_copied(self):
        self.assertEqual(self.replay("good")["state"], "done")
        outside = os.path.join(self.tmp, "outside")
        with open(outside, "w") as f:
            f.write("SECRET")
        os.symlink(outside, os.path.join(self.book, "requests", "005-text.md"))
        self.assertEqual(self.replay("good")["state"], "done")
        files = self.trace()["files"]
        self.assertNotIn("requests/005-text.md", files)
        self.assertIn("requests/006-text.md", files)

    @unittest.skipIf(os.geteuid() == 0, "root ignores permissions")
    def test_run_folder_failure_fails_closed(self):
        os.chmod(self.run_dir, 0o500)
        self.addCleanup(os.chmod, self.run_dir, 0o750)
        with self.assertLogs("magic_lens.jobs", "ERROR") as logs:
            got = self.replay("good")
        self.assertEqual(got["error"], {"message": "engine_failed", "detail": "run_folder"})
        self.assertIn(self.ID, logs.output[0])
        self.assertFalse(os.path.exists(os.path.join(self.home, "trace.json")))
        os.chmod(self.run_dir, 0o750)
        self.assertEqual(self.replay("good")["state"], "done")


class Handler(BaseHTTPRequestHandler):
    def do_POST(self):
        body = self.rfile.read(int(self.headers["Content-Length"]))
        self.server.seen = {"path": self.path, "headers": dict(self.headers),
                            "body": json.loads(body)}
        code, payload = self.server.reply
        data = json.dumps(payload).encode()
        self.send_response(code)
        self.send_header("Content-Length", str(len(data)))
        self.end_headers()
        self.wfile.write(data)

    def log_message(self, *args):
        pass


class HttpTest(unittest.TestCase):
    def setUp(self):
        self.server = HTTPServer(("127.0.0.1", 0), Handler)
        self.thread = threading.Thread(target=self.server.serve_forever, daemon=True)
        self.thread.start()
        self.url = "http://127.0.0.1:%d" % self.server.server_port

    def tearDown(self):
        self.server.shutdown()
        self.server.server_close()
        self.thread.join()

    def call(self, engine, code, payload, key="K-123456"):
        self.server.reply = (code, payload)
        config = {"engine": engine, engine: {
            "key": key, "endpoint": self.url, "model": "m", "timeout": 5}}
        job = {"folder": None, "args": {"text": "hello", "language": "English"},
               "prompts": PROMPTS, "text_file": None, "previous_file": None}
        return engines.run(config, job)

    def anthropic_ok(self, **extra):
        p = {"content": [{"type": "text", "text": json.dumps(GOOD)}], "stop_reason": "end_turn"}
        p.update(extra)
        return p

    def test_anthropic_request_and_result(self):
        out = self.call("anthropic", 200, self.anthropic_ok())
        self.assertTrue(out["ok"], out)
        seen = self.server.seen
        hdr = {k.lower(): v for k, v in seen["headers"].items()}
        self.assertEqual(seen["path"], "/messages")
        self.assertEqual(hdr["x-api-key"], "K-123456")
        self.assertEqual(hdr["anthropic-version"], "2026-10-21")
        self.assertEqual(seen["body"]["output_config"]["format"]["schema"], schema.schema())
        self.assertEqual(seen["body"]["output_config"]["effort"], "medium")
        self.assertNotIn("temperature", seen["body"])
        self.assertEqual(seen["body"]["max_tokens"], 16000)

    def test_openai_request_and_result(self):
        payload = {"choices": [{"message": {"content": json.dumps(GOOD)},
                                "finish_reason": "stop"}]}
        out = self.call("openai", 200, payload)
        self.assertTrue(out["ok"], out)
        seen = self.server.seen
        self.assertEqual(seen["path"], "/chat/completions")
        hdr = {k.lower(): v for k, v in seen["headers"].items()}
        self.assertEqual(hdr["authorization"], "Bearer K-123456")
        self.assertEqual(seen["body"]["response_format"], {"type": "json_object"})
        self.assertNotIn("temperature", seen["body"])

    def test_codes(self):
        for code, message in ((401, "bad_key"), (403, "bad_key"), (429, "quota"),
                              (529, "busy"), (500, "busy"), (400, "refused")):
            out = self.call("anthropic", code, {"error": {"message": "x"}})
            self.assertEqual((out["ok"], out["message"]), (False, message), code)

    def test_stop_reasons(self):
        out = self.call("anthropic", 200, self.anthropic_ok(stop_reason="refusal"))
        self.assertEqual(out["message"], "refused")
        out = self.call("anthropic", 200, self.anthropic_ok(stop_reason="max_tokens"))
        self.assertEqual(out["message"], "too_long")
        out = self.call("openai", 200, {"choices": [{"message": {"content": "{}"},
                                                      "finish_reason": "length"}]})
        self.assertEqual(out["message"], "too_long")

    def test_bad_answer(self):
        out = self.call("anthropic", 200, {"content": [{"type": "text", "text": "no json"}]})
        self.assertEqual(out["message"], "bad_answer")

    def test_detail_scrubbed_and_capped(self):
        out = self.call("anthropic", 400, {"error": {"message": "bad key K-123456 here"}})
        self.assertNotIn("K-123456", out["detail"])
        out = self.call("anthropic", 400, {"error": {"message": "è" * 400}})
        self.assertLessEqual(len(out["detail"].encode("utf-8")), 303)
        out["detail"].encode("utf-8").decode("utf-8")

    def test_key_with_control_character(self):
        for engine in ("anthropic", "openai"):
            self.server.seen = None
            out = self.call(engine, 200, {}, key="K-123\n")
            self.assertEqual(out, {"ok": False, "message": "bad_key", "detail": "key_format"})
            self.assertIsNone(self.server.seen)
            self.assertNotIn("K-123", json.dumps(out))

    def test_truncated_response(self):
        import socket
        lsock = socket.socket()
        lsock.bind(("127.0.0.1", 0))
        lsock.listen(1)

        def serve():
            conn, _ = lsock.accept()
            conn.recv(65536)
            conn.sendall(b"HTTP/1.1 200 OK\r\nContent-Length: 100\r\n\r\nshort")
            conn.close()
        t = threading.Thread(target=serve, daemon=True)
        t.start()
        config = {"engine": "anthropic", "anthropic": {
            "key": "K", "endpoint": "http://127.0.0.1:%d" % lsock.getsockname()[1],
            "model": "m", "timeout": 5}}
        out = engines.run(config, {"args": {"text": "x", "language": "English"},
                                   "prompts": PROMPTS})
        t.join()
        lsock.close()
        self.assertEqual(out["message"], "engine_failed")

    def test_connection_refused(self):
        self.server.shutdown()
        self.server.server_close()
        out = self.call("anthropic", 200, {})
        self.assertEqual(out["message"], "engine_failed")


class ScrubTest(unittest.TestCase):
    def test_scrub_never_cuts_character(self):
        s = engines.scrub("a" + "è" * 200, [])
        s[:-3].encode("utf-8")
        self.assertTrue(s.endswith("..."))

    def test_unknown_engine(self):
        out = engines.run({"engine": "nope"}, {})
        self.assertEqual(out["message"], "engine_failed")


if __name__ == "__main__":
    unittest.main()
