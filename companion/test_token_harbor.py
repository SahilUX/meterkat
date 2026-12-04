import os
import unittest
from unittest import mock

import meterkat

# Shape from https://tokenharbor.ai/docs/api/allowance. Fake values only.
PASS_PAYLOAD = {
    "plan_name": "Office Pass", "on_plan": True, "plan_used_pct": 37, "plan_exhausted": False,
    "used_pct": 12, "exhausted": False, "activated": True,
    "period_started_at": "2026-11-05T09:12:44.512+00:00",
    "period_ends_at": "2026-11-12T09:12:44.512+00:00",
    "reset_at": "2026-11-12T09:12:44.512+00:00",
    "models": ["example:free"], "models_enabled": True,
}
FREE_PAYLOAD = dict(PASS_PAYLOAD, plan_name=None, on_plan=False, plan_used_pct=0, plan_exhausted=False)


def fetch(payload=None, error=None, key="th-fake-key"):
    env = {"TOKEN_HARBOR_API_KEY": key} if key else {}
    with mock.patch.dict(os.environ, env, clear=False), \
            mock.patch.object(meterkat, "saved_api_key", return_value=None), \
            mock.patch.object(meterkat, "http_get_json", return_value=payload, side_effect=error) as get:
        if not key:
            os.environ.pop("TOKEN_HARBOR_API_KEY", None)
        return meterkat.fetch_token_harbor(), get


class TokenHarborTests(unittest.TestCase):
    def test_pass_account_reports_weekly_pass_window_and_free_detail(self):
        result, get = fetch(PASS_PAYLOAD)
        self.assertEqual(result["status"], "ok")
        self.assertEqual(result["plan"], "Office Pass")
        (window,) = result["windows"]
        self.assertEqual((window["id"], window["kind"], window["label"]), ("weekly", "weekly", "Pass"))
        self.assertEqual(window["percent"], 37.0)
        self.assertEqual(window["resetsAt"], "2026-11-12T09:12:44Z")
        self.assertEqual(window["windowSeconds"], meterkat.ONE_WEEK)
        self.assertEqual(result["details"], [{"label": "Free models", "value": "12% of this week used"}])
        # Bearer key goes in the header, never the URL.
        url, headers = get.call_args[0][:2]
        self.assertEqual(url, meterkat.TOKEN_HARBOR_URL)
        self.assertEqual(headers["Authorization"], "Bearer th-fake-key")

    def test_free_account_uses_free_allowance_as_the_window(self):
        result, _ = fetch(FREE_PAYLOAD)
        self.assertEqual(result["plan"], "Free")
        (window,) = result["windows"]
        self.assertEqual((window["label"], window["percent"]), ("Free models", 12.0))

    def test_exhausted_flag_wins_over_a_lagging_percentage(self):
        result, _ = fetch(dict(PASS_PAYLOAD, plan_used_pct=98, plan_exhausted=True))
        self.assertEqual(result["windows"][0]["percent"], 100.0)

    def test_window_not_started_has_no_reset_time(self):
        result, _ = fetch(dict(FREE_PAYLOAD, activated=False, used_pct=0, period_started_at=None,
                               period_ends_at=None, reset_at=None))
        self.assertEqual(result["status"], "ok")
        self.assertIsNone(result["windows"][0]["resetsAt"])
        self.assertIn({"label": "Window", "value": "Starts with your first request"}, result["details"])

    def test_no_pass_and_free_models_off_is_no_plan(self):
        result, _ = fetch(dict(FREE_PAYLOAD, models_enabled=False))
        self.assertEqual(result["status"], "no_plan")
        self.assertEqual(result["windows"], [])

    def test_no_key_is_not_signed_in_without_a_request(self):
        result, get = fetch(key=None)
        self.assertEqual(result["status"], "not_signed_in")
        self.assertIsNone(result["fetchedAt"])
        get.assert_not_called()

    def test_unrecognised_response_is_an_error(self):
        result, _ = fetch({"hello": "world"})
        self.assertEqual(result["status"], "error")

    def test_rejected_key_raises_with_the_docs_message(self):
        err = meterkat.ProviderError(meterkat.TOKEN_HARBOR_REJECTED + " (HTTP 401)", http_code=401,
                                     body='{"error": "unauthorized"}')
        with self.assertRaises(meterkat.ProviderError) as ctx:
            fetch(error=err)
        self.assertEqual(ctx.exception.http_code, 401)

    def test_unverified_email_gets_its_own_message(self):
        err = meterkat.ProviderError("rejected (HTTP 403)", http_code=403,
                                     body='{"error": "email_verification_required"}')
        with self.assertRaises(meterkat.ProviderError) as ctx:
            fetch(error=err)
        self.assertIn("verified", str(ctx.exception))

    def test_provider_is_registered_and_takes_a_saved_key(self):
        self.assertIn("tokenharbor", meterkat.PROVIDER_IDS)
        self.assertIn("tokenharbor", meterkat.API_KEY_KEYS)
        self.assertIn("tokenharbor", meterkat.DETECTORS)


if __name__ == "__main__":
    unittest.main()
