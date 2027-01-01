import json
import os
import sys
import tempfile
import threading
import time
import unittest
from unittest import mock

import api_cost
import meterkat
from test_api_cost import NOW, write_rows
from test_cost_accounts import MODEL, used

opened = None  # paths opened while a test records; an audit hook can't be removed


def record(event, args):
    if opened is not None and event in ("open", "os.scandir", "os.listdir") and args and isinstance(args[0], str):
        opened.append(os.path.realpath(args[0]))


sys.addaudithook(record)


def link(target, path):
    if sys.platform == "win32" and os.path.isdir(target):
        import _winapi
        return _winapi.CreateJunction(target, path)
    try:
        os.symlink(target, path, target_is_directory=os.path.isdir(target))
    except OSError:
        raise unittest.SkipTest("links need a privilege here")


def message(key, n):
    return {"type": "assistant", "timestamp": "2026-09-30T00:00:00Z",
            "message": {"id": key, "model": "claude-opus-5-6", "usage": {"output_tokens": n}}}


class CostFolderTests(unittest.TestCase):
    def setUp(self):
        temp = tempfile.TemporaryDirectory()
        self.addCleanup(temp.cleanup)
        self.home = os.path.realpath(temp.name)
        env = {k: v for k, v in os.environ.items() if k not in ("CODEX_HOME", "CLAUDE_CONFIG_DIR")}
        env["HOME"] = env["USERPROFILE"] = self.home
        for patch in (mock.patch.dict(os.environ, env, clear=True),
                      mock.patch.object(meterkat, "CONFIG_PATH", self.path("config.json")),
                      mock.patch.object(meterkat, "IS_MAC", False), mock.patch.object(meterkat, "log"),
                      mock.patch.object(api_cost, "OPEN_SECONDS", 1)):
            patch.start()
            self.addCleanup(patch.stop)
        self.documents = self.path("Documents", "x")
        write_rows(self.documents, "outside.jsonl", [message("outside", 1000), MODEL, used(1000)])
        write_rows(self.path(".claude", "projects", "p"), "a.jsonl", [message("a", 10)])
        write_rows(self.path(".codex", "sessions", "2026"), "a.jsonl", [MODEL, used(100)])
        for name in (".codex", ".codex_2"):
            os.makedirs(self.path(name), exist_ok=True)
            with open(self.path(name, "auth.json"), "w") as f:
                json.dump({"tokens": {"access_token": name, "account_id": name}}, f)
        for name, who in ((".claude.json", "one"), (".claude-work/.claude.json", "two")):
            os.makedirs(os.path.dirname(self.path(name)), exist_ok=True)
            with open(self.path(name), "w") as f:
                json.dump({"oauthAccount": {"accountUuid": who}}, f)

    def path(self, *parts):
        return os.path.join(self.home, *parts)

    def scan(self):
        """Discovery, the sign-in check and the cost scan as the service runs them; also what they opened."""
        global opened
        opened = []
        try:
            accounts = meterkat.Poller(history=None)._cost_accounts([])
            for pid, found in accounts.items():
                for account in found:
                    for home in account["homes"]:
                        meterkat.ACCOUNT_FOLDERS[pid][2](home)
                        meterkat.sign_in_mark(pid, home)
            result = api_cost.estimates(NOW, ledger_path=self.path("state", "costs.json"), accounts=accounts)
        finally:
            seen, opened = opened, None
        tokens = {name: cost["weekTokens"] for name, cost in result.items() if cost and "#" not in name}
        return tokens, accounts, seen

    def assert_stays_inside(self, seen):
        self.assertTrue(seen)
        outside = [p for p in seen if p.startswith(self.path("Documents"))]
        self.assertEqual(outside, [])

    def test_links_out_of_the_log_folders_are_not_followed(self):
        link(self.documents, self.path(".claude", "projects", "p", "memory"))
        link(self.documents, self.path(".claude", "projects", "elsewhere"))
        if sys.platform != "win32":  # a link to a file needs a privilege there
            link(os.path.join(self.documents, "outside.jsonl"), self.path(".claude", "projects", "p", "b.jsonl"))
            os.makedirs(self.path(".codex_4"))
            link(os.path.join(self.documents, "outside.jsonl"), self.path(".codex_4", "auth.json"))
        link(self.documents, self.path(".codex", "sessions", "old"))
        link(self.documents, self.path(".claude-work", "projects"))
        link(self.documents, self.path(".claude-work", "stats-cache.json"))
        link(self.documents, self.path(".claude-linked"))
        link(self.documents, self.path(".codex_3"))
        tokens, accounts, seen = self.scan()
        self.assertEqual(tokens, {"claude": 10, "openai": 100})
        self.assertEqual([len(accounts[pid]) for pid in ("claude", "openai")], [2, 2])
        self.assert_stays_inside(seen)

    def test_the_recorder_sees_a_scan_that_leaves(self):
        global opened
        opened = []
        try:
            list(api_cost.log_files(self.documents, 0))
        finally:
            seen, opened = opened, None
        with self.assertRaises(AssertionError):
            self.assert_stays_inside(seen)

    def test_a_usual_log_folder_that_leads_outside(self):
        os.rename(self.path(".claude", "projects"), self.path("unused"))
        link(self.documents, self.path(".claude", "projects"))
        tokens, _, seen = self.scan()
        self.assertEqual(tokens, {"openai": 100})
        self.assert_stays_inside(seen)

    def test_notes_are_not_read(self):
        for name in ("memory", "notes"):
            write_rows(self.path(".claude", "projects", "p", name), "n.jsonl", [message(name, 1000)])
        self.assertEqual(self.scan()[0]["claude"], 10)

    def test_a_second_accounts_link_to_the_first_is_followed(self):
        link(self.path(".codex", "sessions"), self.path(".codex_2", "sessions"))
        self.assertEqual(self.scan()[0]["openai"], 100)
        os.unlink(self.path(".codex_2", "sessions"))
        os.rename(self.path(".codex", "sessions"), self.path(".codex_2", "sessions"))
        link(self.path(".codex_2", "sessions"), self.path(".codex", "sessions"))
        os.remove(self.path(".codex_2", "auth.json"))
        self.assertEqual(self.scan()[0]["openai"], 100)

    def blocked(self, folder, answer):
        """os.scandir, but reading `folder` does what `answer` does first."""
        real = os.scandir

        def scandir(path="."):
            if isinstance(path, str) and os.path.realpath(path).startswith(folder):
                answer()
            return real(path)
        return mock.patch.object(os, "scandir", scandir)

    def finish_opening(self, folder):
        for path, (thread, _) in list(api_cost._opening.items()):
            if os.path.realpath(path) == folder:
                thread.join()

    def test_a_folder_waiting_for_permission_does_not_hold_up_the_others(self):
        write_rows(self.path(".claude-work", "projects"), "w.jsonl", [message("w", 5)])
        answered = threading.Event()
        self.addCleanup(answered.set)
        with self.blocked(self.path(".claude", "projects"), lambda: answered.wait(30)):
            self.assertEqual(self.scan()[0], {"openai": 100})
            self.assertEqual(threading.active_count(), 2)
            _, accounts, _ = self.scan()
            self.assertEqual(threading.active_count(), 2, "one question is asked once")
            result = api_cost.estimates(NOW, accounts=accounts)
            self.assertEqual(result["claude#" + accounts["claude"][1]["key"]]["weekTokens"], 5)
            answered.set()
            self.finish_opening(self.path(".claude", "projects"))
            self.assertEqual(self.scan()[0], {"claude": 10, "openai": 100})

    def test_a_refused_folder_does_not_stop_the_others(self):
        def refuse():
            raise PermissionError(1, "Operation not permitted")
        for folder in (self.path(".claude", "projects"), self.path(".claude", "projects", "q")):
            with self.subTest(folder=folder), self.blocked(folder, refuse):
                os.makedirs(folder, exist_ok=True)
                self.assertEqual(self.scan()[0]["openai"], 100)
        self.assertEqual(self.scan()[0]["claude"], 10)

    def test_a_first_account_waiting_for_permission_does_not_hold_up_the_others(self):
        answered = threading.Event()
        self.addCleanup(answered.set)
        with self.blocked(self.path(".codex"), lambda: answered.wait(30)):
            self.assertEqual(self.scan()[0], {"claude": 10})
            account = meterkat.find_accounts("openai")[0]
            with self.assertRaisesRegex(meterkat.ProviderError, "can't open"):
                meterkat.Poller._fetch_signed_in("openai", self.fail, account)

    def test_two_callers_wait_for_the_same_folder(self):
        folder, found = self.path(".codex", "sessions"), []
        with self.blocked(folder, lambda: time.sleep(0.05)):
            threads = [threading.Thread(target=lambda: found.append(api_cost.can_open(folder))) for _ in range(2)]
            for thread in threads:
                thread.start()
            for thread in threads:
                thread.join()
        self.assertEqual(found, [True, True])

    def test_an_added_folder_waiting_for_permission_is_left_out(self):
        added = self.path("Desktop", "codex")
        os.makedirs(added)
        with open(os.path.join(added, "auth.json"), "w") as f:
            json.dump({"tokens": {"access_token": "t", "account_id": "added"}}, f)
        with open(self.path("config.json"), "w") as f:
            json.dump({"accountFolders": {"openai": [added]}}, f)
        answered = threading.Event()
        self.addCleanup(answered.set)
        with self.blocked(added, lambda: answered.wait(30)):
            self.assertEqual(len(meterkat.find_accounts("openai")), 2)
            answered.set()
            self.finish_opening(added)
            self.assertEqual(len(meterkat.find_accounts("openai")), 3)


if __name__ == "__main__":
    unittest.main()
