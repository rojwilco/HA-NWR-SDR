"""Tests for parser behaviour the Docker image relies on."""

from __future__ import annotations

import importlib.util
import os
from pathlib import Path

PARSER_PATH = Path(__file__).parents[1] / "pi" / "nwr_parser.py"


def _load(name: str):
    spec = importlib.util.spec_from_file_location(name, PARSER_PATH)
    assert spec and spec.loader
    module = importlib.util.module_from_spec(spec)
    spec.loader.exec_module(module)
    return module


def test_environment_overrides_config_file(tmp_path, monkeypatch) -> None:
    config = tmp_path / "config.env"
    config.write_text("MQTT_TOPIC_ROOT=fromfile\nMQTT_HOST=file.example\n")
    monkeypatch.setenv("NWR_CONFIG", str(config))
    monkeypatch.setenv("MQTT_TOPIC_ROOT", "fromenv")
    module = _load("nwr_parser_env")
    assert module.TOPIC_ROOT == "fromenv"
    assert module.MQTT_HOST == "file.example"


def test_heartbeat_file_is_touched(tmp_path, monkeypatch) -> None:
    heartbeat = tmp_path / "heartbeat"
    monkeypatch.setenv("NWR_HEARTBEAT_FILE", str(heartbeat))
    module = _load("nwr_parser_heartbeat")
    module._touch_heartbeat()
    assert heartbeat.exists()
    os.utime(heartbeat, (0, 0))
    module._touch_heartbeat()
    assert heartbeat.stat().st_mtime > 0


def test_heartbeat_disabled_by_default(tmp_path, monkeypatch) -> None:
    monkeypatch.delenv("NWR_HEARTBEAT_FILE", raising=False)
    monkeypatch.chdir(tmp_path)
    module = _load("nwr_parser_no_heartbeat")
    assert module.HEARTBEAT_FILE == ""
    module._touch_heartbeat()
    assert list(tmp_path.iterdir()) == []


def test_empty_environment_does_not_clear_config_file(tmp_path, monkeypatch) -> None:
    config = tmp_path / "config.env"
    config.write_text("MQTT_USER=fileuser\n")
    monkeypatch.setenv("NWR_CONFIG", str(config))
    monkeypatch.setenv("MQTT_USER", "")
    module = _load("nwr_parser_empty_env")
    assert module.MQTT_USER == "fileuser"
