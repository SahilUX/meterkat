import base64
import os
import sqlite3
import tempfile
import unittest
from unittest import mock

import meterkat

SEALED = "cursor-safe-storage:v1:" + base64.b64encode(b"fake-sealed-bytes").decode()


def make_db(folder, token):
    path = os.path.join(folder, "state.vscdb")
    conn = sqlite3.connect(path)
    conn.execute("CREATE TABLE ItemTable (key TEXT PRIMARY KEY, value BLOB)")
    conn.executemany("INSERT INTO ItemTable VALUES (?, ?)", [
        ("cursorAuth/accessToken", token),
        ("cursorAuth/cachedEmail", "fake@example.com"),
        ("cursorAuth/stripeMembershipType", "pro"),
    ])
    conn.commit()
    conn.close()
    return path


class CursorSealedTokenTests(unittest.TestCase):
    def fetch(self, token):
        with tempfile.TemporaryDirectory() as folder:
            path = make_db(folder, token)
            with mock.patch.object(meterkat, "cursor_state_db", return_value=path), \
                    mock.patch.object(meterkat, "http_get_json") as http:
                return meterkat.fetch_cursor(), http, meterkat._detect_cursor()

    def test_sealed_token_reports_error_without_http(self):
        for token in (SEALED, "cursor-safe-storage:v2:" + "QUJD"):
            result, http, _ = self.fetch(token)
            self.assertEqual(result["status"], "error")
            self.assertEqual(result["error"], meterkat.CURSOR_SEALED)
            self.assertEqual(result["error"], "Cursor stores its login encrypted; Meterkat can't read it yet.")
            self.assertEqual(result["plan"], "pro")
            self.assertEqual(result["account"], "fake@example.com")
            http.assert_not_called()

    def test_detect_says_unreadable(self):
        _, _, detected = self.fetch(SEALED)
        self.assertEqual(detected, (None, meterkat.CURSOR_SEALED))

    def test_plain_token_still_goes_through_jwt_path(self):
        result, http, detected = self.fetch("not-a-jwt")
        self.assertEqual(result["error"], "Unrecognised Cursor session token — sign in to Cursor again.")
        http.assert_not_called()
        self.assertEqual(detected, ("Cursor app", None))


class CursorUnsupportedPlanTests(unittest.TestCase):
    def test_unrecognised_usage_says_plans_unsupported(self):
        claims = base64.urlsafe_b64encode(b'{"sub": "auth0|user_fake", "exp": 4102444800}').decode().rstrip("=")
        token = "e30." + claims + ".sig"
        # Today's plans return dollar pools or a weekly pool, not {model: {numRequests, ...}}.
        pools = {"cursorModels": {"usedCents": 120, "limitCents": 2000}, "otherModels": {"usedCents": 0}}
        result, logged = self.fetch(token, pools)
        self.assertEqual(result["status"], "error")
        self.assertEqual(result["error"], meterkat.CURSOR_UNSUPPORTED)
        self.assertEqual(result["account"], "fake@example.com")
        self.assertTrue(result["untested"])
        logged.assert_called()

    def test_request_count_plan_still_parses(self):
        claims = base64.urlsafe_b64encode(b'{"sub": "auth0|user_fake", "exp": 4102444800}').decode().rstrip("=")
        token = "e30." + claims + ".sig"
        counts = {"gpt-4": {"numRequests": 120, "maxRequestUsage": 500}}
        result, logged = self.fetch(token, counts)
        self.assertEqual(result["status"], "ok")
        self.assertTrue(result["windows"])
        logged.assert_not_called()

    def fetch(self, token, usage):
        def http(url, *_, **__):  # the dashboard calls fail over to the legacy usage call
            return usage if url.startswith(meterkat.CURSOR_USAGE_URL + "?") else {}
        with tempfile.TemporaryDirectory() as folder:
            path = make_db(folder, token)
            with mock.patch.object(meterkat, "cursor_state_db", return_value=path), \
                    mock.patch.object(meterkat, "http_get_json", side_effect=http), \
                    mock.patch.object(meterkat, "log_shape_once") as logged:
                return meterkat.fetch_cursor(), logged


FAKE_TOKEN = "e30." + base64.urlsafe_b64encode(
    b'{"sub": "auth0|user_fake", "exp": 4102444800}').decode().rstrip("=") + ".sig"


class CursorCurrentPlanTests(unittest.TestCase):
    """Fake responses in the shapes other trackers read (see the Cursor section in meterkat.py)."""

    def fetch(self, responses):
        calls = []

        def http(url, headers, *_, **__):
            calls.append(url)
            for suffix, response in responses.items():
                if url.endswith(suffix):
                    if isinstance(response, Exception):
                        raise response
                    return response
            raise meterkat.ProviderError("HTTP 404 from fake", http_code=404)
        with tempfile.TemporaryDirectory() as folder:
            path = make_db(folder, FAKE_TOKEN)
            with mock.patch.object(meterkat, "cursor_state_db", return_value=path), \
                    mock.patch.object(meterkat, "http_get_json", side_effect=http), \
                    mock.patch.object(meterkat, "log_shape_once") as logged:
                return meterkat.fetch_cursor(), calls, logged

    def windows(self, result):
        return {w["id"]: w for w in result["windows"]}

    def test_legacy_dollar_pools_are_two_monthly_windows(self):
        usage = {"billingCycleStart": "1764547200000", "billingCycleEnd": "1767225600000",
                 "planUsage": {"autoPercentUsed": 12.5, "apiPercentUsed": 40.0, "totalPercentUsed": 20.0,
                               "includedSpend": 1000, "limit": 2000, "remaining": 1000},
                 "spendLimitUsage": {"individualUsed": 250, "individualLimit": 5000}}
        info = {"planInfo": {"planName": "Pro", "includedUsagePeriod": "INCLUDED_USAGE_PERIOD_MONTHLY"}}
        result, _, logged = self.fetch({"GetCurrentPeriodUsage": usage, "GetPlanInfo": info,
                                        "GetSandUsageStatus": {"hasNonZeroIncludedLimit": False}})
        self.assertEqual(result["status"], "ok")
        self.assertEqual(result["planName"], "Pro")
        self.assertEqual(result["plan"], "pro")
        self.assertTrue(result["untested"])
        w = self.windows(result)
        self.assertEqual(set(w), {"monthly_cursor_models", "monthly_other_models"})
        self.assertEqual(w["monthly_cursor_models"]["label"], "Cursor models")
        self.assertEqual(w["monthly_cursor_models"]["kind"], "monthly")
        self.assertEqual(w["monthly_cursor_models"]["percent"], 12.5)
        self.assertEqual(w["monthly_other_models"]["label"], "Other models")
        self.assertEqual(w["monthly_other_models"]["percent"], 40.0)
        self.assertEqual(w["monthly_other_models"]["resetsAt"], "2026-01-01T00:00:00Z")
        self.assertEqual(w["monthly_other_models"]["windowSeconds"], 31 * 86400)
        details = {d["label"]: d["value"] for d in result["details"]}
        self.assertEqual(details["Included usage"], "$10.00 of $20.00")
        self.assertEqual(details["On-demand"], "$2.50 of $50.00")
        logged.assert_not_called()

    def test_x_subscription_weekly_pool_shared_with_grok(self):
        usage = {"billingCycleStart": "1764547200000", "billingCycleEnd": "1767225600000",
                 "planUsage": {"totalPercentUsed": 0.0}}
        info = {"isMerged": True, "planInfo": {"planName": "The Plus Subscription", "includedUsagePeriod": 2}}
        sand = {"usagePercent": 37.5, "nextResetTimestampUtc": "2026-12-08T09:00:00.000Z", "isUnified": True,
                "hasNonZeroIncludedLimit": True}
        result, _, _ = self.fetch({"GetCurrentPeriodUsage": usage, "GetPlanInfo": info,
                                   "GetSandUsageStatus": sand})
        self.assertEqual(result["status"], "ok")
        self.assertEqual(result["planName"], "The Plus Subscription")
        self.assertEqual(len(result["windows"]), 1)
        weekly = result["windows"][0]
        self.assertEqual((weekly["id"], weekly["kind"], weekly["percent"]), ("weekly", "weekly", 37.5))
        self.assertEqual(weekly["resetsAt"], "2026-12-08T09:00:00Z")
        self.assertEqual(weekly["windowSeconds"], 604800)

    def test_weekly_plan_without_sand_uses_total(self):
        usage = {"planUsage": {"totalPercentUsed": 61.0}}
        info = {"planInfo": {"includedUsagePeriod": "WEEKLY", "includedUsageResetsAt": "1765184400000"}}
        result, _, _ = self.fetch({"GetCurrentPeriodUsage": usage, "GetPlanInfo": info})
        w = self.windows(result)
        self.assertEqual(list(w), ["weekly"])
        self.assertEqual(w["weekly"]["percent"], 61.0)
        self.assertEqual(w["weekly"]["resetsAt"], "2025-12-08T09:00:00Z")

    def test_separate_grok_pool_is_not_cursors(self):
        usage = {"planUsage": {"autoPercentUsed": 5.0, "apiPercentUsed": 6.0}}
        sand = {"usagePercent": 90.0, "isUnified": False}
        result, _, _ = self.fetch({"GetCurrentPeriodUsage": usage, "GetSandUsageStatus": sand})
        self.assertEqual(set(self.windows(result)), {"monthly_cursor_models", "monthly_other_models"})

    def test_usage_summary_fallback(self):
        summary = {"billingCycleStart": "2025-12-01T00:00:00.000Z", "billingCycleEnd": "2026-01-01T00:00:00.000Z",
                   "membershipType": "pro",
                   "individualUsage": {"plan": {"enabled": True, "used": 1500, "limit": 2000,
                                                "autoPercentUsed": 30.0, "apiPercentUsed": 75.0},
                                       "onDemand": {"enabled": True, "used": 0, "limit": None}}}
        result, calls, _ = self.fetch({"GetCurrentPeriodUsage": {"code": "unauthenticated"},
                                       "usage-summary": summary})
        self.assertTrue(any(url.endswith("usage-summary") for url in calls))
        w = self.windows(result)
        self.assertEqual(w["monthly_cursor_models"]["percent"], 30.0)
        self.assertEqual(w["monthly_other_models"]["percent"], 75.0)
        details = {d["label"]: d["value"] for d in result["details"]}
        self.assertEqual(details["Included usage"], "$15.00 of $20.00")
        self.assertEqual(details["On-demand"], "$0.00")

    def test_total_only_pool_is_included_usage(self):
        usage = {"planUsage": {"limit": 2000, "remaining": 500}}
        result, _, _ = self.fetch({"GetCurrentPeriodUsage": usage})
        w = self.windows(result)
        self.assertEqual(list(w), ["monthly"])
        self.assertEqual(w["monthly"]["label"], "Included usage")
        self.assertEqual(w["monthly"]["percent"], 75.0)

    def test_falls_back_to_request_counts(self):
        legacy = {"gpt-4": {"numRequests": 50, "maxRequestUsage": 500}, "startOfMonth": "2025-12-01T00:00:00Z"}
        result, calls, logged = self.fetch({"?user=user_fake": legacy, "GetPlanInfo": {"planInfo": {}}})
        self.assertEqual(result["status"], "ok")
        self.assertEqual(result["windows"][0]["label"], "Included requests")
        self.assertEqual(result["windows"][0]["percent"], 10.0)
        logged.assert_not_called()

    def test_unknown_shapes_log_and_say_unsupported(self):
        result, _, logged = self.fetch({"GetCurrentPeriodUsage": {"somethingNew": {}}, "?user=user_fake": {}})
        self.assertEqual(result["error"], meterkat.CURSOR_UNSUPPORTED)
        logged.assert_called()


if __name__ == "__main__":
    unittest.main()
