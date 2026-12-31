import contextlib
import io
import json
import os
import tempfile
import time
import unittest
from datetime import datetime, timedelta, timezone
from unittest import mock

import meterkat


class UsageTests(unittest.TestCase):
    def setUp(self):
        self.snapshot = {
            "generatedAt": "2026-10-13T00:00:00Z",
            "host": "test-host",
            "companionVersion": meterkat.VERSION,
            "providers": [
                {"id": "claude", "status": "ok", "windows": [{"percent": 42}]},
                {"id": "openai", "status": "error", "error": "Token expired"},
            ],
        }

    def usage(self, *flags, code=200):
        args = meterkat.build_parser().parse_args(["usage", "--port", "47301", *flags])
        output = io.StringIO()
        error = io.StringIO()
        with mock.patch.object(meterkat, "local_get", return_value=(code, self.snapshot)) as get:
            with contextlib.redirect_stdout(output), contextlib.redirect_stderr(error):
                result = meterkat.cmd_usage(args, {"port": 47300, "token": "test-token"})
        return result, output.getvalue(), error.getvalue(), get

    def usage_with_history(self, history, *flags):
        args = meterkat.build_parser().parse_args(["usage", "--port", "47301", *flags])
        paths = []

        def fake_get(port, path, token=None, timeout=3):
            paths.append(path)
            return history if path.startswith("/v1/history") else (200, self.snapshot)

        output = io.StringIO()
        with mock.patch.object(meterkat, "local_get", side_effect=fake_get), \
                contextlib.redirect_stdout(output), contextlib.redirect_stderr(io.StringIO()):
            result = meterkat.cmd_usage(args, {"port": 47300, "token": "test-token"})
        return result, json.loads(output.getvalue()), paths

    def predicted_snapshot(self):
        self.snapshot["providers"][0]["windows"] = [{"id": "five_hour", "kind": "session", "percent": 42},
                                                    {"id": "weekly", "kind": "weekly", "percent": 10}]

    def test_usage_merges_prediction_from_history(self):
        self.predicted_snapshot()
        pred = {"current": 42.0, "ratePerHour": 12.0, "runsOutAt": "2026-10-13T03:00:00Z",
                "projectedAtReset": 98.0, "basis": "recent_trend", "trendMinutes": 15}
        history = (200, {"series": [{"provider": "claude", "window": "five_hour", "prediction": pred},
                                    {"provider": "claude", "window": "weekly", "prediction": None}]})
        original = json.loads(json.dumps(self.snapshot))
        result, out, paths = self.usage_with_history(history, "--provider", "claude")
        self.assertEqual(result, 0)
        w = out["providers"][0]["windows"]
        self.assertEqual(w[0]["prediction"], {"ratePerHour": 12.0, "runsOutAt": "2026-10-13T03:00:00Z",
                                              "projectedAtReset": 98.0})
        self.assertNotIn("prediction", w[1])
        self.assertEqual(w[0]["percent"], 42)
        self.assertEqual(self.snapshot, original)
        self.assertEqual(paths, ["/v1/usage", "/v1/history?provider=claude"])

    def test_usage_falls_back_when_history_fails(self):
        self.predicted_snapshot()
        for history in ((None, None), (500, None), (200, {"unexpected": 1})):
            result, out, _ = self.usage_with_history(history)
            self.assertEqual(result, 0)
            self.assertEqual(out, self.snapshot)

    def timed_window(self, percent, gone, seconds=18000):
        resets = time.time() + seconds * (1 - gone / 100.0)
        return {"id": "five_hour", "kind": "session", "percent": percent, "windowSeconds": seconds,
                "resetsAt": datetime.fromtimestamp(resets, timezone.utc).strftime("%Y-%m-%dT%H:%M:%SZ")}

    def test_usage_adds_pace_with_and_without_history(self):
        self.snapshot["providers"][0]["windows"] = [self.timed_window(62, 40), {"id": "weekly", "percent": 10}]
        original = json.loads(json.dumps(self.snapshot))
        pred = {"ratePerHour": 12.0, "runsOutAt": None, "projectedAtReset": 98.0}
        good = (200, {"series": [{"provider": "claude", "window": "five_hour", "prediction": pred}]})
        for history in (good, (None, None), (500, None), (200, {"series": None}), (200, [])):
            with self.subTest(history=history):
                result, out, paths = self.usage_with_history(history, "--provider", "claude")
                self.assertEqual((result, len(paths)), (0, 2))
                first, second = out["providers"][0]["windows"]
                self.assertEqual(first["pace"], {"percent": 40.0, "delta": 22.0})
                self.assertEqual("prediction" in first, history is good)
                self.assertEqual(second, {"id": "weekly", "percent": 10})
        self.assertEqual(self.snapshot, original)

    def test_usage_adds_pace_when_the_history_call_raises(self):
        self.snapshot["providers"][0]["windows"] = [self.timed_window(62, 40)]
        with mock.patch.object(meterkat, "local_get", side_effect=OSError):
            out = meterkat.usage_with_predictions(self.snapshot, 47301, "t")
        self.assertEqual(out["providers"][0]["windows"][0]["pace"], {"percent": 40.0, "delta": 22.0})

    def test_usage_has_no_pace_for_stale_or_failed_providers(self):
        for change in ({"stale": True}, {"status": "error"}, {"status": "no_plan"}, {"status": None}):
            with self.subTest(change=change):
                self.snapshot["providers"][0].update({"status": "ok", "stale": False,
                                                      "windows": [self.timed_window(62, 40)]})
                self.snapshot["providers"][0].update(change)
                self.assertEqual(self.usage_with_history((None, None))[1], self.snapshot)

    def test_snapshot_without_a_provider_list_prints_unchanged(self):
        for snap in ({"generatedAt": "x"}, {"providers": None}, {"providers": [{"id": "claude", "windows": None}]}):
            with mock.patch.object(meterkat, "local_get", return_value=(None, None)):
                self.assertEqual(meterkat.usage_with_predictions(snap, 47301, "t"), snap)

    def test_unfiltered_usage_keeps_the_full_snapshot(self):
        result, output, error, _ = self.usage()
        self.assertEqual(result, 0)
        self.assertEqual(json.loads(output), self.snapshot)
        self.assertEqual(error, "")

    def test_provider_filter_preserves_metadata_and_original_snapshot(self):
        result, output, error, _ = self.usage("--provider", "claude")
        expected = dict(self.snapshot, providers=[self.snapshot["providers"][0]])
        self.assertEqual(result, 0)
        self.assertEqual(json.loads(output), expected)
        self.assertEqual(len(self.snapshot["providers"]), 2)
        self.assertEqual(error, "")

    def test_codex_provider_keeps_error_status(self):
        result, output, _, _ = self.usage("--provider", "openai")
        self.assertEqual(result, 0)
        self.assertEqual(json.loads(output)["providers"], [self.snapshot["providers"][1]])

    def test_absent_provider_returns_an_empty_array(self):
        result, output, _, _ = self.usage("--provider", "cursor")
        self.assertEqual(result, 0)
        self.assertEqual(json.loads(output)["providers"], [])

    def test_provider_filter_combines_with_refresh(self):
        result, output, _, get = self.usage("--provider", "claude", "--refresh")
        self.assertEqual(result, 0)
        self.assertEqual(len(json.loads(output)["providers"]), 1)
        get.assert_any_call(47301, "/v1/usage?refresh=1", "test-token",
                            timeout=meterkat.HTTP_TIMEOUT + 5)
        self.assertEqual(get.call_args_list[0].args[1], "/v1/usage?refresh=1")  # refresh only on the snapshot

    def test_history_returns_rate_projections(self):
        history = {"generatedAt": "2026-10-13T00:00:00Z",
                   "series": [{"provider": "claude", "window": "five_hour",
                               "prediction": {"ratePerHour": 12.5}}]}
        args = meterkat.build_parser().parse_args(
            ["history", "--port", "47301", "--provider", "claude", "--window", "five_hour"])
        output = io.StringIO()
        with mock.patch.object(meterkat, "local_get", return_value=(200, history)) as get:
            with contextlib.redirect_stdout(output):
                result = meterkat.cmd_history(args, {"port": 47300, "token": "test-token"})
        self.assertEqual(result, 0)
        self.assertEqual(json.loads(output.getvalue()), history)
        get.assert_called_once_with(47301, "/v1/history?provider=claude&window=five_hour",
                                    "test-token", timeout=meterkat.HTTP_TIMEOUT + 5)

    def test_unknown_provider_is_rejected_before_reading_config(self):
        with mock.patch.object(meterkat, "load_config") as load:
            with contextlib.redirect_stderr(io.StringIO()), self.assertRaises(SystemExit) as error:
                meterkat.main(["usage", "--provider", "unknown"])
        self.assertEqual(error.exception.code, 2)
        load.assert_not_called()

    def test_service_errors_keep_stdout_empty(self):
        for code in (401, 503):
            with self.subTest(code=code):
                result, output, error, _ = self.usage("--provider", "claude", code=code)
                self.assertEqual(result, 1)
                self.assertEqual(output, "")
                self.assertIn("meterkat:", error)


class OpenAIWindowTests(unittest.TestCase):
    HOUR, DAY = 3600, 86400
    RESET_EPOCH = 4102444800
    RESET_ISO = "2100-01-01T00:00:00Z"

    def setUp(self):
        logged = mock.patch.object(meterkat, "log")
        self.log = logged.start()
        self.addCleanup(logged.stop)
        shapes = mock.patch.object(meterkat, "_shapes_logged", set())
        shapes.start()
        self.addCleanup(shapes.stop)

    def win(self, secs=None, pct=10.0):
        win = {"used_percent": pct, "reset_at": self.RESET_EPOCH}
        if secs is not None:
            win["limit_window_seconds"] = secs
        return win

    def parse(self, primary=None, secondary=None, **top):
        rate = {}
        if primary is not None:
            rate["primary_window"] = primary
        if secondary is not None:
            rate["secondary_window"] = secondary
        return meterkat.parse_openai_windows(dict({"rate_limit": rate}, **top))

    def shape(self, window):
        return window["id"], window["kind"], window["label"], window["windowSeconds"]

    def test_todays_plus_response_is_unchanged(self):
        windows = self.parse(self.win(18000, 12.5), self.win(604800, 40.0))
        self.assertEqual(json.dumps(windows), json.dumps([
            {"id": "five_hour", "kind": "session", "label": "5-hour", "percent": 12.5,
             "resetsAt": self.RESET_ISO, "windowSeconds": 18000},
            {"id": "weekly", "kind": "weekly", "label": "Weekly", "percent": 40.0,
             "resetsAt": self.RESET_ISO, "windowSeconds": 604800},
        ]))
        self.log.assert_not_called()

    def test_todays_per_model_windows_are_unchanged(self):
        extra = [{"limit_name": "Fake Model-1", "rate_limit": {"primary_window": self.win(18000),
                                                                "secondary_window": self.win(604800)}}]
        windows = self.parse(additional_rate_limits=extra)
        self.assertEqual([self.shape(w) for w in windows], [
            ("five_hour_fake_model_1", "model", "Fake Model-1", 18000),
            ("weekly_fake_model_1", "model", "Fake Model-1", 604800),
        ])
        self.log.assert_not_called()

    def test_one_day_primary_is_daily(self):
        self.assertEqual([self.shape(w) for w in self.parse(self.win(self.DAY))],
                         [("daily", "daily", "Daily", self.DAY)])
        self.log.assert_not_called()

    def test_thirty_day_secondary_is_monthly(self):
        self.assertEqual([self.shape(w) for w in self.parse(secondary=self.win(30 * self.DAY))],
                         [("monthly", "monthly", "Monthly", 30 * self.DAY)])
        self.log.assert_not_called()

    def test_one_day_and_thirty_day_both_appear(self):
        windows = self.parse(self.win(self.DAY, 5.0), self.win(30 * self.DAY, 6.0))
        self.assertEqual([(w["id"], w["percent"]) for w in windows], [("daily", 5.0), ("monthly", 6.0)])

    def test_band_edges(self):
        hour, day = self.HOUR, self.DAY
        for secs, wid in ((1, "five_hour"), (6 * hour, "five_hour"), (6 * hour + 1, "window_21601"),
                          (20 * hour - 1, "window_71999"), (20 * hour, "daily"), (30 * hour, "daily"),
                          (30 * hour + 1, "window_108001"), (6 * day - 1, "window_518399"), (6 * day, "weekly"),
                          (8 * day, "weekly"), (8 * day + 1, "window_691201"), (28 * day - 1, "window_2419199"),
                          (28 * day, "monthly"), (31 * day, "monthly"), (31 * day + 1, "window_2678401")):
            with self.subTest(secs=secs):
                for slot_key in ("primary_window", "secondary_window"):
                    windows = meterkat.parse_openai_windows({"rate_limit": {slot_key: self.win(secs)}})
                    self.assertEqual(windows[0]["id"], wid)

    def test_odd_length_gets_a_label_and_id_from_its_length(self):
        for secs, label in ((3 * self.DAY, "3-day"), (12 * self.HOUR, "12-hour"), (14 * self.DAY, "14-day"),
                            (90 * self.DAY, "90-day"), (int(2.5 * self.DAY), "2.5-day"), (31 * self.HOUR, "31-hour")):
            with self.subTest(secs=secs):
                for key in ("primary", "secondary"):
                    windows = self.parse(**{key: self.win(secs)})
                    self.assertEqual([self.shape(w) for w in windows],
                                     [("window_%d" % secs, "session", label, secs)])

    def test_odd_length_is_logged_once_without_values(self):
        data = {"email": "fake@example.invalid", "rate_limit": {"primary_window": self.win(3 * self.DAY, 77.7)}}
        meterkat.parse_openai_windows(data)
        meterkat.parse_openai_windows(data)
        self.assertEqual(self.log.call_count, 1)
        line = self.log.call_args[0][0]
        self.assertIn("window length", line)
        self.assertIn("rate_limit", line)
        for value in ("fake@example.invalid", "259200", "77.7"):
            self.assertNotIn(value, line)

    def test_missing_length_uses_the_slot_default(self):
        windows = self.parse(self.win(), self.win())
        self.assertEqual([self.shape(w) for w in windows], [
            ("five_hour", "session", "5-hour", 18000), ("weekly", "weekly", "Weekly", 604800)])
        self.log.assert_not_called()

    def test_unusable_lengths_count_as_missing(self):
        for secs in (0, -5, "soon", True, float("inf"), float("nan")):
            with self.subTest(secs=secs):
                self.assertEqual(self.shape(self.parse(self.win(secs))[0]), ("five_hour", "session", "5-hour", 18000))

    def test_two_lengths_in_one_band_both_appear(self):
        windows = self.parse(self.win(18000), self.win(self.HOUR))
        self.assertEqual([self.shape(w) for w in windows], [
            ("five_hour", "session", "5-hour", 18000), ("window_3600", "session", "1-hour", self.HOUR)])
        windows = self.parse(self.win(7 * self.DAY), self.win(8 * self.DAY))
        self.assertEqual([self.shape(w) for w in windows], [
            ("weekly", "weekly", "Weekly", 7 * self.DAY), ("window_691200", "weekly", "8-day", 8 * self.DAY)])
        self.assertEqual(self.log.call_count, 1)

    def test_same_length_twice_keeps_one_window(self):
        for secs in (18000, 3 * self.DAY):
            with self.subTest(secs=secs):
                self.assertEqual(len(self.parse(self.win(secs, 1.0), self.win(secs, 2.0))), 1)

    def test_per_model_windows_follow_their_length(self):
        extra = {"fake": {"display_name": "Fake", "primary_window": self.win(self.DAY),
                          "secondary_window": self.win(30 * self.DAY)},
                 "odd": {"display_name": "Odd", "primary_window": self.win(3 * self.DAY),
                         "secondary_window": self.win(4 * self.DAY)},
                 "twice": {"display_name": "Twice", "primary_window": self.win(18000),
                           "secondary_window": self.win(self.HOUR)},
                 "bare": {"display_name": "Bare", "primary_window": self.win()}}
        windows = self.parse(self.win(18000), self.win(604800), additional_rate_limits=extra)
        self.assertEqual([self.shape(w) for w in windows[2:]], [
            ("daily_fake", "model", "Fake", self.DAY),
            ("monthly_fake", "model", "Fake", 30 * self.DAY),
            ("window_259200_odd", "model", "Odd 3-day", 3 * self.DAY),
            ("window_345600_odd", "model", "Odd 4-day", 4 * self.DAY),
            ("five_hour_twice", "model", "Twice", 18000),
            ("window_3600_twice", "model", "Twice 1-hour", self.HOUR),
            ("five_hour_bare", "model", "Bare", 18000),
        ])
        self.assertEqual(self.log.call_count, 1)

    def test_new_allowance_objects_are_logged_once_without_values(self):
        cases = {
            "unread window": ({"tertiary_window": {"used_percent": 77.7}}, {}, "tertiary_window"),
            "length only": ({"pool": {"limit_window_seconds": 2592000}}, {}, "pool"),
            "allowance key": ({"Shared_Allowance": {"remaining": 424242}}, {}, "Shared_Allowance"),
            "token key": ({"token_pool": {"remaining": 424242}}, {}, "token_pool"),
            "inside rate_limit": ({}, {"tertiary_window": {"used_percent": 77.7}}, "rate_limit.tertiary_window"),
        }
        for name, (top, rate, expected) in cases.items():
            with self.subTest(name), mock.patch.object(meterkat, "_shapes_logged", set()):
                self.log.reset_mock()
                data = dict({"email": "fake@example.invalid", "rate_limit": dict({"primary_window": self.win(18000)}, **rate)}, **top)
                windows = meterkat.parse_openai_windows(data)
                meterkat.parse_openai_windows(data)
                self.assertEqual([w["id"] for w in windows], ["five_hour"])
                self.assertEqual(self.log.call_count, 1)
                line = self.log.call_args[0][0]
                self.assertIn(expected, line)
                self.assertIn("email", line)
                for value in ("fake@example.invalid", "77.7", "2592000", "424242"):
                    self.assertNotIn(value, line)

    def test_known_keys_raise_no_alarm(self):
        window = {"used_percent": 1.0, "limit_window_seconds": 3600}
        self.parse(self.win(18000), self.win(604800),
                   credits={"balance": "0", "has_credits": False},
                   code_review_rate_limit=dict(window),
                   rate_limit_reset_credits={"available_count": 0},
                   spend_control=dict(window),
                   model_usage=dict(window),
                   additional_rate_limits=[],
                   promo={"message": "fake"},
                   token_count=5,
                   allowance_note="fake")
        self.log.assert_not_called()

    def test_window_and_allowance_traces_do_not_hide_each_other(self):
        self.parse(self.win(3 * self.DAY), token_pool={"remaining": 1})
        lines = [call[0][0] for call in self.log.call_args_list]
        self.assertEqual(len(lines), 2)
        self.assertIn("window length", lines[1])
        self.assertIn("token_pool", lines[0])

    def test_other_providers_still_log_once_per_provider(self):
        meterkat.log_shape_once("fake", "first", {})
        meterkat.log_shape_once("fake", "second", {})
        self.assertEqual(self.log.call_count, 1)

    LIVE_NULLS = {
        "code_review_rate_limit": None, "additional_rate_limits": None, "model_usage": {},
        "spend_control": {"reached": False, "individual_limit": None},
        "rate_limit_reached_type": None, "promo": None,
        "rate_limit_reset_credits": {"available_count": 2, "applicable_available_count": 0},
        "credits": {"has_credits": False, "unlimited": False, "balance": "0", "approx_local_messages": [0, 0]},
    }

    def test_live_shaped_response_adds_nothing(self):
        plain = self.parse(self.win(18000, 12.5), self.win(604800, 40.0))
        live = self.parse(self.win(18000, 12.5), self.win(604800, 40.0), **self.LIVE_NULLS)
        self.assertEqual(plain, live)
        data = dict(self.LIVE_NULLS, rate_limit={})
        self.assertEqual(meterkat.parse_openai_details(data), [])
        self.log.assert_not_called()

    @staticmethod
    def in_(**delta):
        return (datetime.now(timezone.utc) + timedelta(minutes=1, **delta)).strftime("%Y-%m-%dT%H:%M:%SZ")

    def test_banked_resets_count(self):
        def shown(resets):
            banked = meterkat.parse_openai_resets({"rate_limit_reset_credits": resets})
            return banked and (banked["available"], meterkat.banked_resets_text(banked))
        self.assertEqual(shown({"available_count": 2, "applicable_available_count": 1}), (2, "2 available, 1 usable now"))
        self.assertEqual(shown({"available_count": 2, "applicable_available_count": 0}), (2, "2 available, 0 usable now"))
        self.assertEqual(shown({"available_count": 2}), (2, "2 available"))
        self.assertEqual(shown({"applicable_available_count": 1}), (1, "1 available"))
        for nothing in ("junk", None, {}, {"available_count": 0}, {"available_count": "x"}, {"available_count": -1},
                        {"available_count": float("nan")}):
            self.assertIsNone(shown(nothing), nothing)

    def test_banked_resets_list_the_soonest_to_expire_first_without_ids(self):
        soon, late = self.in_(days=5, hours=3), self.in_(days=20)
        listing = {"available_count": 3, "credits": [
            {"id": "credit-secret-1", "status": "available", "expires_at": None},
            {"id": "credit-secret-2", "status": "available", "expires_at": late, "title": " Full reset (Weekly + 5 hr) "},
            {"id": "credit-secret-3", "status": "redeemed", "expires_at": self.in_(days=1)},
            {"id": "credit-secret-4", "status": "available", "expires_at": soon, "profile_user_id": "@friend"},
            "junk"]}
        banked = meterkat.parse_openai_resets({"rate_limit_reset_credits": {"available_count": 3}}, listing)
        self.assertEqual(banked, {"available": 3, "credits": [
            {"expiresAt": soon}, {"expiresAt": late, "title": "Full reset (Weekly + 5 hr)"}, {"expiresAt": None}]})
        self.assertEqual(meterkat.banked_resets_text(banked), "3 available · next expires in 5d 3h")
        self.assertNotIn("secret", json.dumps(banked))

    def test_banked_resets_list_is_read_at_most_hourly(self):
        data = {"rate_limit_reset_credits": {"available_count": 1}}
        answer = {"credits": [{"id": "x", "status": "available", "expires_at": self.in_(days=2)}]}
        with mock.patch.object(meterkat, "http_get_json", return_value=answer) as get, \
                mock.patch.dict(meterkat._openai_resets_cache, clear=True):
            self.assertIsNone(meterkat.openai_resets_listing({}, {}, "a"))
            get.assert_not_called()  # nothing banked, no second request
            for _ in range(3):
                self.assertEqual(meterkat.openai_resets_listing(data, {}, "a"), answer)
            self.assertEqual(get.call_count, 1)
            self.assertEqual(get.call_args[0][0], meterkat.OPENAI_RESETS_URL)
            meterkat.openai_resets_listing({"rate_limit_reset_credits": {"available_count": 2}}, {}, "a")
            self.assertEqual(get.call_count, 2)  # the count changed

    def test_a_failed_list_keeps_the_count(self):
        data = {"rate_limit_reset_credits": {"available_count": 1}}
        with mock.patch.object(meterkat, "http_get_json", side_effect=meterkat.ProviderError("no", http_code=404)), \
                mock.patch.dict(meterkat._openai_resets_cache, clear=True):
            listing = meterkat.openai_resets_listing(data, {}, "a")
        self.assertEqual(meterkat.parse_openai_resets(data, listing), {"available": 1, "credits": []})

    def test_an_expired_reset_is_left_out(self):
        past, soon, late = self.in_(hours=-1), self.in_(days=5, hours=3), self.in_(days=20)
        rows = {"credits": [{"status": "available", "expires_at": at} for at in (late, past, soon)]}
        for count, listed in ((1, [soon]), (2, [soon, late])):
            banked = meterkat.parse_openai_resets({"rate_limit_reset_credits": {"available_count": count}}, rows)
            self.assertEqual([c["expiresAt"] for c in banked["credits"]], listed)
            self.assertEqual(meterkat.banked_resets_text(banked), "%d available · next expires in 5d 3h" % count)

    def test_a_reset_that_expires_while_the_list_is_cached_is_left_out(self):
        data = {"rate_limit_reset_credits": {"available_count": 1}}
        first, second = self.in_(seconds=500), self.in_(days=2)
        answer = {"credits": [{"status": "available", "expires_at": at} for at in (first, second)]}
        with mock.patch.object(meterkat, "http_get_json", return_value=answer) as get, \
                mock.patch.dict(meterkat._openai_resets_cache, clear=True):
            def listed():
                return meterkat.parse_openai_resets(data, meterkat.openai_resets_listing(data, {}, "a"))["credits"]
            self.assertEqual(listed(), [{"expiresAt": first}])
            with mock.patch.object(meterkat, "now_iso", return_value=self.in_(hours=1)):
                self.assertEqual(listed(), [{"expiresAt": second}])
            self.assertEqual(get.call_count, 1)

    def test_a_failed_list_is_retried_sooner_unless_rate_limited(self):
        data = {"rate_limit_reset_credits": {"available_count": 1}}
        limited = meterkat.ProviderError("no", transient=True, rate_limited=True, retry_after=float("nan"))
        for error, calls in ((meterkat.ProviderError("no", http_code=500), 2), (limited, 1)):
            with mock.patch.object(meterkat, "http_get_json", side_effect=error) as get, \
                    mock.patch.object(meterkat.time, "monotonic", side_effect=[1000.0, 1000.0 + 700]), \
                    mock.patch.dict(meterkat._openai_resets_cache, clear=True):
                meterkat.openai_resets_listing(data, {}, "a")
                meterkat.openai_resets_listing(data, {}, "a")
                self.assertEqual(get.call_count, calls, error.rate_limited)

    def test_a_huge_retry_after_waits_a_day_at_most(self):
        data = {"rate_limit_reset_credits": {"available_count": 1}}
        error = meterkat.ProviderError("no", rate_limited=True, retry_after=float("inf"))
        with mock.patch.object(meterkat, "http_get_json", side_effect=error) as get, \
                mock.patch.object(meterkat.time, "monotonic", side_effect=[1000.0, 1000.0 + 86399, 1000.0 + 86401]), \
                mock.patch.dict(meterkat._openai_resets_cache, clear=True):
            for _ in range(3):
                meterkat.openai_resets_listing(data, {}, "a")
        self.assertEqual(get.call_count, 2)

    def test_a_used_reset_does_not_come_back_with_the_next_one(self):
        def listed(count, answer):
            data = {"rate_limit_reset_credits": {"available_count": count}}
            with mock.patch.object(meterkat, "http_get_json", return_value=answer):
                return meterkat.openai_resets_listing(data, {}, "a")
        with mock.patch.dict(meterkat._openai_resets_cache, clear=True):
            self.assertEqual(listed(1, {"credits": ["old"]}), {"credits": ["old"]})
            self.assertIsNone(listed(0, None))
            self.assertEqual(listed(1, {"credits": ["new"]}), {"credits": ["new"]})

    def test_an_unreadable_expiry_is_not_shown_as_never(self):
        rows = {"credits": [{"status": "available", "expires_at": at} for at in ("garbage", {}, None)]}
        banked = meterkat.parse_openai_resets({"rate_limit_reset_credits": {"available_count": 3}}, rows)
        self.assertEqual(banked, {"available": 3, "credits": [{"expiresAt": None}]})

    def test_a_reset_that_expires_in_an_old_reading_is_left_out(self):
        first, second = self.in_(seconds=300), self.in_(days=2)
        def reading(*expiries):
            data = {"rate_limit_reset_credits": {"available_count": len(expiries), "applicable_available_count": len(expiries)}}
            banked = meterkat.parse_openai_resets(
                data, {"credits": [{"status": "available", "expires_at": at} for at in expiries]})
            return meterkat.provider_result("openai", "ChatGPT", banked_resets=banked,
                                            details=meterkat.parse_openai_details(data, banked))
        two, one = reading(first, second), reading(first)
        self.assertIs(meterkat.without_expired_resets(two), two)
        with mock.patch.object(meterkat, "now_iso", return_value=self.in_(hours=1)):
            left = meterkat.without_expired_resets(two)
            self.assertEqual(left["bankedResets"], {"available": 1, "usableNow": 1, "credits": [{"expiresAt": second}]})
            self.assertTrue(left["details"][0]["value"].startswith("1 available"))
            gone = meterkat.without_expired_resets(one)
        self.assertNotIn("bankedResets", gone)
        self.assertNotIn("details", gone)
        self.assertEqual(two["bankedResets"]["available"], 2)  # the kept reading is untouched

    def test_a_non_text_email_keeps_the_limits(self):
        for email in (["a"], {"a": 1}, 7, "", None):
            data = dict(self.LIVE_NULLS, email=email, rate_limit_reset_credits={"available_count": 1})
            claims = {"email": "a@example.test"}
            with mock.patch.object(meterkat, "read_json_file", return_value={"tokens": {"access_token": "fake"}}), \
                    mock.patch.object(meterkat, "jwt_claims", return_value=claims), \
                    mock.patch.object(meterkat, "http_get_json", side_effect=[data, {"credits": []}]), \
                    mock.patch.dict(meterkat._openai_resets_cache, clear=True):
                result = meterkat.fetch_openai()
            self.assertEqual((result["status"], result["account"]), ("ok", "a@example.test"), email)

    def test_odd_banked_resets_stay_small_and_printable(self):
        rows = {"credits": [{"status": "available", "expires_at": self.in_(days=1), "title": "Full\u202e\x07 reset\ud800"}] * 500}
        summary = {"available_count": 10 ** 400, "applicable_available_count": 3}
        self.assertIsNone(meterkat.to_float(10 ** 400))
        banked = meterkat.parse_openai_resets({"rate_limit_reset_credits": summary}, rows)
        self.assertEqual(banked["available"], 3)
        banked = meterkat.parse_openai_resets({"rate_limit_reset_credits": {"available_count": 1e300}}, rows)
        self.assertEqual((banked["available"], len(banked["credits"])), (9999, 20))
        self.assertEqual(banked["credits"][0]["title"], "Full reset")
        banked = meterkat.parse_openai_resets(
            {"rate_limit_reset_credits": {"available_count": 1, "applicable_available_count": 3}})
        self.assertEqual(banked["usableNow"], 1)

    def test_individual_spend_limit_window(self):
        limit = {"limit": 50, "used": 10, "remaining": 40, "used_percent": 20.0, "reset_at": self.RESET_EPOCH}
        windows = self.parse(self.win(18000), spend_control={"reached": False, "individual_limit": limit})
        spend = windows[-1]
        self.assertEqual((spend["id"], spend["kind"], spend["label"], spend["percent"], spend["resetsAt"]),
                         ("spend_limit", "monthly", "Monthly spend limit", 20.0, self.RESET_ISO))
        # Percent from used/limit; no reset time means a plain credit cap.
        derived = self.parse(spend_control={"individual_limit": {"limit": 50, "used": 10}})
        self.assertEqual((derived[0]["kind"], derived[0]["percent"], derived[0]["resetsAt"]), ("credit", 20.0, None))
        self.assertEqual(len({w["id"] for w in windows}), len(windows))

    def test_spend_control_reached_and_reason_details(self):
        details = meterkat.parse_openai_details({
            "spend_control": {"reached": True},
            "rate_limit_reached_type": {"type": "workspace_owner_credits_depleted"}})
        self.assertIn(("Spend limit", "Reached"), details)
        self.assertIn(("Limit reason", "Workspace credits used up"), details)
        self.log.assert_not_called()
        unknown = meterkat.parse_openai_details({"rate_limit_reached_type": {"type": "brand_new_thing"}})
        self.assertEqual(unknown, [("Limit reason", "Brand new thing")])
        self.assertEqual(self.log.call_count, 1)

    def test_unavailable_models_get_a_detail(self):
        later = meterkat.normalize_time(time.time() + 7200 + 30)
        details = meterkat.parse_openai_details({"model_usage": {
            "model-a": {"available": False, "available_at": later, "credits_would_enable": True},
            "model-b": {"available": False, "available_at": None},
            "model-c": {"available": True}, "model-d": "junk"}})
        self.assertEqual(details, [("model-a", "Unavailable · back in 2h 0m"), ("model-b", "Unavailable")])

    def test_new_fields_tolerate_wrong_types(self):
        junk = {"spend_control": "x", "model_usage": [1], "rate_limit_reached_type": "x",
                "rate_limit_reset_credits": [], "credits": 5}
        self.assertEqual(meterkat.parse_openai_windows(dict(junk, rate_limit={})), [])
        self.assertEqual(meterkat.parse_openai_details(junk), [])
        for bad in ("x", [], {"used_percent": "n/a"}, {}):
            self.assertEqual(meterkat.parse_openai_windows({"spend_control": {"individual_limit": bad}}), [])

    def test_code_review_details_ignore_window_length(self):
        details = meterkat.parse_openai_details({"code_review_rate_limit": {"primary_window": self.win(3 * self.DAY, 20.0)}})
        self.assertEqual(details[0][0], "Code review")
        self.assertIn("20% used", details[0][1])
        self.log.assert_not_called()

    def snapshot(self, windows):
        return {"generatedAt": "2026-11-05T00:00:00Z", "providers": [
            {"id": "openai", "status": "ok", "stale": False, "fetchedAt": "2026-11-05T00:00:00Z", "windows": windows}]}

    def test_watch_thresholds_apply_to_new_windows(self):
        thresholds = meterkat.parse_thresholds([])
        low = self.parse(self.win(self.DAY, 90.0), self.win(30 * self.DAY, 90.0))
        key, events = meterkat.watch_check(self.snapshot(low), "openai", thresholds, now=0)
        self.assertEqual(events[0]["event"], "OK")
        self.assertEqual(events[0]["message"], "OK openai: Daily 90%, Monthly 90%")
        self.assertIn("daily:9", key)
        high = self.parse(self.win(self.DAY, 96.0), self.win(3 * self.DAY, 86.0))
        key, events = meterkat.watch_check(self.snapshot(high), "openai", thresholds, now=0)
        self.assertEqual(key, "limit")
        self.assertEqual([(e["kind"], e["windowId"], e["label"], e["threshold"]) for e in events], [
            ("daily", "daily", "Daily", 95.0), ("session", "window_259200", "3-day", 85.0)])
        only_monthly = meterkat.parse_thresholds(["monthly=50"])
        monthly = self.parse(secondary=self.win(30 * self.DAY, 60.0))
        self.assertEqual(meterkat.watch_check(self.snapshot(monthly), "openai", only_monthly, now=0)[0], "limit")

    def test_history_and_prediction_tolerate_new_windows(self):
        windows = self.parse(self.win(self.DAY, 10.0), self.win(30 * self.DAY, 20.0))
        windows += self.parse(self.win(3 * self.DAY, 30.0))
        snapshot = self.snapshot(windows)
        with tempfile.TemporaryDirectory() as folder:
            history = meterkat.History(os.path.join(folder, "history.json"))
            history.record(snapshot)
            payload = meterkat.history_payload(history, snapshot, provider="openai")
        self.assertEqual([s["window"] for s in payload["series"]], ["daily", "monthly", "window_259200"])
        now = self.RESET_EPOCH - 3600
        for window in windows:
            with self.subTest(window=window["id"]):
                prediction = meterkat.usage_prediction(window, [], now)
                self.assertEqual(prediction["basis"], "window_average")
                self.assertGreater(prediction["ratePerHour"], 0)


class RefillPredictionTests(unittest.TestCase):
    """The allowance is refilled mid-cycle while the reset time stays the same."""
    NOW = 1_800_000_000
    WEEK = 7 * 86400
    RESETS_IN = 45.4 * 3600

    def predict(self, percent, readings, resets_in=RESETS_IN):
        """readings: [(hours before now, percent)], oldest first."""
        window = {"percent": percent, "resetsAt": meterkat.normalize_time(self.NOW + resets_in),
                  "windowSeconds": self.WEEK}
        points = [[self.NOW - h * 3600, y] for h, y in readings] + [[self.NOW, percent]]
        return meterkat.usage_prediction(window, points, self.NOW)

    def refilled(self, hours, percent):
        """100% until `hours` ago, then a steady climb from 0 to `percent`, a reading every 6 minutes."""
        steps = int(round(hours * 10))
        before = [(hours + 0.1 * i, 100.0) for i in range(60, 0, -1)]
        return before + [(hours - i / 10.0, percent * i / steps) for i in range(steps)]

    def test_trend_counts_from_the_refill(self):
        p = self.predict(13.0, self.refilled(3.6, 13.0))
        self.assertEqual(p["basis"], "recent_trend")
        self.assertAlmostEqual(p["ratePerHour"], 13 / 3.6, delta=0.01)
        self.assertAlmostEqual(p["trendMinutes"], 3.7 * 60, delta=0.1)
        runs_out = meterkat.epoch_seconds(p["runsOutAt"])
        self.assertAlmostEqual((runs_out - self.NOW) / 3600, 87 / (13 / 3.6), delta=0.1)
        self.assertEqual(p["cycleStartedAt"], meterkat.normalize_time(self.NOW - 3.7 * 3600))

    def test_average_counts_from_the_refill_while_the_trend_is_short(self):
        p = self.predict(13.0, self.refilled(1.0, 13.0))
        self.assertEqual(p["basis"], "window_average")
        self.assertAlmostEqual(p["ratePerHour"], 13 / 1.1, delta=0.01)
        self.assertIsNotNone(p["runsOutAt"])

    def test_a_reading_just_after_the_refill_still_gives_a_rate(self):
        p = self.predict(0.0, [(3, 90.0), (0.1, 100.0)])
        self.assertEqual((p["basis"], p["ratePerHour"], p["runsOutAt"]), ("window_average", 0.0, None))

    def test_what_a_partial_refill_left_is_not_use(self):
        p = self.predict(41.0, [(1.1, 100.0), (1, 40.0)])
        self.assertAlmostEqual(p["ratePerHour"], 1 / 1.1, delta=0.01)

    def test_an_outage_around_the_refill_does_not_overstate_the_rate(self):
        p = self.predict(20.0, [(10, 90.0), (0.1, 20.0)])
        self.assertEqual(p["ratePerHour"], 0.0)

    def test_a_small_correction_is_not_a_refill(self):
        readings = [(8 - i * 0.1, 20 + i * 0.25) for i in range(80)]
        readings[40] = (readings[40][0], readings[39][1] - 4.9)
        p = self.predict(40.0, readings)
        self.assertIsNone(p["cycleStartedAt"])
        self.assertAlmostEqual(p["trendMinutes"], self.WEEK * 0.05 / 60)
        self.assertAlmostEqual(p["ratePerHour"], 2.5, delta=0.2)

    def test_another_account_for_an_hour_is_not_a_refill(self):
        a = [(8 - i * 0.1, 56 + i * 0.05) for i in range(60)]
        b = [(2 - i * 0.1, 12 + i * 0.1) for i in range(10)]
        for lower in (0, 1):  # back at the percent it left, or a correction below it
            back = [(1 - i * 0.1, 59 - lower + i * 0.1) for i in range(10)]
            p = self.predict(60.0 - lower, a + b + back)
            self.assertIsNone(p["cycleStartedAt"], lower)
            self.assertAlmostEqual(p["ratePerHour"], 0.5, delta=0.05 + lower * 0.1)
            self.assertIsNone(p["runsOutAt"], lower)

    def test_one_bad_reading_is_not_a_refill(self):
        for level in (60.0, 3.0):
            readings = [(8 - i * 0.1, level) for i in range(80)]
            readings[-1] = (readings[-1][0], 0.0)
            p = self.predict(level, readings)
            self.assertIsNone(p["cycleStartedAt"], level)
            self.assertAlmostEqual(p["ratePerHour"], 0.0)

    def test_heavy_use_after_a_refill_is_not_a_dip(self):
        for readings, percent in (([(2, 40.0), (1.9, 0.0), (1, 12.0), (0.5, 26.0)], 41.0),  # in steps
                                  ([(2, 40.0), (1.9, 0.0)], 70.0)):  # past the old level
            self.assertIsNotNone(self.predict(percent, readings)["cycleStartedAt"], percent)

    def test_a_fall_before_the_window_started_is_ignored(self):
        p = self.predict(10.0, [(8, 100.0), (6, 0.0), (3, 5.0)], resets_in=self.WEEK - 4 * 3600)
        self.assertIsNone(p["cycleStartedAt"])
        self.assertAlmostEqual(p["ratePerHour"], 5 / 3, delta=0.01)


class IdleHistoryTests(unittest.TestCase):
    NOW = 1_800_000_000

    def served(self, stored, percent, window=None, now=None):
        """Points served for one window whose stored points are [minutes before now, percent]."""
        now = now or self.NOW
        pts = [[now - m * 60, y] for m, y in stored]
        win = {"id": "five_hour", "kind": "session", "percent": percent, "windowSeconds": 18000}
        win.update(window or {})
        snapshot = {"providers": [{"id": "claude", "status": "ok", "stale": False, "windows": [win]}]}
        history = mock.Mock()
        history.points.side_effect = lambda p, w, since, account=None, primary=True: [p_ for p_ in pts if p_[0] >= since]
        with mock.patch.object(meterkat.time, "time", return_value=now):
            series = meterkat.history_payload(history, snapshot)["series"][0]
        return [y for _, y in series["points"]]

    def test_idle_window_serves_only_the_latest_cycle(self):
        stored = [(600, 20), (590, 60), (580, 90), (500, 0), (490, 50), (400, 0), (300, 0), (100, 0)]
        self.assertEqual(self.served(stored, 0.0), [0, 0, 0, 0])

    def test_current_reading_can_be_the_reset(self):
        self.assertEqual(self.served([(20, 5), (10, 21)], 0.0), [0.0])

    def test_small_correction_is_not_a_reset(self):
        self.assertEqual(self.served([(30, 10), (20, 8), (10, 9)], 9.0), [10, 8, 9, 9.0])
        self.assertEqual(self.served([(30, 5), (20, 1), (10, 1)], 1.0), [5, 1, 1, 1.0])

    def test_small_peak_back_to_zero_is_a_reset(self):
        self.assertEqual(self.served([(30, 1), (20, 2), (10, 0)], 0.0), [0, 0.0])

    def test_no_drop_keeps_everything(self):
        self.assertEqual(self.served([(30, 1), (20, 2), (10, 3)], 4.0), [1, 2, 3, 4.0])

    def test_window_without_length_keeps_the_day(self):
        stored = [(30, 50), (20, 0), (10, 10)]
        self.assertEqual(self.served(stored, 10.0, {"windowSeconds": None}), [50, 0, 10, 10.0])

    def test_window_with_reset_time_is_not_cut(self):
        resets = meterkat.normalize_time(self.NOW + 3600)
        stored = [(30, 50), (20, 0), (10, 10)]
        self.assertEqual(self.served(stored, 10.0, {"resetsAt": resets}), [50, 0, 10, 10.0])


class CopilotTests(unittest.TestCase):
    """Fake values only. Shapes follow the live endpoint (2026-11); `max` and metered seats are unproven live."""

    def quota(self, entitlement, remaining, pct_left, used=None, token=True, unlimited=False):
        q = {"entitlement": entitlement, "remaining": remaining, "quota_remaining": float(remaining),
             "percent_remaining": pct_left, "unlimited": unlimited, "overage_count": 0}
        if token:
            q.update({"token_based_billing": True, "credits_used": used})
        return q

    def data(self, premium, token=True, plan="individual", sku="free_educational_quota"):
        return {"login": "fake", "copilot_plan": plan, "access_type_sku": sku, "token_based_billing": token,
                "quota_reset_date_utc": "2026-12-01T00:00:00.000Z",
                "quota_snapshots": {"premium_interactions": premium,
                                    "chat": {"unlimited": True, "entitlement": 0, "remaining": 0}}}

    def fetch(self, data):
        with mock.patch.object(meterkat, "read_github_token", return_value="fake"), \
                mock.patch.object(meterkat, "http_get_json", return_value=data):
            return meterkat.fetch_copilot()

    def test_legacy_premium_requests(self):
        data = self.data(self.quota(300, 100, 33.3, token=False), token=False, plan="pro", sku="copilot_pro_subscriber")
        res = self.fetch(data)
        self.assertEqual(res["status"], "ok")
        self.assertEqual(res["plan"], "pro")
        win = res["windows"][0]
        self.assertEqual((win["id"], win["kind"], win["label"]), ("monthly", "monthly", "Premium requests"))
        self.assertEqual(win["percent"], 66.7)
        self.assertEqual(res["details"], [{"label": "Premium requests", "value": "200 of 300 used"}])

    def test_ai_credits(self):
        data = self.data(self.quota(200, 44, 22.3, used=155))
        res = self.fetch(data)
        self.assertEqual(res["status"], "ok")
        self.assertEqual(res["plan"], "education")
        win = res["windows"][0]
        self.assertEqual((win["id"], win["kind"], win["label"]), ("monthly", "monthly", "AI Credits"))
        self.assertEqual(win["percent"], 77.7)
        self.assertEqual(res["details"], [{"label": "AI Credits", "value": "155 of 200 used ($1.55 of $2.00)"}])

    def test_ai_credits_without_credits_used_falls_back_to_remaining(self):
        res = self.fetch(self.data(self.quota(1000, 400, 40.0, used=None)))
        self.assertEqual(res["details"][0]["value"], "600 of 1000 used ($6.00 of $10.00)")

    def test_max_plan(self):
        self.assertEqual(meterkat.copilot_plan({"copilot_plan": "max"}), "max")
        self.assertEqual(meterkat.copilot_plan({"copilot_plan": "individual_max", "access_type_sku": "x"}), "max")
        self.assertEqual(meterkat.copilot_plan({"copilot_plan": "individual_pro"}), "individual_pro")
        res = self.fetch(self.data(self.quota(20000, 5000, 25.0, used=15000), plan="max", sku="plus_monthly_subscriber"))
        self.assertEqual(res["plan"], "max")
        self.assertEqual(res["details"][0]["value"], "15000 of 20000 used ($150.00 of $200.00)")

    def test_metered_seat_has_no_plan(self):
        data = self.data({"entitlement": 0, "remaining": 0, "percent_remaining": 100.0, "unlimited": False,
                          "token_based_billing": True, "credits_used": 12}, plan="enterprise", sku="enterprise")
        res = self.fetch(data)
        self.assertEqual(res["status"], "no_plan")
        self.assertEqual(res["windows"], [])
        self.assertIn("enterprise budget", res["error"])

    def test_unlimited_premium_is_not_metered(self):
        data = self.data(self.quota(0, 0, 100.0, used=0, unlimited=True))
        self.assertFalse(meterkat.copilot_metered_seat(data))




class ClaudeUsageFieldTests(unittest.TestCase):
    RESET = "2100-01-01T00:00:00.000000+00:00"

    def setUp(self):
        logged = mock.patch.object(meterkat, "log")
        self.log = logged.start()
        self.addCleanup(logged.stop)
        seen = mock.patch.object(meterkat, "_logged_claude_dollar_windows", set())
        seen.start()
        self.addCleanup(seen.stop)

    def todays(self):
        """The live response shape of 2026-11-30, with fake numbers."""
        def window(pct):
            return {"utilization": pct, "resets_at": self.RESET, "limit_dollars": None,
                    "used_dollars": None, "remaining_dollars": None, "locked_reason": None}
        return {
            "five_hour": window(12.0), "seven_day": window(34.0), "seven_day_opus": None,
            "seven_day_sonnet": None, "iguana_necktie": None,
            "extra_usage": {"is_enabled": False, "monthly_limit": 7626, "used_credits": 0.0, "currency": "USD",
                            "decimal_places": 2, "disabled_reason": "out_of_credits", "spend_limit_reached": False},
            "limits": [
                {"kind": "session", "group": "session", "percent": 12, "severity": "normal",
                 "resets_at": self.RESET, "scope": None, "is_active": False},
                {"kind": "weekly_all", "group": "weekly", "percent": 34, "severity": "normal",
                 "resets_at": self.RESET, "scope": None, "is_active": True},
                {"kind": "weekly_scoped", "group": "weekly", "percent": 5, "severity": "normal",
                 "resets_at": self.RESET, "scope": {"model": {"id": None, "display_name": "Fable"},
                                                    "surface": None}, "is_active": False},
            ],
            "spend": {"used": {"amount_minor": 0, "currency": "USD", "exponent": 2},
                      "limit": {"amount_minor": 7626, "currency": "USD", "exponent": 2}, "percent": 0,
                      "severity": "normal", "enabled": False, "disabled_reason": "out_of_credits",
                      "cap": {"money": None, "credits": {"amount_minor": 7626, "exponent": 2}},
                      "balance": None, "auto_reload": None},
            "member_dashboard_available": False,
            "weekly_scoped_shares": [{"limit_index": 2, "used_percent_of_weekly": 3,
                                      "allowance_percent_of_weekly": 50}],
        }

    def ids(self, data):
        return [(w["id"], w["kind"], w["label"], w["percent"]) for w in meterkat.parse_claude_windows(data)]

    def test_todays_response_gives_todays_windows(self):
        self.assertEqual(self.ids(self.todays()), [
            ("five_hour", "session", "5-hour", 12.0), ("weekly", "weekly", "Weekly", 34.0),
            ("weekly_fable", "model", "Fable", 5.0)])

    def test_surface_scoped_limit_becomes_a_window(self):
        data = self.todays()
        data["limits"].append({"kind": "weekly_scoped", "percent": 20, "resets_at": self.RESET,
                               "scope": {"model": None, "surface": {"id": "claude_code", "display_name": None}}})
        data["limits"].append({"kind": "weekly_scoped", "percent": 7, "resets_at": self.RESET,
                               "scope": {"surface": {"id": "cowork", "display_name": "Co-work app"}}})
        data["limits"].append({"kind": "weekly_scoped", "percent": 8, "resets_at": self.RESET,
                               "scope": {"surface": "chat"}})
        got = self.ids(data)[3:]
        self.assertEqual(got, [("weekly_surface__claude_code", "model", "Claude Code", 20.0),
                               ("weekly_surface__co_work_app", "model", "Co-work app", 7.0),
                               ("weekly_surface__chat", "model", "Chat", 8.0)])

    def test_surface_id_cannot_collide_with_a_model_window(self):
        data = self.todays()
        data["limits"][2]["scope"]["model"]["display_name"] = "Surface Claude Code"
        data["limits"].append({"kind": "weekly_scoped", "percent": 20, "resets_at": self.RESET,
                               "scope": {"surface": {"id": "claude_code"}}})
        ids = [w[0] for w in self.ids(data)]
        self.assertEqual(ids, ["five_hour", "weekly", "weekly_surface_claude_code", "weekly_surface__claude_code"])

    def test_model_wins_over_surface_when_both_are_set(self):
        data = self.todays()
        data["limits"][2]["scope"]["surface"] = {"id": "claude_code"}
        self.assertEqual(self.ids(data)[2], ("weekly_fable", "model", "Fable", 5.0))

    def test_scoped_limit_with_no_usable_scope_is_skipped(self):
        for scope in (None, {}, {"model": None, "surface": None}, {"surface": {"id": 5}}, {"surface": ""}, "x"):
            data = self.todays()
            data["limits"].append({"kind": "weekly_scoped", "percent": 20, "resets_at": self.RESET, "scope": scope})
            self.assertEqual(len(self.ids(data)), 3, scope)

    def test_share_becomes_a_detail(self):
        details = meterkat.parse_claude_details(self.todays())
        self.assertIn(("Fable allowance", "Up to 50% of weekly"), details)
        data = self.todays()
        data["weekly_scoped_shares"][0]["allowance_percent_of_weekly"] = 12.5
        self.assertIn(("Fable allowance", "Up to 12.5% of weekly"), meterkat.parse_claude_details(data))

    def test_malformed_shares_are_ignored(self):
        bad = [None, "x", [None, 3, "a"], [{}], [{"limit_index": 9, "allowance_percent_of_weekly": 50}],
               [{"limit_index": -1, "allowance_percent_of_weekly": 50}],
               [{"limit_index": True, "allowance_percent_of_weekly": 50}],
               [{"limit_index": "2", "allowance_percent_of_weekly": 50}],
               [{"limit_index": 2, "allowance_percent_of_weekly": "lots"}],
               [{"limit_index": 2, "allowance_percent_of_weekly": 500}],
               [{"limit_index": 0, "allowance_percent_of_weekly": 50}]]  # limit 0 has no scope
        for shares in bad:
            data = self.todays()
            data["weekly_scoped_shares"] = shares
            details = meterkat.parse_claude_details(data)
            self.assertEqual([d[0] for d in details], ["Extra usage"], shares)
            self.assertEqual(len(self.ids(data)), 3)

    def test_spend_matches_the_extra_usage_text(self):
        data = self.todays()
        legacy = meterkat.claude_extra_usage(data["extra_usage"])
        self.assertEqual(legacy, "Off (out of credits) · $0.00 of $76.26 this month")
        self.assertEqual(meterkat.parse_claude_details(data)[0], ("Extra usage", legacy))
        data.pop("spend")
        self.assertEqual(meterkat.parse_claude_details(data)[0], ("Extra usage", legacy))

    def test_spend_amounts_use_their_exponent(self):
        data = self.todays()
        data["spend"].update({"enabled": True, "disabled_reason": None,
                              "used": {"amount_minor": 12345, "currency": "USD", "exponent": 2},
                              "limit": {"amount_minor": 50000, "currency": "USD", "exponent": 2}})
        self.assertEqual(meterkat.parse_claude_details(data)[0],
                         ("Extra usage", "On · $123.45 of $500.00 this month"))
        data["spend"]["used"] = {"amount_minor": 1234, "currency": "USD", "exponent": 0}
        data["spend"]["limit"] = None
        self.assertEqual(meterkat.parse_claude_details(data)[0], ("Extra usage", "On · $1234 this month"))

    def test_spend_limit_reached_and_equivalent_legacy_text(self):
        spend = {"enabled": True, "used": {"amount_minor": 5000, "exponent": 2, "currency": "EUR"},
                 "limit": {"amount_minor": 5000, "exponent": 2, "currency": "EUR"}}
        legacy = {"is_enabled": True, "used_credits": 5000, "monthly_limit": 5000, "currency": "EUR",
                  "decimal_places": 2, "spend_limit_reached": True}
        self.assertEqual(meterkat.claude_spend(spend), meterkat.claude_extra_usage(legacy))

    def test_malformed_spend_falls_back_to_extra_usage(self):
        legacy = meterkat.claude_extra_usage(self.todays()["extra_usage"])
        for spend in ("x", 5, [], {}, {"enabled": "yes"}, {"enabled": True}, {"enabled": True, "used": 5},
                      {"enabled": True, "used": {"amount_minor": "a", "exponent": 2}},
                      {"enabled": True, "used": {"amount_minor": 1, "exponent": 99}},
                      {"enabled": True, "used": {"amount_minor": 1, "exponent": 2}, "limit": {"amount_minor": None}},
                      {"enabled": True, "used": {"amount_minor": float("nan"), "exponent": 2}}):
            data = self.todays()
            data["spend"] = spend
            self.assertEqual(meterkat.parse_claude_details(data)[0], ("Extra usage", legacy), spend)

    def test_spend_alone_is_enough(self):
        data = self.todays()
        data.pop("extra_usage")
        self.assertEqual(meterkat.parse_claude_details(data)[0][0], "Extra usage")

    def test_unknown_dollar_window_is_logged_once_and_not_shown(self):
        data = self.todays()
        data["iguana_necktie"] = {"limit_dollars": 100.0, "used_dollars": 31.5, "resets_at": self.RESET,
                                  "utilization": 31.5}
        before = self.ids(data)
        self.assertEqual(before, self.ids(self.todays()))
        meterkat.parse_claude_details(data)
        meterkat.parse_claude_details(data)
        self.assertEqual(self.log.call_count, 1)
        text = self.log.call_args[0][0]
        self.assertIn("iguana_necktie", text)
        self.assertIn("limit_dollars", text)
        self.assertNotIn("31.5", text)
        self.assertNotIn("100", text)

    def test_null_and_known_dollar_windows_are_not_logged(self):
        data = self.todays()
        data["five_hour"]["limit_dollars"] = 10.0
        data["tangelo"] = {"utilization": 3, "limit_dollars": None, "used_dollars": None}
        meterkat.parse_claude_details(data)
        self.log.assert_not_called()

    def test_severity_group_and_garbage_fields_do_not_break_windows(self):
        data = self.todays()
        data["limits"][0]["severity"] = {"x": 1}
        data["limits"][1]["group"] = 5
        data["limits"][2]["is_active"] = "maybe"
        data["iguana_necktie"] = [1, 2]
        data["spend"] = {"used": []}
        data["weekly_scoped_shares"] = {"a": 1}
        self.assertEqual(len(self.ids(data)), 3)
        self.assertEqual(meterkat.parse_claude_details(data)[0][0], "Extra usage")

    def test_server_flag_beats_derived_limit_reached(self):
        data = self.todays()
        data["spend"]["used"]["amount_minor"] = 7626  # used == limit, enabled false, out_of_credits
        data["extra_usage"]["used_credits"] = 7626.0
        data["extra_usage"]["spend_limit_reached"] = False
        want = ("Extra usage", "Off (out of credits) · $76.26 of $76.26 this month")
        self.assertEqual(meterkat.parse_claude_details(data)[0], want)
        data.pop("spend")
        self.assertEqual(meterkat.parse_claude_details(data)[0], want)
        data["extra_usage"]["spend_limit_reached"] = True
        self.assertEqual(meterkat.parse_claude_details(data)[0][1],
                         "Off (limit reached) · $76.26 of $76.26 this month")

    def test_negative_spend_amount_falls_back_to_extra_usage(self):
        legacy = meterkat.claude_extra_usage(self.todays()["extra_usage"])
        for field in ("used", "limit"):
            data = self.todays()
            data["spend"][field]["amount_minor"] = -1
            self.assertEqual(meterkat.parse_claude_details(data)[0], ("Extra usage", legacy), field)


if __name__ == "__main__":
    unittest.main()
