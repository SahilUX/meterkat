"""planName for Claude and Codex, and plans without a 5-hour window. Fake values only."""

import json
import unittest
from unittest import mock

import meterkat

RESET = "2100-01-01T00:00:00.000000+00:00"
RESET_EPOCH = 4102444800


def claude_limit(kind, pct, model=None):
    scope = {"model": {"id": None, "display_name": model}, "surface": None} if model else None
    return {"kind": kind, "percent": pct, "resets_at": RESET, "scope": scope}


def claude_window(pct):
    return {"utilization": pct, "resets_at": RESET}


def fetch_claude(subscription, tier, usage):
    oauth = {"accessToken": "fake-access-token", "subscriptionType": subscription, "expiresAt": RESET_EPOCH * 1000}
    if tier is not None:
        oauth["rateLimitTier"] = tier
    with mock.patch.object(meterkat, "read_claude_credentials_checked", return_value=({"claudeAiOauth": oauth}, False)), \
            mock.patch.object(meterkat, "claude_account_email", return_value="user@example.invalid"), \
            mock.patch.object(meterkat, "http_get_json", return_value=usage), \
            mock.patch.object(meterkat, "log"):
        return meterkat.fetch_claude()


def codex_window(secs, pct):
    return {"used_percent": pct, "limit_window_seconds": secs, "reset_at": RESET_EPOCH}


def fetch_openai(plan_type, primary, secondary=None):
    auth = {"tokens": {"access_token": "fake-access-token", "account_id": "fake-account"}}
    rate = {"primary_window": primary, "secondary_window": secondary}
    usage = {"plan_type": plan_type, "email": "user@example.invalid", "rate_limit": rate}
    with mock.patch.object(meterkat, "read_json_file", return_value=auth), \
            mock.patch.object(meterkat, "jwt_claims", return_value={}), \
            mock.patch.object(meterkat, "http_get_json", return_value=usage), \
            mock.patch.object(meterkat, "log"), \
            mock.patch.object(meterkat, "_shapes_logged", set()):
        return meterkat.fetch_openai()


def window_ids(result):
    return [(w["id"], w["kind"]) for w in result["windows"]]


class ClaudePlanNameTests(unittest.TestCase):
    def test_names(self):
        cases = [
            (("pro", "default_claude_pro"), "Pro"),
            (("max", "default_claude_max_5x"), "Max"),
            (("max", "default_claude_max_20x"), "Ultra"),
            (("max", None), "Max"),
            (("MAX", "DEFAULT_CLAUDE_MAX_20X"), "Ultra"),
            (("ultra", None), "Ultra"),
            (("team", "default_claude_max_5x"), "Team"),
            (("enterprise", None), "Enterprise"),
            (("free", None), "Free"),
            (("something_new", None), None),
            ((None, None), None),
        ]
        for (subscription, tier), want in cases:
            self.assertEqual(meterkat.claude_plan_name(subscription, tier), want, (subscription, tier))

    def test_max_keeps_both_windows(self):
        usage = {"limits": [claude_limit("session", 12), claude_limit("weekly_all", 34),
                            claude_limit("weekly_scoped", 5, "Fable")]}
        res = fetch_claude("max", "default_claude_max_5x", usage)
        self.assertEqual(res["plan"], "max")
        self.assertEqual(res["planName"], "Max")
        self.assertEqual(window_ids(res), [("five_hour", "session"), ("weekly", "weekly"), ("weekly_fable", "model")])

    def test_ultra_has_only_weekly_and_model_windows(self):
        usage = {"five_hour": None, "seven_day": claude_window(40.0),
                 "limits": [claude_limit("weekly_all", 40), claude_limit("weekly_scoped", 9, "Fable")]}
        res = fetch_claude("max", "default_claude_max_20x", usage)
        self.assertEqual(res["status"], "ok")
        self.assertEqual(res["plan"], "max")  # unchanged: the raw subscriptionType
        self.assertEqual(res["planName"], "Ultra")
        self.assertEqual(window_ids(res), [("weekly", "weekly"), ("weekly_fable", "model")])

    def test_plan_name_sits_next_to_plan(self):
        res = fetch_claude("pro", "default_claude_pro", {"five_hour": claude_window(1.0)})
        keys = list(res)
        self.assertEqual(keys[keys.index("plan") + 1], "planName")
        self.assertEqual(json.loads(json.dumps(res))["planName"], "Pro")

    def test_unknown_plan_has_no_plan_name(self):
        res = fetch_claude("something_new", None, {"five_hour": claude_window(1.0)})
        self.assertEqual(res["plan"], "something_new")
        self.assertNotIn("planName", res)

    def test_expired_token_keeps_the_plan_name(self):
        oauth = {"accessToken": "fake-access-token", "subscriptionType": "max",
                 "rateLimitTier": "default_claude_max_20x", "expiresAt": 1000}
        with mock.patch.object(meterkat, "read_claude_credentials_checked", return_value=({"claudeAiOauth": oauth}, False)), \
                mock.patch.object(meterkat, "claude_account_email", return_value=None):
            res = meterkat.fetch_claude()
        self.assertEqual((res["status"], res["plan"], res["planName"]), ("error", "max", "Ultra"))


class OpenAIPlanNameTests(unittest.TestCase):
    def test_names(self):
        cases = {"plus": "Plus", "prolite": "Pro Lite", "pro": "Pro", "promax": "Pro Max",
                 "self_serve_business_prolite": "Business Pro Lite",
                 "self_serve_business_usage_based": "Business (usage-based)",
                 "free": "Free", "go": "Go", "team": "Team", "business": "Business", "enterprise": "Enterprise",
                 "edu": "Edu", "PLUS": "Plus", "ent26": None, "brand_new": None, None: None}
        for plan, want in cases.items():
            self.assertEqual(meterkat.openai_plan_name(plan), want, plan)

    def test_plus_keeps_both_windows(self):
        res = fetch_openai("plus", codex_window(18000, 12.5), codex_window(604800, 40.0))
        self.assertEqual((res["plan"], res["planName"]), ("plus", "Plus"))
        self.assertEqual(window_ids(res), [("five_hour", "session"), ("weekly", "weekly")])

    def test_pro_has_only_a_weekly_window(self):
        # The weekly limit arrives as the primary window; its length names it.
        res = fetch_openai("prolite", codex_window(604800, 22.0))
        self.assertEqual((res["status"], res["plan"], res["planName"]), ("ok", "prolite", "Pro Lite"))
        self.assertEqual(window_ids(res), [("weekly", "weekly")])
        self.assertEqual(res["windows"][0]["percent"], 22.0)

    def test_pro_weekly_as_secondary_only(self):
        res = fetch_openai("promax", None, codex_window(604800, 3.0))
        self.assertEqual(res["planName"], "Pro Max")
        self.assertEqual(window_ids(res), [("weekly", "weekly")])

    def test_unknown_plan_has_no_plan_name(self):
        res = fetch_openai("brand_new", codex_window(604800, 1.0))
        self.assertEqual(res["plan"], "brand_new")
        self.assertNotIn("planName", res)


class UsageSummaryTests(unittest.TestCase):
    def test_summary_prefers_plan_name(self):
        provider = {"id": "claude", "name": "Claude", "plan": "max", "planName": "Ultra", "status": "ok",
                    "windows": [{"label": "Weekly", "percent": 40}]}
        self.assertEqual(meterkat.usage_summary(provider), "Claude (Ultra): Weekly 40%")
        provider.pop("planName")
        self.assertEqual(meterkat.usage_summary(provider), "Claude (max): Weekly 40%")


if __name__ == "__main__":
    unittest.main()
