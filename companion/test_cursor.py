import base64
import json
import os
import sqlite3
import tempfile
import unittest
from unittest import mock

import meterkat

SEALED = "cursor-safe-storage:v1:" + base64.b64encode(b"fake-sealed-bytes").decode()


def reset_cursor_state():
    meterkat._cursor_seen.update(current=False, sand_weekly=False)
    meterkat._shapes_logged.difference_update({k for k in meterkat._shapes_logged if k.startswith("cursor")})


def make_db(folder, token, plan="pro"):
    path = os.path.join(folder, "state.vscdb")
    conn = sqlite3.connect(path)
    conn.execute("CREATE TABLE ItemTable (key TEXT PRIMARY KEY, value BLOB)")
    conn.executemany("INSERT INTO ItemTable VALUES (?, ?)", [
        ("cursorAuth/accessToken", token),
        ("cursorAuth/cachedEmail", "fake@example.com"),
        ("cursorAuth/stripeMembershipType", plan),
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
    def setUp(self):
        reset_cursor_state()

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

    def setUp(self):
        reset_cursor_state()
        self.timeouts = {}
        self.log = mock.patch.object(meterkat, "log").start()
        self.addCleanup(mock.patch.stopall)

    def fetch(self, responses, calls=None, plan="pro"):
        calls = [] if calls is None else calls

        def http(url, headers, *_, timeout=None, **__):
            calls.append(url)
            self.timeouts[url.rsplit("/", 1)[-1]] = timeout
            for suffix, response in responses.items():
                if url.endswith(suffix):
                    if isinstance(response, Exception):
                        raise response
                    return response
            raise meterkat.ProviderError("HTTP 404 from fake", http_code=404)
        with tempfile.TemporaryDirectory() as folder:
            path = make_db(folder, FAKE_TOKEN, plan)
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


    def test_transient_dashboard_error_is_raised_for_last_good(self):
        timeout = meterkat.ProviderError("Timed out after 8s", transient=True)
        busy = meterkat.ProviderError("HTTP 503 from fake", transient=True, http_code=503)
        with self.assertRaises(meterkat.ProviderError) as caught:
            self.fetch({"GetCurrentPeriodUsage": timeout, "usage-summary": busy, "?user=user_fake": {}})
        self.assertIs(caught.exception, timeout)

    def test_rate_limit_is_raised(self):
        limited = meterkat.ProviderError("Rate limited", transient=True, rate_limited=True)
        with self.assertRaises(meterkat.ProviderError) as caught:
            self.fetch({"GetCurrentPeriodUsage": limited, "usage-summary": limited, "?user=user_fake": limited})
        self.assertTrue(caught.exception.rate_limited)

    def test_network_error_on_first_dashboard_call_raises_without_fallback(self):
        meterkat._cursor_seen["current"] = True  # this process has shown a current reading
        down = meterkat.ProviderError("Network error: unreachable", transient=True)
        legacy = {"gpt-4": {"numRequests": 1, "maxRequestUsage": 10}}
        calls = []
        with self.assertRaises(meterkat.ProviderError) as caught:
            self.fetch({"GetCurrentPeriodUsage": down, "?user=user_fake": legacy}, calls)
        self.assertIs(caught.exception, down)
        self.assertEqual(len(calls), 1)  # no other dashboard call, no summary, no request counts
        self.assertEqual(self.timeouts["GetCurrentPeriodUsage"], meterkat.CURSOR_PROBE_TIMEOUT)

    def test_request_count_account_survives_api2_timeout(self):
        # Never shown a current reading: a dashboard timeout falls through to the request counts.
        down = meterkat.ProviderError("Timed out after 8s", transient=True)
        legacy = {"gpt-4": {"numRequests": 50, "maxRequestUsage": 500}}
        result, calls, _ = self.fetch({"GetCurrentPeriodUsage": down, "?user=user_fake": legacy})
        self.assertEqual(result["status"], "ok")
        self.assertEqual(result["windows"][0]["label"], "Included requests")
        self.assertEqual(result["windows"][0]["percent"], 10.0)
        self.assertFalse(any(url.endswith(("GetPlanInfo", "GetSandUsageStatus")) for url in calls))

    SUMMARY = {"billingCycleStart": "2025-12-01T00:00:00.000Z", "billingCycleEnd": "2026-01-01T00:00:00.000Z",
               "individualUsage": {"plan": {"enabled": True, "used": 1500, "limit": 2000,
                                            "autoPercentUsed": 30.0, "apiPercentUsed": 75.0}}}

    def test_dashboard_timeout_on_first_poll_skips_the_summary_for_the_x_subscription(self):
        # An X Subscription account must not get monthly windows from the summary after a restart.
        down = meterkat.ProviderError("Timed out after 8s", transient=True)
        for failure in (down, meterkat.ProviderError("HTTP 503 from fake", transient=True, http_code=503),
                        meterkat.ProviderError("Network error: unreachable", transient=True)):
            reset_cursor_state()
            calls = []
            with self.assertRaises(meterkat.ProviderError) as caught:
                self.fetch({"GetCurrentPeriodUsage": failure, "usage-summary": self.SUMMARY}, calls, plan="x_premium")
            self.assertIs(caught.exception, failure)
            self.assertFalse(any(url.endswith("usage-summary") for url in calls), calls)

    def test_summary_naming_the_x_subscription_is_not_used_after_a_dashboard_timeout(self):
        down = meterkat.ProviderError("Timed out after 8s", transient=True)
        summary = dict(self.SUMMARY, membershipType="super")
        with self.assertRaises(meterkat.ProviderError) as caught:
            self.fetch({"GetCurrentPeriodUsage": down, "usage-summary": summary}, plan=None)
        self.assertIs(caught.exception, down)

    def test_legacy_dollar_pools_survive_a_dashboard_timeout_on_first_poll(self):
        down = meterkat.ProviderError("Timed out after 8s", transient=True)
        for plan in ("pro", "pro_plus", "ultra", "free", "plus", None, "something_new"):
            reset_cursor_state()
            result, calls, _ = self.fetch({"GetCurrentPeriodUsage": down, "usage-summary": self.SUMMARY}, plan=plan)
            self.assertEqual(result["status"], "ok", plan)
            self.assertEqual({w["id"] for w in result["windows"]}, {"monthly_cursor_models", "monthly_other_models"})
            self.assertFalse(any("?user=" in url for url in calls))
            self.assertTrue(meterkat._cursor_seen["current"])

    def test_known_x_subscription_names(self):
        for plan in ("premium", "Super", "x_plus", "X-Ultra", "x_premium", "the_x_subscription"):
            self.assertTrue(meterkat.cursor_known_x_subscription(plan), plan)
        for plan in ("pro", "pro_plus", "ultra", "plus", "free", "free_trial", "enterprise", "", None, 3):
            self.assertFalse(meterkat.cursor_known_x_subscription(plan), plan)

    def test_usage_based_account_keeps_no_plan_through_dashboard_timeouts(self):
        # A no_plan reading never sets `current`, and the poller keeps no last good for it: every poll
        # with a dashboard blip must still read the request counts, as before.
        down = meterkat.ProviderError("Timed out after 8s", transient=True)
        usage_based = {"gpt-4": {"numRequests": 50, "maxRequestUsage": None}}
        for _ in range(2):
            result, _, _ = self.fetch({"GetCurrentPeriodUsage": down, "?user=user_fake": usage_based}, plan="pro")
            self.assertEqual(result["status"], "no_plan")
            self.assertFalse(meterkat._cursor_seen["current"])

    def test_known_x_subscription_never_reaches_request_counts_after_a_dashboard_timeout(self):
        down = meterkat.ProviderError("Timed out after 8s", transient=True)
        counts = {"gpt-4": {"numRequests": 50, "maxRequestUsage": 500}}
        calls = []
        with self.assertRaises(meterkat.ProviderError) as caught:
            self.fetch({"GetCurrentPeriodUsage": down, "?user=user_fake": counts}, calls, plan="x_premium")
        self.assertIs(caught.exception, down)
        self.assertFalse(any("?user=" in url or url.endswith("usage-summary") for url in calls), calls)
        # Known from the summary instead: also raised before the request counts are called.
        calls = []
        summary = dict(self.SUMMARY, membershipType="super")
        with self.assertRaises(meterkat.ProviderError) as caught:
            self.fetch({"GetCurrentPeriodUsage": down, "usage-summary": summary, "?user=user_fake": counts},
                       calls, plan=None)
        self.assertIs(caught.exception, down)
        self.assertFalse(any("?user=" in url for url in calls), calls)

    def test_dashboard_timeout_serves_last_good_through_the_poller(self):
        good, _, _ = self.fetch({"GetCurrentPeriodUsage": {"planUsage": {"totalPercentUsed": 10.0}}})
        poller = meterkat.Poller()
        poller.last_good["cursor"] = (meterkat.time.monotonic(), good)
        down = meterkat.ProviderError("Timed out after 8s", transient=True)
        result = poller._fetch_result("cursor", "Cursor", lambda: self.fetch({"GetCurrentPeriodUsage": down})[0])
        self.assertIs(result, good)
        fresh = meterkat.Poller()
        result = fresh._fetch_result("cursor", "Cursor", lambda: self.fetch({"GetCurrentPeriodUsage": down})[0])
        self.assertEqual((result["status"], result["error"]), ("error", "Timed out after 8s"))

    def test_rejected_request_counts_after_a_dashboard_timeout_serve_last_good(self):
        down = meterkat.ProviderError("Timed out after 8s", transient=True)
        for status in (401, 403):
            reset_cursor_state()
            rejected = meterkat.ProviderError(meterkat.CURSOR_REJECTED, http_code=status)
            with self.assertRaises(meterkat.ProviderError) as caught:
                self.fetch({"GetCurrentPeriodUsage": down, "usage-summary": rejected, "?user=user_fake": rejected})
            self.assertIs(caught.exception, down)
            self.assertTrue(caught.exception.transient)

    def test_rejected_everywhere_without_a_transient_reports_sign_in_rejected(self):
        rejected = meterkat.ProviderError(meterkat.CURSOR_REJECTED, http_code=401)
        with self.assertRaises(meterkat.ProviderError) as caught:
            self.fetch({"GetCurrentPeriodUsage": rejected, "GetPlanInfo": rejected, "GetSandUsageStatus": rejected,
                        "usage-summary": rejected, "?user=user_fake": rejected})
        self.assertIs(caught.exception, rejected)

    def test_refused_dashboard_after_a_sand_weekly_reading_still_tries_summary_and_request_counts(self):
        meterkat._cursor_seen.update(current=True, sand_weekly=True)
        refused = meterkat.ProviderError(meterkat.CURSOR_REJECTED, http_code=401)
        legacy = {"gpt-4": {"numRequests": 1, "maxRequestUsage": 10}}
        calls = []
        result, _, _ = self.fetch({"GetCurrentPeriodUsage": refused, "GetPlanInfo": refused,
                                   "GetSandUsageStatus": refused, "?user=user_fake": legacy}, calls)
        self.assertEqual(result["status"], "ok")
        self.assertTrue(any(url.endswith("usage-summary") for url in calls))
        self.assertTrue(any("?user=user_fake" in url for url in calls))
        # The same with the summary answering: its reading is returned.
        reset_cursor_state()
        meterkat._cursor_seen.update(current=True, sand_weekly=True)
        busy = meterkat.ProviderError("HTTP 503 from fake", transient=True, http_code=503)
        result, _, _ = self.fetch({"GetCurrentPeriodUsage": refused, "GetPlanInfo": refused,
                                   "GetSandUsageStatus": busy, "usage-summary": self.SUMMARY})
        self.assertEqual({w["id"] for w in result["windows"]}, {"monthly_cursor_models", "monthly_other_models"})

    def test_current_reading_sets_the_flag(self):
        self.fetch({"GetCurrentPeriodUsage": {"planUsage": {"autoPercentUsed": 1.0}}})
        self.assertTrue(meterkat._cursor_seen["current"])
        self.assertFalse(meterkat._cursor_seen["sand_weekly"])

    def test_501_on_sand_is_permanent_and_legacy_user_falls_back(self):
        meterkat._cursor_seen.update(current=True, sand_weekly=True)
        missing = meterkat.ProviderError("HTTP 501 from fake", transient=True, http_code=501)
        legacy = {"gpt-4": {"numRequests": 50, "maxRequestUsage": 500}}
        result, _, _ = self.fetch({"GetSandUsageStatus": missing, "?user=user_fake": legacy})
        self.assertEqual(result["status"], "ok")
        self.assertEqual(result["windows"][0]["label"], "Included requests")
        self.assertFalse(meterkat._cursor_seen["sand_weekly"])

    def test_503_on_sand_without_earlier_sand_reading_still_reads(self):
        busy = meterkat.ProviderError("HTTP 503 from fake", transient=True, http_code=503)
        usage = {"planUsage": {"autoPercentUsed": 5.0, "apiPercentUsed": 6.0}}
        result, _, _ = self.fetch({"GetCurrentPeriodUsage": usage, "GetSandUsageStatus": busy})
        self.assertEqual({w["id"] for w in result["windows"]}, {"monthly_cursor_models", "monthly_other_models"})

    def test_503_on_sand_after_a_sand_weekly_reading_raises(self):
        usage = {"planUsage": {"totalPercentUsed": 0.0}}
        info = {"planInfo": {"includedUsagePeriod": 2}}
        sand = {"usagePercent": 37.5, "isUnified": True}
        first, _, _ = self.fetch({"GetCurrentPeriodUsage": usage, "GetPlanInfo": info, "GetSandUsageStatus": sand})
        self.assertEqual(first["windows"][0]["label"], "Weekly (shared with Grok)")
        self.assertTrue(meterkat._cursor_seen["sand_weekly"])
        busy = meterkat.ProviderError("HTTP 503 from fake", transient=True, http_code=503)
        with self.assertRaises(meterkat.ProviderError) as caught:
            self.fetch({"GetCurrentPeriodUsage": usage, "GetPlanInfo": info, "GetSandUsageStatus": busy})
        self.assertIs(caught.exception, busy)

    def test_transient_summary_doesnt_let_request_counts_replace_last_good(self):
        meterkat._cursor_seen["current"] = True
        busy = meterkat.ProviderError("HTTP 502 from fake", transient=True, http_code=502)
        legacy = {"gpt-4": {"numRequests": 1, "maxRequestUsage": 10}}
        calls = []
        with self.assertRaises(meterkat.ProviderError) as caught:
            self.fetch({"usage-summary": busy, "?user=user_fake": legacy}, calls)
        self.assertIs(caught.exception, busy)
        self.assertFalse(any(url.endswith("?user=user_fake") for url in calls))

    def test_transient_request_counts_call_is_raised(self):
        busy = meterkat.ProviderError("Timed out", transient=True)
        with self.assertRaises(meterkat.ProviderError) as caught:
            self.fetch({"?user=user_fake": busy})
        self.assertIs(caught.exception, busy)

    def test_refused_dashboard_falls_back(self):
        refused = meterkat.ProviderError("rejected", http_code=401)
        legacy = {"gpt-4": {"numRequests": 1, "maxRequestUsage": 10}}
        result, calls, _ = self.fetch({"GetCurrentPeriodUsage": refused, "GetPlanInfo": refused,
                                       "GetSandUsageStatus": refused, "?user=user_fake": legacy})
        self.assertEqual(result["status"], "ok")
        self.assertTrue(any(url.endswith("usage-summary") for url in calls))

    def test_shapes_are_logged_before_a_transient_is_raised(self):
        busy = meterkat.ProviderError("HTTP 500 from fake", transient=True, http_code=500)
        with tempfile.TemporaryDirectory() as folder:
            path = make_db(folder, FAKE_TOKEN)

            def http(url, *_, **__):
                if url.endswith("GetCurrentPeriodUsage"):
                    return {"somethingNew": {}}
                raise busy
            with mock.patch.object(meterkat, "cursor_state_db", return_value=path), \
                    mock.patch.object(meterkat, "http_get_json", side_effect=http), \
                    mock.patch.object(meterkat, "log_shape_once") as logged:
                with self.assertRaises(meterkat.ProviderError):
                    meterkat.fetch_cursor()
        self.assertIn("GetCurrentPeriodUsage response", [c.args[1] for c in logged.call_args_list])

    def test_billing_period_comes_from_start_and_end_only(self):
        # A 7-day cycle is weekly and a month-long one monthly, however much of it is left.
        week = {"billingCycleStart": "1764547200000", "billingCycleEnd": "1765152000000",
                "planUsage": {"totalPercentUsed": 10.0}}
        result, _, _ = self.fetch({"GetCurrentPeriodUsage": week})
        self.assertEqual([w["id"] for w in result["windows"]], ["weekly"])
        no_cycle = {"planUsage": {"totalPercentUsed": 10.0}}
        result, _, _ = self.fetch({"GetCurrentPeriodUsage": no_cycle})
        self.assertEqual([w["id"] for w in result["windows"]], ["monthly"])

    def test_dashboard_probes_use_short_timeout(self):
        self.fetch({"GetCurrentPeriodUsage": {"planUsage": {"autoPercentUsed": 1.0}}})
        for endpoint in ("GetCurrentPeriodUsage", "GetPlanInfo", "GetSandUsageStatus"):
            self.assertEqual(self.timeouts[endpoint], 8)

    def test_failed_endpoint_logs_its_http_code_once(self):
        usage = {"planUsage": {"autoPercentUsed": 1.0}}
        self.fetch({"GetCurrentPeriodUsage": usage})
        self.fetch({"GetCurrentPeriodUsage": usage})
        lines = [c.args[0] for c in self.log.call_args_list]
        self.assertEqual(lines.count("cursor: GetPlanInfo failed: HTTP 404"), 1)
        self.assertEqual(lines.count("cursor: GetSandUsageStatus failed: HTTP 404"), 1)
        self.assertFalse(any(FAKE_TOKEN in line or "user_fake" in line for line in lines))

    def test_non_finite_and_odd_values(self):
        usage = {"billingCycleStart": "1767225600000", "billingCycleEnd": "1764547200000",  # end before start
                 "planUsage": {"autoPercentUsed": float("nan"), "apiPercentUsed": 150.0,
                               "totalPercentUsed": 250.0, "used": float("inf"), "limit": 2000},
                 "spendLimitUsage": {"individualUsed": float("nan"), "individualLimit": 100}}
        info = {"planInfo": {"planName": {"not": "a string"}, "includedUsagePeriod": "MONTHLY"}}
        result, _, _ = self.fetch({"GetCurrentPeriodUsage": usage, "GetPlanInfo": info})
        json.dumps(result, allow_nan=False)
        self.assertNotIn("planName", result)
        self.assertNotIn("details", result)
        w = self.windows(result)
        self.assertEqual(w["monthly_other_models"]["percent"], 100.0)
        self.assertNotIn("monthly_cursor_models", w)
        self.assertGreater(w["monthly_other_models"]["windowSeconds"], 0)


class CredentialRedirectTests(unittest.TestCase):
    def redirect(self, old, new):
        import urllib.request
        req = urllib.request.Request(old, headers={"Authorization": "Bearer fake", "Cookie": "a=b",
                                                   "Accept": "application/json"})
        handler = meterkat.CredentialSafeRedirectHandler()
        return handler.redirect_request(req, None, 302, "Found", {}, new)

    def test_cross_host_redirect_drops_credentials(self):
        new = self.redirect("https://api2.cursor.sh/x", "https://elsewhere.example.com/y")
        self.assertIsNone(new.get_header("Authorization"))
        self.assertIsNone(new.get_header("Cookie"))
        self.assertEqual(new.get_header("Accept"), "application/json")

    def test_downgrade_to_http_drops_credentials(self):
        new = self.redirect("https://cursor.com/x", "http://cursor.com/y")
        self.assertIsNone(new.get_header("Authorization"))

    def test_same_host_redirect_keeps_them(self):
        new = self.redirect("https://cursor.com/x", "https://cursor.com/y")
        self.assertEqual(new.get_header("Authorization"), "Bearer fake")
        self.assertEqual(new.get_header("Cookie"), "a=b")


if __name__ == "__main__":
    unittest.main()
