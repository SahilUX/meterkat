import json
import os
import signal
import shutil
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


class FakeAgy:
    """Stands in for subprocess.Popen: each call takes the next (code, stdout, stderr) from `runs`;
    code None means the process never exits (wait times out)."""
    pid = 4242

    def __init__(self, runs):
        self.runs = list(runs)
        self.calls = []

    def __call__(self, args, **kwargs):
        self.calls.append((args, kwargs))
        code, out, err = self.runs.pop(0)
        kwargs["stdout"].write(out.encode())
        kwargs["stderr"].write(err.encode())
        proc = mock.Mock(pid=self.pid)
        if code is None:
            proc.wait.side_effect = subprocess.TimeoutExpired(args, 1)
        else:
            proc.wait.return_value = code
        return proc


VERSION = (0, "agy 1.5.24\n", "")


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

    def test_percentages_read_as_fractions_and_out_of_range_values_are_skipped(self):
        report = {"groups": [{"name": "G", "buckets": [
            {"window": "5h", "remaining_fraction": 40},
            {"window": "weekly", "remaining_fraction": 250}]}]}
        meterkat._shapes_logged.discard("antigravity-range")
        with mock.patch.object(meterkat, "log") as log:
            windows = meterkat.parse_antigravity_windows(report)
        self.assertEqual([(w["id"], w["percent"]) for w in windows], [("five_hour", 60.0)])
        self.assertEqual(log.call_count, 1)

    def test_json_found_after_log_lines(self):
        self.assertEqual(meterkat.antigravity_json("Checking quota...\n" + json.dumps(STARTER) + "\n"), STARTER)
        self.assertIsNone(meterkat.antigravity_json("no json here"))


class AntigravityFetchTests(unittest.TestCase):
    def setUp(self):
        self.home = tempfile.mkdtemp()
        os.makedirs(os.path.join(self.home, ".gemini", "antigravity-cli"))
        meterkat._antigravity_cache.clear()
        patches = [mock.patch.dict(os.environ, {"HOME": self.home, "USERPROFILE": self.home, "GEMINI_API_KEY": "fake-key",
                                                "PATH": "/usr/bin:/bin", "LC_ALL": "en_US.UTF-8"}),
                   mock.patch.object(meterkat, "antigravity_binary", return_value="/fake/bin/agy")]
        if meterkat.IS_WINDOWS:
            patches += [mock.patch.object(meterkat, "IS_WINDOWS", False),
                        mock.patch.object(meterkat.os, "killpg", create=True),
                        mock.patch.object(signal, "SIGKILL", 9, create=True)]
        self.addCleanup(shutil.rmtree, self.home)
        for p in patches:
            p.start()
            self.addCleanup(p.stop)

    def run_fetch(self, *runs):
        agy = FakeAgy(runs)
        with mock.patch.object(meterkat.subprocess, "Popen", side_effect=agy), \
                mock.patch.object(meterkat.os, "killpg") as killpg:
            result = meterkat.fetch_antigravity()
        return result, agy, killpg

    def test_ok_checks_version_then_runs_agy_usage_in_its_own_group(self):
        result, agy, killpg = self.run_fetch(VERSION, (0, json.dumps(REPORT), ""))
        self.assertEqual(result["status"], "ok")
        self.assertEqual(result["windows"][0]["id"], "five_hour")
        self.assertEqual([c[0][1:] for c in agy.calls], [["--version"], ["usage", "--output-format", "json"]])
        kwargs = agy.calls[1][1]
        self.assertTrue(kwargs["start_new_session"])
        self.assertIs(kwargs["stdin"], subprocess.DEVNULL)
        # Leftover children are killed after a normal exit too.
        killpg.assert_called_with(FakeAgy.pid, signal.SIGKILL)

    def test_child_gets_a_minimal_environment_with_non_interactive_flags(self):
        _, agy, _ = self.run_fetch(VERSION, (0, json.dumps(REPORT), ""))
        env = agy.calls[1][1]["env"]
        self.assertNotIn("GEMINI_API_KEY", env)
        self.assertEqual(env["LC_ALL"], "en_US.UTF-8")
        self.assertEqual((env["AGY_CLI_DISABLE_AUTO_UPDATE"], env["NO_BROWSER"], env["CI"]), ("true", "true", "1"))
        self.assertTrue(env["PATH"].startswith(os.path.dirname(os.path.realpath("/fake/bin/agy")) + os.pathsep))
        self.assertTrue(env["PATH"].endswith("/usr/bin:/bin"))

    def test_old_cli_is_refused_without_running_usage(self):
        result, agy, _ = self.run_fetch((0, "agy 1.5.21", ""))
        self.assertEqual((result["status"], result["error"]), ("error", meterkat.ANTIGRAVITY_TOO_OLD))
        self.assertEqual(len(agy.calls), 1)

    def test_no_print_mode_fallback_when_usage_fails(self):
        result, agy, _ = self.run_fetch(VERSION, (1, "", "unknown command \"usage\""))
        self.assertEqual(result["status"], "error")
        self.assertEqual(len(agy.calls), 2)
        self.assertFalse(any("-p" in c[0] for c in agy.calls))

    def test_timeout_kills_the_group_and_backs_off_through_the_poller(self):
        with self.assertRaises(meterkat.ProviderError) as ctx:
            self.run_fetch(VERSION, (None, "", ""))
        self.assertTrue(ctx.exception.transient)
        self.assertTrue(ctx.exception.rate_limited)
        self.assertGreaterEqual(ctx.exception.retry_after, 300)
        agy = FakeAgy([VERSION, (None, "", "")])
        with mock.patch.object(meterkat.subprocess, "Popen", side_effect=agy), \
                mock.patch.object(meterkat.os, "killpg") as killpg, self.assertRaises(meterkat.ProviderError):
            meterkat._antigravity_cache.pop("version", None)
            meterkat.fetch_antigravity()
        killpg.assert_called_with(FakeAgy.pid, signal.SIGKILL)

    def test_sign_in_prompt_before_a_timeout_is_not_signed_in(self):
        result, _, _ = self.run_fetch(VERSION, (None, "Sign in with Google: https://accounts.google.com/o/oauth2/x", ""))
        self.assertEqual(result["status"], "not_signed_in")

    def test_missing_cli_or_folder_is_not_signed_in_without_running_anything(self):
        with mock.patch.object(meterkat, "antigravity_binary", return_value=None):
            result, agy, _ = self.run_fetch()
        self.assertEqual((result["status"], result["fetchedAt"]), ("not_signed_in", None))
        os.rmdir(os.path.join(self.home, ".gemini", "antigravity-cli"))
        result, agy, _ = self.run_fetch()
        self.assertEqual(result["status"], "not_signed_in")
        self.assertEqual(agy.calls, [])

    def test_signed_out_cli_is_not_signed_in(self):
        result, _, _ = self.run_fetch(VERSION, (1, "", "Error: not signed in. Run agy to sign in."))
        self.assertEqual(result["status"], "not_signed_in")

    def test_api_key_session_explains_there_is_no_plan_quota(self):
        result, _, _ = self.run_fetch(VERSION, (2, "", "/usage isn't available with a GEMINI_API_KEY (API key)"))
        self.assertEqual((result["status"], result["error"]), ("error", meterkat.ANTIGRAVITY_API_KEY))

    def test_exit_127_reports_the_runtime_message(self):
        result, _, _ = self.run_fetch(VERSION, (127, "", "env: node: No such file or directory"))
        self.assertEqual((result["status"], result["error"]), ("error", meterkat.ANTIGRAVITY_CANT_START))
        meterkat._antigravity_cache.clear()
        result, _, _ = self.run_fetch((126, "", ""))
        self.assertEqual(result["error"], meterkat.ANTIGRAVITY_CANT_START)

    def test_stderr_text_is_never_logged(self):
        meterkat._shapes_logged.clear()
        with mock.patch.object(meterkat, "log") as log:
            self.run_fetch(VERSION, (1, "", "secret-stderr-text token=fake-value"))
            meterkat._antigravity_cache.pop("failed")
            self.run_fetch((1, "", "secret-stderr-text not signed in"))
        logged = " ".join(str(c) for c in log.call_args_list)
        self.assertIn("stderr 35 bytes", logged)
        self.assertNotIn("secret-stderr-text", logged)
        self.assertNotIn("fake-value", logged)

    def test_failure_is_logged_once_per_key(self):
        meterkat._shapes_logged.clear()
        with mock.patch.object(meterkat, "log") as log:
            for _ in range(3):
                meterkat._antigravity_cache.pop("failed", None)
                self.run_fetch(*([VERSION] if "version" not in meterkat._antigravity_cache else []), (1, "", "boom"))
        self.assertEqual(log.call_count, 1)

    def test_unknown_report_logs_keys_not_values(self):
        meterkat._shapes_logged.discard("antigravity")
        with mock.patch.object(meterkat, "log") as log:
            result, _, _ = self.run_fetch(VERSION, (0, json.dumps({"secret": "fake-value", "status": "SUCCESS"}), ""))
        self.assertEqual((result["status"], result["error"]), ("error", meterkat.ANTIGRAVITY_UNRECOGNISED))
        logged = " ".join(str(c) for c in log.call_args_list)
        self.assertIn("secret", logged)
        self.assertNotIn("fake-value", logged)

    def test_throttle_serves_the_last_good_reading_then_runs_again(self):
        first, _, _ = self.run_fetch(VERSION, (0, json.dumps(REPORT), ""))
        again, agy, _ = self.run_fetch()  # no runs queued: agy must not be started
        self.assertIs(again, first)
        self.assertEqual(agy.calls, [])
        stamp, result = meterkat._antigravity_cache["ok"]
        meterkat._antigravity_cache["ok"] = (stamp - meterkat.ANTIGRAVITY_MIN_INTERVAL - 1, result)
        _, agy, _ = self.run_fetch((0, json.dumps(REPORT), ""))  # version is cached for the same binary
        self.assertEqual(len(agy.calls), 1)

    def test_failures_back_off(self):
        self.run_fetch(VERSION, (1, "", "boom"))
        result, agy, _ = self.run_fetch()
        self.assertEqual(result["status"], "error")
        self.assertEqual(agy.calls, [])

    def test_detector_reports_the_cli_and_hints_when_missing(self):
        source, hint = meterkat.DETECTORS["antigravity"]()
        self.assertIn("Antigravity CLI", source)
        self.assertIsNone(hint)
        with mock.patch.object(meterkat, "antigravity_binary", return_value=None):
            source, hint = meterkat.DETECTORS["antigravity"]()
        self.assertIsNone(source)
        self.assertIn("agy", hint)

    def test_timeout_message_says_the_cli_timed_out_during_backoff(self):
        poller = meterkat.Poller()
        agy = FakeAgy([VERSION, (None, "", "")])
        with mock.patch.object(meterkat.subprocess, "Popen", side_effect=agy), mock.patch.object(meterkat.os, "killpg"):
            first = poller._fetch_result("antigravity", "Antigravity", meterkat.fetch_antigravity)
        second = poller._fetch_result("antigravity", "Antigravity", meterkat.fetch_antigravity)  # in backoff
        for result in (first, second):
            self.assertEqual(result["status"], "error")
            self.assertIn("timed out", result["error"])
            self.assertNotIn("Rate limited", result["error"])

    def test_output_over_one_mib_stops_the_cli_with_a_clear_error(self):
        big = "x" * (meterkat.ANTIGRAVITY_MAX_OUTPUT + 1)
        agy = FakeAgy([VERSION, (None, big, "")])
        with mock.patch.object(meterkat.subprocess, "Popen", side_effect=agy), \
                mock.patch.object(meterkat.os, "killpg") as killpg, self.assertRaises(meterkat.ProviderError) as ctx:
            meterkat.fetch_antigravity()
        self.assertEqual(str(ctx.exception), meterkat.ANTIGRAVITY_OVERFLOW)
        killpg.assert_called_with(FakeAgy.pid, signal.SIGKILL)

    def test_version_is_read_only_as_a_whole_dotted_number(self):
        match = meterkat.ANTIGRAVITY_VERSION_RE.search
        self.assertEqual(match("agy 1.5.24\n").groups(), ("1", "5", "24"))
        self.assertEqual(match("v1.6.0").groups(), ("1", "6", "0"))
        self.assertEqual(match("agy version 1.5.24.").groups(), ("1", "5", "24"))
        self.assertEqual(match("agy_1.5.24").groups(), ("1", "5", "24"))
        self.assertEqual(match("Antigravity CLI version:1.5.24-beta").groups(), ("1", "5", "24"))
        self.assertIsNone(match("build 20.1.2.3"))
        self.assertIsNone(match("build 1.5.240.1"))
        self.assertIsNone(match("1.5"))

    def test_not_signed_in_is_cached_as_long_as_a_good_reading(self):
        # A signed-out machine never runs agy more often than a signed-in one, and less than a failure.
        self.assertEqual(meterkat.ANTIGRAVITY_SIGNED_OUT_BACKOFF, meterkat.ANTIGRAVITY_MIN_INTERVAL)
        self.assertEqual(meterkat.ANTIGRAVITY_SIGNED_OUT_BACKOFF, 300)
        result, _, _ = self.run_fetch(VERSION, (1, "", "Error: not signed in."))
        self.assertEqual(result["status"], "not_signed_in")
        stamp, cached = meterkat._antigravity_cache["failed"]
        meterkat._antigravity_cache["failed"] = (stamp - 299, cached)
        again, agy, _ = self.run_fetch()
        self.assertIs(again, cached)
        self.assertEqual(agy.calls, [])
        meterkat._antigravity_cache["failed"] = (stamp - 301, cached)
        _, agy, _ = self.run_fetch((0, json.dumps(REPORT), ""))
        self.assertEqual(len(agy.calls), 1)

    def test_version_probe_timeout_backs_off_and_serves_last_good(self):
        good, _, _ = self.run_fetch(VERSION, (0, json.dumps(REPORT), ""))
        meterkat._antigravity_cache.clear()  # a new binary: the version is probed again, and hangs
        with self.assertRaises(meterkat.ProviderError) as ctx:
            self.run_fetch((None, "", ""))
        self.assertTrue(ctx.exception.transient)
        self.assertTrue(ctx.exception.rate_limited)
        self.assertIn("timed out after 5s", str(ctx.exception))
        self.assertNotIn("failed", meterkat._antigravity_cache)
        self.assertNotIn("version", meterkat._antigravity_cache)
        poller = meterkat.Poller()
        poller.last_good["antigravity"] = (meterkat.time.monotonic(), good)
        agy = FakeAgy([(None, "", "")])
        with mock.patch.object(meterkat.subprocess, "Popen", side_effect=agy), mock.patch.object(meterkat.os, "killpg"):
            result = poller._fetch_result("antigravity", "Antigravity", meterkat.fetch_antigravity)
        self.assertIs(result, good)
        self.assertIn("antigravity", poller.backoff_until)

    def test_version_probe_overflow_is_raised_not_cached(self):
        big = "x" * (meterkat.ANTIGRAVITY_MAX_OUTPUT + 1)
        with self.assertRaises(meterkat.ProviderError) as ctx:
            self.run_fetch((0, big, ""))
        self.assertEqual(str(ctx.exception), meterkat.ANTIGRAVITY_OVERFLOW)
        self.assertTrue(ctx.exception.transient)
        self.assertNotIn("failed", meterkat._antigravity_cache)

    def test_verbose_stderr_after_a_normal_exit_still_parses(self):
        noisy = "debug line\n" * (meterkat.ANTIGRAVITY_MAX_OUTPUT // 10 + 1)
        result, _, _ = self.run_fetch(VERSION, (0, json.dumps(REPORT), noisy))
        self.assertEqual(result["status"], "ok")
        self.assertEqual(result["windows"][0]["id"], "five_hour")

    def test_verbose_stderr_while_running_doesnt_stop_a_good_run(self):
        waits = []

        def popen(args, **kwargs):
            proc = mock.Mock(pid=FakeAgy.pid)

            def wait(timeout=None):  # 2 MiB of logging over two size checks, then the report and exit 0
                waits.append(timeout)
                if len(waits) <= 2:
                    kwargs["stderr"].write(b"debug\n" * ((1 << 20) // 6 + 1))
                    raise subprocess.TimeoutExpired(args, timeout)
                kwargs["stdout"].write(json.dumps(REPORT).encode())
                return 0
            proc.wait.side_effect = wait
            return proc
        with mock.patch.object(meterkat.subprocess, "Popen", side_effect=popen), mock.patch.object(meterkat.os, "killpg"):
            code, stdout, stderr = meterkat.run_antigravity("/fake/bin/agy", ["usage"])
        self.assertEqual(code, 0)
        self.assertEqual(len(waits), 3)
        self.assertGreater(len(stderr), 0)
        self.assertEqual(meterkat.parse_antigravity_windows(meterkat.antigravity_json(stdout))[0]["id"], "five_hour")

    def test_runaway_stderr_is_still_stopped_at_its_own_cap(self):
        waits = []

        def popen(args, **kwargs):
            proc = mock.Mock(pid=FakeAgy.pid)

            def wait(timeout=None):  # never exits; 1 MiB of stderr per slice
                waits.append(timeout)
                kwargs["stderr"].write(b"x" * (1 << 20))
                raise subprocess.TimeoutExpired(args, timeout)
            proc.wait.side_effect = wait
            return proc
        with mock.patch.object(meterkat.subprocess, "Popen", side_effect=popen), \
                mock.patch.object(meterkat.os, "killpg"), self.assertRaises(meterkat.ProviderError) as ctx:
            meterkat.run_antigravity("/fake/bin/agy", ["usage"])
        self.assertEqual(str(ctx.exception), meterkat.ANTIGRAVITY_OVERFLOW)
        self.assertEqual(meterkat.ANTIGRAVITY_MAX_STDERR, 8 << 20)
        self.assertEqual(len(waits), 9 + 1)  # 9 slices to pass 8 MiB, then the wait after the kill

    def test_agy_is_stopped_soon_after_its_output_passes_the_cap_while_running(self):
        waits = []

        def popen(args, **kwargs):
            proc = mock.Mock(pid=FakeAgy.pid)

            def wait(timeout=None):  # never exits; writes 256 KiB per slice
                waits.append(timeout)
                kwargs["stdout"].write(b"x" * (256 << 10))
                raise subprocess.TimeoutExpired(args, timeout)
            proc.wait.side_effect = wait
            return proc
        with mock.patch.object(meterkat.subprocess, "Popen", side_effect=popen), \
                mock.patch.object(meterkat.os, "killpg") as killpg, self.assertRaises(meterkat.ProviderError) as ctx:
            meterkat.run_antigravity("/fake/bin/agy", ["usage"])
        self.assertEqual(str(ctx.exception), meterkat.ANTIGRAVITY_OVERFLOW)
        self.assertEqual(waits[0], meterkat.ANTIGRAVITY_POLL_SLICE)
        self.assertLessEqual(meterkat.ANTIGRAVITY_POLL_SLICE, 0.1)
        self.assertEqual(len(waits), 5 + 1)  # 5 slices to pass 1 MiB, then the wait after the kill
        killpg.assert_called_with(FakeAgy.pid, signal.SIGKILL)

    def test_provider_is_marked_untested(self):
        result, _, _ = self.run_fetch(VERSION, (0, json.dumps(REPORT), ""))
        self.assertIs(result["untested"], True)
        meterkat._antigravity_cache.clear()
        result, _, _ = self.run_fetch(VERSION, (1, "", "boom"))
        self.assertIs(result["untested"], True)

    def test_registered_as_a_provider(self):
        self.assertIn(("antigravity", "Antigravity", meterkat.fetch_antigravity), meterkat.PROVIDERS)

    def test_gemini_not_signed_in_points_to_antigravity(self):
        result = meterkat.fetch_gemini()
        self.assertEqual(result["status"], "not_signed_in")
        self.assertIn("Antigravity", result["error"])


if __name__ == "__main__":
    unittest.main()
