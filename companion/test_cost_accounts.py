import json
import os
import tempfile
import unittest
from unittest import mock

import api_cost
import meterkat
from test_api_cost import NOW, write_rows

ONE, TWO = api_cost.account_key("openai", "space-1", "user-1"), api_cost.account_key("openai", "space-2", "user-2")
RESETS = {ONE: int(NOW) + 1000, TWO: int(NOW) + 90000}


def meta(number):
    return {"type": "session_meta", "payload": {"id": "s", "creator_account_id": "space-%d" % number,
                                                "creator_user_id": "user-%d" % number}}


def used(total, reset=None, stamp="2026-09-30T12:00:00Z"):
    limits = {"primary": {"window_minutes": 300, "resets_at": int(NOW)},
              "secondary": {"window_minutes": 10080, "resets_at": reset}} if reset else None
    return {"type": "event_msg", "timestamp": stamp, "payload": {
        "type": "token_count", "rate_limits": limits, "info": {"total_token_usage": {"output_tokens": total}}}}


MODEL = {"type": "turn_context", "payload": {"model": "gpt-6-sol"}}


class CostAccountTests(unittest.TestCase):
    def setUp(self):
        temp = tempfile.TemporaryDirectory()
        self.addCleanup(temp.cleanup)
        self.root = os.path.realpath(temp.name)
        self.ledger = os.path.join(self.root, "costs.json")
        self.caches = {}
        self.accounts = [self.account(ONE, ".codex"), self.account(TWO, ".codex_2")]
        self.sessions = os.path.join(self.root, ".codex", "sessions")
        os.makedirs(self.sessions)
        os.mkdir(os.path.join(self.root, ".codex_2"))
        # A link needs a privilege on Windows, so there both accounts just name the same folder.
        try:
            os.symlink(self.sessions, os.path.join(self.root, ".codex_2", "sessions"), target_is_directory=True)
        except OSError:
            self.accounts[1]["homes"].append(os.path.join(self.root, ".codex"))

    def account(self, key, *homes):
        return {"key": key, "homes": [os.path.join(self.root, h) for h in homes], "reset": RESETS.get(key)}

    def write(self, name, *rows):
        write_rows(self.sessions, name, [MODEL, *rows])

    def scan(self, accounts=None, now=NOW, **kwargs):
        kwargs.setdefault("claude_root", os.path.join(self.root, "none"))
        return api_cost.estimates(now, codex_root=self.sessions, ledger_path=self.ledger, caches=self.caches,
                                  accounts={"openai": self.accounts if accounts is None else accounts}, **kwargs)

    def tokens(self, result, *keys):
        found = []
        for key in keys or (ONE, TWO):
            cost = result["openai#" + key]
            counts = {p["tokens"] for p in cost["periods"].values()} if cost else {0}
            self.assertEqual(len(counts), 1, "every period has the same use")
            found.append(counts.pop())
        return tuple(found)

    def test_the_key_is_that_of_the_sign_in(self):
        self.assertIs(meterkat.account_key, api_cost.account_key)

    def test_creator_only(self):
        self.write("a.jsonl", meta(1), used(100))
        self.write("b.jsonl", meta(2), used(30))
        result = self.scan()
        self.assertEqual(self.tokens(result), (100, 30))
        self.assertEqual(result["openai"], result["openai#" + ONE])

    def test_the_reset_beats_the_creator(self):
        self.write("a.jsonl", meta(2), used(100, RESETS[ONE] + 6))
        self.assertEqual(self.tokens(self.scan()), (100, 0))

    def test_a_reset_that_fits_no_account_or_both_leaves_the_creator(self):
        self.write("a.jsonl", meta(2), used(100, RESETS[ONE] + 600))
        self.assertEqual(self.tokens(self.scan()), (0, 100))
        self.write("a.jsonl", meta(2), used(100, RESETS[ONE]))
        os.remove(self.ledger)
        self.accounts[1]["reset"] = RESETS[ONE] + 3
        self.assertEqual(self.tokens(self.scan()), (0, 100))

    def test_a_session_moved_midway_is_split(self):
        self.write("a.jsonl", meta(1), used(100, RESETS[ONE]), used(140, RESETS[TWO]), used(145, RESETS[ONE]))
        self.assertEqual(self.tokens(self.scan()), (105, 40))

    def test_a_fork_belongs_to_its_own_creator(self):
        self.write("a.jsonl", meta(2), meta(1), used(10))
        self.assertEqual(self.tokens(self.scan()), (0, 10))

    def test_no_evidence_stays_on_the_first_account(self):
        half = {"type": "session_meta", "payload": {"creator_account_id": "space-2"}}
        self.write("a.jsonl", used(100))
        self.write("b.jsonl", half, used(10))
        self.write("c.jsonl", meta(3), used(1))  # an account that isn't signed in here
        self.assertEqual(self.tokens(self.scan()), (111, 0))
        self.assertIsNone(self.scan()["openai#" + TWO])

    def test_totals_add_up_to_the_combined_one(self):
        self.write("a.jsonl", meta(1), used(100, RESETS[TWO]), used(1100), used(1107, RESETS[ONE] + 5000))
        self.write("b.jsonl", meta(2), used(30, stamp="2026-08-01T00:00:00Z"), used(35, stamp="2026-09-20T00:00:00Z"))
        self.write("c.jsonl", used(9, stamp="2026-09-27T00:00:00Z"))
        before = self.scan(accounts=[])["openai"]
        result = self.scan()
        one, two = result["openai#" + ONE], result["openai#" + TWO]
        for name, period in before["periods"].items():
            for field in ("tokens", "input", "output", "priced", "unpriced"):
                self.assertEqual(one["periods"][name][field] + two["periods"][name][field], period[field], name)
            self.assertAlmostEqual(one["periods"][name]["usd"] + two["periods"][name]["usd"], period["usd"], delta=1.5e-4)
        self.assertEqual((one["since"], two["since"]), ("2026-09-27T00:00:00Z", "2026-08-01T00:00:00Z"))

    def test_history_already_saved_is_split(self):
        self.write("a.jsonl", meta(1), used(100))
        self.write("b.jsonl", meta(2), used(30))
        self.write("c.jsonl", meta(1), used(50))
        self.scan(accounts=[])
        with open(self.ledger) as f:
            saved = json.load(f)
        # As a companion before the split left it, with one log deleted since.
        saved["providers"]["openai"] = {k: saved["providers"]["openai"][k] for k in ("days", "estimatedDays")}
        with open(self.ledger, "w") as f:
            json.dump(saved, f)
        os.remove(os.path.join(self.sessions, "c.jsonl"))
        result = self.scan()
        self.assertEqual([result["openai#" + k]["periods"]["all"]["tokens"] for k in (ONE, TWO)], [150, 30])
        with open(self.ledger) as f:
            days = json.load(f)["providers"]["openai"]["days"]
        self.assertEqual(days, saved["providers"]["openai"]["days"], "older companions still read the whole day")

    def test_a_split_outlives_its_logs_and_a_change_of_first_account(self):
        self.write("a.jsonl", meta(1), used(100))
        self.write("b.jsonl", meta(2), used(30))
        self.scan()
        os.remove(os.path.join(self.sessions, "b.jsonl"))
        self.assertEqual(self.scan()["openai#" + TWO]["periods"]["all"]["tokens"], 30)
        swapped = self.scan(accounts=[self.account(TWO, ".codex"), self.account(ONE, ".codex_2")])
        self.assertEqual([swapped["openai#" + k]["periods"]["all"]["tokens"] for k in (ONE, TWO)], [100, 30])

    def test_a_share_that_does_not_fit_its_day_is_not_used(self):
        self.write("a.jsonl", meta(1), used(100))
        self.write("b.jsonl", meta(2), used(30))
        self.scan()
        with open(self.ledger) as f:
            saved = json.load(f)
        for models in saved["providers"]["openai"]["accounts"][TWO].values():
            models["gpt-6-sol"][1] = 500
        with open(self.ledger, "w") as f:
            json.dump(saved, f)
        os.remove(os.path.join(self.sessions, "b.jsonl"))
        result = self.scan()
        self.assertEqual(result["openai"]["periods"]["all"]["tokens"], 130)

    def test_resets_are_remembered(self):
        self.write("a.jsonl", meta(2), used(100, RESETS[ONE]))
        self.scan()
        self.accounts[0]["reset"] = RESETS[ONE] + 7 * 86400
        self.assertEqual(self.tokens(self.scan()), (100, 0))
        self.assertEqual(self.tokens(self.scan()), (100, 0))
        with open(self.ledger) as f:
            saved = f.read()
        self.assertEqual(json.loads(saved)["providers"]["openai"]["resets"][ONE], [RESETS[ONE], RESETS[ONE] + 604800])
        for raw in ("space-", "user-"):
            self.assertNotIn(raw, saved)

    def test_a_separate_codex_folder(self):
        write_rows(os.path.join(self.root, "work", "sessions"), "w.jsonl", [MODEL, used(7), used(9, RESETS[ONE])])
        self.accounts[1]["homes"] = [os.path.join(self.root, "work")]
        self.write("a.jsonl", used(100))
        self.assertEqual(self.tokens(self.scan()), (102, 7))
        # Signed out: its folder isn't another account's.
        self.assertEqual(self.scan(accounts=self.accounts[:1])["openai"]["periods"]["all"]["tokens"], 100)

    def test_a_copied_codex_folder_counts_once(self):
        self.write("a.jsonl", meta(1), used(100))
        write_rows(os.path.join(self.root, "work", "sessions"), "a.jsonl", [MODEL, meta(1), used(100), used(107, RESETS[TWO])])
        self.accounts[1]["homes"] = [os.path.join(self.root, "work")]
        self.assertEqual(self.tokens(self.scan()), (100, 7))

    def test_shares_seen_at_different_times_keep_the_day_total(self):
        three = api_cost.account_key("openai", "space-3", "user-3")
        self.accounts.append(self.account(three, ".codex_2"))
        self.write("b.jsonl", meta(2), used(100))
        self.write("c.jsonl", meta(3), used(30))
        self.scan()
        os.remove(os.path.join(self.sessions, "c.jsonl"))
        self.write("b.jsonl", meta(2), used(100), used(120))
        result = self.scan()
        self.assertEqual([(result["openai#" + k] or {"periods": {"all": {"tokens": 0}}})["periods"]["all"]["tokens"]
                          for k in (ONE, TWO, three)], [10, 120, 0])

    def test_a_day_saved_before_its_model_had_a_price(self):
        self.write("b.jsonl", meta(2), used(30))
        with open(self.ledger, "w") as f:
            json.dump({"version": 1, "providers": {"openai": {"days": {
                "2026-09-30": {"gpt-6-sol": [0, 130, 0, 0, None, 0, 2]}}}}}, f)
        result = self.scan()
        self.assertEqual([result["openai#" + k]["periods"]["all"]["tokens"] for k in (ONE, TWO)], [100, 30])

    def test_a_damaged_split_is_rebuilt(self):
        self.write("a.jsonl", meta(1), used(100))
        self.write("b.jsonl", meta(2), used(30))
        for damage in ({"accounts": None}, {"accounts": {TWO: []}}, {"folders": None}, {"folders": {"x": None}},
                       {"resets": {"x": None}}, {"folders": {"x": {"accounts": 5}}}):
            with self.subTest(damage=damage):
                with open(self.ledger, "w") as f:
                    json.dump({"version": 1, "providers": {"openai": damage}}, f)
                self.assertEqual(self.tokens(self.scan()), (100, 30))

    def test_unchanged_files_are_not_read_again(self):
        self.write("a.jsonl", meta(2), used(100, RESETS[ONE]))
        self.accounts[0]["reset"] = None
        self.assertEqual(self.tokens(self.scan()), (0, 100))
        self.accounts[0]["reset"] = RESETS[ONE]
        with mock.patch.object(api_cost, "file_rows", side_effect=AssertionError):
            self.assertEqual(self.tokens(self.scan()), (100, 0))


class ClaudeCostAccountTests(unittest.TestCase):
    def setUp(self):
        temp = tempfile.TemporaryDirectory()
        self.addCleanup(temp.cleanup)
        self.root = os.path.realpath(temp.name)

    def write(self, home, name, *messages):
        write_rows(os.path.join(self.root, home, "projects"), name, [
            {"type": "assistant", "timestamp": "2026-09-30T00:00:00Z",
             "message": {"id": key, "model": "claude-opus-5-6", "usage": {"output_tokens": n}}} for key, n in messages])

    def scan(self, *accounts):
        result = api_cost.estimates(
            NOW, os.path.join(self.root, "a", "projects"), os.path.join(self.root, "none"),
            ledger_path=os.path.join(self.root, "costs.json"),
            accounts={"claude": [{"key": key, "homes": [os.path.join(self.root, h) for h in homes]}
                                 for key, *homes in accounts]})
        return [(result["claude#" + key] or {}).get("weekTokens") for key, *_ in accounts]

    def test_separate_folders(self):
        self.write("a", "1.jsonl", ("m", 10))
        self.write("b", "2.jsonl", ("n", 5), ("m", 10))  # a copied message counts once
        self.assertEqual(self.scan(("one", "a"), ("two", "b")), [10, 5])

    def test_a_shared_folder_stays_with_the_first_account(self):
        self.write("a", "1.jsonl", ("m", 10))
        self.assertEqual(self.scan(("one", "a"), ("two", "a")), [10, None])
        self.write("b", "2.jsonl", ("n", 5))
        self.assertEqual(self.scan(("one", "a"), ("two", "b"), ("three", "b")), [10, None, None])

    def test_the_first_account_can_be_in_another_folder(self):
        self.write("a", "1.jsonl", ("m", 10))
        self.write("b", "2.jsonl", ("n", 5))
        self.assertEqual(self.scan(("two", "b"), ("one", "a")), [5, 10])

    def test_the_usual_folder_can_change(self):
        self.write("a", "1.jsonl", ("m", 100))
        self.write("b", "2.jsonl", ("n", 5))
        homes = {"one": "a", "two": "b"}
        for base, order in (("a", ("one", "two")), ("b", ("two", "one")), ("a", ("one", "two"))):
            result = api_cost.estimates(
                NOW, os.path.join(self.root, base, "projects"), os.path.join(self.root, "none"),
                ledger_path=os.path.join(self.root, "costs.json"),
                accounts={"claude": [{"key": k, "homes": [os.path.join(self.root, homes[k])]} for k in order]})
            self.assertEqual([result["claude#" + k]["periods"]["all"]["tokens"] for k in ("one", "two")], [100, 5], base)

    def test_a_copied_stats_cache_counts_once(self):
        self.write("a", "1.jsonl", ("m", 10))
        self.write("b", "2.jsonl", ("n", 5))
        for home in "ab":
            with open(os.path.join(self.root, home, "stats-cache.json"), "w") as f:
                json.dump({"dailyModelTokens": [{"date": "2026-07-01", "tokensByModel": {"claude-opus-5-6": 40}}]}, f)
        accounts = [{"key": k, "homes": [os.path.join(self.root, h)]} for k, h in (("one", "a"), ("two", "b"))]
        result = api_cost.estimates(NOW, os.path.join(self.root, "a", "projects"), os.path.join(self.root, "none"),
                                    claude_stats=os.path.join(self.root, "a", "stats-cache.json"),
                                    accounts={"claude": accounts})
        self.assertEqual([result["claude#" + k]["periods"]["all"]["tokens"] for k in ("one", "two")], [50, 5])

    def test_an_older_stats_cache_of_a_further_folder(self):
        self.write("a", "1.jsonl", ("m", 10))
        self.write("b", "2.jsonl", ("n", 5))
        with open(os.path.join(self.root, "b", "stats-cache.json"), "w") as f:
            json.dump({"dailyModelTokens": [{"date": "2026-07-01", "tokensByModel": {"claude-opus-5-6": 40}}]}, f)
        accounts = [{"key": k, "homes": [os.path.join(self.root, h)]} for k, h in (("one", "a"), ("two", "b"))]
        result = api_cost.estimates(NOW, os.path.join(self.root, "a", "projects"), os.path.join(self.root, "none"),
                                    accounts={"claude": accounts})
        self.assertEqual(result["claude#two"]["periods"]["all"]["tokens"], 45)
        self.assertEqual(result["claude#two"]["estimatedThrough"], "2026-07-01T23:59:59Z")
        self.assertNotIn("estimatedThrough", result["claude"])


if __name__ == "__main__":
    unittest.main()
