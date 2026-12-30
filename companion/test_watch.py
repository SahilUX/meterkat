import contextlib
from datetime import datetime
import io
import json
import os
import tempfile
import threading
import time
import unittest
from unittest import mock

import meterkat

FUTURE = "2099-01-01T00:00:00Z"
PAST = "2000-01-01T00:00:00Z"


def snapshot(generated, windows, status="ok", stale=False, provider="claude"):
    return {
        "generatedAt": generated,
        "providers": [{"id": provider, "status": status, "stale": stale, "error": None, "windows": windows}],
    }


def window(wid, kind, percent, resets=FUTURE, label=None):
    return {"id": wid, "kind": kind, "label": label or wid, "percent": percent, "resetsAt": resets}


class ThresholdTests(unittest.TestCase):
    def test_defaults(self):
        t = meterkat.parse_thresholds(None)
        self.assertEqual(meterkat.threshold_for(t, "session"), 85)
        self.assertEqual(meterkat.threshold_for(t, "weekly"), 95)
        self.assertEqual(meterkat.threshold_for(t, "model"), 95)

    def test_bare_value_sets_every_kind(self):
        t = meterkat.parse_thresholds(["50"])
        for kind in meterkat.WINDOW_KINDS:
            self.assertEqual(meterkat.threshold_for(t, kind), 50)

    def test_per_kind_overrides_and_off(self):
        t = meterkat.parse_thresholds(["80", "session=60", "model=off"])
        self.assertEqual(meterkat.threshold_for(t, "session"), 60)
        self.assertEqual(meterkat.threshold_for(t, "weekly"), 80)
        self.assertIsNone(meterkat.threshold_for(t, "model"))

    def test_rejects_bad_values(self):
        for spec in ("five_hour=80", "session=abc", "session=0", "120"):
            with self.assertRaises(ValueError):
                meterkat.parse_thresholds([spec])


class CheckTests(unittest.TestCase):
    def check(self, snap, *specs):
        return meterkat.watch_check(snap, "claude", meterkat.parse_thresholds(list(specs)))

    def test_below_threshold_is_ok(self):
        key, events = self.check(snapshot("t1", [window("five_hour", "session", 40)]))
        self.assertNotEqual(key, "limit")
        self.assertEqual(events[0]["event"], "OK")

    def test_limit_by_kind_not_label(self):
        snap = snapshot("t1", [window("five_hour", "session", 86, label="Renamed")])
        key, events = self.check(snap)
        self.assertEqual(key, "limit")
        self.assertEqual(events[0]["kind"], "session")
        self.assertEqual(events[0]["resetsAt"], FUTURE)
        self.assertIn("LIMIT claude session", events[0]["message"])

    def test_model_window_uses_its_own_threshold(self):
        snap = snapshot("t1", [window("weekly_fable", "model", 90)])
        self.assertNotEqual(self.check(snap)[0], "limit")
        self.assertEqual(self.check(snap, "model=90")[0], "limit")
        self.assertNotEqual(self.check(snap, "90", "model=off")[0], "limit")

    def test_expired_window_is_ignored(self):
        snap = snapshot("t1", [window("five_hour", "session", 99, resets=PAST)])
        self.assertNotEqual(self.check(snap)[0], "limit")

    def test_key_changes_only_on_ten_point_steps_and_staleness(self):
        a = self.check(snapshot("t1", [window("five_hour", "session", 41)]))[0]
        b = self.check(snapshot("t2", [window("five_hour", "session", 48)]))[0]
        c = self.check(snapshot("t3", [window("five_hour", "session", 51)]))[0]
        d = self.check(snapshot("t4", [window("five_hour", "session", 51)], stale=True))[0]
        self.assertEqual(a, b)
        self.assertNotEqual(b, c)
        self.assertNotEqual(c, d)

    def test_absent_and_error_status_warn(self):
        self.assertEqual(self.check({"providers": []})[1][0]["event"], "WARN")
        key, events = self.check(snapshot("t1", [], status="error"))
        self.assertEqual(key, "status-error")
        self.assertEqual(events[0]["event"], "WARN")


class CommandTests(unittest.TestCase):
    def run_watch(self, responses, *flags):
        args = meterkat.build_parser().parse_args(["watch", "--port", "47301", *flags])
        calls = []

        def fake_get(port, path, token=None, timeout=3):
            calls.append(path)
            if path == "/health":
                return 200, getattr(self, "health", {"ok": True, "pollSeconds": 120})
            return responses.pop(0)

        out = io.StringIO()
        with mock.patch.object(meterkat, "local_get", side_effect=fake_get), \
                mock.patch.object(meterkat.time, "sleep") as sleep, \
                contextlib.redirect_stdout(out), contextlib.redirect_stderr(io.StringIO()):
            code = meterkat.cmd_watch(args, {"port": 47300, "token": "t"})
        return code, out.getvalue().splitlines(), [c for c in calls if c != "/health"], sleep

    def test_once_ok_and_limit(self):
        code, lines, _, _ = self.run_watch([(200, snapshot("t1", [window("five_hour", "session", 40)]))], "--once")
        self.assertEqual(code, 0)
        self.assertTrue(lines[0].startswith("OK claude"))
        code, lines, _, _ = self.run_watch([(200, snapshot("t1", [window("five_hour", "session", 40)]))],
                                           "--once", "--at", "30")
        self.assertEqual(code, 3)
        self.assertTrue(lines[0].startswith("LIMIT claude session"))

    def test_once_unavailable_exits_1(self):
        code, lines, _, _ = self.run_watch([(None, None)], "--once")
        self.assertEqual(code, 1)
        self.assertTrue(lines[0].startswith("ERROR"))

    def assert_once_no_reading(self, snap, *flags):
        code, lines, _, _ = self.run_watch([(200, snap)], "--once", *flags)
        self.assertEqual(code, meterkat.WATCH_NO_READING_EXIT)
        self.assertEqual(code, 4)
        self.assertEqual(len(lines), 1)
        return lines[0]

    def test_once_not_signed_in_exits_4(self):
        line = self.assert_once_no_reading(snapshot("t1", [], status="not_signed_in"))
        self.assertTrue(line.startswith("WARN claude status not_signed_in"))

    def test_once_error_status_exits_4(self):
        snap = snapshot("t1", [window("five_hour", "session", 40)], status="error")
        self.assertTrue(self.assert_once_no_reading(snap).startswith("WARN claude status error"))

    def test_once_absent_provider_exits_4(self):
        line = self.assert_once_no_reading(snapshot("t1", [window("a", "session", 40)], provider="openai"))
        self.assertTrue(line.startswith("WARN claude not tracked"))

    def test_once_stale_exits_4(self):
        line = self.assert_once_no_reading(snapshot("t1", [window("five_hour", "session", 40)], stale=True))
        self.assertEqual(line, "WARN no usable reading: claude STALE: five_hour 40%")

    def test_once_no_windows_exits_4(self):
        line = self.assert_once_no_reading(snapshot("t1", []))
        self.assertEqual(line, "WARN no usable reading: claude: no limits reported")

    def test_once_all_windows_expired_exits_4(self):
        snap = snapshot("t1", [window("five_hour", "session", 99, resets=PAST),
                               window("weekly", "weekly", 10, resets=PAST)])
        line = self.assert_once_no_reading(snap)
        self.assertEqual(line, "WARN no usable reading: claude: five_hour 99% (expired), weekly 10% (expired)")

    def test_once_no_reading_json_stays_valid(self):
        snap = snapshot("t1", [window("five_hour", "session", 40)], stale=True)
        event = json.loads(self.assert_once_no_reading(snap, "--json"))
        self.assertEqual((event["event"], event["stale"]), ("WARN", True))
        self.assertEqual(event["windows"][0]["percent"], 40.0)
        self.assertNotIn("message", event)
        event = json.loads(self.assert_once_no_reading(snapshot("t1", [], status="error"), "--json"))
        self.assertEqual((event["event"], event["status"]), ("WARN", "error"))

    def test_once_stale_at_threshold_is_still_limit(self):
        code, lines, _, _ = self.run_watch([(200, snapshot("t1", [window("five_hour", "session", 90)], stale=True))],
                                           "--once")
        self.assertEqual(code, 3)
        self.assertTrue(lines[0].startswith("LIMIT claude session"))

    def test_once_fresh_reading_exits_0(self):
        code, lines, _, _ = self.run_watch([(200, snapshot("t1", [window("five_hour", "session", 40)]))], "--once")
        self.assertEqual(code, 0)
        self.assertEqual(lines, ["OK claude: five_hour 40%"])

    def test_once_some_windows_live_exits_0(self):
        snaps = [
            snapshot("t1", [window("five_hour", "session", 99, resets=PAST), window("weekly", "weekly", 10)]),
            snapshot("t1", [window("credit", "credit", 10, resets=None)]),  # no reset time isn't expired
        ]
        for snap in snaps:
            self.assertEqual(self.run_watch([(200, snap)], "--once")[0], 0)

    def test_without_once_no_reading_keeps_waiting(self):
        responses = [
            (200, {"generatedAt": "t1", "providers": []}),
            (200, snapshot("t2", [], status="not_signed_in")),
            (200, snapshot("t3", [window("five_hour", "session", 40)], stale=True)),
            (200, snapshot("t4", [])),
            (200, snapshot("t5", [window("five_hour", "session", 99, resets=PAST)])),
            (200, snapshot("t6", [window("five_hour", "session", 90)])),
        ]
        code, lines, paths, _ = self.run_watch(responses)
        self.assertEqual(code, 3)
        self.assertEqual(len(paths), 6)
        self.assertEqual(lines[2:5], ["OK claude STALE: five_hour 40%", "OK claude: no limits reported",
                                      "OK claude: five_hour 99% (expired)"])
        self.assertTrue(lines[0].startswith("WARN claude not tracked"))
        self.assertTrue(lines[1].startswith("WARN claude status not_signed_in"))
        self.assertTrue(lines[5].startswith("LIMIT claude session"))

    def test_bad_threshold_exits_2(self):
        self.assertEqual(self.run_watch([], "--at", "bogus=1")[0], 2)

    def test_long_polls_and_prints_only_changes(self):
        responses = [
            (200, snapshot("t1", [window("five_hour", "session", 41)])),
            (200, snapshot("t2", [window("five_hour", "session", 45)])),
            (200, snapshot("t3", [window("five_hour", "session", 88)])),
        ]
        code, lines, paths, _ = self.run_watch(responses)
        self.assertEqual(code, 3)
        self.assertEqual(len(lines), 2)  # OK once, then LIMIT
        self.assertEqual(paths[0], "/v1/usage")
        self.assertIn("since=t1", paths[1])
        self.assertIn("since=t2", paths[2])
        self.assertTrue(all("refresh" not in p for p in paths))

    def test_json_events(self):
        code, lines, _, _ = self.run_watch([(200, snapshot("t1", [window("five_hour", "session", 90)]))], "--json")
        event = json.loads(lines[0])
        self.assertEqual(code, 3)
        self.assertEqual((event["event"], event["kind"], event["threshold"]), ("LIMIT", "session", 85))
        self.assertNotIn("message", event)

    def test_old_companion_without_long_poll_backs_off(self):
        same = (200, snapshot("t1", [window("five_hour", "session", 41)]))
        responses = [same, same, (200, snapshot("t2", [window("five_hour", "session", 90)]))]
        code, _, _, sleep = self.run_watch(responses)
        self.assertEqual(code, 3)
        sleep.assert_called_with(meterkat.WATCH_FALLBACK_SLEEP)



def two(generated, claude, openai):
    """A snapshot carrying both providers; each argument is a percent or a (percent, status) pair."""
    provs = []
    for pid, val in (("claude", claude), ("openai", openai)):
        pct, status = val if isinstance(val, tuple) else (val, "ok")
        provs.append({"id": pid, "status": status, "stale": False, "error": None,
                      "windows": [window("five_hour", "session", pct)]})
    return {"generatedAt": generated, "providers": provs}


class InterruptTests(unittest.TestCase):
    run_watch = CommandTests.run_watch
    def run_interrupted(self, exc):
        calls = []

        def fake_get(port, path, token=None, timeout=3):
            calls.append(path)
            if path == "/health":
                return 200, {"ok": True, "pollSeconds": 120}
            if len(calls) == 1:
                return 200, snapshot("t1", [window("five_hour", "session", 40)])
            raise exc

        args = meterkat.build_parser().parse_args(["watch", "--port", "47301"])
        out, err = io.StringIO(), io.StringIO()
        with mock.patch.object(meterkat, "local_get", side_effect=fake_get), \
                contextlib.redirect_stdout(out), contextlib.redirect_stderr(err):
            code = meterkat.cmd_watch(args, {"port": 47300, "token": "t"})
        return code, out.getvalue(), err.getvalue()

    def test_keyboard_interrupt_exits_130_without_traceback(self):
        code, out, err = self.run_interrupted(KeyboardInterrupt())
        self.assertEqual(code, 130)
        self.assertTrue(out.startswith("OK claude"))
        self.assertEqual(err, "meterkat watch: stopped\n")

    def test_sigterm_exits_143_without_traceback(self):
        code, _, err = self.run_interrupted(meterkat.WatchStopped(meterkat.signal.SIGTERM))
        self.assertEqual(code, 143)
        self.assertEqual(err, "meterkat watch: stopped\n")

    def test_real_signal_delivered_during_poll(self):
        def fake_get(port, path, token=None, timeout=3):
            if path == "/health":
                return 200, {"ok": True, "pollSeconds": 120}
            meterkat.signal.raise_signal(meterkat.signal.SIGTERM)
            time.sleep(1)
            return None, None

        args = meterkat.build_parser().parse_args(["watch", "--port", "47301"])
        before = meterkat.signal.getsignal(meterkat.signal.SIGTERM)
        err = io.StringIO()
        with mock.patch.object(meterkat, "local_get", side_effect=fake_get), \
                contextlib.redirect_stdout(io.StringIO()), contextlib.redirect_stderr(err):
            code = meterkat.cmd_watch(args, {"port": 47300, "token": "t"})
        self.assertEqual(code, 143)
        self.assertIs(meterkat.signal.getsignal(meterkat.signal.SIGTERM), before)

    def test_broken_pipe_exits_quietly(self):
        args = meterkat.build_parser().parse_args(["watch", "--port", "47301"])
        err = io.StringIO()
        with mock.patch.object(meterkat, "local_get",
                               return_value=(200, snapshot("t1", [window("five_hour", "session", 40)]))), \
                mock.patch.object(meterkat.os, "dup2"), \
                mock.patch("builtins.print", side_effect=BrokenPipeError), \
                contextlib.redirect_stderr(err):
            code = meterkat.cmd_watch(args, {"port": 47300, "token": "t"})
        self.assertEqual(code, 141)
        self.assertEqual(err.getvalue(), "")

    def test_transient_failure_prints_one_error_then_keeps_going(self):
        responses = [
            (200, snapshot("t1", [window("five_hour", "session", 40)])),
            (None, None),  # timeout or reset inside local_get
            (None, None),
            (200, snapshot("t2", [window("five_hour", "session", 41)])),
            (200, snapshot("t3", [window("five_hour", "session", 90)])),
        ]
        code, lines, _, _ = self.run_watch(responses)
        self.assertEqual(code, 3)
        self.assertEqual([l.split(" ")[0] for l in lines], ["OK", "ERROR", "OK", "LIMIT"])

    def test_local_get_turns_timeouts_and_resets_into_none(self):
        for exc in (socket_timeout(), ConnectionResetError(), http_incomplete()):
            opener = mock.Mock()
            opener.open.side_effect = exc
            with mock.patch.object(meterkat.urllib.request, "build_opener", return_value=opener):
                self.assertEqual(meterkat.local_get(1, "/v1/usage"), (None, None))
        resp = mock.MagicMock()
        resp.__enter__.return_value.read.side_effect = ConnectionResetError()
        opener = mock.Mock()
        opener.open.return_value = resp
        with mock.patch.object(meterkat.urllib.request, "build_opener", return_value=opener):
            self.assertEqual(meterkat.local_get(1, "/v1/usage"), (None, None))


def socket_timeout():
    import socket
    return socket.timeout("timed out")


def http_incomplete():
    import http.client
    return http.client.IncompleteRead(b"x")


class MultiProviderTests(unittest.TestCase):
    run_watch = CommandTests.run_watch

    def test_continuous_one_trips_other_keeps_going(self):
        responses = [
            (200, two("t1", 40, 40)),
            (200, two("t2", 90, 40)),   # claude trips; openai continues
            (200, two("t3", 90, 50)),   # openai moves 10 points: prints; claude silent
            (200, two("t4", 90, 90)),   # openai trips: exit 3
        ]
        code, lines, paths, _ = self.run_watch(responses, "--provider", "claude", "--provider", "openai")
        self.assertEqual(code, 3)
        self.assertEqual(len(paths), 4)
        self.assertEqual(lines, [
            "OK claude: five_hour 40%", "OK openai: five_hour 40%",
            "LIMIT claude session (five_hour) 90%% >= 85%%, resets %s (resetsAt %s)"
            % (meterkat.local_time(FUTURE), FUTURE),
            "OK openai: five_hour 50%",
            "LIMIT openai session (five_hour) 90%% >= 85%%, resets %s (resetsAt %s)"
            % (meterkat.local_time(FUTURE), FUTURE),
        ])

    def test_unchanged_provider_prints_once(self):
        responses = [(200, two("t1", 40, 40)), (200, two("t2", 42, 40)), (200, two("t3", 42, 95)),
                     (200, two("t4", 95, 95))]
        code, lines, _, _ = self.run_watch(responses, "--provider", "claude,openai")
        self.assertEqual(code, 3)
        self.assertEqual([l.split(":")[0].split(" (")[0] for l in lines],
                         ["OK claude", "OK openai", "LIMIT openai session", "LIMIT claude session"])

    def test_exit_on_any(self):
        responses = [(200, two("t1", 40, 40)), (200, two("t2", 40, 90))]
        code, lines, paths, _ = self.run_watch(responses, "--provider", "claude", "--provider", "openai",
                                               "--exit-on-any")
        self.assertEqual(code, 3)
        self.assertEqual(len(paths), 2)
        self.assertTrue(lines[-1].startswith("LIMIT openai session"))

    def test_once_precedence(self):
        both = ("--provider", "claude", "--provider", "openai")
        code, lines, _, _ = self.run_watch([(200, two("t1", 40, 40))], "--once", *both)
        self.assertEqual((code, len(lines)), (0, 2))
        code, lines, _, _ = self.run_watch([(200, two("t1", 40, (40, "error")))], "--once", *both)
        self.assertEqual(code, 4)
        self.assertEqual(len(lines), 2)
        self.assertTrue(lines[0].startswith("OK claude") and lines[1].startswith("WARN openai status error"))
        code, lines, _, _ = self.run_watch([(200, two("t1", 90, (40, "error")))], "--once", *both)
        self.assertEqual(code, 3)
        self.assertEqual(len(lines), 2)
        code, lines, _, _ = self.run_watch([(200, two("t1", (40, "error"), 90))], "--once", *both)
        self.assertEqual(code, 3)

    def test_once_unreachable_prints_one_error(self):
        code, lines, _, _ = self.run_watch([(None, None)], "--once", "--provider", "claude,openai")
        self.assertEqual(code, 1)
        self.assertEqual(len(lines), 1)
        self.assertTrue(lines[0].startswith("ERROR"))

    def test_json_events_name_provider(self):
        code, lines, _, _ = self.run_watch([(200, two("t1", 40, 90))], "--once", "--json",
                                           "--provider", "claude", "--provider", "openai")
        self.assertEqual(code, 3)
        self.assertEqual([(json.loads(l)["provider"], json.loads(l)["event"]) for l in lines],
                         [("claude", "OK"), ("openai", "LIMIT")])

    def test_duplicate_provider_counts_once(self):
        code, lines, _, _ = self.run_watch([(200, two("t1", 40, 40))], "--once",
                                           "--provider", "claude", "--provider", "claude,claude")
        self.assertEqual(code, 0)
        self.assertEqual(lines, ["OK claude: five_hour 40%"])
        # one distinct provider: its LIMIT ends the run, no waiting for a second trip
        code, _, paths, _ = self.run_watch([(200, two("t1", 90, 40))], "--provider", "claude", "--provider", "claude")
        self.assertEqual((code, len(paths)), (3, 1))

    def test_default_is_claude_only(self):
        code, lines, _, _ = self.run_watch([(200, two("t1", 40, 90))], "--once")
        self.assertEqual((code, lines), (0, ["OK claude: five_hour 40%"]))

    def test_unknown_provider_exits_2(self):
        for flags in (["--provider", "nope"], ["--provider", "claude", "--provider", "nope"],
                      ["--provider", "claude,nope"]):
            err = io.StringIO()
            with contextlib.redirect_stderr(err), self.assertRaises(SystemExit) as cm:
                meterkat.build_parser().parse_args(["watch", *flags])
            self.assertEqual(cm.exception.code, 2)
            self.assertIn("nope", err.getvalue())


class ReadingAgeTests(unittest.TestCase):
    NOW = 1_800_000_000.0
    run_watch = CommandTests.run_watch

    def aged(self, minutes, generated="t1", percent=40):
        snap = snapshot(generated, [window("five_hour", "session", percent)])
        if minutes is not None:
            fetched = time.strftime("%Y-%m-%dT%H:%M:%SZ", time.gmtime(self.NOW - minutes * 60))
            snap["providers"][0]["fetchedAt"] = fetched
        return (200, snap)

    def run_at(self, responses, *flags):
        with mock.patch.object(meterkat.time, "time", return_value=self.NOW):
            return self.run_watch(responses, *flags)

    def test_once_old_reading_exits_4(self):
        code, lines, _, _ = self.run_at([self.aged(50)], "--once")
        self.assertEqual(code, 4)
        self.assertEqual(lines, ["WARN claude reading is 50 min old: five_hour 40%"])

    def test_once_recent_reading_exits_0(self):
        code, lines, _, _ = self.run_at([self.aged(2)], "--once")
        self.assertEqual((code, lines), (0, ["OK claude: five_hour 40%"]))

    def test_once_missing_fetched_at_unchanged(self):
        code, lines, _, _ = self.run_at([self.aged(None)], "--once")
        self.assertEqual((code, lines), (0, ["OK claude: five_hour 40%"]))
        snap = self.aged(None)[1]
        snap["providers"][0]["fetchedAt"] = "garbage"
        self.assertEqual(self.run_at([(200, snap)], "--once")[0], 0)

    def test_once_old_reading_at_threshold_is_still_limit(self):
        code, lines, _, _ = self.run_at([self.aged(50, percent=90)], "--once")
        self.assertEqual(code, 3)
        self.assertTrue(lines[0].startswith("LIMIT claude session"))

    def test_continuous_warns_once_and_clears(self):
        responses = [self.aged(2, "t1"), self.aged(16, "t2"), self.aged(20, "t3"), self.aged(1, "t4"),
                     self.aged(1, "t5", percent=90)]
        code, lines, paths, _ = self.run_at(responses)
        self.assertEqual(code, 3)
        self.assertEqual(len(paths), 5)
        self.assertEqual(lines[0], "OK claude: five_hour 40%")
        self.assertEqual(lines[1], "WARN claude reading is 16 min old: five_hour 40%")
        self.assertEqual(lines[2], "OK claude: five_hour 40%")
        self.assertTrue(lines[3].startswith("LIMIT claude session"))
        self.assertEqual(len(lines), 4)

    def aged_stale(self, minutes, generated="t1"):
        code, snap = self.aged(minutes, generated)
        snap["providers"][0].update(stale=True, error="Token expired; run claude to sign in again")
        return code, snap

    def test_stale_old_keeps_stale_line_once(self):
        code, lines, _, _ = self.run_at([self.aged_stale(50)], "--once")
        self.assertEqual(code, 4)
        self.assertEqual(lines, ["WARN no usable reading: claude STALE (Token expired; run claude to sign in again): "
                                 "five_hour 40%"])

    def test_stale_old_continuous_keeps_error_and_json(self):
        code, lines, _, _ = self.run_at([self.aged_stale(50, "t1"), self.aged_stale(51, "t2"),
                                         self.aged(1, "t3", percent=90)])
        self.assertEqual(lines[0], "OK claude STALE (Token expired; run claude to sign in again): five_hour 40%")
        self.assertTrue(lines[1].startswith("LIMIT"))
        code, lines, _, _ = self.run_at([self.aged_stale(50, "t1"), self.aged(1, "t2", percent=90)], "--json")
        event = json.loads(lines[0])
        self.assertEqual((event["event"], event["stale"]), ("OK", True))
        self.assertIn("Token expired", event["error"])

    def test_limit_scales_with_poll_interval(self):
        self.health = {"ok": True, "pollSeconds": 1800}  # limit 90 min
        self.assertEqual(self.run_at([self.aged(50)], "--once")[0], 0)
        self.assertEqual(self.run_at([self.aged(100)], "--once")[0], 4)

    def test_age_rule_off_when_polling_off_default_when_unreported(self):
        self.health = {"ok": True, "pollSeconds": 0}
        code, lines, _, _ = self.run_at([self.aged(500)], "--once")
        self.assertEqual(code, 0)
        self.assertTrue(lines[0].startswith("WARN the service runs with --poll-seconds 0"))
        self.health = {"ok": True}
        self.assertEqual(self.run_at([self.aged(50)], "--once")[0], 4)
        self.assertEqual(self.run_at([self.aged(5)], "--once")[0], 0)

    def test_watch_max_age(self):
        self.assertEqual(meterkat.watch_max_age(120), 900)
        self.assertEqual(meterkat.watch_max_age(600), 1800)
        self.assertIsNone(meterkat.watch_max_age(0))
        self.assertEqual(meterkat.watch_max_age(None), 900)

    def test_age_crosses_limit_with_same_percent(self):
        code, lines, _, _ = self.run_at([self.aged(14, "t1"), self.aged(16, "t2"), self.aged(17, "t3"),
                                         self.aged(1, "t4"), self.aged(1, "t5", percent=90)])
        self.assertEqual(code, 3)
        self.assertEqual(lines[:3], ["OK claude: five_hour 40%", "WARN claude reading is 16 min old: five_hour 40%",
                                     "OK claude: five_hour 40%"])
        self.assertEqual(len(lines), 4)

    def test_continuous_json_event(self):
        code, lines, _, _ = self.run_at([self.aged(30, "t1"), self.aged(30, "t2", percent=90)], "--json")
        event = json.loads(lines[0])
        self.assertEqual((event["event"], event["readingAgeSeconds"]), ("WARN", 1800))


class WaitNewerTests(unittest.TestCase):
    def test_wakes_on_new_snapshot_and_times_out(self):
        poller = meterkat.Poller(cache_seconds=0)
        poller.snapshot, poller.snapshot_time = {"generatedAt": "t1"}, time.monotonic()
        started = time.monotonic()
        self.assertEqual(poller.wait_newer("t1", 0.05)["generatedAt"], "t1")
        self.assertGreaterEqual(time.monotonic() - started, 0.04)

        def publish():
            time.sleep(0.05)
            with poller.lock:
                poller.snapshot = {"generatedAt": "t2"}
                poller.updated.notify_all()

        threading.Thread(target=publish).start()
        self.assertEqual(poller.wait_newer("t1", 5)["generatedAt"], "t2")

    def test_returns_at_once_when_already_newer(self):
        poller = meterkat.Poller()
        poller.snapshot = {"generatedAt": "t2"}
        with mock.patch.object(poller, "build") as build:
            self.assertEqual(poller.wait_newer("t1", 5)["generatedAt"], "t2")
        build.assert_not_called()


class SnapshotShapeTests(unittest.TestCase):
    def test_percent_is_rounded(self):
        self.assertEqual(meterkat.make_window("m", "monthly", "M", 4.099999999999994, None, None)["percent"], 4.1)

    def test_unknown_kind_is_rejected(self):
        with self.assertRaises(AssertionError):
            meterkat.make_window("x", "fortnightly", "X", 1, None, None)

    def test_stale_is_always_present(self):
        poller = meterkat.Poller()
        poller.cost_cache_time = time.monotonic()
        good = meterkat.provider_result("claude", "Claude")
        with mock.patch.object(meterkat, "PROVIDERS", [("claude", "Claude", lambda: good)]), \
                mock.patch.object(meterkat, "disabled_providers", return_value=set()):
            snap = poller.build()
        self.assertIs(snap["providers"][0]["stale"], False)

    def test_build_does_not_wait_for_the_cost_scan(self):
        poller = meterkat.Poller()
        release = threading.Event()
        def slow_scan(**_):
            release.wait(10)
            return {"claude": {"weekUSD": 1.0}}
        good = meterkat.provider_result("claude", "Claude")
        with mock.patch.object(meterkat, "PROVIDERS", [("claude", "Claude", lambda: good)]), \
                mock.patch.object(meterkat, "disabled_providers", return_value=set()), \
                mock.patch.object(meterkat.api_cost, "estimates", side_effect=slow_scan):
            started = time.monotonic()
            poller.snapshot = poller.build()
            self.assertLess(time.monotonic() - started, 5)
            self.assertNotIn("apiCost", poller.snapshot["providers"][0])
            release.set()
            deadline = time.monotonic() + 5
            while time.monotonic() < deadline and "apiCost" not in poller.snapshot["providers"][0]:
                time.sleep(0.01)
        self.assertEqual(poller.snapshot["providers"][0]["apiCost"], {"weekUSD": 1.0})


if __name__ == "__main__":
    unittest.main()


NOW = 1_800_000_000


def rate_history(provider="claude", wid="five_hour", points=()):
    return {"series": [{"provider": provider, "window": wid, "points": [list(p) for p in points]}]}


def ramp(start, end, minutes=9, n=6):
    """n points over the last 9 minutes (inside a 10-minute span), rising from start to end, the last one at the real now."""
    now = time.time()
    return [[now - minutes * 60 + i * minutes * 60 / (n - 1), start + (end - start) * i / (n - 1)]
            for i in range(n)]


class RateSpecTests(unittest.TestCase):
    def test_default_is_no_rate(self):
        self.assertEqual(meterkat.parse_rates(None), {})

    def test_bare_applies_to_every_kind(self):
        r = meterkat.parse_rates(["10/10m"])
        for kind in meterkat.WINDOW_KINDS:
            self.assertEqual(r[kind], (10.0, 10.0))

    def test_per_kind_hours_and_off(self):
        r = meterkat.parse_rates(["10/10m", "session=15/1h", "model=off"])
        self.assertEqual(r["session"], (15.0, 60.0))
        self.assertEqual(r["weekly"], (10.0, 10.0))
        self.assertIsNone(r["model"])

    def test_rejects_bad_specs(self):
        for spec in ("10", "0/10m", "10/0m", "-5/10m", "x/10m", "10/10d", "five_hour=10/10m", "session=abc",
                     "10/" + "9" * 400 + "m", "9" * 400 + "/10m"):
            with self.assertRaises(ValueError, msg=spec):
                meterkat.parse_rates([spec])


class RiseTests(unittest.TestCase):
    def test_rise_is_latest_minus_lowest_in_span(self):
        pts = [[NOW - 900, 5], [NOW - 600, 20], [NOW - 300, 22], [NOW, 31]]
        self.assertEqual(meterkat.watch_rise(pts, 10, NOW), 11)  # the 5 is outside the 10-minute span

    def test_reset_in_span_ignores_older_points(self):
        pts = [[NOW - 500, 90], [NOW - 300, 95], [NOW - 200, 2], [NOW, 6]]
        self.assertEqual(meterkat.watch_rise(pts, 10, NOW), 4)

    def test_too_few_points_is_no_verdict(self):
        self.assertIsNone(meterkat.watch_rise([[NOW, 40]], 10, NOW))
        self.assertIsNone(meterkat.watch_rise([[NOW - 300, 90], [NOW, 2]], 10, NOW))  # reset leaves one point
        self.assertIsNone(meterkat.watch_rise([], 10, NOW))

    def test_the_percent_at_the_start_of_the_span_is_interpolated(self):
        self.assertAlmostEqual(meterkat.watch_rise([[NOW - 900, 10], [NOW, 40]], 10, NOW), 20)
        self.assertAlmostEqual(meterkat.watch_rise([[NOW - 3600, 40], [NOW, 60]], 10, NOW), 20 / 6)

    def test_a_rise_of_exactly_the_limit_reaches_it(self):
        # 3.2 points every 192 s is 10 in 10 minutes; unrounded, many of these come out just below it.
        for tenths in range(600):
            pts = [[NOW - 192 * k, round(tenths / 10 + 3.2 * (6 - k), 1)] for k in range(7)]
            self.assertGreaterEqual(meterkat.watch_rise(pts, 10, NOW), 10, tenths)

    def test_the_percent_before_a_reset_is_not_a_baseline(self):
        self.assertEqual(meterkat.watch_rise([[NOW - 700, 1], [NOW - 650, 90], [NOW - 300, 2], [NOW, 6]], 10, NOW), 4)

    def test_switching_account_and_back_is_not_a_rise(self):
        self.assertEqual(meterkat.watch_rise([[NOW - 700, 59], [NOW - 480, 60], [NOW - 360, 12], [NOW - 240, 13],
                                              [NOW - 120, 60], [NOW, 61]], 10, NOW),
                         round(61 - (59 + 100 / 220), 9))

    def test_returning_a_point_lower_is_not_a_rise(self):
        self.assertEqual(meterkat.watch_rise([[NOW - 480, 60], [NOW - 360, 12], [NOW - 240, 12], [NOW, 59]], 10, NOW), 0)

    def test_heavy_use_after_a_refill_is_a_rise(self):
        for readings, rise in (((8, 0, 8, 14), 14), ((8, 0, 4, 8, 12), 12), ((40, 0, 20, 41), 41),
                               ((20, 1, 11, 21), 20), ((20, 1, 11, 21, 31), 30), ((6, 1, 4, 7, 10, 13), 12)):
            pts = [[NOW - 120 * (len(readings) - 1 - i), y] for i, y in enumerate(readings)]
            self.assertEqual(meterkat.watch_rise(pts, 10, NOW), rise, readings)

    def test_a_small_correction_is_not_a_reset(self):
        self.assertEqual(meterkat.watch_rise([[NOW - 480, 40], [NOW - 360, 48], [NOW - 240, 47], [NOW, 55]], 10, NOW), 15)


class RecordedRateTests(unittest.TestCase):
    """Polls go through the real History.record, history_payload and watch_rate_check."""

    def trips(self, readings, rate, window_seconds=18000, resets_at=False):
        """readings: [(epoch, percent)]; returns the RATE events at the last one."""
        now = readings[-1][0]
        resets = meterkat.normalize_time(now + 3600 if resets_at is False else resets_at) if resets_at is not None else None
        with tempfile.TemporaryDirectory() as folder:
            history = meterkat.History(os.path.join(folder, "history.json"))
            with mock.patch.object(history, "_save"):
                for t, pct in readings:
                    win = {"id": "w", "kind": "session", "label": "W", "percent": pct, "resetsAt": resets,
                           "windowSeconds": window_seconds}
                    snap = {"providers": [{"id": "claude", "status": "ok", "stale": False,
                                           "fetchedAt": meterkat.normalize_time(t), "windows": [win]}]}
                    with mock.patch.object(meterkat.time, "time", return_value=t):
                        history.record(snap)
            rates = meterkat.parse_rates([rate])
            with mock.patch.object(meterkat.time, "time", return_value=now):
                payload = meterkat.history_payload(history, snap, recent_minutes=rates["session"][1])
        return meterkat.watch_rate_check(snap, payload, "claude", rates, now=now)[1], payload["series"][0]

    def test_a_jump_after_a_flat_stretch_always_trips(self):
        for poll in (120, 123, 130):
            for rate in ("10/10m", "10/5m"):
                for flat in range(2, 32):
                    with self.subTest(poll=poll, rate=rate, flat=flat):
                        readings = [(NOW + i * poll, 40) for i in range(flat)] + [(NOW + flat * poll, 60)]
                        events, _ = self.trips(readings, rate)
                        self.assertEqual([e["rise"] for e in events], [20])

    def test_an_hour_on_another_account_is_not_a_rise(self):
        readings = [(NOW - 4320, 60)] + [(NOW - 4200 + 120 * i, 12 + i / 34) for i in range(34)] + [(NOW - 120, 60), (NOW, 61)]
        for reset in (NOW + 3600, None):
            with self.subTest(reset=reset):
                self.assertEqual(self.trips(readings, "10/10m", resets_at=reset)[0], [])

    def test_a_long_series_keeps_its_recent_low(self):
        start = NOW - 1200 * 600
        readings = [(start + i * 600, 10 + i * 0.03) for i in range(1200)]
        last_t, last = readings[-1]
        readings += [(last_t + 120 * i, last + 3 * i) for i in range(1, 6)]
        events, series = self.trips(readings, "10/10m", window_seconds=30 * 86400)
        self.assertEqual(len(series["points"]), meterkat.HISTORY_SERVED_POINTS)
        self.assertEqual(len(events), 1)
        self.assertAlmostEqual(events[0]["rise"], 15, delta=0.1)

    def test_an_outage_is_not_a_jump(self):
        events, _ = self.trips([(NOW, 40), (NOW + 120, 40), (NOW + 7200, 60)], "10/10m")
        self.assertEqual(events, [])

    def test_a_climb_under_the_limit_never_trips(self):
        gaps = [62, 180, 95, 140, 71, 166, 120, 88, 153, 110]
        for name, rate, per_minute, polls in (("uneven", "10/10m", 0.9, gaps * 6), ("short", "10/5m", 1.7, [122] * 40),
                                              ("slow", "10/10m", 0.7, [900] * 9), ("slower", "10/10m", 0.4, [1800] * 9)):
            times = [NOW]
            for gap in polls:
                times.append(times[-1] + gap)
            readings = [(t, round((t - NOW) / 60 * per_minute, 1)) for t in times]
            for end in range(3, len(readings) + 1):
                with self.subTest(name=name, end=end):
                    self.assertEqual(self.trips(readings[:end], rate)[0], [])

    def test_a_jump_shows_through_a_small_correction(self):
        percents = [40] * 8 + [44, 48, 47, 51, 55]
        events, _ = self.trips([(NOW + i * 120, y) for i, y in enumerate(percents)], "10/10m")
        self.assertEqual([e["rise"] for e in events], [15])

    def test_a_jump_trips_after_missed_polls(self):
        for flat in range(2, 14):
            for missed in (1, 2, 3):
                with self.subTest(flat=flat, missed=missed):
                    readings = [(NOW + i * 122, 40) for i in range(flat)]
                    events, _ = self.trips(readings + [(readings[-1][0] + (missed + 1) * 122, 60)], "10/10m")
                    self.assertEqual(len(events), 1)

    def test_a_change_also_stores_the_last_reading_before_it(self):
        _, series = self.trips([(NOW, 40), (NOW + 120, 40), (NOW + 240, 40), (NOW + 360, 60), (NOW + 480, 61)], "10/10m")
        self.assertEqual([(t - NOW, y) for t, y in series["points"]], [(0, 40), (240, 40), (360, 60), (480, 61)])

    def test_history_has_no_recent_points_unless_asked(self):
        snap = {"providers": [{"id": "claude", "status": "ok", "windows": [{"id": "w", "percent": 1.0}]}]}
        self.assertNotIn("recent", meterkat.history_payload(None, snap)["series"][0])


class RateCommandTests(unittest.TestCase):
    def run_watch(self, snaps, histories, *flags):
        """snaps and histories are lists consumed per poll; a history of None fails the fetch."""
        args = meterkat.build_parser().parse_args(["watch", "--port", "47301", *flags])
        calls = []

        def fake_get(port, path, token=None, timeout=3):
            calls.append(path)
            if path == "/health":
                return 200, {"ok": True, "pollSeconds": 120}
            if path.startswith("/v1/history"):
                h = histories.pop(0)
                return (None, None) if h is None else (200, h)
            return snaps.pop(0)

        out = io.StringIO()
        with mock.patch.object(meterkat, "local_get", side_effect=fake_get), \
                mock.patch.object(meterkat.time, "sleep"), \
                contextlib.redirect_stdout(out), contextlib.redirect_stderr(io.StringIO()):
            code = meterkat.cmd_watch(args, {"port": 47300, "token": "t"})
        return code, out.getvalue().splitlines(), calls

    def snap(self, generated="t1", pct=40):
        return (200, snapshot(generated, [window("five_hour", "session", pct, label="5-hour")]))

    def test_bad_rate_exits_2(self):
        for spec in ("10", "0/10m", "bogus=10/10m"):
            self.assertEqual(self.run_watch([], [], "--rate", spec)[0], 2)

    def test_no_history_fetch_without_rate(self):
        code, _, calls = self.run_watch([self.snap()], [], "--once")
        self.assertEqual(code, 0)
        self.assertFalse([c for c in calls if c.startswith("/v1/history")])

    def test_once_rate_exits_5_and_prints_line(self):
        h = rate_history(points=ramp(30, 45))
        code, lines, calls = self.run_watch([self.snap(pct=45)], [h], "--once", "--rate", "10/10m")
        self.assertEqual(code, 5)
        self.assertEqual([c for c in calls if c.startswith("/v1/history")], ["/v1/history?recent=10"])
        self.assertTrue(lines[0].startswith("OK claude"))
        self.assertEqual(lines[1], "RATE claude session (5-hour) +15 points in 10 min >= 10/10m, at 45%% (resets %s)"
                         % meterkat.local_time(FUTURE))

    def test_once_under_rate_exits_0(self):
        h = rate_history(points=ramp(40, 44))
        self.assertEqual(self.run_watch([self.snap()], [h], "--once", "--rate", "10/10m")[0], 0)

    def test_once_per_kind_off_and_other_kind(self):
        h = rate_history(points=ramp(30, 45))
        self.assertEqual(self.run_watch([self.snap()], [h], "--once", "--rate", "session=off")[0], 0)
        h = rate_history(points=ramp(30, 45))
        self.assertEqual(self.run_watch([self.snap()], [h], "--once", "--rate", "weekly=10/10m")[0], 0)

    def test_once_precedence(self):
        over = lambda: rate_history(points=ramp(30, 45))
        # 3 beats 5
        code, _, _ = self.run_watch([self.snap(pct=90)], [over()], "--once", "--rate", "10/10m")
        self.assertEqual(code, 3)
        # 5 beats 4: claude is over the rate, openai has no usable reading
        both = two("t1", 45, (40, "error"))
        h = {"series": rate_history(points=ramp(30, 45))["series"]}
        code, _, _ = self.run_watch([(200, both)], [h], "--once", "--rate", "10/10m",
                                    "--provider", "claude", "--provider", "openai")
        self.assertEqual(code, 5)
        # 4 beats 0
        code, _, _ = self.run_watch([(200, two("t1", 45, (40, "error")))], [rate_history(points=ramp(40, 41))],
                                    "--once", "--rate", "10/10m", "--provider", "claude", "--provider", "openai")
        self.assertEqual(code, 4)

    def test_history_failure_is_unknown_under_once_and_warns(self):
        # a rate guard that couldn't run is unknown (4), not safe (0); a level limit still wins
        code, lines, _ = self.run_watch([self.snap()], [None], "--once", "--rate", "10/10m")
        self.assertEqual(code, 4)
        self.assertEqual([l.split()[0] for l in lines], ["OK", "WARN"])
        self.assertIn("rate unavailable", lines[1])
        code, lines, _ = self.run_watch([self.snap(pct=90)], [None], "--once", "--rate", "10/10m")
        self.assertEqual(code, 3)
        code, _, _ = self.run_watch([(200, snapshot("t1", [], status="error"))], [None], "--once", "--rate", "10/10m")
        self.assertEqual(code, 4)

    def test_too_few_points_is_not_a_trip_or_a_warning(self):
        h = rate_history(points=[[time.time(), 50]])
        code, lines, _ = self.run_watch([self.snap()], [h], "--once", "--rate", "10/10m")
        self.assertEqual((code, len(lines)), (0, 1))

    def test_continuous_prints_once_per_episode_and_never_stops(self):
        hot = lambda: rate_history(points=ramp(30, 45))
        cool = lambda: rate_history(points=ramp(45, 46))
        snaps = [self.snap("t1", 45), self.snap("t2", 45), self.snap("t3", 46), self.snap("t4", 60),
                 self.snap("t5", 90)]
        hist = [hot(), hot(), cool(), hot(), hot()]
        code, lines, _ = self.run_watch(snaps, hist, "--rate", "10/10m", "--at", "session=85")
        self.assertEqual(code, 3)  # only the level limit ends the watch
        rate = [i for i, l in enumerate(lines) if l.startswith("RATE")]
        self.assertEqual(len(rate), 2)
        self.assertTrue(lines[-1].startswith("LIMIT"))

    def test_no_verdict_ends_the_episode(self):
        # after a reset the window has one point (no verdict); the next trip must print again
        hot = lambda: rate_history(points=ramp(30, 45))
        reset = rate_history(points=[[time.time(), 1]])
        snaps = [self.snap("t1", 45), self.snap("t2", 1), self.snap("t3", 20), self.snap("t4", 90)]
        code, lines, _ = self.run_watch(snaps, [hot(), reset, hot(), hot()], "--rate", "10/10m",
                                        "--at", "session=85")
        self.assertEqual(code, 3)
        self.assertEqual(len([l for l in lines if l.startswith("RATE")]), 2)

    def test_json_event(self):
        h = rate_history(points=ramp(30, 45))
        code, lines, _ = self.run_watch([self.snap(pct=45)], [h], "--once", "--rate", "10/10m", "--json")
        ev = json.loads(lines[1])
        self.assertEqual(ev["event"], "RATE")
        self.assertEqual((ev["provider"], ev["kind"], ev["windowId"], ev["label"]),
                         ("claude", "session", "five_hour", "5-hour"))
        self.assertEqual((ev["rise"], ev["minutes"], ev["thresholdPoints"], ev["thresholdMinutes"]),
                         (15, 10, 10, 10))
        self.assertEqual((ev["percent"], ev["resetsAt"]), (45, FUTURE))
        self.assertNotIn("message", ev)


FIVE_HOURS = 18000


def iso(epoch):
    return time.strftime("%Y-%m-%dT%H:%M:%SZ", time.gmtime(epoch))


def timed(percent, gone, wid="five_hour", kind="session", seconds=FIVE_HOURS, now=None, label="5-hour"):
    """A window `gone` percent through its time at `now` (default the real one)."""
    resets = (time.time() if now is None else now) + seconds * (1 - gone / 100.0)
    return dict(window(wid, kind, percent, resets=iso(resets), label=label), windowSeconds=seconds)


class WindowPaceTests(unittest.TestCase):
    OK = {"id": "claude", "status": "ok", "stale": False}

    def pace(self, provider=None, **changes):
        return meterkat.window_pace(provider or self.OK, dict(timed(62, 40, now=NOW), **changes), NOW)

    def test_same_maths_as_the_apps(self):
        for used, gone, delta in ((62, 40, 22.0), (75, 62, 13.0), (10, 50, -40.0), (50, 50, 0.0), (33.3, 12.5, 20.8)):
            self.assertEqual(meterkat.window_pace(self.OK, timed(used, gone, now=NOW), NOW),
                             {"percent": gone, "delta": delta})

    def test_edges_of_the_window(self):
        self.assertEqual(self.pace(resetsAt=iso(NOW + FIVE_HOURS)), {"percent": 0, "delta": 62})
        self.assertEqual(self.pace(resetsAt=iso(NOW + 1)), {"percent": 100.0, "delta": -38.0})
        self.assertIsNone(self.pace(resetsAt=iso(NOW)))
        self.assertIsNone(self.pace(resetsAt=PAST))

    def test_reset_further_away_than_the_length_counts_as_the_start(self):
        for resets in (iso(NOW + FIVE_HOURS + 60), FUTURE, "9999-12-31T23:59:59Z"):
            self.assertEqual(self.pace(resetsAt=resets), {"percent": 0, "delta": 62})

    def test_used_is_clamped_like_the_apps(self):
        self.assertEqual(self.pace(percent=-5)["delta"], -40.0)
        self.assertEqual(self.pace(percent=1e308)["delta"], 60.0)

    def test_unusable_numbers_have_no_pace(self):
        bad = (None, "62", "", True, [], {}, float("nan"), float("inf"), float("-inf"), 10 ** 400)
        for value in bad:
            with self.subTest(value=str(value)[:20]):
                self.assertIsNone(self.pace(percent=value))
                self.assertIsNone(self.pace(windowSeconds=value))
        for value in (0, -1, -18000.0):
            self.assertIsNone(self.pace(windowSeconds=value))
        for value in (None, "", "soon", 1_800_000_100, float("nan"), [], "2099-13-01T00:00:00Z"):
            self.assertIsNone(self.pace(resetsAt=value))
        self.assertIsNone(meterkat.window_pace(self.OK, {}, NOW))

    def test_extreme_lengths_stay_finite(self):
        self.assertEqual(self.pace(windowSeconds=1e308), {"percent": 100.0, "delta": -38.0})
        self.assertEqual(self.pace(windowSeconds=5e-324), {"percent": 0, "delta": 62})

    def test_time_gone_is_taken_when_the_provider_was_read(self):
        read = dict(self.OK, fetchedAt=iso(NOW - 1800))
        self.assertEqual(self.pace(provider=read), {"percent": 30.0, "delta": 32.0})
        self.assertIsNone(self.pace(provider=read, resetsAt=iso(NOW)))  # still ahead at the reading, not now
        for fetched in (None, "", "soon", 5, iso(NOW + 600)):
            self.assertEqual(self.pace(provider=dict(self.OK, fetchedAt=fetched))["percent"], 40.0)

    def test_exactly_on_pace_is_not_minus_zero(self):
        self.assertEqual(repr(self.pace(percent=39.99)["delta"]), "0.0")

    def test_only_a_current_ok_reading_has_a_pace(self):
        for provider in ({}, {"status": "error"}, {"status": "ok", "stale": True}):
            self.assertIsNone(self.pace(provider=provider or {"id": "claude"}))
        self.assertIsNotNone(self.pace(provider={"status": "ok"}))  # `stale` is absent on old companions


class PaceSpecTests(unittest.TestCase):
    def points(self, *flags):
        args = meterkat.build_parser().parse_args(["watch", *flags])
        return meterkat.parse_pace(args.pace)

    def test_default_and_explicit_tolerance(self):
        self.assertIsNone(self.points())
        self.assertEqual(self.points("--pace"), 10)
        self.assertEqual(self.points("--pace", "--once"), 10)
        self.assertEqual([self.points("--pace", v) for v in ("0", "7.5", "100")], [0, 7.5, 100])

    def test_rejects_bad_tolerance(self):
        for value in ("-1", "100.1", "1e999", "nan", "inf", "ten", "", "10/10m", "session=10"):
            with self.subTest(value=value), self.assertRaisesRegex(ValueError, "bad pace"):
                self.points("--pace=" + value)


class PaceCheckTests(unittest.TestCase):
    def check(self, windows, state=None, now=NOW, tolerance=10, **provider):
        """One poll -> (state, events), read at `now` unless the provider says otherwise."""
        snap = snapshot("t1", windows)
        snap["providers"][0].update(dict({"fetchedAt": iso(now)}, **provider))
        return meterkat.watch_pace_check(snap, "claude", tolerance, state, now=now)

    def over(self, *args, **kwargs):
        """`over` of each PACE event."""
        return [e["over"] for e in self.check(*args, **kwargs)[1]]

    def test_over_only_beyond_the_tolerance(self):
        for used, over in ((50, False), (50.1, True), (30, False), (0, False)):
            state, events = self.check([timed(used, 40, now=NOW)])
            self.assertEqual((bool(state["over"]), len(events)), (over, int(over)), used)

    def test_start_of_a_window_allows_the_whole_tolerance(self):
        for gone in (0, 0.1, 1):
            self.assertEqual([self.over([timed(used, gone, now=NOW)]) for used in (5, 10, 12)], [[], [], [True]])

    def test_only_session_and_weekly_windows(self):
        windows = [timed(90, 10, wid=k, kind=k, now=NOW) for k in meterkat.WINDOW_KINDS]
        self.assertEqual(sorted(self.check(windows)[0]["over"]), ["session", "weekly"])
        windows = [dict(w, resetsAt=None) for w in windows]
        self.assertEqual(sorted(self.check(windows)[0]["unknown"]), ["session", "weekly"])

    def test_time_passing_brings_a_window_back(self):
        w = timed(62, 40, now=NOW)
        state, events = self.check([w])
        self.assertEqual([e["over"] for e in events], [True])
        state, events = self.check([w], state, now=NOW + 600)
        self.assertEqual(events, [])
        state, events = self.check([w], state, now=NOW + 2400)
        self.assertEqual([e["over"] for e in events], [False])
        self.assertEqual(self.over([w], state, now=NOW + 2700), [])

    def test_a_reading_already_seen_prints_nothing(self):
        w, fetched = timed(62, 40, now=NOW), iso(NOW)
        state, _ = self.check([w])
        for change in ({}, {"percent": 1}, {"resetsAt": None}, {"resetsAt": iso(NOW + 90000)}):
            self.assertEqual(self.check([dict(w, **change)], state, now=NOW + 600, fetchedAt=fetched), (state, []))
        # also when a stale spell came in between
        after, _ = self.check([w], state, now=NOW + 300, stale=True, fetchedAt=fetched)
        self.assertEqual(self.check([dict(w, percent=1)], after, now=NOW + 600, fetchedAt=fetched), (state, []))
        # without a fetchedAt, every reading counts as new
        self.assertEqual(self.over([dict(w, percent=1)], state, fetchedAt=None), [False])

    def test_an_old_reading_does_not_drift_back(self):
        w = timed(51, 40, now=NOW)
        self.assertEqual(self.over([w], now=NOW + 800, fetchedAt=iso(NOW)), [True])

    def test_a_reset_between_polls(self):
        state, _ = self.check([timed(90, 60, now=NOW)])
        later = NOW + 7500
        self.assertEqual(self.over([timed(15, 1, now=later)], state, now=later), [True])
        self.assertEqual(self.over([timed(3, 1, now=later)], state, now=later), [False])
        # refilled early, with a new reset time
        self.assertEqual(self.over([timed(90, 30, now=NOW + 60)], state, now=NOW + 60), [True])
        self.assertEqual(self.over([timed(2, 0, now=NOW + 60)], state, now=NOW + 60), [False])

    def test_a_drifting_reset_time_is_the_same_cycle(self):
        state, _ = self.check([timed(62, 40, now=NOW)])
        for drift, events in ((-300, []), (2, []), (300, []), (301, [True]), (-301, [True])):
            w = dict(timed(62, 40, now=NOW), resetsAt=iso(NOW + FIVE_HOURS * 0.6 + drift))
            self.assertEqual(self.over([w], state, fetchedAt=iso(NOW - 1)), events, drift)

    def test_a_gap_keeps_the_episode(self):
        w = timed(62, 40, now=NOW)
        state, _ = self.check([w])
        weekly = timed(5, 50, wid="weekly", kind="weekly", seconds=604800, now=NOW)
        gaps = {
            "vanished": ([weekly], {}), "no windows": ([], {}), "null windows": (None, {}),
            "expired": ([dict(w, resetsAt=PAST), weekly], {}), "all expired": ([dict(w, resetsAt=PAST)], {}),
            "NaN": ([dict(w, percent=float("nan"))], {}), "null percent": ([dict(w, percent=None)], {}),
            "text percent": ([dict(w, percent="1")], {}), "huge percent": ([dict(w, percent=10 ** 400)], {}),
            "stale": ([w], {"stale": True}), "error": ([w], {"status": "error"}),
            "old reading": ([w], {"fetchedAt": iso(NOW - 3600)}), "no provider": ([w], {"id": "openai"}),
        }
        for name, (windows, provider) in gaps.items():
            with self.subTest(name):
                after, events = self.check(windows, state, now=NOW + 60, **provider)
                self.assertEqual((after["over"], events), (state["over"], []))
                self.assertEqual(self.over([w], after, now=NOW + 120), [])
                self.assertEqual(self.over([dict(w, percent=30)], after, now=NOW + 120), [False])

    def test_an_idle_window_is_back_within(self):
        state, _ = self.check([timed(62, 40, now=NOW)])
        idle = dict(timed(0, 0, now=NOW), resetsAt=None)
        after, events = self.check([idle], state, now=NOW + 60)
        self.assertEqual(events[0]["message"], "PACE claude session (5-hour) 0% used, back within 10 (no reset time)")
        self.assertEqual((events[0]["over"], events[0]["elapsedPercent"], events[0]["delta"]), (False, None, None))
        self.assertEqual(after["over"], {})
        self.assertEqual(self.over([dict(idle, percent=10)], state, now=NOW + 60), [False])
        self.assertEqual(self.check([idle])[1], [])

    def test_unknown_pace_warns_once_until_it_is_known(self):
        for change in ({"resetsAt": None}, {"resetsAt": "soon"}, {"windowSeconds": None}, {"windowSeconds": 0},
                       {"windowSeconds": float("nan")}, {"windowSeconds": "18000"}):
            with self.subTest(change=change):
                w = dict(timed(62, 40, now=NOW), **change)
                state, events = self.check([w])
                self.assertEqual([(e["event"], e["message"]) for e in events], [
                    ("WARN", "WARN claude session (5-hour) pace unknown: 62% used, no reset time or window length")])
                state, events = self.check([w], state, now=NOW + 60)
                self.assertEqual(events, [])
                state, events = self.check([w], state, now=NOW + 90, stale=True)
                self.assertEqual((state["unknown"], events), ({"five_hour"}, []))
                state, events = self.check([timed(45, 40, now=NOW)], state, now=NOW + 120)
                self.assertEqual((state["unknown"], events), (set(), []))
                self.assertEqual(len(self.check([w], state, now=NOW + 180)[1]), 1)

    def test_unknown_pace_does_not_end_an_episode(self):
        w = timed(62, 40, now=NOW)
        state, _ = self.check([w])
        state, events = self.check([dict(w, resetsAt=None)], state, now=NOW + 60)
        self.assertEqual([e["event"] for e in events], ["WARN"])
        self.assertEqual(self.check([w], state, now=NOW + 120)[1], [])
        self.assertEqual(self.over([dict(w, percent=20)], state, now=NOW + 120), [False])

    def test_exactly_on_pace_prints_a_plain_zero(self):
        state, _ = self.check([timed(62, 40, now=NOW)], tolerance=0)
        _, events = self.check([timed(39.99, 40, now=NOW)], state, tolerance=0, fetchedAt=iso(NOW - 1))
        self.assertIn("40% of the window gone, 0 back within 0 (resets", events[0]["message"])
        self.assertEqual(repr(meterkat.parse_pace("-0")), "0.0")


class LocalTimeTests(unittest.TestCase):
    def setUp(self):
        refresh_timezone = getattr(time, "tzset", lambda: None)
        self.addCleanup(refresh_timezone)
        zone = mock.patch.dict(os.environ, {"TZ": "Asia/Dubai"})
        zone.start()
        self.addCleanup(zone.stop)
        refresh_timezone()

    def test_far_future_reset_ahead_of_utc(self):
        expected = datetime.fromisoformat("2026-10-16T20:09:59+00:00").astimezone().strftime("%Y-%m-%d %H:%M %Z")
        self.assertEqual(meterkat.local_time("2026-10-16T20:09:59Z"), expected)
        self.assertEqual(meterkat.local_time("9999-12-31T23:59:59Z"), "no reset time")


class PaceCommandTests(unittest.TestCase):
    run_watch = RateCommandTests.run_watch

    def snap(self, generated, *windows, **provider):
        s = snapshot(generated, list(windows))
        s["providers"][0].update(provider)
        return (200, s)

    def limit(self):
        return self.snap("end", timed(99, 99))

    def readings(self, *points, start=45):
        """One snapshot per (minutes later, percent) of the same window, `start` percent through its time at
        the first one. The last one is read now, so they must fit in the 15 minutes a reading may be old."""
        last = points[-1][0]
        first = time.time() - last * 60
        w = timed(0, start, now=first)
        return [self.snap("t%d" % i, dict(w, percent=pct), fetchedAt=iso(first + m * 60))
                for i, (m, pct) in enumerate(points)]

    def pace_lines(self, snaps, *flags):
        code, lines, _ = self.run_watch(snaps + [self.limit()], [], "--pace", *flags)
        self.assertEqual((code, len([l for l in lines if l.startswith("LIMIT")])), (3, 1))
        return [l for l in lines if l.startswith("PACE")]

    def test_bad_pace_exits_2(self):
        for value in ("-1", "101", "nan", "abc"):
            self.assertEqual(self.run_watch([], [], "--pace", value)[0], 2)

    def test_off_by_default(self):
        code, lines, _ = self.run_watch([self.snap("t1", timed(62, 10))], [], "--once")
        self.assertEqual((code, len(lines)), (0, 1))

    def test_once_exits_6_and_prints_the_line_without_history(self):
        w = timed(62, 40)
        code, lines, calls = self.run_watch([self.snap("t1", w)], [], "--once", "--pace")
        self.assertEqual(code, 6)
        self.assertEqual(lines[1:], ["PACE claude session (5-hour) 62% used, 40% of the window gone, "
                                     "+22 over by more than 10 (resets " + meterkat.local_time(w["resetsAt"]) + ")"])
        self.assertFalse([c for c in calls if c.startswith("/v1/history")])

    def test_once_within_or_under_pace_exits_0(self):
        for w in (timed(45, 40), timed(5, 0.5), timed(1, 90)):
            code, lines, _ = self.run_watch([self.snap("t1", w)], [], "--once", "--pace")
            self.assertEqual((code, len(lines)), (0, 1))
        self.assertEqual(self.run_watch([self.snap("t1", timed(62, 40))], [], "--once", "--pace", "25")[0], 0)

    def test_once_a_window_that_cannot_be_over_exits_0(self):
        for w in (window("five_hour", "session", 10), window("weekly", "weekly", 0, resets=None),
                  timed(62, 40, kind="monthly"), window("m", "monthly", 62, resets=None)):
            code, lines, _ = self.run_watch([self.snap("t1", w)], [], "--once", "--pace")
            self.assertEqual((code, len(lines)), (0, 1))
        self.assertEqual(self.run_watch([self.snap("t1", timed(62, 40), stale=True)], [], "--once", "--pace")[0], 4)

    def test_once_unknown_pace_warns_and_exits_4(self):
        for w in (window("five_hour", "session", 62), window("weekly", "weekly", 62, resets=None)):
            code, lines, _ = self.run_watch([self.snap("t1", w)], [], "--once", "--pace")
            self.assertEqual((code, [l.split()[0] for l in lines]), (4, ["OK", "WARN"]))
        both = [window("weekly", "weekly", 62, resets=None), timed(62, 40)]
        self.assertEqual(self.run_watch([self.snap("t1", *both)], [], "--once", "--pace")[0], 6)
        self.assertEqual(self.run_watch([self.snap("t1", *both)], [], "--once", "--pace", "--at", "60")[0], 3)
        self.assertEqual(self.run_watch([self.snap("t1", both[0])], [], "--once")[0], 0)

    def test_once_precedence(self):
        def once(windows, points, openai_status="ok"):
            snap = {"generatedAt": "t1", "providers": [
                {"id": "claude", "status": "ok", "stale": False, "windows": windows},
                {"id": "openai", "status": openai_status, "stale": False, "windows": [timed(5, 40)]}]}
            return self.run_watch([(200, snap)], [None if points is None else rate_history(points=points)],
                                  "--once", "--pace", "--rate", "10/10m", "--provider", "claude,openai")[0]
        self.assertEqual(once([timed(90, 40)], ramp(30, 45), "error"), 3)
        self.assertEqual(once([timed(62, 40)], ramp(30, 45), "error"), 5)
        self.assertEqual(once([timed(62, 40)], ramp(40, 41), "error"), 6)
        self.assertEqual(once([timed(62, 40)], None), 6)
        self.assertEqual(once([timed(45, 40)], ramp(40, 41), "error"), 4)
        self.assertEqual(once([timed(45, 40)], ramp(40, 41)), 0)

    def test_continuous_prints_over_and_back_once_each(self):
        lines = self.pace_lines(self.readings((0, 50), (1, 62), (2, 64), (9, 56), (10, 56), (11, 40), (12, 81)))
        self.assertEqual([l.split()[4] for l in lines], ["62%", "56%", "81%"])
        self.assertEqual(["over by more than 10 (" in l for l in lines], [True, False, True])
        self.assertRegex(lines[1], r"^PACE claude session \(5-hour\) 56% used, 48% of the window gone, "
                                   r"\+8 back within 10 \(resets ")

    def test_never_ends_a_continuous_watch(self):
        both = timed(62, 40), timed(70, 20, wid="weekly", kind="weekly", seconds=604800, label="Weekly")
        lines = self.pace_lines([self.snap("t1", *both), self.snap("t2", *both)], "--exit-on-any")
        self.assertEqual([l.split()[2] for l in lines], ["session", "weekly"])

    def test_a_gap_is_silent_and_a_reset_is_not(self):
        w = timed(62, 40)
        over = self.snap("t1", w)
        for gap in (self.snap("t2"), self.snap("t2", w, status="error"), self.snap("t2", w, stale=True),
                    self.snap("t2", dict(w, resetsAt=PAST)), self.snap("t2", dict(w, percent=None))):
            self.assertEqual(len(self.pace_lines([over, gap, over])), 1)
            lines = self.pace_lines([over, gap, self.snap("t3", timed(2, 1)), self.snap("t4", timed(20, 1))])
            self.assertEqual(["over by" in l for l in lines], [True, False, True])
        # over pace on both sides of a reset
        self.assertEqual(len(self.pace_lines([over, self.snap("t2", timed(20, 1)), self.snap("t3", timed(20, 1))])), 2)

    def test_unknown_pace_warns_once_in_a_continuous_watch(self):
        lost = window("five_hour", "session", 62, resets=None)
        code, lines, _ = self.run_watch([self.snap("t1", lost), self.snap("t2", lost), self.limit()], [], "--pace")
        self.assertEqual((code, len([l for l in lines if l.startswith("WARN")])), (3, 1))

    def test_an_unavailable_service_does_not_repeat_the_line(self):
        over = self.snap("t1", timed(62, 40))
        self.assertEqual(len(self.pace_lines([over, (None, None), over])), 1)

    def test_json_event(self):
        w = timed(62, 40)
        _, lines, _ = self.run_watch([self.snap("t1", w), self.snap("t2", dict(w, percent=47)), self.limit()], [],
                                     "--pace", "--json")
        events = [e for e in map(json.loads, lines) if e["event"] == "PACE"]
        self.assertEqual(events[0], {
            "event": "PACE", "provider": "claude", "generatedAt": "t1", "kind": "session", "windowId": "five_hour",
            "label": "5-hour", "over": True, "percent": 62, "elapsedPercent": 40, "delta": 22,
            "tolerancePoints": 10, "resetsAt": w["resetsAt"]})
        self.assertEqual([(e["over"], e["delta"]) for e in events], [(True, 22), (False, 7)])
