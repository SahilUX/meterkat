import unittest
from unittest import mock

import meterkat

# Documented M Plan response: platform.minimax.io/docs/m-plan/usage-rules.md. Fake values only.
M_PLAN = {
    "model_remains": [{
        "model_name": "general",
        "current_interval_used_percent": "8%", "current_interval_total_percent": "100%",
        "current_interval_status": 1, "end_time": 1796731215319, "remains_time": 1553506,
        "current_weekly_used_percent": "19%", "current_weekly_total_percent": "100%",
        "current_weekly_status": 1, "weekly_end_time": 1797274352477, "weekly_remains_time": 544690664,
    }],
    "base_resp": {"status_code": 0, "status_msg": "success"},
}
TOKEN_PLAN = {
    "model_remains": [{
        "model_name": "general", "current_interval_total_count": 100, "current_interval_usage_count": 75,
        "end_time": 1796731215319, "current_weekly_total_count": 1000, "current_weekly_usage_count": 900,
        "weekly_end_time": 1797274352477,
    }],
    "base_resp": {"status_code": 0, "status_msg": "success"},
}
OLD_URL = "https://api.minimax.io/v1/token_plan/remains"
NEW_URL = "https://api.minimax.io/backend/account/token_plan/remains_percent"


def row(**fields):
    return {"model_remains": [dict({"model_name": "general"}, **fields)]}


def by_id(windows):
    return {w["id"]: w for w in windows}


class ParseTests(unittest.TestCase):
    def test_documented_example(self):
        windows = by_id(meterkat.parse_minimax_quota(M_PLAN))
        self.assertEqual(set(windows), {"five_hour", "weekly"})
        self.assertEqual(windows["five_hour"]["percent"], 8.0)
        self.assertEqual(windows["five_hour"]["kind"], "session")
        self.assertEqual(windows["five_hour"]["windowSeconds"], meterkat.FIVE_HOURS)
        self.assertEqual(windows["five_hour"]["resetsAt"], meterkat.normalize_time(1796731215319))
        self.assertEqual(windows["weekly"]["percent"], 19.0)
        self.assertEqual(windows["weekly"]["windowSeconds"], meterkat.ONE_WEEK)

    def test_scale_has_a_weekly_window_only(self):
        payload = row(current_interval_used_percent="0%", current_interval_status=3,
                      current_weekly_used_percent="42%", current_weekly_status=1,
                      weekly_end_time=1797274352477)
        windows = meterkat.parse_minimax_quota(payload)
        self.assertEqual([w["id"] for w in windows], ["weekly"])
        self.assertEqual(windows[0]["percent"], 42.0)

    def test_all_no_limit_is_recognised_and_empty(self):
        payload = row(current_interval_used_percent="0%", current_interval_status=3,
                      current_weekly_used_percent="0%", current_weekly_status=3)
        self.assertEqual(meterkat.parse_minimax_quota(payload), [])

    def test_exhausted_is_a_normal_window(self):
        payload = row(current_interval_used_percent="100%", current_interval_status=2,
                      current_weekly_used_percent="60%", current_weekly_status=1)
        windows = by_id(meterkat.parse_minimax_quota(payload))
        self.assertEqual(windows["five_hour"]["percent"], 100.0)
        self.assertEqual(windows["weekly"]["percent"], 60.0)

    def test_percent_forms_and_junk(self):
        for value, expected in ((8, 8.0), (8.5, 8.5), ("8", 8.0), (" 8% ", 8.0), ("0%", 0.0)):
            windows = meterkat.parse_minimax_quota(row(current_interval_used_percent=value))
            self.assertEqual(windows[0]["percent"], expected, value)
        over = {w["id"]: w for w in meterkat.parse_minimax_quota(row(current_interval_used_percent="150%"))}
        self.assertEqual(over["five_hour"]["percent"], 100.0)
        for junk in ("abc", "", "%", None, True, "-5%", "nan", "inf", [], {}):
            self.assertIsNone(meterkat.parse_minimax_quota(row(current_interval_used_percent=junk)), junk)
        # One junk window doesn't hide the good one.
        windows = meterkat.parse_minimax_quota(row(current_interval_used_percent="x",
                                                   current_weekly_used_percent="19%"))
        self.assertEqual([w["id"] for w in windows], ["weekly"])

    def test_unrecognised_shapes(self):
        for payload in (None, [], {}, {"model_remains": {}}, {"model_remains": []}, row(model_name="x")):
            self.assertIsNone(meterkat.parse_minimax_quota(payload))

    def test_count_shape_is_unchanged_and_wins_over_percent(self):
        windows = by_id(meterkat.parse_minimax_quota(TOKEN_PLAN))
        self.assertEqual(windows["five_hour"]["percent"], 25.0)  # legacy: usage_count is the remaining count
        self.assertEqual(windows["weekly"]["percent"], 10.0)
        mixed = dict(TOKEN_PLAN["model_remains"][0], current_interval_used_percent="90%",
                     current_interval_status=3)
        windows = by_id(meterkat.parse_minimax_quota({"model_remains": [mixed]}))
        self.assertEqual(windows["five_hour"]["percent"], 25.0)


def fetch(responses, config=None):
    """`responses` maps URL to a payload or an exception. Returns (result or exception, urls called)."""
    calls = []

    def fake_get(url, headers, auth_message, **kwargs):
        calls.append(url)
        outcome = responses[url]
        if isinstance(outcome, Exception):
            raise outcome
        return outcome

    cfg = config or {"api_key": "fake-token"}
    with mock.patch.object(meterkat, "read_minimax_config", return_value=cfg), \
            mock.patch.object(meterkat, "http_get_json", side_effect=fake_get):
        try:
            result = meterkat.fetch_minimax()
        except meterkat.ProviderError as e:
            result = e
    return result, calls


NOT_FOUND = meterkat.ProviderError("HTTP 404", http_code=404, body="")
REJECTED = meterkat.ProviderError("MiniMax token rejected (HTTP 401)", http_code=401, body="")
TIMEOUT = meterkat.ProviderError("Timed out after 20s", transient=True)
RATE_LIMITED = meterkat.ProviderError("Rate limited", transient=True, rate_limited=True)
SERVER = meterkat.ProviderError("HTTP 502", transient=True, http_code=502)


class FetchTests(unittest.TestCase):
    def test_token_plan_account_never_calls_the_fallback(self):
        result, calls = fetch({OLD_URL: TOKEN_PLAN})
        self.assertEqual((result["plan"], result["status"]), ("Token Plan", "ok"))
        self.assertEqual(calls, [OLD_URL])

    def test_fallback_used_when_the_token_plan_route_is_missing(self):
        result, calls = fetch({OLD_URL: NOT_FOUND, NEW_URL: M_PLAN})
        self.assertEqual(calls, [OLD_URL, NEW_URL])
        self.assertEqual((result["plan"], result["status"]), ("M Plan", "ok"))
        self.assertEqual([w["id"] for w in result["windows"]], ["five_hour", "weekly"])

    def test_fallback_used_when_the_key_is_rejected_in_the_body(self):
        refused = {"base_resp": {"status_code": 1003, "status_msg": "key not allowed"}}
        result, calls = fetch({OLD_URL: refused, NEW_URL: M_PLAN})
        self.assertEqual(calls, [OLD_URL, NEW_URL])
        self.assertEqual(result["plan"], "M Plan")

    def test_fallback_used_when_the_response_has_no_readable_windows(self):
        result, calls = fetch({OLD_URL: {"model_remains": []}, NEW_URL: M_PLAN})
        self.assertEqual(calls, [OLD_URL, NEW_URL])
        self.assertEqual(result["plan"], "M Plan")

    def test_percent_data_on_the_old_route_is_still_labelled_token_plan(self):
        result, calls = fetch({OLD_URL: M_PLAN})
        self.assertEqual((result["plan"], calls), ("Token Plan", [OLD_URL]))

    def test_fallback_not_used_on_timeout_429_or_server_error(self):
        for error in (TIMEOUT, RATE_LIMITED, SERVER):
            result, calls = fetch({OLD_URL: error, NEW_URL: M_PLAN})
            self.assertIs(result, error)
            self.assertEqual(calls, [OLD_URL])

    def test_both_fail_reports_the_first_error(self):
        result, calls = fetch({OLD_URL: REJECTED, NEW_URL: NOT_FOUND})
        self.assertIs(result, REJECTED)
        self.assertEqual(calls, [OLD_URL, NEW_URL])

    def test_both_fail_reports_the_second_when_the_first_only_said_not_found(self):
        result, _ = fetch({OLD_URL: NOT_FOUND, NEW_URL: REJECTED})
        self.assertIs(result, REJECTED)

    def test_both_fail_reports_the_second_when_it_is_transient(self):
        result, _ = fetch({OLD_URL: REJECTED, NEW_URL: TIMEOUT})
        self.assertIs(result, TIMEOUT)

    def test_unreadable_fallback_after_an_error_reports_the_first_error(self):
        result, _ = fetch({OLD_URL: REJECTED, NEW_URL: {"model_remains": []}})
        self.assertIs(result, REJECTED)

    def test_both_unreadable_is_an_unrecognised_response(self):
        result, _ = fetch({OLD_URL: {"model_remains": []}, NEW_URL: {"model_remains": []}})
        self.assertEqual(result["status"], "error")
        self.assertEqual(result["error"], "Unrecognised MiniMax quota response")

    def test_all_no_limit_is_a_no_plan_result_without_fallback(self):
        payload = row(current_interval_status=3, current_weekly_status=3)
        result, calls = fetch({OLD_URL: payload})
        self.assertEqual(calls, [OLD_URL])
        self.assertEqual((result["status"], result["windows"]), ("no_plan", []))
        self.assertEqual(result["error"], meterkat.MINIMAX_NO_LIMITS)

    def test_all_no_limit_on_the_fallback_is_labelled_m_plan(self):
        payload = row(current_interval_status=3, current_weekly_status=3)
        result, _ = fetch({OLD_URL: NOT_FOUND, NEW_URL: payload})
        self.assertEqual((result["status"], result["plan"]), ("no_plan", "M Plan"))

    def test_fallback_only_on_known_minimax_hosts(self):
        cfg = {"api_key": "fake-token", "base_url": "https://minimax.example.test"}
        result, calls = fetch({"https://minimax.example.test/v1/token_plan/remains": NOT_FOUND}, cfg)
        self.assertIs(result, NOT_FOUND)
        self.assertEqual(calls, ["https://minimax.example.test/v1/token_plan/remains"])
        cn = {"api_key": "fake-token", "region": "cn"}
        _, calls = fetch({"https://api.minimax.cn/v1/token_plan/remains": NOT_FOUND,
                          "https://api.minimax.cn/backend/account/token_plan/remains_percent": M_PLAN}, cn)
        self.assertEqual(len(calls), 2)

    def test_standard_api_key_keeps_the_balance_path(self):
        url = "https://api.minimax.io/account/query_balance"
        result, calls = fetch({url: {"available_amount": "1.5"}}, {"api_key": "sk-api-fake"})
        self.assertEqual((result["plan"], calls), ("API", [url]))


if __name__ == "__main__":
    unittest.main()
