import json
import os
import subprocess
import tempfile
import unittest
from unittest import mock

import meterkat

FAKE_CREDS = {"claudeAiOauth": {"accessToken": "fake-access-token", "subscriptionType": "max",
                                "expiresAt": 4102444800000}}


def completed(code, out=b"", err=b""):
    return subprocess.CompletedProcess(["security"], code, stdout=out, stderr=err)


class ClaudeKeychainTests(unittest.TestCase):
    def setUp(self):
        self.home = tempfile.TemporaryDirectory()
        self.addCleanup(self.home.cleanup)
        patches = [
            mock.patch.dict(os.environ, {"HOME": self.home.name}),
            mock.patch.object(meterkat, "IS_MAC", True),
            mock.patch.object(meterkat, "KEYCHAIN_RETRY_DELAY", 0),
            mock.patch.object(meterkat.time, "sleep", lambda s: None),
        ]
        os.environ.pop("CLAUDE_CONFIG_DIR", None)
        for p in patches:
            p.start()
            self.addCleanup(p.stop)
        self.logs = []
        p = mock.patch.object(meterkat, "log", self.logs.append)
        p.start()
        self.addCleanup(p.stop)

    def signed_in(self):
        with open(os.path.join(self.home.name, ".claude.json"), "w") as f:
            json.dump({"oauthAccount": {"emailAddress": "user@example.invalid"}}, f)

    def run_fetch(self, results):
        """`security` returns each of `results` in turn (an exception is raised)."""
        calls = []

        def fake_run(args, **kwargs):
            calls.append(args)
            r = results[min(len(calls) - 1, len(results) - 1)]
            if isinstance(r, BaseException):
                raise r
            return r

        usage = {"five_hour": {"utilization": 10, "resets_at": "2030-01-01T00:00:00Z"}}
        with mock.patch.object(meterkat.subprocess, "run", fake_run), \
                mock.patch.object(meterkat, "http_get_json", return_value=usage):
            try:
                return meterkat.fetch_claude(), calls
            except meterkat.ProviderError as e:
                return e, calls

    def test_one_failed_read_is_retried(self):
        self.signed_in()
        ok = completed(0, json.dumps(FAKE_CREDS).encode())
        result, calls = self.run_fetch([completed(1, b"", b"flaky\n"), ok])
        self.assertEqual(result["status"], "ok")
        self.assertEqual(len(calls), 2)

    def test_one_timeout_is_retried(self):
        self.signed_in()
        ok = completed(0, json.dumps(FAKE_CREDS).encode())
        result, _ = self.run_fetch([subprocess.TimeoutExpired("security", 10), ok])
        self.assertEqual(result["status"], "ok")

    def test_persistent_failure_while_signed_in_is_transient(self):
        self.signed_in()
        result, calls = self.run_fetch([completed(1, b"secret-out", b"User interaction\nnot allowed.\n")])
        self.assertIsInstance(result, meterkat.ProviderError)
        self.assertTrue(result.transient)
        self.assertEqual(len(calls), 3 * len(meterkat.claude_keychain_services()))
        text = "\n".join(self.logs)
        self.assertIn("exit 1", text)
        self.assertIn("User interaction not allowed.", text)
        self.assertNotIn("secret-out", text)

    def test_persistent_timeout_while_signed_in_is_transient(self):
        self.signed_in()
        result, _ = self.run_fetch([subprocess.TimeoutExpired("security", 10)])
        self.assertIsInstance(result, meterkat.ProviderError)
        self.assertTrue(result.transient)
        self.assertIn("timeout", "\n".join(self.logs))

    def test_failure_serves_last_good_through_the_poller(self):
        self.signed_in()
        poller = meterkat.Poller()
        good = meterkat.provider_result("claude", "Claude", plan="max", account="user@example.invalid")
        poller.last_good["claude"] = (meterkat.time.monotonic(), good)
        with mock.patch.object(meterkat.subprocess, "run", lambda *a, **k: completed(1, b"", b"x")):
            result = poller._fetch_one("claude", "Claude", meterkat.fetch_claude)
        self.assertEqual(result["status"], "ok")

    def test_missing_item_without_account_is_not_signed_in(self):
        err = b"security: SecKeychainSearchCopyNext: The specified item could not be found in the keychain.\n"
        result, calls = self.run_fetch([completed(44, b"", err)])
        self.assertEqual(result["status"], "not_signed_in")
        self.assertEqual(len(calls), len(meterkat.claude_keychain_services()))  # no retry, no wait

    def test_failure_without_account_is_not_signed_in(self):
        result, _ = self.run_fetch([completed(1, b"", b"x")])
        self.assertEqual(result["status"], "not_signed_in")

    def test_linux_never_calls_security(self):
        with mock.patch.object(meterkat, "IS_MAC", False):
            result, calls = self.run_fetch([completed(1)])
        self.assertEqual(calls, [])
        self.assertEqual(result["status"], "not_signed_in")


class CopilotGhTests(unittest.TestCase):
    def setUp(self):
        self.home = tempfile.TemporaryDirectory()
        self.addCleanup(self.home.cleanup)
        for p in (mock.patch.dict(os.environ, {"HOME": self.home.name, "XDG_CONFIG_HOME": self.home.name + "/.config"}),
                  mock.patch.object(meterkat, "KEYCHAIN_RETRY_DELAY", 0),
                  mock.patch.object(meterkat, "gh_binary", lambda: "/fake/gh"),
                  mock.patch.object(meterkat, "saved_api_key", lambda pid: None)):
            p.start()
            self.addCleanup(p.stop)
        for var in ("GH_TOKEN", "GITHUB_TOKEN", "GH_CONFIG_DIR"):
            os.environ.pop(var, None)
        self.logs = []
        p = mock.patch.object(meterkat, "log", self.logs.append)
        p.start()
        self.addCleanup(p.stop)

    def gh_login(self):
        d = os.path.join(self.home.name, ".config", "gh")
        os.makedirs(d)
        with open(os.path.join(d, "hosts.yml"), "w") as f:
            f.write("github.com:\n    user: someone\n")

    def fetch(self, results):
        calls = []

        def fake_run(args, **kwargs):
            calls.append(args)
            r = results[min(len(calls) - 1, len(results) - 1)]
            if isinstance(r, BaseException):
                raise r
            return r

        with mock.patch.object(meterkat.subprocess, "run", fake_run), \
                mock.patch.object(meterkat, "http_get_json", return_value={}):
            try:
                return meterkat.fetch_copilot(), calls
            except meterkat.ProviderError as e:
                return e, calls

    def test_gh_failure_with_login_config_is_transient(self):
        self.gh_login()
        result, calls = self.fetch([completed(1, b"", b"keyring busy\n")])
        self.assertIsInstance(result, meterkat.ProviderError)
        self.assertTrue(result.transient)
        self.assertEqual(len(calls), 3)
        self.assertIn("keyring busy", "\n".join(self.logs))

    def test_gh_timeout_with_login_config_is_transient(self):
        self.gh_login()
        result, _ = self.fetch([subprocess.TimeoutExpired("gh", 5)])
        self.assertTrue(result.transient)
        self.assertIn("timeout", "\n".join(self.logs))

    def test_gh_failure_without_config_is_not_signed_in(self):
        result, calls = self.fetch([completed(1, b"", b"no oauth token\n")])
        self.assertEqual(result["status"], "not_signed_in")
        self.assertEqual(len(calls), 1)

    def test_gh_retry_succeeds(self):
        self.gh_login()
        result, _ = self.fetch([completed(1, b"", b"busy"), completed(0, b"fake-gh-token\n")])
        self.assertNotIsInstance(result, meterkat.ProviderError)


if __name__ == "__main__":
    unittest.main()
