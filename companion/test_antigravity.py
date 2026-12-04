import json
import os
import subprocess
import tempfile
import unittest
from unittest import mock

import meterkat

# `agy usage --output-format json` report, shaped after CodexBar's CLI usage report tests
# (Tests/CodexBarTests/AntigravityCLIUsageReportTests.swift). Fake values only.
REPORT = {
    "conversation_id": "",
    "status": "SUCCESS",
    "response": "Synthetic quota report",
    "command": {
        "name": "usage",
        "data": {
            "description": "Models share limits",
            "groups": [
                {"name": "Gemini Models", "buckets": [
                    {"id": "gemini-weekly", "name": "Weekly Limit Remaining", "window": "weekly",
                     "remaining_fraction": 0.86, "reset_time": "2026-09-17T18:40:27Z"},
                    {"id": "gemini-5h", "name": "Five Hour Limit Remaining", "window": "5h",
                     "remaining_fraction": 0.95, "reset_time": "2026-09-13T03:48:04Z"},
                ]},
                {"name": "Claude and GPT models", "buckets": [
                    {"id": "3p-weekly", "name": "Weekly Limit Remaining", "window": "weekly",
                     "remaining_fraction": 0.40, "reset_time": "2026-09-17T02:38:46Z"},
                    {"id": "3p-5h", "name": "Five Hour Limit Remaining", "window": "5h",
                     "remaining_fraction": 1.0, "reset_time": "2026-09-13T05:29:19Z"},
                ]},
            ],
        },
    },
}

# A starter (weekly-only) account, as the remote quota summary shape: camelCase, oneof remaining.
STARTER = {"groups": [{"displayName": "Gemini Models", "buckets": [
    {"bucketId": "gemini-weekly", "displayName": "Weekly Limit",
     "remaining": {"case": "remainingFraction", "value": 0.25}, "resetTime": "2026-09-17T18:40:27Z"},
    {"bucketId": "gemini-5h", "displayName": "Five Hour Limit", "disabled": True,
     "remaining": {"remainingFraction": 0.0}},
]}]}


def done(code=0, stdout="", stderr=""):
    return subprocess.CompletedProcess([], code, stdout.encode(), stderr.encode())


class AntigravityParseTests(unittest.TestCase):
    def test_report_gives_worst_five_hour_and_weekly_plus_per_group_windows(self):
        windows = {w["id"]: w for w in meterkat.parse_antigravity_windows(REPORT)}
        self.assertEqual(list(windows), ["five_hour", "weekly", "weekly_gemini_models", "five_hour_gemini_models",
                                         "weekly_claude_and_gpt_models", "five_hour_claude_and_gpt_models"])
        five, weekly = windows["five_hour"], windows["weekly"]
        self.assertEqual((five["kind"], five["label"], five["windowSeconds"]), ("session", "5-hour", meterkat.FIVE_HOURS))
        self.assertEqual((five["percent"], five["resetsAt"]), (5.0, "2026-09-13T03:48:04Z"))
        self.assertEqual((weekly["kind"], weekly["windowSeconds"]), ("weekly", meterkat.ONE_WEEK))
        self.assertEqual((weekly["percent"], weekly["resetsAt"]), (60.0, "2026-09-17T02:38:46Z"))
        group = windows["weekly_claude_and_gpt_models"]
        self.assertEqual((group["kind"], group["label"], group["percent"]), ("model", "Claude and GPT models weekly", 60.0))
        self.assertEqual(windows["five_hour_claude_and_gpt_models"]["windowSeconds"], meterkat.FIVE_HOURS)

    def test_weekly_only_plan_skips_disabled_bucket_and_reads_oneof_remaining(self):
        windows = meterkat.parse_antigravity_windows(STARTER)
        self.assertEqual([(w["id"], w["kind"], w["percent"]) for w in windows], [("weekly", "weekly", 75.0)])

    def test_window_inferred_from_bucket_id_when_window_missing(self):
        report = {"groups": [{"name": "Gemini", "buckets": [
            {"id": "gemini-5h", "remainingFraction": 0.5},
            {"id": "gemini-weekly", "remainingFraction": 0.9}]}]}
        windows = meterkat.parse_antigravity_windows(report)
        self.assertEqual([(w["id"], w["percent"]) for w in windows], [("five_hour", 50.0), ("weekly", 10.0)])

    def test_unknown_shapes_and_failed_reports_give_no_windows(self):
        for report in (None, [], {}, {"groups": "x"}, {"groups": [{"buckets": [{"id": "x", "window": "monthly",
                                                                                "remaining_fraction": 0.5}]}]},
                       dict(REPORT, status="ERROR"), dict(REPORT, command=dict(REPORT["command"], name="model"))):
            self.assertEqual(meterkat.parse_antigravity_windows(report), [], report)

    def test_json_found_after_log_lines(self):
        self.assertEqual(meterkat.antigravity_json("Checking quota...\n" + json.dumps(STARTER) + "\n"), STARTER)
        self.assertIsNone(meterkat.antigravity_json("no json here"))


class AntigravityFetchTests(unittest.TestCase):
    def setUp(self):
        self.home = tempfile.mkdtemp()
        os.makedirs(os.path.join(self.home, ".gemini", "antigravity-cli"))
        patches = [mock.patch.dict(os.environ, {"HOME": self.home}),
                   mock.patch.object(meterkat, "antigravity_binary", return_value="/fake/bin/agy")]
        for p in patches:
            p.start()
            self.addCleanup(p.stop)

    def run_fetch(self, *results):
        with mock.patch.object(meterkat.subprocess, "run", side_effect=list(results)) as run:
            return meterkat.fetch_antigravity(), run

    def test_ok_runs_agy_usage_once_without_auto_update(self):
        result, run = self.run_fetch(done(stdout=json.dumps(REPORT)))
        self.assertEqual(result["status"], "ok")
        self.assertEqual(result["windows"][0]["id"], "five_hour")
        self.assertEqual(run.call_count, 1)
        args, kwargs = run.call_args
        self.assertEqual(args[0], ["/fake/bin/agy", "usage", "--output-format", "json"])
        self.assertEqual(kwargs["env"]["AGY_CLI_DISABLE_AUTO_UPDATE"], "true")
        self.assertIs(kwargs["stdin"], subprocess.DEVNULL)

    def test_older_cli_falls_back_to_print_mode(self):
        result, run = self.run_fetch(done(1, stderr="unknown command \"usage\""), done(stdout=json.dumps(REPORT)))
        self.assertEqual(result["status"], "ok")
        self.assertEqual(run.call_args[0][0][1:3], ["-p", "/usage"])

    def test_missing_cli_or_folder_is_not_signed_in_without_running_anything(self):
        with mock.patch.object(meterkat, "antigravity_binary", return_value=None):
            result, run = self.run_fetch()
        self.assertEqual((result["status"], result["fetchedAt"]), ("not_signed_in", None))
        os.rmdir(os.path.join(self.home, ".gemini", "antigravity-cli"))
        result, run = self.run_fetch()
        self.assertEqual(result["status"], "not_signed_in")
        run.assert_not_called()

    def test_signed_out_cli_is_not_signed_in(self):
        result, _ = self.run_fetch(done(1, stderr="Error: not signed in. Run agy to sign in."))
        self.assertEqual(result["status"], "not_signed_in")

    def test_api_key_session_explains_there_is_no_plan_quota(self):
        result, _ = self.run_fetch(done(2, stderr="/usage isn't available with a GEMINI_API_KEY (API key)"))
        self.assertEqual((result["status"], result["error"]), ("error", meterkat.ANTIGRAVITY_API_KEY))

    def test_unknown_report_logs_keys_not_values(self):
        meterkat._shapes_logged.discard("antigravity")
        with mock.patch.object(meterkat, "log") as log:
            result, _ = self.run_fetch(done(stdout=json.dumps({"secret": "fake-value", "status": "SUCCESS"})))
        self.assertEqual((result["status"], result["error"]), ("error", meterkat.ANTIGRAVITY_UNRECOGNISED))
        logged = " ".join(str(c) for c in log.call_args_list)
        self.assertIn("secret", logged)
        self.assertNotIn("fake-value", logged)

    def test_timeout_is_transient(self):
        with self.assertRaises(meterkat.ProviderError) as ctx:
            self.run_fetch(subprocess.TimeoutExpired("agy", 30))
        self.assertTrue(ctx.exception.transient)

    def test_detector_reports_the_cli_and_hints_when_missing(self):
        source, hint = meterkat.DETECTORS["antigravity"]()
        self.assertIn("Antigravity CLI", source)
        self.assertIsNone(hint)
        with mock.patch.object(meterkat, "antigravity_binary", return_value=None):
            source, hint = meterkat.DETECTORS["antigravity"]()
        self.assertIsNone(source)
        self.assertIn("agy", hint)

    def test_registered_as_a_provider(self):
        self.assertIn(("antigravity", "Antigravity", meterkat.fetch_antigravity), meterkat.PROVIDERS)

    def test_gemini_not_signed_in_points_to_antigravity(self):
        result = meterkat.fetch_gemini()
        self.assertEqual(result["status"], "not_signed_in")
        self.assertIn("Antigravity", result["error"])


if __name__ == "__main__":
    unittest.main()
