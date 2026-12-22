"""Golden `/v1/usage` response shared by every client's tests.

The companion builds the response from fake provider data with its own code
(`Poller.build` and the handler's `companionId` step); the result is committed as
`tests/fixtures/v1-usage.json`. The Android, SharedTests and Home Assistant tests
decode that file, so a wire change that breaks a client fails CI.

If this test fails, the companion's output changed. A change that is additive is
expected: regenerate the file, review the diff, and commit it:

    cd companion && METERKAT_WRITE_FIXTURE=1 python3 -m unittest test_v1_fixture

Only fake values go in here: no tokens, and only example.com emails.
"""
import json
import os
import tempfile
import unittest
from unittest import mock

import api_cost
import meterkat

FIXTURE_PATH = os.path.join(os.path.dirname(os.path.abspath(__file__)), os.pardir, "tests", "fixtures",
                            "v1-usage.json")
NOW = "2026-10-24T21:50:51Z"
NOW_EPOCH = 1792878651  # NOW as a Unix time
FETCHED = "2026-10-24T21:50:46Z"
VERSION = "2.5.17"  # frozen at the companion version the fixture was made with, so a VERSION bump does not churn it


def write_rows(root, name, rows):
    os.makedirs(root, exist_ok=True)
    with open(os.path.join(root, name), "w") as stream:
        for row in rows:
            stream.write(json.dumps(row) + "\n")


def fake_cost_estimates(root):
    """api_cost's real estimator over fake CLI logs, so `apiCost` has the real shape."""
    claude, codex = os.path.join(root, "claude"), os.path.join(root, "codex")

    def claude_row(key, stamp, model, tokens):
        return {"type": "assistant", "timestamp": stamp,
                "message": {"id": key, "model": model, "usage": {
                    "input_tokens": tokens, "output_tokens": tokens // 10,
                    "cache_read_input_tokens": tokens * 2, "cache_creation_input_tokens": tokens // 2}}}

    write_rows(claude, "session.jsonl", [
        claude_row("a", "2026-10-24T10:00:00Z", "claude-opus-5-5", 40_000),
        claude_row("b", "2026-10-22T10:00:00Z", "claude-sonnet-5-5", 25_000),
        claude_row("c", "2026-10-05T10:00:00Z", "claude-opus-5-5", 90_000),
        claude_row("d", "2026-09-20T10:00:00Z", "claude-haiku-4-5", 60_000)])

    def count(total):
        return {"type": "event_msg", "timestamp": "2026-10-23T12:00:00Z",
                "payload": {"type": "token_count", "info": {"total_token_usage": total}}}

    write_rows(codex, "rollout.jsonl", [
        {"type": "turn_context", "payload": {"model": "gpt-6.1-terra"}},
        count({"input_tokens": 30_000, "cached_input_tokens": 10_000, "output_tokens": 2_000})])
    return api_cost.estimates(NOW_EPOCH, claude, codex, ledger_path=os.path.join(root, "ledger.json"))


def fake_providers():
    window = meterkat.make_window

    def claude():
        return meterkat.provider_result(
            "claude", "Claude", plan="max", plan_name="Max", account="claude@example.com",
            windows=[window("five_hour", "session", "5-hour", 38.0, "2026-10-25T01:40:00Z", 18000),
                     window("weekly", "weekly", "Weekly", 38.5, "2026-10-29T16:59:59Z", 604800),
                     window("weekly_fable", "model", "Fable", 0.0, "2026-10-29T17:00:00Z", 604800)],
            details=[("Extra usage", "Off")],
            breakdown={"title": "Weekly usage by product", "window": "weekly", "asOf": FETCHED,
                       "rows": [{"key": "claude_code", "label": "Claude Code", "percent": 80.0},
                                {"key": "chat", "label": "Chats", "percent": 20.0}]})

    def openai():
        return meterkat.provider_result(
            "openai", "ChatGPT Codex", plan="plus", account="codex@example.com",
            windows=[window("five_hour", "session", "5-hour", 12.0, "2026-10-25T02:10:00Z", 18000),
                     window("weekly", "weekly", "Weekly", 61.5, "2026-10-28T09:00:00Z", 604800)],
            details=[("Credits", "$4.20")],
            banked_resets={"available": 1, "usableNow": 1,
                           "credits": [{"title": "Full reset (Weekly + 5 hr)", "expiresAt": "2026-11-20T00:00:00Z"}]})

    def openrouter():
        return meterkat.provider_result(
            "openrouter", "OpenRouter", plan="pay as you go", account=None,
            windows=[window("key_limit", "credit", "Key credit limit", 72.0, None, None)],
            details=[("Balance", "$13.97"), ("Spent today", "$0.40")])

    def cursor():
        return meterkat.provider_result(
            "cursor", "Cursor", plan="pro", account="cursor@example.com",
            windows=[window("monthly", "monthly", "Included requests", 55.0, "2026-11-01T00:00:00Z", 2592000)])

    def copilot():
        return meterkat.provider_result("copilot", "GitHub Copilot", status="not_signed_in", fetched=False,
                                        error="GitHub Copilot is not signed in on this machine.")

    def zai():
        raise meterkat.ProviderError("Z.ai returned HTTP 500")

    return [("claude", "Claude", claude), ("openai", "ChatGPT Codex", openai),
            ("openrouter", "OpenRouter", openrouter), ("cursor", "Cursor", cursor),
            ("copilot", "GitHub Copilot", copilot), ("zai", "Z.ai GLM", zai)]


def build_v1_usage():
    """What `GET /v1/usage` returns, built by the companion's own code with stubbed fetchers."""
    with tempfile.TemporaryDirectory() as root:
        poller = meterkat.Poller()
        poller.cost_cache = fake_cost_estimates(root)
        with mock.patch.object(meterkat, "PROVIDERS", fake_providers()), \
                mock.patch.object(meterkat, "disabled_providers", return_value=set()), \
                mock.patch.object(meterkat, "now_iso", return_value=FETCHED), \
                mock.patch.object(meterkat, "short_hostname", return_value="testbox"), \
                mock.patch.object(meterkat, "VERSION", VERSION), \
                mock.patch.object(meterkat, "log"), \
                mock.patch.object(poller, "scan_costs_in_background"):
            snapshot = poller.build()
    snapshot["generatedAt"] = NOW
    snapshot = meterkat.without_providers(snapshot, set())
    # The handler adds this before it answers.
    # Same shape as the real secrets.token_hex(6). Copied from the HTTP handler: keep in step with it.
    return dict(snapshot, companionId="0123456789ab")


def render(snapshot):
    return json.dumps(snapshot, indent=2, ensure_ascii=False) + "\n"


class V1FixtureTests(unittest.TestCase):
    def test_golden_file_matches_what_the_companion_serves(self):
        text = render(build_v1_usage())
        if os.environ.get("METERKAT_WRITE_FIXTURE"):
            os.makedirs(os.path.dirname(FIXTURE_PATH), exist_ok=True)
            with open(FIXTURE_PATH, "w") as stream:
                stream.write(text)
        with open(FIXTURE_PATH) as stream:
            committed = stream.read()
        self.assertEqual(
            committed, text,
            "tests/fixtures/v1-usage.json no longer matches the companion's /v1/usage output. If the "
            "change is additive, regenerate it: cd companion && METERKAT_WRITE_FIXTURE=1 python3 -m "
            "unittest test_v1_fixture, then review the diff and update any client the change affects. "
            "A removed or renamed field breaks installed apps.")

    def test_fixture_covers_the_shapes_clients_handle(self):
        snapshot = build_v1_usage()
        providers = {p["id"]: p for p in snapshot["providers"]}
        self.assertEqual({p["status"] for p in providers.values()}, {"ok", "not_signed_in", "error"})
        kinds = {w["kind"] for p in providers.values() for w in p["windows"]}
        self.assertEqual(kinds, {"session", "weekly", "model", "monthly", "credit"})
        self.assertIsInstance(providers["claude"]["apiCost"]["periods"], dict)
        self.assertIn("details", providers["claude"])
        for provider in providers.values():
            self.assertTrue(provider["account"] is None or provider["account"].endswith("@example.com"))


if __name__ == "__main__":
    unittest.main()
