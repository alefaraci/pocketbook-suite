import http.client
import io
import json
import logging
import os
import shutil
import tempfile
import threading
import time
import unittest

from magic_lens import books as books_mod
from magic_lens.app import make_server
from magic_lens.jobs import Jobs, ConfigError, load_config

TOKEN = "t" * 40
ID = "0123456789abcdef0123456789abcdef"
ID2 = "fedcba9876543210fedcba9876543210"
TITLE = "Titolo Segretissimo"
GOOD = {"recap": {"so_far": "a", "where_you_left_off": "b"},
        "xray": {"characters": [], "places": [], "themes": [], "timeline": []}}


def body(book_id=ID, **extra):
    data = {"book": {"id": book_id, "title": TITLE, "authors": "Autore Nome"},
            "position": {"xpointer": "/body/1", "page": 3, "pages": 10, "percent": 30},
            "text": "some text", "truncated": False, "covers": None,
            "language_hint": None, "language_forced": None, "previous": None}
    data.update(extra)
    return data


class FakeEngine:
    def __init__(self, outcome=None, gate=None):
        self.calls = []
        self.outcome = outcome or {"ok": True, "result": GOOD}
        self.gate = gate
        self.started = threading.Event()

    def __call__(self, config, job):
        self.calls.append(job)
        self.started.set()
        if self.gate:
            self.gate.wait(10)
        if isinstance(self.outcome, Exception):
            raise self.outcome
        return self.outcome


class AppTest(unittest.TestCase):
    max_queue = 3
    max_body = 100000

    def start(self, engine):
        self.tmp = tempfile.mkdtemp()
        self.addCleanup(shutil.rmtree, self.tmp, True)
        prompts = os.path.join(self.tmp, "prompts")
        os.makedirs(prompts)
        for name in ("replay.md", "replay-update.md"):
            with open(os.path.join(prompts, name), "w") as f:
                f.write("instructions")
        self.config = {"token": TOKEN, "engine": "anthropic", "data_dir": os.path.join(self.tmp, "data"),
                       "prompts_dir": prompts, "listen": "127.0.0.1", "port": 0,
                       "max_body": self.max_body, "max_queue": self.max_queue,
                       "anthropic": {"key": "K", "endpoint": "x", "model": "m", "timeout": 5}}
        self.books = books_mod.Books(self.config["data_dir"])
        self.engine = engine
        self.jobs = Jobs(self.config, self.books, run=engine)
        self.server = make_server(self.config, self.jobs, self.books)
        self.port = self.server.server_address[1]
        self.thread = threading.Thread(target=self.server.serve_forever, daemon=True)
        self.thread.start()
        self.addCleanup(self.stop)

    def stop(self):
        if self.engine.gate:
            self.engine.gate.set()
        self.server.shutdown()
        self.server.server_close()
        self.jobs.close()
        self.thread.join(5)

    def call(self, method, path, data=None, token=TOKEN, raw=None):
        conn = http.client.HTTPConnection("127.0.0.1", self.port, timeout=10)
        headers = {}
        if token:
            headers["Authorization"] = "Bearer " + token
        payload = raw if raw is not None else (json.dumps(data).encode() if data is not None else None)
        if payload is not None:
            headers["Content-Type"] = "application/json"
        try:
            conn.request(method, path, body=payload, headers=headers)
            resp = conn.getresponse()
            text = resp.read().decode("utf-8")
            return resp.status, json.loads(text) if text else None, resp
        finally:
            conn.close()

    def wait_state(self, job, states=("done", "error")):
        for _ in range(200):
            status, data, _ = self.call("GET", "/v1/jobs/" + job)
            if data["state"] in states:
                return data
            time.sleep(0.02)
        self.fail("job did not finish")

    def test_auth(self):
        self.start(FakeEngine())
        status, data, resp = self.call("POST", "/v1/magic-lens", body(), token=None)
        self.assertEqual((status, data), (401, {"error": {"message": "unauthorized"}}))
        self.assertEqual(resp.getheader("Content-Type"), "application/json; charset=utf-8")
        self.assertEqual(self.call("POST", "/v1/magic-lens", body(), token="x" * 40)[0], 401)
        self.assertEqual(self.call("GET", "/v1/health", token=None)[0], 401)
        self.assertFalse(os.path.exists(os.path.join(self.config["data_dir"], "books")))
        self.assertEqual(self.engine.calls, [])

    def test_health(self):
        self.start(FakeEngine())
        self.assertEqual(self.call("GET", "/v1/health")[:2],
                         (200, {"ok": True, "engine": "anthropic", "model": "m", "effort": None}))
        self.assertEqual(self.call("GET", "/v1/nope")[0], 404)

    def test_too_large(self):
        self.start(FakeEngine())
        for _ in range(5):
            status, data, _ = self.call("POST", "/v1/magic-lens", raw=b"x" * 5000000)
            self.assertEqual(status, 413)
        self.assertEqual(self.engine.calls, [])

    def test_bad_requests(self):
        self.start(FakeEngine())
        cases = [(b"{not json", "json"), (json.dumps(body("xyz")).encode(), "book.id"),
                 (json.dumps(body(text="")).encode(), "text"),
                 (json.dumps(body(previous={"recap": 1})).encode(), "previous"),
                 (b"[]", "json")]
        for raw, field in cases:
            status, data, _ = self.call("POST", "/v1/magic-lens", raw=raw)
            self.assertEqual(status, 400, field)
            self.assertEqual(data, {"error": {"message": "bad_request", "detail": field}})
        self.assertFalse(os.path.exists(os.path.join(self.config["data_dir"], "books")))

    def test_content_length_not_ascii_digits(self):
        import socket
        self.start(FakeEngine())
        for length in ("¹²", "-5", "1e3", ""):
            with socket.create_connection(("127.0.0.1", self.port), timeout=10) as s:
                s.sendall(("POST /v1/magic-lens HTTP/1.1\r\nHost: x\r\nAuthorization: Bearer %s\r\n"
                           "Content-Length: %s\r\n\r\n" % (TOKEN, length)).encode("latin-1"))
                reply = b""
                while True:
                    chunk = s.recv(65536)
                    if not chunk:
                        break
                    reply += chunk
            self.assertTrue(reply.startswith(b"HTTP/1.1 400 "), (length, reply[:60]))
            self.assertIn(b'"detail": "content_length"', reply)
        self.assertEqual(self.engine.calls, [])

    def test_good_request_end_to_end(self):
        self.start(FakeEngine())
        status, data, _ = self.call("POST", "/v1/magic-lens", body())
        self.assertEqual(status, 202)
        self.assertRegex(data["job"], "^[0-9a-f]{32}$")
        done = self.wait_state(data["job"])
        self.assertEqual(done["state"], "done")
        self.assertEqual(done["result"], GOOD)
        self.assertIsNone(done["error"])
        status, latest, _ = self.call("GET", "/v1/books/" + ID)
        self.assertEqual(status, 200)
        self.assertEqual(latest["result"], GOOD)
        self.assertEqual(latest["position"]["page"], 3)
        self.assertEqual(latest["engine"], "anthropic")
        self.assertTrue(latest["made"])
        # The request on disk never holds the title or the authors
        folder = os.path.join(self.config["data_dir"], "books", ID)
        for root, _, files in os.walk(folder):
            for name in files:
                with open(os.path.join(root, name), encoding="utf-8") as f:
                    content = f.read()
                self.assertNotIn(TITLE, content)
                self.assertNotIn("Autore", content)
        with open(os.path.join(folder, "requests", "001-request.json")) as f:
            req = json.load(f)
        self.assertEqual(sorted(req), ["covers", "language_forced", "language_hint", "position", "truncated"])
        job = self.engine.calls[0]
        self.assertEqual(job["folder"], folder)
        self.assertEqual(job["text_file"], "requests/001-text.md")
        self.assertEqual(job["args"]["text"], "some text")
        self.assertEqual(self.call("GET", "/v1/jobs/" + "0" * 32)[0], 404)
        self.assertEqual(self.call("GET", "/v1/books/" + ID2)[0], 404)
        self.assertEqual(self.call("GET", "/v1/books/xyz")[0], 404)

    def test_same_book_same_job(self):
        gate = threading.Event()
        self.start(FakeEngine(gate=gate))
        a = self.call("POST", "/v1/magic-lens", body())[1]["job"]
        self.assertTrue(self.engine.started.wait(5))
        b = self.call("POST", "/v1/magic-lens", body())[1]["job"]
        self.assertEqual(a, b)
        self.assertEqual(self.wait_state(a, ("running",))["state"], "running")
        gate.set()
        self.wait_state(a)
        self.assertEqual(len(self.engine.calls), 1)

    def test_engine_failure(self):
        self.start(FakeEngine({"ok": False, "message": "timeout", "detail": None}))
        job = self.call("POST", "/v1/magic-lens", body())[1]["job"]
        data = self.wait_state(job)
        self.assertEqual(data["state"], "error")
        self.assertEqual(data["error"], {"message": "timeout", "detail": None})
        self.assertIsNone(data["result"])
        self.assertEqual(self.call("GET", "/v1/books/" + ID)[0], 404)
        folder = os.path.join(self.config["data_dir"], "books", ID)
        self.assertEqual(os.listdir(os.path.join(folder, "results")), [])

    def test_worker_survives_exception(self):
        self.start(FakeEngine(RuntimeError("boom " + TITLE)))
        job = self.call("POST", "/v1/magic-lens", body())[1]["job"]
        data = self.wait_state(job)
        self.assertEqual(data["error"]["message"], "engine_failed")
        self.assertNotIn("boom", json.dumps(data))
        self.engine.outcome = {"ok": True, "result": GOOD}
        job = self.call("POST", "/v1/magic-lens", body())[1]["job"]
        self.assertEqual(self.wait_state(job)["state"], "done")

    def test_busy(self):
        gate = threading.Event()
        self.start(FakeEngine(gate=gate))
        ids = ["%032x" % (i + 1) for i in range(5)]
        for i in range(4):
            self.assertEqual(self.call("POST", "/v1/magic-lens", body(ids[i]))[0], 202)
            if i == 0:
                self.assertTrue(self.engine.started.wait(5))
        status, data, _ = self.call("POST", "/v1/magic-lens", body(ids[4]))
        self.assertEqual((status, data), (429, {"error": {"message": "busy"}}))
        self.assertEqual(self.call("POST", "/v1/magic-lens", body(ids[0]))[0], 202)  # same book still joins
        gate.set()

    def test_model_and_effort(self):
        self.start(FakeEngine())
        # a model is a plain name (it ends on a command line), an effort one of Claude Code's
        for field, bad in (("model", "--dangerously"), ("model", "a b"), ("model", "x" * 65),
                           ("model", 3), ("model", "Opus"), ("model", ""), ("model", "a/b"),
                           ("effort", "huge"), ("effort", 1), ("effort", "")):
            status, data, _ = self.call("POST", "/v1/magic-lens", body(**{field: bad}))
            self.assertEqual((status, data["error"]["detail"]), (400, field), (field, bad))
        self.assertEqual(self.engine.calls, [])
        job = self.call("POST", "/v1/magic-lens", body(model="claude-opus-5-5[1m]", effort="xhigh"))[1]["job"]
        self.assertEqual(self.wait_state(job)["state"], "done")
        self.assertEqual((self.engine.calls[0]["model"], self.engine.calls[0]["effort"]),
                         ("claude-opus-5-5[1m]", "xhigh"))
        # none named: none passed on
        job = self.call("POST", "/v1/magic-lens", body(ID2))[1]["job"]
        self.wait_state(job)
        self.assertEqual((self.engine.calls[1]["model"], self.engine.calls[1]["effort"]), (None, None))

    def test_delete_book(self):
        self.start(FakeEngine())
        data_dir = self.config["data_dir"]
        self.assertEqual(self.call("DELETE", "/v1/books/" + ID, token=None)[0], 401)
        # nothing there yet: said, and no error
        self.assertEqual(self.call("DELETE", "/v1/books/" + ID)[:2], (200, {"ok": True, "deleted": False}))
        for book_id in (ID, ID2):
            self.wait_state(self.call("POST", "/v1/magic-lens", body(book_id))[1]["job"])
        self.assertEqual(self.call("GET", "/v1/books/" + ID)[0], 200)
        self.assertEqual(len(os.listdir(os.path.join(data_dir, "titoli"))), 2)
        self.assertEqual(self.call("DELETE", "/v1/books/" + ID)[:2], (200, {"ok": True, "deleted": True}))
        # the folder, the title's file and the title's link are gone; the other book's stay
        self.assertEqual(self.call("GET", "/v1/books/" + ID)[0], 404)
        self.assertFalse(os.path.exists(os.path.join(data_dir, "books", ID)))
        self.assertFalse(os.path.exists(os.path.join(data_dir, "meta", ID + ".json")))
        self.assertEqual([n[-32:] for n in os.listdir(os.path.join(data_dir, "titoli"))], [ID2])
        self.assertEqual(self.call("GET", "/v1/books/" + ID2)[0], 200)
        # a new replay of it starts from nothing
        self.wait_state(self.call("POST", "/v1/magic-lens", body())[1]["job"])
        self.assertEqual(os.listdir(os.path.join(data_dir, "books", ID, "results")), ["001.json"])
        # not a book's name: nothing is looked for
        for path in ("/v1/books/..", "/v1/books/xyz", "/v1/books/" + ID + "/x", "/v1/jobs/" + ID):
            self.assertEqual(self.call("DELETE", path)[0], 404, path)

    def test_delete_refused_while_its_replay_runs(self):
        gate = threading.Event()
        self.start(FakeEngine(gate=gate))
        job = self.call("POST", "/v1/magic-lens", body())[1]["job"]
        self.assertTrue(self.engine.started.wait(5))
        self.assertEqual(self.call("DELETE", "/v1/books/" + ID)[:2], (409, {"error": {"message": "busy"}}))
        self.assertTrue(os.path.isdir(os.path.join(self.config["data_dir"], "books", ID)))
        gate.set()
        self.assertEqual(self.wait_state(job)["state"], "done")
        self.assertEqual(self.call("DELETE", "/v1/books/" + ID)[1], {"ok": True, "deleted": True})

    def test_latest_tampered(self):
        self.start(FakeEngine())
        self.wait_state(self.call("POST", "/v1/magic-lens", body())[1]["job"])
        path = os.path.join(self.config["data_dir"], "books", ID, "latest.json")
        with open(path, "w") as f:
            json.dump({"result": {"recap": "x"}, "position": None}, f)
        with self.assertLogs("magic_lens", "WARNING") as logs:
            self.assertEqual(self.call("GET", "/v1/books/" + ID)[0], 404)
        self.assertIn(ID, logs.output[0])

    def test_latest_unreadable_is_404(self):
        self.start(FakeEngine())
        self.wait_state(self.call("POST", "/v1/magic-lens", body())[1]["job"])
        path = os.path.join(self.config["data_dir"], "books", ID, "latest.json")
        for setup in ("dir", "deep"):
            os.unlink(path) if os.path.isfile(path) else os.rmdir(path)
            if setup == "dir":
                os.mkdir(path)
            else:
                with open(path, "w") as f:
                    f.write("[" * 100000 + "]" * 100000)
            with self.assertLogs("magic_lens", "WARNING") as logs:
                self.assertEqual(self.call("GET", "/v1/books/" + ID)[:2],
                                 (404, {"error": {"message": "not_found"}}))
            self.assertEqual(len(logs.output), 1, logs.output)
            self.assertIn(ID, logs.output[0])

    def test_log_has_no_secrets(self):
        with self.assertLogs("magic_lens", "INFO") as logs:
            self.start(FakeEngine())
            job = self.call("POST", "/v1/magic-lens", body())[1]["job"]
            self.wait_state(job)
            self.call("GET", "/v1/books/" + ID)
            self.call("GET", "/v1/health", token="bad-" + TOKEN)
            self.stop_early()
        text = "\n".join(logs.output)
        self.assertIn(ID, text)
        self.assertIn("anthropic", text)
        for secret in (TITLE, TOKEN, "some text", "Autore"):
            self.assertNotIn(secret, text)

    def stop_early(self):
        self.stop()
        self.engine.gate = None


class ConfigTest(unittest.TestCase):
    def write(self, data):
        d = tempfile.mkdtemp()
        self.addCleanup(shutil.rmtree, d, True)
        path = os.path.join(d, "c.json")
        with open(path, "w") as f:
            json.dump(data, f)
        return path

    def base(self):
        return {"token": TOKEN, "engine": "claude", "data_dir": "/d", "prompts_dir": "/p",
                "claude": {"command": "claude", "model": None, "timeout": 600, "home": "/h"}}

    def test_defaults(self):
        c = load_config(self.write(self.base()))
        self.assertEqual((c["listen"], c["port"], c["max_body"], c["max_queue"]),
                         ("0.0.0.0", 8790, 4194304, 3))

    def test_errors_name_field_not_value(self):
        for field in ("token", "engine", "data_dir", "prompts_dir"):
            cfg = self.base()
            del cfg[field]
            with self.assertRaises(ConfigError) as cm:
                load_config(self.write(cfg))
            self.assertIn(field, str(cm.exception))
        cfg = self.base()
        cfg["token"] = "short-secret"
        with self.assertRaises(ConfigError) as cm:
            load_config(self.write(cfg))
        self.assertIn("token", str(cm.exception))
        self.assertNotIn("short-secret", str(cm.exception))
        cfg = self.base()
        cfg["engine"] = "nope"
        with self.assertRaises(ConfigError):
            load_config(self.write(cfg))
        cfg = self.base()
        del cfg["claude"]["home"]
        with self.assertRaises(ConfigError) as cm:
            load_config(self.write(cfg))
        self.assertIn("claude.home", str(cm.exception))
        cfg = self.base()
        cfg["engine"] = "openai"
        with self.assertRaises(ConfigError) as cm:
            load_config(self.write(cfg))
        self.assertIn("openai", str(cm.exception))

    def test_example_config(self):
        here = os.path.dirname(os.path.abspath(__file__))
        path = os.path.join(here, "..", "deploy", "config.example.json")
        with open(path) as f:
            example = json.load(f)
        with self.assertRaises(ConfigError) as cm:  # the placeholder token must not be accepted
            load_config(path)
        self.assertIn("token", str(cm.exception))
        example["token"] = TOKEN
        self.assertEqual(load_config(self.write(example))["engine"], example["engine"])


if __name__ == "__main__":
    unittest.main()
