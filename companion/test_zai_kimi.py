"""Z.ai and Kimi Code parsers, on fake responses in the shapes other trackers read (see meterkat.py)."""
import json
import math
import time
import os
import tempfile
import unittest
from unittest import mock

import meterkat


def ms_from_now(seconds):
    return int((time.time() + seconds) * 1000)


def iso_from_now(seconds):
    return time.strftime("%Y-%m-%dT%H:%M:%SZ", time.gmtime(time.time() + seconds))


def by_id(windows):
    return {w["id"]: w for w in windows}


class ZaiTests(unittest.TestCase):
    def test_credit_windows_five_hour_and_weekly(self):
        payload = {"code": 200, "success": True, "data": {"level": "pro", "limits": [
            {"type": "CREDIT_LIMIT", "unit": 6, "number": 1, "usage": 60000, "currentValue": 15000,
             "remaining": 45000, "percentage": 25, "nextResetTime": 1790000000000},
            {"type": "CREDIT_LIMIT", "unit": 3, "number": 5, "usage": 12000, "currentValue": 3000,
             "remaining": 9000, "percentage": 25, "nextResetTime": 1789000000000},
            {"type": "TIME_LIMIT", "unit": 5, "number": 1, "usage": 1000, "currentValue": 280,
             "remaining": 720, "percentage": 28, "nextResetTime": 1772615765983},
        ]}}
        windows, details, plan = meterkat.parse_zai(payload)
        self.assertEqual(plan, "pro")
        w = by_id(windows)
        self.assertEqual(set(w), {"weekly", "five_hour", "monthly"})
        self.assertEqual((w["weekly"]["kind"], w["weekly"]["percent"], w["weekly"]["windowSeconds"]),
                         ("weekly", 25.0, 604800))
        self.assertEqual((w["five_hour"]["kind"], w["five_hour"]["windowSeconds"]), ("session", 18000))
        self.assertEqual(w["five_hour"]["resetsAt"], meterkat.normalize_time(1789000000000))
        self.assertEqual((w["monthly"]["label"], w["monthly"]["kind"], w["monthly"]["percent"]),
                         ("MCP tool calls", "monthly", 28.0))
        details = dict(details)
        self.assertEqual(details["Weekly credits"], "15,000 of 60,000 used")
        self.assertEqual(details["5-hour credits"], "3,000 of 12,000 used")
        self.assertEqual(details["MCP tool calls"], "280 of 1000 used")

    def test_percentage_only_tokens_and_weekly_kept(self):
        # Older responses: the 5-hour entry carries only `percentage`, the weekly one has counts.
        payload = {"data": {"level": "lite", "limits": [
            {"type": "TOKENS_LIMIT", "unit": 3, "number": 5, "percentage": 1, "nextResetTime": 1771073738808},
            {"type": "TOKENS_LIMIT", "unit": 6, "usage": 500000, "currentValue": 120000, "percentage": 24,
             "nextResetTime": 1744137600000},
        ]}}
        windows, _, _ = meterkat.parse_zai(payload)
        w = by_id(windows)
        self.assertEqual(w["five_hour"]["percent"], 1.0)
        self.assertEqual(w["weekly"]["percent"], 24.0)

    def test_unknown_unit_never_classed_by_reset(self):
        payload = {"limits": [
            {"type": "TOKENS_LIMIT", "percentage": 10, "nextResetTime": ms_from_now(5 * 86400)},
            {"type": "CREDIT_LIMIT", "percentage": 20, "nextResetTime": ms_from_now(2 * 3600)},
            {"type": "CREDIT_LIMIT", "unit": 9, "percentage": 30, "nextResetTime": ms_from_now(25 * 86400)},
        ]}
        windows, _, _ = meterkat.parse_zai(payload)
        self.assertEqual([(w["id"], w["kind"], w["windowSeconds"]) for w in windows],
                         [("five_hour", "session", 18000), ("zai_credit_limit", "model", None),
                          ("zai_credit_limit_credit_limit", "model", None)])
        self.assertEqual(windows[1]["label"], "Credits")

    def test_unusual_explicit_length_is_a_model_window(self):
        payload = {"limits": [{"type": "CREDIT_LIMIT", "unit": 3, "number": 24, "percentage": 5}]}
        windows, _, _ = meterkat.parse_zai(payload)
        self.assertEqual((windows[0]["id"], windows[0]["kind"], windows[0]["windowSeconds"]),
                         ("zai_credit_limit", "model", 86400))

    def test_second_entry_for_same_window_kept(self):
        payload = {"limits": [
            {"type": "TOKENS_LIMIT", "unit": 3, "number": 5, "percentage": 10},
            {"type": "CREDIT_LIMIT", "unit": 3, "number": 5, "percentage": 40},
        ]}
        windows, _, _ = meterkat.parse_zai(payload)
        self.assertEqual([w["id"] for w in windows], ["five_hour", "five_hour_credit_limit"])
        self.assertEqual([w["label"] for w in windows], ["5-hour", "5-hour (credits)"])

    def test_time_limit_is_always_monthly_whatever_the_order(self):
        payload = {"limits": [
            {"type": "CREDIT_LIMIT", "unit": 5, "number": 1, "percentage": 50, "nextResetTime": 1790000000000},
            {"type": "TIME_LIMIT", "unit": 3, "number": 5, "usage": 100, "currentValue": 10,
             "nextResetTime": 1790000000000},
        ]}
        windows, details, _ = meterkat.parse_zai(payload)
        self.assertEqual([w["id"] for w in windows], ["monthly_credits", "monthly"])
        w = by_id(windows)
        self.assertEqual(w["monthly"]["label"], "MCP tool calls")
        self.assertGreaterEqual(w["monthly"]["windowSeconds"], 28 * 86400)
        self.assertEqual(dict(details)["MCP tool calls"], "10 of 100 used")

    def test_non_finite_numbers_never_reach_the_json(self):
        payload = {"limits": [
            {"type": "CREDIT_LIMIT", "unit": float("inf"), "number": float("nan"), "percentage": float("inf")},
            {"type": "CREDIT_LIMIT", "unit": 6, "number": 1e12, "usage": float("inf"), "currentValue": 5,
             "percentage": -20},
            {"type": "TOKENS_LIMIT", "unit": 3, "number": 5, "usage": 100, "currentValue": float("nan"),
             "percentage": 10},
        ]}
        windows, details, _ = meterkat.parse_zai(payload)
        json.dumps({"windows": windows, "details": details}, allow_nan=False)
        for window in windows:
            self.assertTrue(0 <= window["percent"] <= 100)
            self.assertLessEqual(window["windowSeconds"] or 0, 366 * 86400)

    def test_no_limits_is_none(self):
        self.assertIsNone(meterkat.parse_zai({"code": 200, "data": {}}))
        self.assertIsNone(meterkat.parse_zai({"limits": [{"type": "TOKENS_LIMIT"}]}))

    def test_result_is_marked_untested(self):
        result = meterkat.provider_result("zai", "Z.ai GLM", status="error", error="x")
        self.assertIs(result["untested"], True)
        self.assertNotIn("untested", meterkat.provider_result("claude", "Claude"))


class MakeWindowTests(unittest.TestCase):
    def test_percent_and_length_are_clamped(self):
        cases = ((float("nan"), 0.0), (float("inf"), 100.0), (-5, 0.0), (140, 100.0), (None, 0.0), (42.04, 42.0))
        for value, expected in cases:
            self.assertEqual(meterkat.make_window("w", "weekly", "W", value, None, 1)["percent"], expected)
        for value, expected in ((float("inf"), None), (0, None), (-1, None), (10 ** 10, 366 * 86400), (3600.7, 3600)):
            self.assertEqual(meterkat.make_window("w", "weekly", "W", 1, None, value)["windowSeconds"], expected)


class KimiPlanAndCredentialsTests(unittest.TestCase):
    def test_membership_level_is_the_plan_name(self):
        for level, name in (("LEVEL_INTERMEDIATE", "Intermediate"), ("Pro", "Pro"), ("LEVEL_BASIC", "Basic")):
            self.assertEqual(meterkat.kimi_plan_name({"user": {"membership": {"level": level}}}), name)
        for payload in ({}, [], {"user": None}, {"user": {"membership": {"level": 3}}},
                        {"user": {"membership": {"level": "  "}}}, {"plan": "x"}):
            self.assertIsNone(meterkat.kimi_plan_name(payload))

    def fetch(self, payload):
        with mock.patch.object(meterkat, "read_kimi_token", return_value="fake-token"), \
                mock.patch.object(meterkat, "http_get_json", return_value=payload):
            return meterkat.fetch_kimi()

    def test_fetch_sets_plan_name_only_when_present(self):
        usages = {"limit_5h": {"used_ratio": 0.25, "reset_time": "2026-12-20T00:00:00Z"}}
        with_level = self.fetch({"usages": usages, "user": {"membership": {"level": "LEVEL_INTERMEDIATE"}}})
        self.assertEqual((with_level["plan"], with_level["planName"]), ("Kimi Code", "Intermediate"))
        without = self.fetch({"usages": usages})
        self.assertNotIn("planName", without)
        self.assertEqual(without["plan"], "Kimi Code")

    def test_credentials_read_from_kimi_code_folder_too_and_the_newer_file_wins(self):
        with tempfile.TemporaryDirectory() as home:
            def write(folder, token, mtime):
                path = os.path.join(home, folder, "credentials")
                os.makedirs(path, exist_ok=True)
                path = os.path.join(path, "kimi-code.json")
                with open(path, "w") as f:
                    json.dump({"access_token": token}, f)
                os.utime(path, (mtime, mtime))
            env = {"HOME": home, "USERPROFILE": home}
            with mock.patch.dict(os.environ, env), mock.patch.dict(os.environ, {"KIMI_SHARE_DIR": ""}):
                self.assertIsNone(meterkat.read_kimi_token())
                self.assertEqual(meterkat._detect_kimi()[0], None)
                write(".kimi-code", "fake-new", 2000000000)
                self.assertEqual(meterkat.read_kimi_token(), "fake-new")
                self.assertIn(".kimi-code", meterkat._detect_kimi()[0])
                write(".kimi", "fake-old", 1900000000)
                self.assertEqual(meterkat.read_kimi_token(), "fake-new")  # the newer file wins
                self.assertIn(".kimi-code", meterkat._detect_kimi()[0])
                write(".kimi", "fake-newest", 2100000000)
                self.assertEqual(meterkat.read_kimi_token(), "fake-newest")
                self.assertNotIn(".kimi-code", meterkat._detect_kimi()[0])
                write(".kimi", "  ", 2200000000)  # the newest file has no token: signed out, no stale fallback
                self.assertIsNone(meterkat.read_kimi_token())
                self.assertIsNone(meterkat._detect_kimi()[0])
                write(".kimi-code", "fake-signed-in-again", 2300000000)
                self.assertEqual(meterkat.read_kimi_token(), "fake-signed-in-again")

    def test_kimi_share_dir_is_the_only_place_read_when_set(self):
        with tempfile.TemporaryDirectory() as home:
            folder = os.path.join(home, ".kimi-code", "credentials")
            os.makedirs(folder)
            with open(os.path.join(folder, "kimi-code.json"), "w") as f:
                json.dump({"access_token": "fake-default"}, f)
            custom = os.path.join(home, "custom")
            with mock.patch.dict(os.environ, {"HOME": home, "USERPROFILE": home, "KIMI_SHARE_DIR": custom}):
                self.assertIsNone(meterkat.read_kimi_token())
                self.assertIsNone(meterkat._detect_kimi()[0])
                os.makedirs(os.path.join(custom, "credentials"))
                with open(os.path.join(custom, "credentials", "kimi-code.json"), "w") as f:
                    json.dump({"access_token": "fake-custom"}, f)
                self.assertEqual(meterkat.read_kimi_token(), "fake-custom")
                self.assertEqual(meterkat.kimi_credential_paths(),
                                 [os.path.join(custom, "credentials", "kimi-code.json")])


class KimiTests(unittest.TestCase):
    def test_new_ratio_pools_monthly_without_weekly(self):
        payload = {"usages": {
            "limit_5h": {"used_ratio": 0.25, "reset_time": iso_from_now(3 * 3600)},
            "limit_month_total": {"used_ratio": 0.4, "reset_time": "2026-12-20T00:00:00Z"},
            "limit_month_code": {"used_ratio": 0.3, "reset_time": "2026-12-20T00:00:00Z"},
        }}
        w = by_id(meterkat.parse_kimi(payload))
        self.assertEqual(set(w), {"five_hour", "monthly"})
        self.assertEqual((w["five_hour"]["kind"], w["five_hour"]["percent"]), ("session", 25.0))
        self.assertEqual((w["monthly"]["kind"], w["monthly"]["label"], w["monthly"]["percent"]),
                         ("monthly", "Monthly", 40.0))
        self.assertEqual(w["monthly"]["resetsAt"], "2026-12-20T00:00:00Z")
        self.assertEqual(w["monthly"]["windowSeconds"], 30 * 86400)

    def test_ratio_pools_with_weekly(self):
        payload = {"usages": {"limit_5h": {"used_ratio": 1.2}, "limit_7d": {"used_ratio": 0.5}}}
        w = by_id(meterkat.parse_kimi(payload))
        self.assertEqual(w["five_hour"]["percent"], 100.0)
        self.assertEqual((w["weekly"]["kind"], w["weekly"]["percent"]), ("weekly", 50.0))

    def test_older_count_shape_still_weekly_and_five_hour(self):
        payload = {
            "usage": {"limit": "2048", "used": "214", "remaining": "1834", "resetTime": iso_from_now(4 * 86400)},
            "limits": [{"window": {"duration": 300, "timeUnit": "TIME_UNIT_MINUTE"},
                        "detail": {"limit": "200", "used": "50", "remaining": "150",
                                   "resetTime": "2026-01-06T13:33:02.717479433Z"}}],
        }
        w = by_id(meterkat.parse_kimi(payload))
        self.assertEqual(set(w), {"weekly", "five_hour"})
        self.assertEqual(w["weekly"]["percent"], round(214 / 2048 * 100, 1))
        self.assertEqual(w["five_hour"]["percent"], 25.0)
        self.assertEqual(w["five_hour"]["resetsAt"], "2026-01-06T13:33:02Z")

    def test_named_monthly_usage(self):
        payload = {"usage": {"name": "Monthly quota", "limit": 100, "remaining": 60}}
        w = by_id(meterkat.parse_kimi(payload))
        self.assertEqual((w["monthly"]["label"], w["monthly"]["percent"]), ("Monthly quota", 40.0))

    def test_unnamed_usage_is_always_weekly(self):
        for seconds in (3 * 3600, 6 * 86400, 20 * 86400):
            payload = {"usage": {"limit": 100, "used": 10, "resetTime": iso_from_now(seconds)}}
            self.assertEqual([w["id"] for w in meterkat.parse_kimi(payload)], ["weekly"])
        self.assertEqual([w["id"] for w in meterkat.parse_kimi({"usage": {"limit": 100, "used": 10}})], ["weekly"])

    def test_limits_keep_mains_five_hour_cutoff(self):
        # Up to exactly 5 hours is five_hour; 6 hours is a model window.
        payload = {"limits": [
            {"window": {"duration": 6, "timeUnit": "TIME_UNIT_HOUR"}, "detail": {"limit": 10, "used": 1}},
            {"window": {"duration": 5, "timeUnit": "TIME_UNIT_HOUR"}, "detail": {"limit": 10, "used": 2}},
            {"detail": {"limit": 10, "used": 3, "resetTime": iso_from_now(20 * 86400)}},
        ]}
        w = by_id(meterkat.parse_kimi(payload))
        self.assertEqual(set(w), {"kimi_usage", "five_hour"})
        self.assertEqual((w["kimi_usage"]["kind"], w["kimi_usage"]["label"]), ("model", "Usage"))
        self.assertEqual((w["five_hour"]["kind"], w["five_hour"]["percent"]), ("session", 20.0))

    def test_long_limits_entries_keep_their_old_id(self):
        payload = {"limits": [
            {"name": "Daily", "window": {"duration": 1, "timeUnit": "TIME_UNIT_DAY"},
             "detail": {"limit": 10, "used": 5}},
            {"window": {"duration": 7, "timeUnit": "TIME_UNIT_DAY"}, "detail": {"limit": 10, "used": 2}},
            {"window": {"duration": 300, "timeUnit": "TIME_UNIT_MINUTE"}, "detail": {"limit": 10, "used": 1}},
        ]}
        w = by_id(meterkat.parse_kimi(payload))
        self.assertEqual(set(w), {"kimi_daily", "kimi_usage", "five_hour"})
        self.assertEqual((w["kimi_daily"]["kind"], w["kimi_daily"]["windowSeconds"]), ("model", 86400))
        self.assertEqual(w["kimi_usage"]["kind"], "model")
        self.assertEqual(w["five_hour"]["kind"], "session")

    def test_non_finite_durations_and_ratios(self):
        payload = {"usages": {"limit_5h": {"used_ratio": float("inf")}, "limit_7d": {"used_ratio": float("nan")}},
                   "limits": [{"name": "Huge", "window": {"duration": float("inf"), "timeUnit": "TIME_UNIT_DAY"},
                               "detail": {"limit": 10, "used": 1}},
                              {"name": "Long", "window": {"duration": 1e9, "timeUnit": "TIME_UNIT_DAY"},
                               "detail": {"limit": 10, "used": 1}}]}
        windows = meterkat.parse_kimi(payload)
        json.dumps(windows, allow_nan=False)
        w = by_id(windows)
        self.assertNotIn("weekly", w)
        self.assertEqual(w["kimi_long"]["windowSeconds"], 366 * 86400)
        self.assertTrue(all(math.isfinite(x["percent"]) for x in windows))

    def test_nothing_readable_is_none(self):
        self.assertIsNone(meterkat.parse_kimi({"usages": {"limit_5h": {}}}))
        self.assertIsNone(meterkat.parse_kimi([]))


if __name__ == "__main__":
    unittest.main()
