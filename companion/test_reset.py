"""`meterkat reset` against a fake server on 127.0.0.1. Nothing here may reach chatgpt.com: a real
call would use up somebody's reset."""

import base64
import contextlib
import io
import json
import os
import tempfile
import threading
import unittest
from datetime import datetime, timedelta, timezone
from http.server import BaseHTTPRequestHandler, HTTPServer
from unittest import mock

import meterkat


def at(**delta):
    return (datetime.now(timezone.utc) + timedelta(**delta)).strftime("%Y-%m-%dT%H:%M:%SZ")


def credit(cid, expires, status="available"):
    return {"id": cid, "status": status, "expires_at": expires, "title": "Full reset", "reset_type": "full"}


class FakeChatGPT(BaseHTTPRequestHandler):
    def log_message(self, *args):
        pass

    def answer(self, code, body):
        data = json.dumps(body).encode()
        self.send_response(code)
        self.send_header("Content-Length", str(len(data)))
        self.end_headers()
        self.wfile.write(data)

    def do_GET(self):
        if self.path == "/usage":
            return self.answer(200, self.server.usage)
        return self.answer(200, self.server.listing or {"credits": self.server.credits})

    def do_POST(self):
        body = json.loads(self.rfile.read(int(self.headers["Content-Length"])))
        self.server.used.append((self.path, body))
        self.answer(*self.server.replies.pop(0))


class ResetTests(unittest.TestCase):
    def setUp(self):
        server = self.server = HTTPServer(("127.0.0.1", 0), FakeChatGPT)
        server.usage = {"email": "me@example.com", "plan_type": "plus", "rate_limit_reset_credits": {"available_count": 2},
                        "rate_limit": {"primary_window": {"used_percent": 97, "limit_window_seconds": 18000,
                                                          "reset_after_seconds": 600}}}
        server.credits = [credit("late", at(days=20)), credit("soon", at(days=2)), credit("none", None),
                          credit("gone", at(hours=-1)), credit("spent", at(hours=5), "redeemed")]
        server.listing = None
        server.used, server.replies = [], []
        threading.Thread(target=server.serve_forever, daemon=True).start()
        self.addCleanup(server.server_close)
        self.addCleanup(server.shutdown)
        home = tempfile.TemporaryDirectory()
        self.addCleanup(home.cleanup)
        claims = base64.urlsafe_b64encode(b'{"email": "me@example.com", "sub": "user-1"}').decode().rstrip("=")
        with open(os.path.join(home.name, "auth.json"), "w") as f:
            json.dump({"tokens": {"access_token": "fake-access", "account_id": "fake-account",
                                  "id_token": "x.%s.x" % claims}}, f)
        base = "http://127.0.0.1:%d" % server.server_port
        env = {k: v for k, v in os.environ.items() if k not in meterkat.AGENT_ENV}
        for patch in (mock.patch.object(meterkat, "OPENAI_USAGE_URL", base + "/usage"),
                      mock.patch.object(meterkat, "OPENAI_RESETS_URL", base + "/resets"),
                      mock.patch.object(meterkat, "CONFIG_DIR", home.name),
                      mock.patch.object(meterkat, "RESET_ATTEMPTS_PATH", os.path.join(home.name, "attempts.json")),
                      mock.patch.object(meterkat, "codex_home", return_value=home.name),
                      mock.patch.dict(os.environ, env, clear=True)):
            patch.start()
            self.addCleanup(patch.stop)

    def run_reset(self, answer="RESET", tty=True):
        out = io.StringIO()
        out.isatty = lambda: tty
        prompt = mock.patch("builtins.input", return_value=answer)
        with contextlib.redirect_stdout(out), contextlib.redirect_stderr(out), prompt as asked, \
                mock.patch.object(meterkat.sys, "stdin", mock.Mock(isatty=lambda: tty)):
            code = meterkat.cmd_reset(None, {})
        self.asked = asked.call_count
        self.assertNotIn("fake-access", out.getvalue())
        self.assertNotIn("fake-account", out.getvalue())
        return code, out.getvalue()

    def test_uses_the_reset_that_expires_first_once_confirmed(self):
        self.server.replies = [(200, {"code": "reset", "windows_reset": 2})]
        code, text = self.run_reset()
        self.assertEqual(code, 0)
        (path, body), = self.server.used
        self.assertEqual(path, "/resets/consume")
        self.assertEqual(body["credit_id"], "soon")
        self.assertEqual(len(body["redeem_request_id"]), 36)
        for shown in ("me@example.com", "plus", "Full reset", "97% used", "in 1d 23h", "can't be undone", "Done."):
            self.assertIn(shown, text)
        self.assertEqual(meterkat.load_reset_attempts(), {})

    def test_sends_nothing_without_the_exact_word(self):
        for answer in ("", "y", "yes", "reset"):
            self.assertEqual(self.run_reset(answer)[0], 0)
        self.assertEqual(self.server.used, [])

    def test_sends_nothing_without_a_person_at_a_terminal(self):
        self.assertEqual(self.run_reset(tty=False)[0], 2)
        with mock.patch.dict(os.environ, {"CLAUDECODE": "1"}):
            self.assertEqual(self.run_reset()[0], 2)
        self.assertEqual((self.server.used, self.asked), ([], 0))

    def test_an_unanswered_attempt_repeats_the_same_request(self):
        self.server.replies = [(503, {}), (200, {"code": "surprise"}), (200, {"code": "already_redeemed"})]
        self.assertEqual(self.run_reset()[0], 1)
        self.server.credits.insert(0, credit("sooner", at(hours=3)))
        self.assertEqual(self.run_reset()[0], 1)
        self.assertEqual(self.run_reset()[0], 0)
        self.assertEqual(len({(b["redeem_request_id"], b["credit_id"]) for _, b in self.server.used}), 1)
        self.assertEqual(meterkat.load_reset_attempts(), {})

    def test_an_attempt_that_went_through_unanswered_uses_nothing_more(self):
        self.server.replies = [(503, {})]
        self.run_reset()
        self.server.credits = [credit("soon", at(days=2), "redeeming"), credit("late", at(days=20))]
        self.assertEqual(self.run_reset()[0], 1)
        self.server.credits = [credit("soon", at(days=2), "redeemed"), credit("late", at(days=20))]
        self.assertEqual(self.run_reset()[0], 0)
        self.assertEqual((len(self.server.used), self.asked), (1, 0))

    def test_an_open_attempt_survives_anything_unreadable(self):
        self.server.replies = [(503, {}), (200, {"code": "already_redeemed"})]
        self.run_reset()
        for listing in ({"detail": "busy"}, {"credits": None}, {"credits": ["x"]}):
            self.server.listing = listing
            self.assertEqual(self.run_reset()[0], 1)
        self.server.listing = None
        with open(meterkat.RESET_ATTEMPTS_PATH) as f:
            saved = f.read()
        for damaged in (saved[:-3], "[]", '{"x": {"credit": "soon"}}'):
            with open(meterkat.RESET_ATTEMPTS_PATH, "w") as f:
                f.write(damaged)
            self.assertEqual(self.run_reset()[0], 1)
        self.assertEqual(len(self.server.used), 1)
        with open(meterkat.RESET_ATTEMPTS_PATH, "w") as f:
            f.write(saved)
        with mock.patch.object(meterkat, "jwt_claims", return_value=None):
            self.assertEqual(self.run_reset()[0], 1)
        self.server.credits[1]["status"] = "pending"
        self.assertEqual([self.run_reset()[0], self.run_reset()[0]], [1, 1])
        self.server.credits[1]["status"] = "available"
        self.assertEqual(len(self.server.used), 1)
        self.server.usage["email"] = "renamed@example.com"
        self.assertEqual(self.run_reset()[0], 0)
        self.assertEqual(len({b["redeem_request_id"] for _, b in self.server.used}), 1)

    def test_a_second_terminal_sends_nothing(self):
        second = []

        def meanwhile(_):
            with mock.patch("builtins.input", return_value="RESET"):
                second.append(meterkat.cmd_reset(None, {}))
            return "no"

        out = io.StringIO()
        out.isatty = lambda: True
        with contextlib.redirect_stdout(out), contextlib.redirect_stderr(out), \
                mock.patch("builtins.input", side_effect=meanwhile), \
                mock.patch.object(meterkat.sys, "stdin", mock.Mock(isatty=lambda: True)):
            self.assertEqual(meterkat.cmd_reset(None, {}), 0)
        self.assertEqual((second, self.server.used), ([1], []))

    def test_an_unnamed_account_sends_nothing(self):
        del self.server.usage["email"]
        with mock.patch.object(meterkat, "jwt_claims", return_value={"sub": "user-1"}):
            self.assertEqual(self.run_reset()[0], 1)
        self.assertEqual((self.server.used, self.asked), ([], 0))

    def test_a_new_attempt_gets_a_new_request_id(self):
        self.server.replies = [(200, {"code": "nothing_to_reset"}), (200, {"code": "reset"})]
        self.run_reset()
        self.run_reset()
        self.assertEqual(len({b["redeem_request_id"] for _, b in self.server.used}), 2)

    def test_sends_nothing_when_it_would_not_help_or_cannot_be_saved(self):
        self.server.usage["rate_limit_reset_credits"]["applicable_available_count"] = 0
        self.assertIn("no limit would change", self.run_reset()[1])
        del self.server.usage["rate_limit_reset_credits"]["applicable_available_count"]
        with mock.patch.object(meterkat, "save_reset_attempt", side_effect=OSError):
            self.assertEqual(self.run_reset()[0], 1)
        self.server.credits = []
        self.assertIn("no saved reset", self.run_reset()[1])
        self.assertEqual(self.server.used, [])

    def test_the_command_is_not_there_by_default(self):
        with mock.patch.dict(os.environ):
            os.environ.pop("METERKAT_INTERNAL", None)
            self.assertNotIn("reset ", meterkat.build_parser().format_help().replace("limit reset ", ""))
            with contextlib.redirect_stderr(io.StringIO()), self.assertRaises(SystemExit):
                meterkat.build_parser().parse_args(["reset"])
            os.environ["METERKAT_INTERNAL"] = "1"
            self.assertEqual(meterkat.build_parser().parse_args(["reset"]).command, "reset")


if __name__ == "__main__":
    unittest.main()
