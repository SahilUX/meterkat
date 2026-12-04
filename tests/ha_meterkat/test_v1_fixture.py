"""The golden /v1/usage response (tests/fixtures/v1-usage.json), written by the
companion's own code (companion/test_v1_fixture.py), loaded through the integration."""

from __future__ import annotations

import json
from pathlib import Path
from unittest.mock import AsyncMock, patch

from homeassistant.config_entries import ConfigEntryState
from homeassistant.const import STATE_OFF, STATE_ON
from homeassistant.core import HomeAssistant

from custom_components.meterkat.api import supports_device_tokens

from .conftest import HISTORY_FIXTURE, HISTORY_URL, USAGE_URL

GOLDEN = json.loads((Path(__file__).parents[1] / "fixtures" / "v1-usage.json").read_text())


async def test_golden_snapshot_loads(hass: HomeAssistant, config_entry, aioclient_mock) -> None:
    aioclient_mock.get(USAGE_URL, json=GOLDEN)
    aioclient_mock.get(HISTORY_URL, json=HISTORY_FIXTURE)
    config_entry.add_to_hass(hass)
    with patch("custom_components.meterkat.coordinator.MeterkatCoordinator.async_watch", AsyncMock()):
        assert await hass.config_entries.async_setup(config_entry.entry_id)
        await hass.async_block_till_done()
    assert config_entry.state is ConfigEntryState.LOADED

    coordinator = config_entry.runtime_data
    assert coordinator.data["companionVersion"] == "2.5.17"
    assert supports_device_tokens(coordinator.data["companionVersion"])
    assert [p["id"] for p in coordinator.data["providers"]] == [
        "claude", "openai", "openrouter", "cursor", "copilot", "zai"
    ]
    assert coordinator.window("claude", "weekly")["percent"] == 38.5
    assert coordinator.provider("claude")["planName"] == "Max"
    assert coordinator.window("openrouter", "key_limit")["kind"] == "credit"
    assert isinstance(coordinator.provider("claude")["apiCost"]["periods"], dict)

    assert hass.states.get("sensor.claude_5_hour_used").state == "38.0"
    assert hass.states.get("sensor.claude_weekly_used").state == "38.5"
    assert hass.states.get("sensor.chatgpt_codex_weekly_used").state == "61.5"
    assert hass.states.get("sensor.claude_status").state == "ok"
    # Never signed in, no readings: no device and no entities (see entity.py).
    assert coordinator.provider("copilot")["status"] == "not_signed_in"
    assert not [s for s in hass.states.async_entity_ids() if "copilot" in s]
    assert hass.states.get("sensor.z_ai_glm_status").state == "error"
    assert hass.states.get("binary_sensor.claude_problem").state == STATE_OFF
    assert hass.states.get("binary_sensor.z_ai_glm_problem").state == STATE_ON
