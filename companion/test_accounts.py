"""Several accounts of one provider. Every sign-in here is made up."""

import argparse
import base64
import contextlib
import hashlib
import io
import json
import os
import tempfile
import time
import unittest
from unittest import mock

import meterkat

RESET = "2099-01-01T00:00:00Z"


def local(path):
    return path.replace("/", os.sep)


def jwt(claims):
    return "x.%s.x" % base64.urlsafe_b64encode(json.dumps(claims).encode()).decode().rstrip("=")


class AccountCase(unittest.TestCase):
    def setUp(self):
        temp = tempfile.TemporaryDirectory()
        self.addCleanup(temp.cleanup)
        self.home = os.path.realpath(temp.name)
        env = {k: v for k, v in os.environ.items() if k not in ("CODEX_HOME", "CLAUDE_CONFIG_DIR")}
        env["HOME"] = env["USERPROFILE"] = self.home
        self.config = os.path.join(self.home, "config.json")
        self.replies = {}  # access token -> usage response or exception
        for patch in (mock.patch.dict(os.environ, env, clear=True),
                      mock.patch.object(meterkat, "CONFIG_PATH", self.config),
                      mock.patch.object(meterkat, "IS_MAC", False),
                      mock.patch.object(meterkat, "log"),
                      mock.patch.object(meterkat, "KEY_ID_ROUNDS", 1),
                      mock.patch.dict(meterkat._key_ids, clear=True),
                      mock.patch.object(meterkat, "PROVIDERS", [("claude", "Claude", meterkat.fetch_claude),
                                                                ("openai", "ChatGPT", meterkat.fetch_openai)]),
                      mock.patch.object(meterkat, "http_get_json", side_effect=self.answer),
                      mock.patch.object(meterkat.Poller, "scan_costs_in_background")):
            patch.start()
            self.addCleanup(patch.stop)
        self.poller = meterkat.Poller(history=meterkat.History(os.path.join(self.home, "history.json")))

    real_http_get_json = staticmethod(meterkat.http_get_json)

    def answer(self, url, headers, *args, **kwargs):
        reply = self.replies[headers["Authorization"][len("Bearer "):]]
        if isinstance(reply, Exception):
            raise reply
        return reply

    def write(self, path, data):
        path = os.path.join(self.home, path)
        os.makedirs(os.path.dirname(path), exist_ok=True)
        with open(path, "w") as f:
            f.write(data if isinstance(data, str) else json.dumps(data))
        return path

    def codex(self, folder, who, percent=10.0, email=True, expires=None, token=None):
        claims = {"sub": "user-" + who}
        if email:
            claims["email"] = who + "@example.com"
        access = jwt({"exp": expires or time.time() + 9999, "t": token or who})
        self.write(folder + "/auth.json", {"tokens": {"access_token": access, "account_id": "workspace-" + who,
                                                       "id_token": jwt(claims)}})
        self.codex_reply(access, percent)
        return access

    def codex_reply(self, access, percent):
        self.replies[access] = {"plan_type": "plus", "rate_limit": {"primary_window": {
            "used_percent": percent, "limit_window_seconds": 604800,
            "reset_at": meterkat.epoch_seconds(RESET)}}}

    def claude(self, folder, who, percent, default=False):
        self.write(".claude.json" if default else folder + "/.claude.json",
                   {"oauthAccount": {"accountUuid": "uuid-" + who, "emailAddress": who + "@example.com"}})
        self.write(folder + "/.credentials.json", {"claudeAiOauth": {"accessToken": "claude-" + who}})
        self.replies["claude-" + who] = {"seven_day": {"utilization": percent, "resets_at": RESET}}

    def entries(self, pid="openai"):
        return [p for p in self.poller.build()["providers"] if p["id"] == pid]

    def shown(self, pid="openai"):
        return [(p["account"], [w["percent"] for w in p["windows"]]) for p in self.entries(pid)]


class FindingAccountsTests(AccountCase):
    def test_two_codex_accounts_each_have_their_own_numbers_primary_first(self):
        self.codex(".codex_2", "two", 47)
        self.codex(".codex", "one", 35)
        self.assertEqual(self.shown(), [("one@example.com", [35.0]), ("two@example.com", [47.0])])
        ids = [p["accountId"] for p in self.entries()]
        self.assertEqual(len(set(ids)), 2)
        self.assertNotIn("workspace", "".join(ids))

    def test_two_claude_accounts(self):
        self.claude(".claude", "one", 5, default=True)
        self.claude(".claude-work", "two", 60)
        self.assertEqual(self.shown("claude"), [("one@example.com", [5.0]), ("two@example.com", [60.0])])

    def test_same_account_in_two_folders_shows_once(self):
        self.codex(".codex", "one", 35)
        self.codex(".codex_2", "one", 35)
        self.claude(".claude", "one", 5, default=True)
        self.claude(".claude_2", "one", 5)
        self.assertEqual(len(self.entries()), 1)
        self.assertEqual(len(self.entries("claude")), 1)

    def test_same_account_uses_the_folder_whose_token_still_works(self):
        self.codex(".codex", "one", 1, expires=5, token="old")
        self.codex(".codex_2", "one", 35, token="new")
        self.assertEqual(self.shown(), [("one@example.com", [35.0])])

    def test_folders_without_a_sign_in_and_backups_are_left_out(self):
        self.codex(".codex", "one")
        self.codex(".codex-backup", "old")
        os.makedirs(os.path.join(self.home, ".codexbar"))
        self.write(".codex_key/auth.json", {"OPENAI_API_KEY": "fake"})
        self.write(".codex-file", "not a folder")
        self.assertEqual(len(self.entries()), 1)

    def test_codex_home_is_the_primary_and_the_usual_folder_is_still_found(self):
        self.codex(".codex", "one")
        two = self.codex(".codex_2", "two")
        self.assertTrue(two)
        with mock.patch.dict(os.environ, {"CODEX_HOME": os.path.join(self.home, ".codex_2")}):
            self.assertEqual([p["account"] for p in self.entries()], ["two@example.com", "one@example.com"])

    def test_configured_folder(self):
        self.codex(".codex", "one")
        self.codex("elsewhere/work", "two")
        self.assertEqual(len(self.entries()), 1)
        cfg = {"token": "fake"}
        args = argparse.Namespace(config_action="add-folder", provider="openai", folder="~/elsewhere/work")
        with mock.patch.object(meterkat, "save_config", lambda c: self.write("config.json", c)), \
                contextlib.redirect_stdout(io.StringIO()):
            self.assertEqual(meterkat.cmd_config(args, cfg), 0)
            self.assertEqual(len(self.entries()), 2)
            args.folder = "~/nothing"
            self.assertEqual(meterkat.cmd_config(args, cfg), 1)
            args.config_action, args.folder = "remove-folder", "~/elsewhere/work"
            meterkat.cmd_config(args, cfg)
        self.assertNotIn("accountFolders", cfg)
        self.assertEqual(len(self.entries()), 1)

    def test_one_account_has_no_new_name(self):
        self.codex(".codex", "one", email=False)
        self.assertIsNone(self.entries()[0]["account"])

    def test_unknown_emails_get_the_folder_as_name(self):
        # Without a name of its own, an app would take the entry for the other account's.
        self.codex(".codex", "one", 35, email=False)
        self.codex(".codex_2", "two", 47, email=False)
        self.assertEqual(self.shown(), [(local("~/.codex"), [35.0]), (local("~/.codex_2"), [47.0])])

    def test_one_email_with_two_workspaces_stays_two_entries(self):
        self.codex(".codex", "one", 35)
        path = os.path.join(self.home, ".codex_2")
        self.codex(".codex_2", "two", 47)
        with open(path + "/auth.json") as f:
            auth = json.load(f)
        auth["tokens"]["id_token"] = jwt({"sub": "user-one", "email": "one@example.com"})
        self.write(".codex_2/auth.json", auth)
        self.assertEqual(self.shown(), [("one@example.com", [35.0]), (local("one@example.com (~/.codex_2)"), [47.0])])

    def test_signed_out_primary_keeps_its_place(self):
        self.codex(".codex_2", "two", 47)
        self.assertEqual([p["status"] for p in self.entries()], ["not_signed_in", "ok"])

    def test_claude_folder_left_behind_is_not_an_account(self):
        self.claude(".claude", "one", 5, default=True)
        self.claude(".claude_old", "two", 5)
        os.remove(os.path.join(self.home, ".claude_old", ".credentials.json"))
        self.assertEqual(self.shown("claude"), [("one@example.com", [5.0])])
        missing = mock.Mock(return_value=("", "exit 44: missing"))
        with mock.patch.object(meterkat, "IS_MAC", True), mock.patch.object(meterkat, "read_secret_with_retry", missing):
            meterkat.read_claude_credentials_checked(os.path.join(self.home, ".claude_old"))
        self.assertTrue(missing.call_args.kwargs["expected"]("exit 44: missing"))  # one try, no wait

    def test_claude_config_dir_without_an_account_leaves_the_usual_item_alone(self):
        self.claude(".claude", "one", 5, default=True)
        with mock.patch.dict(os.environ, {"CLAUDE_CONFIG_DIR": os.path.join(self.home, ".claude-work")}):
            self.assertNotIn("Claude Code-credentials", meterkat.claude_keychain_services())

    def test_same_claude_account_uses_the_token_that_still_works(self):
        self.claude(".claude", "one", 5, default=True)
        self.claude(".claude_2", "one", 5)
        self.write(".claude/.credentials.json", {"claudeAiOauth": {"accessToken": "old", "expiresAt": 1000}})
        self.assertEqual(self.shown("claude"), [("one@example.com", [5.0])])

    def test_detect_lists_both_folders(self):
        self.codex(".codex", "one")
        self.codex(".codex_2", "two")
        with mock.patch.dict(meterkat.DETECTORS, {"openai": meterkat._detect_openai}):
            found = [p for p in meterkat.detect_providers({}) if p["id"] == "openai"][0]
        self.assertEqual(found["source"], local("~/.codex/auth.json, ~/.codex_2"))

    def test_each_claude_folder_reads_only_its_own_keychain_item(self):
        work = os.path.join(self.home, ".claude-work")
        digest = hashlib.sha256(work.encode()).hexdigest()[:8]
        self.assertEqual(meterkat.claude_keychain_services(work), ["Claude Code-credentials-" + digest])
        self.assertEqual(meterkat.claude_keychain_services(os.path.join(self.home, ".claude")),
                         ["Claude Code-credentials"])
        self.claude(".claude", "one", 5, default=True)
        self.claude(".claude-work", "two", 60)
        with mock.patch.dict(os.environ, {"CLAUDE_CONFIG_DIR": work}):
            # The shared item is the other account's here.
            self.assertEqual(meterkat.claude_keychain_services(), ["Claude Code-credentials-" + digest])


class FailureTests(AccountCase):
    def setUp(self):
        super().setUp()
        self.one = self.codex(".codex", "one", 35)
        self.two = self.codex(".codex_2", "two", 47)

    def test_a_failing_account_leaves_the_other_alone(self):
        for broken, fine in ((self.one, 1), (self.two, 0)):
            self.poller = meterkat.Poller()
            before = dict(self.replies)
            self.replies[broken] = meterkat.ProviderError("HTTP 500")
            result = self.entries()
            self.assertEqual(result[fine]["status"], "ok")
            self.assertEqual(result[1 - fine]["status"], "error")
            self.assertEqual({p["account"] for p in result}, {"one@example.com", "two@example.com"})
            self.replies = before

    def test_last_good_and_back_off_are_per_account(self):
        self.entries()
        self.replies[self.two] = meterkat.ProviderError("limited", transient=True, rate_limited=True, retry_after=600)
        self.codex_reply(self.one, 40)
        self.assertEqual(self.shown(), [("one@example.com", [40.0]), ("two@example.com", [47.0])])
        self.codex_reply(self.one, 41)
        self.codex_reply(self.two, 99)  # still backing off, so not asked
        self.assertEqual(self.shown(), [("one@example.com", [41.0]), ("two@example.com", [47.0])])

    def test_half_written_sign_in_serves_the_last_good_reading(self):
        self.entries()
        for folder in (".codex", ".codex_2"):
            path = os.path.join(self.home, folder, "auth.json")
            with open(path) as f:
                good = f.read()
            self.write(folder + "/auth.json", good[:20])
            self.assertEqual(self.shown(), [("one@example.com", [35.0]), ("two@example.com", [47.0])])
            self.write(folder + "/auth.json", good)

    def test_signing_out_of_the_second_removes_it(self):
        self.entries()
        os.remove(os.path.join(self.home, ".codex_2", "auth.json"))
        self.assertEqual(self.shown(), [("one@example.com", [35.0])])

    def test_expired_token_names_the_folder_to_refresh(self):
        self.codex(".codex_2", "two", 47, expires=5)
        error = self.entries()[1]["error"]
        self.assertIn(local("CODEX_HOME=~/.codex_2"), error)

    def test_new_primary_sign_in_never_shows_the_old_ones_reading(self):
        self.entries()
        three = self.codex(".codex", "three", 1)
        self.replies[three] = meterkat.ProviderError("HTTP 503", transient=True)
        first = self.entries()[0]
        self.assertEqual((first["status"], first["account"]), ("error", "three@example.com"))

    def test_reading_taken_during_a_sign_in_is_thrown_away(self):
        self.entries()
        answer = self.answer

        def swap(url, headers, *args, **kwargs):
            reply = answer(url, headers)
            if headers["Authorization"].endswith(self.one):
                during()
            return reply

        self.codex_reply(self.one, 36)
        for during, shown in ((lambda: self.write(".codex/auth.json", '{"tokens": {"acc'), [35.0]),  # half written
                              (lambda: self.codex(".codex", "three", 90), [])):
            self.codex(".codex", "one", 36, expires=4e9)
            self.one = [k for k in self.replies][-1]
            with mock.patch.object(meterkat, "http_get_json", side_effect=swap):
                self.assertEqual([w["percent"] for w in self.entries()[0]["windows"]], shown)
        self.assertEqual(self.shown()[0], ("three@example.com", [90.0]))

    def test_usual_claude_folder_is_refreshed_without_the_variable(self):
        self.claude(".claude", "one", 5, default=True)
        self.claude(".claude-work", "two", 60)
        self.write(".claude/.credentials.json", {"claudeAiOauth": {"accessToken": "old", "expiresAt": 1000}})
        with mock.patch.dict(os.environ, {"CLAUDE_CONFIG_DIR": os.path.join(self.home, ".claude-work")}):
            error = self.entries("claude")[1]["error"]
        self.assertIn("Unset CLAUDE_CONFIG_DIR" if meterkat.IS_WINDOWS else "`env -u CLAUDE_CONFIG_DIR claude`", error)

    def test_each_account_has_its_own_cost(self):
        first, second = self.entries()
        self.poller.cost_cache = {"openai": {"weekUSD": 5}}
        self.assertEqual([p.get("apiCost") for p in self.entries()], [{"weekUSD": 5}, None])
        self.poller.cost_cache.update({"openai#" + first["accountId"]: {"weekUSD": 5},
                                       "openai#" + second["accountId"]: {"weekUSD": 1}})
        self.assertEqual([p.get("apiCost") for p in self.entries()], [{"weekUSD": 5}, {"weekUSD": 1}])
        # Another account signed in to the first folder since the scan.
        cost = {"weekUSD": 5}
        self.assertIsNone(self.poller._cost_of({"openai": cost, "openai#old": cost}, first, True))
        self.assertEqual(self.poller._cost_of({"openai": cost, "openai#old": None}, first, True), cost)

    def test_accounts_given_to_the_cost_scan(self):
        first, second = self.entries()
        self.write("config.json", {"hiddenAccounts": {"openai": [second["accountId"]]}})
        shown = self.entries()
        shown[0]["windows"] = [{"id": "weekly", "percent": 4.0, "resetsAt": "2026-10-04T00:00:00Z"}]
        found = self.poller._cost_accounts(shown)["openai"]
        self.assertEqual([(a["key"], a["homes"], a["reset"]) for a in found],
                         [(first["accountId"], [os.path.join(self.home, ".codex")], 1791072000),
                          (second["accountId"], [os.path.join(self.home, ".codex_2")], None)])
        shown[0]["windows"][0]["percent"] = 0.0
        self.assertIsNone(self.poller._cost_accounts(shown)["openai"][0]["reset"])


    def test_a_sign_in_that_names_nobody_never_shows_the_last_ones_numbers(self):
        os.remove(os.path.join(self.home, ".codex_2", "auth.json"))
        def nameless(token):
            self.write(".codex/auth.json", {"tokens": {"access_token": token}})
        named = self.codex(".codex", "someone", expires=4e9)
        for then in (lambda: nameless("t-new"), lambda: self.codex(".codex", "someone", expires=4e9)):
            self.poller = meterkat.Poller()
            nameless("t-old")
            self.codex_reply("t-old", 30)
            self.assertEqual(30.0, self.entries()[0]["windows"][0]["percent"])
            then()
            self.replies["t-new"] = self.replies[named] = meterkat.ProviderError("Down", transient=True)
            now, = self.entries()
            self.assertEqual(("error", []), (now["status"], now["windows"]))


class HistoryTests(AccountCase):
    def setUp(self):
        super().setUp()
        self.one = self.codex(".codex", "one", 35)
        self.two = self.codex(".codex_2", "two", 47)
        self.now = time.time()

    def build_at(self, offset, one, two):
        self.codex_reply(self.one, one)
        self.codex_reply(self.two, two)
        at = meterkat.normalize_time(self.now + offset)
        with mock.patch.object(meterkat, "now_iso", return_value=at):
            return self.poller.build()

    def test_accounts_never_share_a_series(self):
        history = self.poller.history
        history.series["openai|weekly"] = [[int(self.now) - 9000, 20.0]]  # from before the second was found
        self.build_at(-7200, 30, 5)
        snapshot = self.build_at(-3600, 35, 47)
        ident = snapshot["providers"][-1]["accountId"]
        self.assertEqual([y for _, y in history.series["openai|weekly"]], [20.0, 30.0, 35.0])
        self.assertEqual([y for _, y in history.series["openai#%s|weekly" % ident]], [5.0, 47.0])

        reset = meterkat.normalize_time(self.now + 86400)
        for p in snapshot["providers"]:
            for w in p["windows"]:
                w["resetsAt"] = reset
        payload = meterkat.history_payload(history, snapshot, recent_minutes=600)
        self.assertEqual(len([s for s in payload["series"] if s["provider"] == "openai"]), 1)
        first = [s for s in payload["series"] if s["provider"] == "openai"][0]
        (second,) = payload["accountSeries"]
        self.assertEqual((first["account"], second["account"]), ("one@example.com", "two@example.com"))
        self.assertEqual(second["points"][0][1], 5.0)
        self.assertEqual((first["prediction"]["current"], second["prediction"]["current"]), (35.0, 47.0))
        # `meterkat usage` puts each forecast on its own account.
        with mock.patch.object(meterkat, "local_get", return_value=(200, payload)):
            shown = meterkat.usage_with_predictions(snapshot, 1, "t")
        rates = [p["windows"][0]["prediction"]["projectedAtReset"] for p in shown["providers"] if p["id"] == "openai"]
        self.assertEqual(rates, [first["prediction"]["projectedAtReset"], second["prediction"]["projectedAtReset"]])

    def test_series_follow_their_account_when_folders_swap(self):
        self.build_at(-7200, 30, 5)
        self.poller.history = meterkat.History(self.poller.history.path)  # a restart
        self.one = self.codex(".codex", "two")
        self.two = self.codex(".codex_2", "one")
        self.build_at(-3600, 6, 31)
        series = self.poller.history.series
        self.assertEqual([y for _, y in series["openai|weekly"]], [30.0, 31.0])
        self.assertEqual([[y for _, y in v] for k, v in series.items() if "#" in k], [[5.0, 6.0]])

    def test_one_account_has_no_account_series(self):
        os.remove(os.path.join(self.home, ".codex_2", "auth.json"))
        self.assertNotIn("accountSeries", meterkat.history_payload(self.poller.history, self.poller.build()))


class AddedAccountTests(AccountCase):
    """Providers whose further accounts are added in the config."""

    def setUp(self):
        super().setUp()
        for name in ("OPENROUTER_API_KEY", "ZAI_API_KEY", "Z_AI_API_KEY", "DEEPSEEK_API_KEY", "TOKEN_HARBOR_API_KEY",
                     "OPENCODE_API_KEY", "GH_TOKEN", "GITHUB_TOKEN", "KIMI_SHARE_DIR", "MMX_CONFIG_DIR",
                     "BAILIAN_CONFIG_DIR", "GEMINI_CLI_HOME", "XDG_CONFIG_HOME", "XDG_DATA_HOME", "APPDATA"):
            os.environ.pop(name, None)

    def only(self, *pids):
        table = {"openrouter": meterkat.fetch_openrouter, "zai": meterkat.fetch_zai, "copilot": meterkat.fetch_copilot,
                 "deepseek": meterkat.fetch_deepseek, "tokenharbor": meterkat.fetch_token_harbor,
                 "opencode": meterkat.fetch_opencode, "gemini": meterkat.fetch_gemini, "kimi": meterkat.fetch_kimi,
                 "minimax": meterkat.fetch_minimax, "cursor": meterkat.fetch_cursor,
                 "bailian": meterkat.fetch_bailian_coding_plan, "claude": meterkat.fetch_claude,
                 "openai": meterkat.fetch_openai}
        patch = mock.patch.object(meterkat, "PROVIDERS", [(pid, pid, table[pid]) for pid in pids])
        patch.start()
        self.addCleanup(patch.stop)

    def answer(self, url, headers, *args, **kwargs):
        sent = headers.get("Authorization") or headers["Cookie"]
        reply = next(v for k, v in self.replies.items() if sent.endswith(k))
        reply = reply(url) if callable(reply) else reply
        if isinstance(reply, Exception):
            raise reply
        return reply

    def openrouter(self, used):
        return {"data": {"limit": 100, "limit_remaining": 100 - used, "limit_reset": "monthly"}}

    def build(self):
        return self.poller.build()["providers"]

    def config_command(self, *argv, key=""):
        out = io.StringIO()
        with contextlib.redirect_stdout(out), mock.patch("sys.stdin", io.StringIO(key + "\n")), \
                mock.patch.object(meterkat, "CONFIG_DIR", self.home):
            cfg = meterkat.read_json_file(self.config) or {"token": "t", "port": 1}
            args = argparse.Namespace(config_action=argv[0], provider=argv[1], name=None, folder=None, account=None)
            for name, value in zip(argv[2::2], argv[3::2]):
                setattr(args, name, value)
            code = meterkat.cmd_config(args, cfg)
        return code, out.getvalue()

    def test_a_named_key_is_a_second_account(self):
        self.only("openrouter")
        self.write("config.json", {"openrouterKey": "k-one", "accountKeys": {"openrouter": {"work": "k-two"}}})
        self.replies = {"k-one": self.openrouter(10), "k-two": self.openrouter(70)}
        one, two = self.build()
        self.assertEqual([("default", 10.0), ("work", 70.0)],
                         [(p["account"], p["windows"][0]["percent"]) for p in (one, two)])
        for provider in (one, two):
            self.assertRegex(provider["accountId"], "^[0-9a-f]{12}$")
            self.assertEqual(provider["accountId"], provider["accountIdentity"])
        self.assertNotEqual(one["accountId"], two["accountId"])
        self.assertNotIn("k-two", json.dumps([one, two]))

    def test_one_key_gets_no_name(self):
        self.only("openrouter")
        self.write("config.json", {"openrouterKey": "k-one"})
        self.replies = {"k-one": self.openrouter(10)}
        only, = self.build()
        self.assertIsNone(only["account"])

    def test_a_replaced_key_starts_its_own_history(self):
        self.only("openrouter")
        self.replies = {"k-one": self.openrouter(10), "k-two": self.openrouter(70), "k-new": self.openrouter(80)}
        ids = []
        for first, work in (("k-one", "k-two"), ("k-one", "k-new"), ("k-new", "k-two")):
            self.write("config.json", {"openrouterKey": first, "accountKeys": {"openrouter": {"work": work}}})
            ids.append([p["accountId"] for p in self.build()])
        self.assertEqual({"openrouter|key_limit": {10.0},
                          "openrouter#%s|key_limit" % ids[0][1]: {70.0},
                          "openrouter#%s|key_limit" % ids[1][1]: {80.0}},
                         {k: {p[1] for p in v} for k, v in self.poller.history.series.items()})

    def test_history_kept_under_a_name_moves_to_the_account(self):
        self.only("openrouter")
        self.replies = {"k-one": self.openrouter(10), "k-two": self.openrouter(70)}
        self.write("config.json", {"openrouterKey": "k-one", "accountKeys": {"openrouter": {"Work": "k-two"}}})
        old = "openrouter#%s|key_limit" % meterkat.account_key("openrouter", "key", "work")
        self.poller.history.series[old] = [[int(time.time()) - 60, 65.0]]
        two = self.build()[1]
        self.assertNotIn(old, self.poller.history.series)
        self.assertEqual([65.0, 70.0],
                         [p[1] for p in self.poller.history.series["openrouter#%s|key_limit" % two["accountId"]]])

    def test_an_account_id_is_the_same_everywhere_and_not_a_plain_hash(self):
        with mock.patch.object(meterkat, "KEY_ID_ROUNDS", 600_000):
            found = meterkat.key_account_id("zai", "sk-made-up")
        meterkat._key_ids.clear()
        with mock.patch.object(meterkat, "KEY_ID_ROUNDS", 600_000):
            self.assertEqual(found, meterkat.key_account_id("zai", "sk-made-up"))
            self.assertNotEqual(found, meterkat.key_account_id("openrouter", "sk-made-up"))
        for text in ("sk-made-up", "zai sk-made-up", "meterkat account id zaisk-made-up"):
            self.assertNotEqual(found, hashlib.sha256(text.encode()).hexdigest()[:12])

    def test_unusable_keys_are_refused(self):
        self.only("openrouter")
        for bad in ("FAKE\rSECRET-ONE", "FAKE SECRET-ONE", "FAK\u00e9SECRET-ONE", "FAKE\x00SECRET-ONE"):
            for name in (None, "work"):
                with self.subTest(bad=bad, name=name):
                    self.write("config.json", {"token": "t", "port": 1, "openrouterKey": "k-one"})
                    argv = ("name", name) if name else ()
                    code, out = self.config_command("set-key", "openrouter", *argv, key=bad)
                    self.assertEqual(1, code)
                    self.assertNotIn("SECRET-ONE", out)
                    with open(self.config) as f:
                        self.assertNotIn("SECRET-ONE", f.read())
            self.write("config.json", {"openrouterKey": bad})
            with mock.patch.object(meterkat, "http_get_json", self.real_http_get_json):
                only, = self.build()
            self.assertEqual("error", only["status"])
            self.assertNotIn("SECRET-ONE", json.dumps(only) + str(meterkat.log.call_args_list))

    def test_server_errors_are_shortened(self):
        body = io.BytesIO(b'{"error": "bad key sk-made-up-key"}')
        error = meterkat.urllib.error.HTTPError("https://example.com", 500, "x", {}, body)
        with mock.patch.object(meterkat, "open_url", side_effect=error):
            with self.assertRaises(meterkat.ProviderError) as raised:
                self.real_http_get_json("https://example.com", {"Authorization": "Bearer sk-made-up-key"}, "no")
        self.assertNotIn("sk-made-up-key", str(raised.exception) + raised.exception.body)

    def test_unexpected_errors_name_their_kind(self):
        self.only("openrouter")
        self.write("config.json", {"openrouterKey": "k-one"})
        self.replies = {"k-one": ValueError("bad value k-one")}
        only, = self.build()
        self.assertEqual("Companion error: ValueError", only["error"])
        self.assertNotIn("k-one", str(meterkat.log.call_args_list))

    def test_one_malformed_folder_leaves_the_others(self):
        self.only("gemini", "minimax")
        quota = lambda url: ({"cloudaicompanionProject": "p"} if url == meterkat.GEMINI_LOAD_URL else
                             {"buckets": [{"remainingFraction": 0.8, "resetTime": RESET}]})
        self.replies = {"k-good": quota}
        self.write("bad/oauth_creds.json", {"access_token": ["x"], "id_token": {"a": 1}})
        self.write("good/oauth_creds.json", {"access_token": "k-good"})
        self.write(".gemini/oauth_creds.json", {"access_token": {"also": "bad"}})
        self.write("bad/config.json", {"api_key": ["x"], "oauth": {"access_token": 5}})
        self.write("config.json", {"accountFolders": {"gemini": [os.path.join(self.home, "bad"), os.path.join(self.home, "good")],
                                                      "minimax": [os.path.join(self.home, "bad")]}})
        gemini = [p for p in self.build() if p["id"] == "gemini"]
        self.assertEqual(["not_signed_in", "ok"], [p["status"] for p in gemini])

    def test_another_sign_in_then_a_failure_never_shows_the_old_numbers(self):
        kimi = {"usage": {"limit": 100, "used": 30, "resetTime": RESET}}
        self.only("kimi")
        for folder in (".kimi", "work/kimi"):
            with self.subTest(folder):
                self.poller = meterkat.Poller()
                self.write(".kimi/credentials/kimi-code.json", {"access_token": "k-first"})
                path = folder + "/credentials/kimi-code.json"
                self.write(path, {"access_token": "k-old"})
                self.write("config.json", {"accountFolders": {"kimi": [os.path.join(self.home, "work/kimi")]}})
                self.replies = {"k-first": kimi, "k-old": kimi, "k-new": meterkat.ProviderError("Down", transient=True)}
                self.assertEqual("ok", self.build()[-1]["status"])
                self.replies["k-old"] = meterkat.ProviderError("Down", transient=True)
                index = 0 if folder == ".kimi" else 1
                self.assertEqual(30.0, self.build()[index]["windows"][0]["percent"])  # the same account's last reading
                self.write(path, {"access_token": "k-new"})
                changed = self.build()[index]
                self.assertEqual(("error", []), (changed["status"], changed["windows"]))

    def test_messages_from_a_provider_are_shortened(self):
        self.only("minimax")
        self.write(".mmx/config.json", {"api_key": "sk-made-up-key"})
        with mock.patch.object(meterkat, "http_get_json", self.real_http_get_json), \
                mock.patch.object(meterkat.urllib.request.OpenerDirector, "open") as opened:
            opened.return_value.__enter__.return_value.read.return_value = json.dumps(
                {"base_resp": {"status_code": 1004, "status_msg": "invalid api key sk-made-up-key"}}).encode()
            only, = self.build()
        self.assertEqual("error", only["status"])
        self.assertNotIn("sk-made-up-key", json.dumps(only))
        self.assertNotIn("sk-made-up-key", meterkat.hide_credentials("a log line with sk-made-up-key"))
        with mock.patch.object(meterkat, "http_get_json", self.real_http_get_json):
            with self.assertRaises(meterkat.ProviderError) as raised:
                meterkat.http_get_json("https://user:made-up-key@host/", {}, "no")
        self.assertNotIn("made-up-key", str(raised.exception))

    def test_a_redirect_to_another_host_loses_every_credential(self):
        for name in ("Authorization", "Proxy-Authorization", "Cookie", "X-Api-Key", "Api-Key"):
            request = meterkat.urllib.request.Request("https://one.example/", headers={name: "made-up"})
            moved = meterkat.CredentialSafeRedirectHandler().redirect_request(
                request, None, 302, "Found", {}, "https://two.example/")
            self.assertNotIn("made-up", str(moved.header_items()))

    def test_an_odd_key_or_name_leaves_the_other_providers(self):
        self.only("openrouter", "deepseek", "claude")
        self.write("config.json", {"openrouterKey": "bad\ud800key", "deepseekKey": "k-one"})
        self.write(".claude/.credentials.json", {"claudeAiOauth": {"accessToken": "claude-a"}})
        self.write(".claude_2/.credentials.json", {"claudeAiOauth": {"accessToken": "claude-b"}})
        self.write(".claude_2/.claude.json", {"oauthAccount": {"accountUuid": "u", "emailAddress": 5}})
        for key in ("k-one", "claude-a", "claude-b", "bad\ud800key"):
            self.replies[key] = meterkat.ProviderError("Down")
        self.assertEqual(["claude", "claude", "deepseek", "openrouter"], sorted(p["id"] for p in self.build()))

    def test_a_renewed_token_keeps_the_reading_when_it_names_its_account(self):
        self.only("kimi")
        first, renewed, other = (jwt({"sub": sub, "n": n}) for sub, n in (("a", 1), ("a", 2), ("b", 3)))
        self.replies = {first: {"usage": {"limit": 100, "used": 30, "resetTime": RESET}},
                        renewed: meterkat.ProviderError("Down", transient=True),
                        other: meterkat.ProviderError("Down", transient=True)}
        shown = []
        for token in (first, renewed, other):
            self.write(".kimi/credentials/kimi-code.json", {"access_token": token})
            shown.append([w["percent"] for w in self.build()[0]["windows"]])
        self.assertEqual([[30.0], [30.0], []], shown)

    def test_an_editor_sign_in_that_changes_drops_the_old_numbers(self):
        self.only("copilot")
        fetch = mock.Mock(return_value=meterkat.provider_result("copilot", "Copilot", account="alice", windows=[
            meterkat.make_window("monthly", "monthly", "Premium requests", 10, RESET, None)]))
        with mock.patch.object(meterkat, "PROVIDERS", [("copilot", "Copilot", fetch)]), \
                mock.patch.dict(meterkat.FETCHERS, copilot=fetch):
            path = ".config/github-copilot/apps.json"
            self.write(path, {"github.com:x": {"oauth_token": "t-alice"}})
            self.assertEqual("ok", self.build()[0]["status"])
            self.write(path, {"github.com:x": {"oauth_token": "t-bob"}})
            fetch.side_effect = meterkat.ProviderError("Down", transient=True)
            self.assertEqual(("error", []), (self.build()[0]["status"], self.build()[0]["windows"]))

    def test_a_key_replaced_during_a_check_is_not_mixed_up(self):
        self.only("openrouter")
        self.write("config.json", {"openrouterKey": "k-one"})
        self.replies = {"k-one": self.openrouter(10), "k-two": self.openrouter(70)}
        self.build()

        def during(url):
            self.write("config.json", {"openrouterKey": "k-two"})
            return self.openrouter(20)(url)

        self.replies["k-one"] = during
        only, = self.build()
        self.assertEqual(("error", []), (only["status"], only["windows"]))
        self.assertEqual(70.0, self.build()[0]["windows"][0]["percent"])
        self.assertEqual([[10.0], [70.0]], [[p[1] for p in v] for v in self.poller.history.series.values()])

    def test_an_odd_login_leaves_the_other_providers(self):
        self.only("copilot", "deepseek")
        odd = mock.Mock(return_value=meterkat.provider_result("copilot", "Copilot", account="odd\ud800"))
        with mock.patch.object(meterkat, "PROVIDERS", [("copilot", "Copilot", odd)]), \
                mock.patch.dict(meterkat.FETCHERS, copilot=odd):
            self.assertEqual("ok", self.build()[0]["status"])

    def test_another_login_starts_its_own_history(self):
        self.only("copilot")
        fetch = mock.Mock()
        with mock.patch.object(meterkat, "PROVIDERS", [("copilot", "Copilot", fetch)]), \
                mock.patch.dict(meterkat.FETCHERS, copilot=fetch):
            for login, percent in (("alice", 10), ("bob", 80)):
                self.write("config.json", {"copilotToken": "t-" + login})
                fetch.return_value = meterkat.provider_result("copilot", "Copilot", account=login, windows=[
                    meterkat.make_window("monthly", "monthly", "Premium requests", percent, RESET, None)])
                self.build()
        self.assertEqual([[10.0], [80.0]], [[p[1] for p in v] for v in self.poller.history.series.values()])

    def test_a_locked_database_keeps_its_account(self):
        remembered = {}
        cfg = {"accountFolders": {"cursor": [os.path.join(self.home, "cur2")]}}
        token = jwt({"sub": "two"})
        read = lambda home=None: token if home else None
        with mock.patch.dict(meterkat.ADDED_FOLDERS, cursor=read), mock.patch.object(meterkat, "_cursor_token", read):
            open_, = meterkat.added_accounts("cursor", cfg, remembered)
            token = None
            locked, = meterkat.added_accounts("cursor", cfg, remembered)
        self.assertEqual(open_["key"], locked["key"])

    def test_a_hidden_account_is_never_checked(self):
        self.only("openrouter")
        self.write("config.json", {"token": "t", "port": 1, "openrouterKey": "k-one",
                                   "accountKeys": {"openrouter": {"work": "k-two"}}})
        self.replies = {"k-one": self.openrouter(10), "k-two": self.openrouter(70)}
        self.build()

        def listed():
            provider, = [p for p in meterkat.detect_providers(meterkat.read_json_file(self.config))
                         if p["id"] == "openrouter"]
            return provider["accounts"]

        first, work = listed()
        self.assertEqual([("first", "default", "first", False), (work["accountId"], "work", "key", False)],
                         [(a["id"], a["name"], a["kind"], a["hidden"]) for a in (first, work)])
        series = json.dumps(self.poller.history.series)
        for account, left in ((work["id"], 10.0), ("first", 70.0)):
            with self.subTest(account):
                self.assertEqual(0, self.config_command("hide-account", "openrouter", "account", account)[0])
                self.replies = {k: v for k, v in (("k-one", self.openrouter(10)), ("k-two", self.openrouter(70)))
                                if (k == "k-one") == (left == 10.0)}  # asking for the hidden one would fail
                only, = self.build()
                self.assertEqual(("ok", left), (only["status"], only["windows"][0]["percent"]))
                self.assertEqual(left != 70.0, only.get("primary", True))
                self.assertEqual([account], [a["id"] for a in listed() if a["hidden"]])
                other = next(a["id"] for a in listed() if a["id"] != account)
                self.assertEqual(1, self.config_command("hide-account", "openrouter", "account", other)[0])
                self.assertEqual(0, self.config_command("show-account", "openrouter", "account", account)[0])
        self.assertNotIn("hiddenAccounts", meterkat.read_json_file(self.config))
        self.assertEqual(json.loads(series).keys(), self.poller.history.series.keys())

    def test_hiding_the_first_codex_account_keeps_its_place(self):
        self.only("openai")
        self.codex(".codex", "one", 35)
        self.codex(".codex_2", "two", 47)
        first, second = self.build()
        self.write("config.json", {"hiddenAccounts": {"openai": [first["accountId"]]}})
        self.poller.cost_cache = {"openai": {"weekUSD": 5}}
        only, = self.build()
        self.assertEqual((second["accountId"], False), (only["accountId"], only["primary"]))
        self.assertNotIn("apiCost", only)
        self.assertEqual({"openai|weekly": [35.0], "openai#%s|weekly" % second["accountId"]: [47.0]},
                         {k: [p[1] for p in v] for k, v in self.poller.history.series.items()})

    def test_labels_say_which_account_they_mean_across_computers(self):
        self.only("kimi")
        self.replies = {"k-one": {"usage": {"limit": 100, "used": 30}}, "k-two": {"usage": {"limit": 100, "used": 40}}}
        self.write(".kimi/credentials/kimi-code.json", {"access_token": "k-one"})
        self.write("config.json", {"companionId": "one"})
        self.assertNotIn("accountIdentity", self.build()[0])
        self.write("work/kimi/credentials/kimi-code.json", {"access_token": "k-two"})
        folders = {"kimi": [os.path.join(self.home, "work/kimi")]}
        seen = set()
        for computer in ("one", "two"):
            self.write("config.json", {"companionId": computer, "accountFolders": folders})
            seen |= {p["accountIdentity"] for p in self.build()}
        self.assertEqual(4, len(seen))

    def test_the_same_key_twice_shows_once(self):
        self.only("openrouter")
        self.write("config.json", {"openrouterKey": "k-one", "accountKeys": {"openrouter": {"a": "k-one", "b": "k-two",
                                                                                            "c": "k-two"}}})
        self.replies = {"k-one": self.openrouter(10), "k-two": self.openrouter(70)}
        self.assertEqual(["default", "b"], [p["account"] for p in self.build()])

    def test_history_stays_with_the_first_account(self):
        self.only("openrouter")
        self.replies = {"k-one": self.openrouter(10), "k-two": self.openrouter(70)}
        self.write("config.json", {"openrouterKey": "k-one"})
        self.build()
        self.write("config.json", {"openrouterKey": "k-one", "accountKeys": {"openrouter": {"work": "k-two"}}})
        added = self.build()[1]
        series = self.poller.history.series
        self.assertEqual({"openrouter|key_limit", "openrouter#%s|key_limit" % added["accountId"]}, set(series))
        self.assertEqual({10.0}, {p[1] for p in series["openrouter|key_limit"]})

    def test_a_refused_key_says_which_one_and_leaves_the_other_alone(self):
        self.only("openrouter")
        self.write("config.json", {"openrouterKey": "k-one", "accountKeys": {"openrouter": {"work": "k-two"}}})
        self.replies = {"k-one": self.openrouter(10), "k-two": meterkat.ProviderError("Key rejected", http_code=401)}
        one, two = self.build()
        self.assertEqual("ok", one["status"])
        self.assertEqual(("error", 'Key rejected (saved key "work")'), (two["status"], two["error"]))

    def test_a_replaced_key_never_shows_the_old_ones_reading(self):
        self.only("openrouter")
        self.write("config.json", {"openrouterKey": "k-one", "accountKeys": {"openrouter": {"work": "k-two"}}})
        self.replies = {"k-one": self.openrouter(10), "k-two": self.openrouter(70),
                        "k-new": meterkat.ProviderError("Down", transient=True)}
        self.build()
        self.write("config.json", {"openrouterKey": "k-one", "accountKeys": {"openrouter": {"work": "k-new"}}})
        self.assertEqual(("error", []), (self.build()[1]["status"], self.build()[1]["windows"]))

    def test_two_copilot_tokens_of_one_login_show_once(self):
        self.only("copilot")
        self.write("config.json", {"copilotToken": "k-one", "accountKeys": {"copilot": {"a": "k-two", "b": "k-three"}}})
        plan = {"copilot_plan": "individual", "quota_snapshots": {}}
        self.replies = {"k-one": dict(plan, login="one"), "k-two": dict(plan, login="One"),
                        "k-three": dict(plan, login="three")}
        self.assertEqual(["one", "three"], [p["account"] for p in self.build()])

    def test_every_other_key_provider_reads_each_key(self):
        weekly = {"on_plan": False, "reset_at": RESET}
        cases = {
            "zai": lambda n: {"limits": [{"type": "TOKENS_LIMIT", "percentage": n}]},
            "tokenharbor": lambda n: dict(weekly, used_pct=n),
            "deepseek": lambda n: {"balance_infos": [{"currency": "USD", "total_balance": str(n)}]},
        }
        for pid, reply in cases.items():
            with self.subTest(pid):
                self.only(pid)
                self.write("config.json", {meterkat.API_KEY_KEYS[pid]: "k-one", "accountKeys": {pid: {"work": "k-two"}}})
                self.replies = {"k-one": reply(11), "k-two": reply(22)}
                one, two = self.build()
                self.assertEqual(("default", "work"), (one["account"], two["account"]))
                self.assertIn("11", json.dumps(one["windows"] + one.get("details", [])))
                self.assertIn("22", json.dumps(two["windows"] + two.get("details", [])))

    def test_a_second_opencode_key_has_no_local_spend(self):
        self.only("opencode")
        self.write(".local/share/opencode/auth.json", {"opencode-go": {"type": "api", "key": "k-one"}})
        self.write("config.json", {"accountKeys": {"opencode": {"work": "k-two"}}})
        self.replies = {"k-one": {}, "k-two": {}}
        with mock.patch.object(meterkat, "opencode_local_details", return_value=[("Zen", "$1")]):
            one, two = self.build()
        self.assertIn("details", one)
        self.assertNotIn("details", two)

    def test_added_folders_are_read_apart(self):
        def gemini(percent):
            return lambda url: ({"cloudaicompanionProject": "p"} if url == meterkat.GEMINI_LOAD_URL else
                                {"buckets": [{"remainingFraction": 1 - percent / 100.0, "resetTime": RESET}]})
        kimi = {"usage": {"limit": 100, "used": 30, "resetTime": RESET}}
        minimax = {"model_remains": [{"model_name": "MiniMax-M2", "current_interval_total_count": 100,
                                      "current_interval_usage_count": 40}]}
        cases = {
            "gemini": (".gemini", "oauth_creds.json", lambda t: {"access_token": t}, gemini(20)),
            "kimi": (".kimi", "credentials/kimi-code.json", lambda t: {"access_token": t}, kimi),
            "minimax": (".mmx", "config.json", lambda t: {"oauth": {"access_token": t}}, minimax),
        }
        for pid, (folder, name, creds, reply) in cases.items():
            with self.subTest(pid):
                self.only(pid)
                self.write("%s/%s" % (folder, name), creds("k-one"))
                self.write("work/%s/%s" % (pid, name), creds("k-two"))
                other = os.path.join(self.home, "work", pid)
                self.write("config.json", {"accountFolders": {pid: [other]}})
                asked = []

                def seen(url, reply=reply):
                    asked.append(1)
                    return reply(url) if callable(reply) else reply
                self.replies = {"k-one": meterkat.ProviderError("Down"), "k-two": seen}
                one, two = self.build()
                self.assertEqual(("error", "default"), (one["status"], one["account"]))
                self.assertEqual(("ok", local("~/work/" + pid)), (two["status"], two["account"]), two)
                self.assertTrue(asked)

    def test_added_cursor_and_alibaba_folders_use_their_own_token(self):
        self.only("cursor", "bailian")
        cursor, bailian = os.path.join(self.home, "work", "cursor"), os.path.join(self.home, "work", "bailian")
        self.write("work/bailian/config.json", {"access_token": "b-two"})
        self.write("work/cursor/User/globalStorage/state.vscdb", "")
        self.write("config.json", {"accountFolders": {"cursor": [cursor], "bailian": [bailian]}})
        read = []

        def auth(path):
            read.append(path)
            return {"cursorAuth/accessToken": jwt({"sub": "auth0|user_2", "exp": 1}),
                    "cursorAuth/cachedEmail": "two@example.com"}
        with mock.patch.object(meterkat, "read_cursor_auth", side_effect=auth), \
                mock.patch.object(meterkat, "open_url", side_effect=OSError("offline")) as opened:
            providers = self.build()
        self.assertEqual({meterkat.cursor_state_db(cursor)}, set(read))
        self.assertEqual("Bearer b-two", opened.call_args[0][0].get_header("Authorization"))
        self.assertEqual(["not_signed_in", "error"], [p["status"] for p in providers if p["id"] == "cursor"])
        self.assertEqual("two@example.com", providers[1]["account"])

    def test_set_key_with_a_name(self):
        self.only("zai", "opencode")
        self.assertEqual(1, self.config_command("set-key", "zai", "name", "work", key="k-two")[0])
        self.assertEqual(0, self.config_command("set-key", "zai", key="k-one")[0])
        code, out = self.config_command("set-key", "zai", "name", "Work", key="k-two-is-long")
        self.assertEqual(0, code, out)
        self.assertNotIn("k-two-is-long", out)
        self.assertEqual(0, self.config_command("set-key", "zai", "name", "work", key="k-three")[0])
        saved = meterkat.read_json_file(self.config)
        self.assertEqual(("k-one", {"zai": {"work": "k-three"}}), (saved["zaiKey"], saved["accountKeys"]))
        zai = next(p for p in meterkat.detect_providers(saved) if p["id"] == "zai")
        self.assertEqual('saved key, saved key "work"', zai["source"])
        self.assertEqual(2, self.config_command("set-key", "zai", "name", "Default", key="x")[0])
        self.assertEqual(2, self.config_command("set-key", "opencode", key="x")[0])
        self.assertEqual(1, self.config_command("unset-key", "zai", "name", "home")[0])
        self.assertEqual(0, self.config_command("unset-key", "zai", "name", "WORK")[0])
        saved = meterkat.read_json_file(self.config)
        self.assertEqual("k-one", saved["zaiKey"])
        self.assertNotIn("accountKeys", saved)

    def test_a_key_is_saved_for_one_account_only(self):
        self.only("zai")
        self.assertEqual(0, self.config_command("set-key", "zai", key="k-one")[0])
        self.assertEqual(0, self.config_command("set-key", "zai", "name", "work", key="k-two")[0])
        for key in ("k-one", "k-two"):
            code, out = self.config_command("set-key", "zai", "name", "home", key=key)
            self.assertEqual(1, code)
            self.assertIn("Another account already uses this key", out)
            self.assertNotIn(key, out)
        # Saving an account's own key again changes nothing.
        self.assertEqual(0, self.config_command("set-key", "zai", "name", "work", key="k-two")[0])
        self.assertEqual({"zai": {"work": "k-two"}}, meterkat.read_json_file(self.config)["accountKeys"])

    def test_detect_says_how_an_account_is_added(self):
        self.only("openrouter", "claude", "gemini")
        ways = {p["id"]: p["addsAccounts"] for p in meterkat.detect_providers({})}
        self.assertEqual(("key", "folder", "folder"),
                         tuple(ways[p] for p in ("openrouter", "claude", "gemini")))

    def test_an_id_or_folder_that_starts_with_a_dash(self):
        parse = meterkat.build_parser().parse_args
        self.assertEqual("-work", parse(["config", "add-folder", "--", "kimi", "-work"]).folder)
        self.assertEqual("-id", parse(["config", "hide-account", "--", "kimi", "-id"]).account)

    def test_add_folder_needs_a_sign_in(self):
        self.only("kimi")
        folder = os.path.join(self.home, "work", "kimi")
        self.assertEqual(1, self.config_command("add-folder", "kimi", "folder", folder)[0])
        self.write("work/kimi/credentials/kimi-code.json", {"access_token": "k-two"})
        self.assertEqual(0, self.config_command("add-folder", "kimi", "folder", folder)[0])
        self.assertEqual({"kimi": [folder]}, meterkat.read_json_file(self.config)["accountFolders"])


class CommandTests(AccountCase):
    def setUp(self):
        super().setUp()
        self.codex(".codex", "one", 35)
        self.codex(".codex_2", "two", 97)
        self.snapshot = self.poller.build()

    def get(self, port, path, *args, **kwargs):
        if path.startswith("/health"):
            return 200, {"pollSeconds": 120}
        if path.startswith("/v1/history"):
            return 200, meterkat.history_payload(self.poller.history, self.snapshot, recent_minutes=10)
        return 200, self.snapshot

    def run_command(self, *argv):
        args = meterkat.build_parser().parse_args(list(argv))
        args.port = 1
        out, err = io.StringIO(), io.StringIO()
        handler = {"usage": meterkat.cmd_usage, "watch": meterkat.cmd_watch}[argv[0]]
        with mock.patch.object(meterkat, "local_get", self.get), contextlib.redirect_stdout(out), \
                contextlib.redirect_stderr(err):
            code = handler(args, {"token": "t", "port": 1})
        return code, out.getvalue() + err.getvalue()

    def test_usage_lists_both_and_can_pick_one(self):
        def accounts(*extra):
            return [p["account"] for p in json.loads(self.run_command("usage", "--provider", "openai", *extra)[1])["providers"]]
        self.assertEqual(accounts(), ["one@example.com", "two@example.com"])
        self.assertEqual(accounts("--account", "two"), ["two@example.com"])
        self.assertEqual(self.run_command("usage", "--account", "nobody")[0], 1)

    def test_watch_guards_the_primary_and_says_so(self):
        code, text = self.run_command("watch", "--provider", "openai", "--once", "--rate", "10/10m", "--pace", "50")
        self.assertEqual(code, 0)
        self.assertIn("OK openai (one@example.com): Weekly 35%", text)
        self.assertNotIn("two@", text)

    def test_watch_can_guard_the_other(self):
        ident = self.snapshot["providers"][-1]["accountId"]
        for name in ("two@example.com", "TWO", ident):
            code, text = self.run_command("watch", "--provider", "openai", "--account", name, "--once", "--json")
            self.assertEqual(code, meterkat.WATCH_LIMIT_EXIT)
            self.assertEqual(json.loads(text)["account"], "two@example.com")

    def test_watch_with_an_unknown_account_is_not_safe(self):
        code, text = self.run_command("watch", "--provider", "openai", "--account", "nobody", "--once")
        self.assertEqual(code, meterkat.WATCH_NO_READING_EXIT)
        self.assertIn("no account matching", text)
        self.assertEqual(self.run_command("watch", "--provider", "openai,claude", "--account", "one")[0], 2)
        for unclear in ("example.com", ""):
            self.assertEqual(self.run_command("watch", "--provider", "openai", "--account", unclear, "--once")[0], 2)

    def test_each_watch_reads_its_own_history(self):
        history = meterkat.history_payload(self.poller.history, self.snapshot, recent_minutes=10)
        for name, percent in (("one", 35.0), ("two", 97.0)):
            _, own, _ = meterkat.watch_accounts(self.snapshot, history, "openai", name)
            self.assertEqual([s["points"][-1][1] for s in own["series"] if s["provider"] == "openai"], [percent])

    def test_reset_reads_the_chosen_account(self):
        # Stops at the first request: nothing here may get as far as using a reset.
        with mock.patch.object(meterkat, "_reset_one", return_value=0) as reset, \
                mock.patch.object(meterkat, "CONFIG_DIR", self.home), \
                mock.patch.object(meterkat, "AGENT_ENV", ()), \
                mock.patch.object(meterkat.sys, "stdin", mock.Mock(isatty=lambda: True)):
            for name, folder in ((None, None), ("two", os.path.join(self.home, ".codex_2"))):
                out = io.StringIO()
                out.isatty = lambda: True
                with contextlib.redirect_stdout(out):
                    meterkat.cmd_reset(argparse.Namespace(account=name), {})
                reset.assert_called_with(folder)
            reset.reset_mock()
            with contextlib.redirect_stdout(out), contextlib.redirect_stderr(io.StringIO()):
                self.assertEqual(meterkat.cmd_reset(argparse.Namespace(account="example.com"), {}), 1)
            reset.assert_not_called()


if __name__ == "__main__":
    unittest.main()
