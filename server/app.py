"""Presence service with isolated accounts and backwards-compatible device credentials."""
from __future__ import annotations

import asyncio
import hashlib
import hmac
import json
import logging
import math
import os
import re
import time
from contextlib import asynccontextmanager
from pathlib import Path
from typing import Literal

from fastapi import FastAPI, HTTPException, Request
from fastapi.encoders import jsonable_encoder
from fastapi.exceptions import RequestValidationError
from fastapi.responses import JSONResponse
from pydantic import BaseModel, ConfigDict, Field, field_validator, model_validator

from . import config as server_config
from . import db as server_db

logger = logging.getLogger(__name__)

APP_VERSION = "0.19.0"
HEALTH_PAYLOAD = {"ok": True, "version": "0.19.0"}
CLEANUP_INTERVAL_SECONDS = 3600

DB = os.getenv("SOM_DB", "state.db")
CONFIG = os.getenv("SOM_CONFIG", "config.json")
WEB = Path(__file__).parent / "web"

_METRIC_KEY_RE = re.compile(r"^[a-z0-9_]{1,64}$")


async def _cleanup_loop() -> None:
    while True:
        try:
            await asyncio.sleep(CLEANUP_INTERVAL_SECONDS)
            with db() as conn:
                server_db.cleanup_expired(conn)
        except asyncio.CancelledError:
            raise
        except Exception:
            logger.exception("Hourly database cleanup failed")


@asynccontextmanager
async def lifespan(app_instance: FastAPI):
    del app_instance
    task = asyncio.create_task(_cleanup_loop())
    try:
        yield
    finally:
        task.cancel()
        try:
            await task
        except asyncio.CancelledError:
            pass


app = FastAPI(title="State of Me", version="0.19.0", lifespan=lifespan)


def _sanitize_validation_value(value):
    if isinstance(value, float):
        return value if math.isfinite(value) else str(value)
    if isinstance(value, dict):
        return {k: _sanitize_validation_value(v) for k, v in value.items()}
    if isinstance(value, (list, tuple)):
        return [_sanitize_validation_value(v) for v in value]
    return value


@app.exception_handler(RequestValidationError)
async def validation_exception_handler(request: Request, exc: RequestValidationError):
    del request
    sanitized = _sanitize_validation_value(jsonable_encoder(_sanitize_validation_value(exc.errors())))
    return JSONResponse(status_code=422, content={"detail": sanitized})


class LyricLine(BaseModel):
    model_config = ConfigDict(extra="forbid")
    at_ms: int = Field(ge=0, le=604800000)
    text: str = Field(max_length=200)


class LyricWindow(BaseModel):
    model_config = ConfigDict(extra="forbid")
    start_ms: int = Field(ge=0, le=604800000)
    end_ms: int = Field(ge=0, le=604800001)
    lines: list[LyricLine] = Field(max_length=16)

    @model_validator(mode="after")
    def ordered(self):
        if (
            self.end_ms <= self.start_ms
            or any(not self.start_ms <= x.at_ms < self.end_ms for x in self.lines)
            or any(a.at_ms >= b.at_ms for a, b in zip(self.lines, self.lines[1:]))
        ):
            raise ValueError("Window must contain strictly ordered timestamps within bounds")
        return self


class Music(BaseModel):
    model_config = ConfigDict(extra="forbid")
    media_kind: Literal["music", "video", "unknown"] = "music"
    position_known: bool = True
    title: str = Field(max_length=200)
    artist: str = Field(default="", max_length=200)
    album: str = Field(default="", max_length=200)
    player: str = Field(default="", max_length=200)
    playback_status: Literal[
        "unknown", "playing", "paused", "buffering", "connecting", "stopped", "error"
    ] = "unknown"
    playing: bool = False
    position_ms: int = Field(default=0, ge=0, le=604800000)
    duration_ms: int = Field(default=0, ge=0, le=604800000)
    playback_rate: float = Field(default=1, ge=0, le=8, allow_inf_nan=False)
    track_id: str = Field(default="", max_length=128)
    lyric_window: LyricWindow | None = None
    lyric: str | None = Field(default=None, max_length=500)
    lyric_status: Literal[
        "unavailable",
        "synced",
        "plain",
        "ambiguous",
        "unmatched",
        "permission_required",
        "unsupported",
    ] = "unavailable"


class Presence(BaseModel):
    model_config = ConfigDict(extra="forbid")
    state: Literal["active", "idle", "locked", "unknown"] = "unknown"
    idle_seconds: int | None = Field(default=None, ge=0, le=4294968)


class ManualStatus(BaseModel):
    model_config = ConfigDict(extra="forbid")
    text: str = Field(max_length=120)
    expires_at: int = Field(ge=0)


class Display(BaseModel):
    model_config = ConfigDict(extra="forbid")
    monitor_count: int | None = Field(default=None, ge=0, le=128)
    remote_session: bool | None = None
    fullscreen: bool | None = None


class WhatPulseProfile(BaseModel):
    model_config = ConfigDict(extra="forbid")
    id: int | None = Field(default=None, ge=0, le=9007199254740991)
    name: str | None = Field(default=None, max_length=128)
    active: bool | None = None
    created_at: str | None = Field(default=None, max_length=128)
    updated_at: str | None = Field(default=None, max_length=128)


class UsageSummary(BaseModel):
    model_config = ConfigDict(extra="forbid")
    source: Literal["whatpulse"] = "whatpulse"
    scope: Literal["since_pulse"] = "since_pulse"
    sampled_at: int = Field(ge=0)
    keys: int | None = Field(default=None, ge=0, le=9007199254740991)
    clicks: int | None = Field(default=None, ge=0, le=9007199254740991)
    scrolls: int | None = Field(default=None, ge=0, le=9007199254740991)
    download: int | None = Field(default=None, ge=0, le=9007199254740991)
    upload: int | None = Field(default=None, ge=0, le=9007199254740991)
    uptime: int | None = Field(default=None, ge=0, le=9007199254740991)
    keys_per_second: float | None = Field(default=None, ge=0, le=1000000, allow_inf_nan=False)
    clicks_per_second: float | None = Field(default=None, ge=0, le=1000000, allow_inf_nan=False)
    download_bytes_per_second: float | None = Field(default=None, ge=0, le=1e15, allow_inf_nan=False)
    upload_bytes_per_second: float | None = Field(default=None, ge=0, le=1e15, allow_inf_nan=False)
    sample_seconds: float | None = Field(default=None, ge=0, le=120, allow_inf_nan=False)

    words: int | None = Field(default=None, ge=0, le=9007199254740991)
    distance_inches: float | None = Field(default=None, ge=0, le=9007199254740991, allow_inf_nan=False)
    keys_formatted: str | None = Field(default=None, max_length=128)
    account_keys_formatted: str | None = Field(default=None, max_length=128)
    account_keys: int | None = Field(default=None, ge=0, le=9007199254740991)
    clicks_formatted: str | None = Field(default=None, max_length=128)
    account_clicks_formatted: str | None = Field(default=None, max_length=128)
    account_clicks: int | None = Field(default=None, ge=0, le=9007199254740991)
    scrolls_formatted: str | None = Field(default=None, max_length=128)
    account_scrolls_formatted: str | None = Field(default=None, max_length=128)
    account_scrolls: int | None = Field(default=None, ge=0, le=9007199254740991)
    words_formatted: str | None = Field(default=None, max_length=128)
    account_words_formatted: str | None = Field(default=None, max_length=128)
    account_words: int | None = Field(default=None, ge=0, le=9007199254740991)
    download_formatted: str | None = Field(default=None, max_length=128)
    account_download_formatted: str | None = Field(default=None, max_length=128)
    account_download_mb: float | None = Field(default=None, ge=0, le=9007199254740991, allow_inf_nan=False)
    upload_formatted: str | None = Field(default=None, max_length=128)
    account_upload_formatted: str | None = Field(default=None, max_length=128)
    account_upload_mb: float | None = Field(default=None, ge=0, le=9007199254740991, allow_inf_nan=False)
    uptime_formatted: str | None = Field(default=None, max_length=128)
    account_uptime_formatted: str | None = Field(default=None, max_length=128)
    account_uptime: int | None = Field(default=None, ge=0, le=9007199254740991)
    distance_formatted: str | None = Field(default=None, max_length=128)
    account_distance_formatted: str | None = Field(default=None, max_length=128)
    account_distance_miles: float | None = Field(default=None, ge=0, le=9007199254740991, allow_inf_nan=False)
    account_rank_words: int | None = Field(default=None, ge=0, le=9007199254740991)
    account_rank_words_formatted: str | None = Field(default=None, max_length=128)
    account_rank_keys: int | None = Field(default=None, ge=0, le=9007199254740991)
    account_rank_keys_formatted: str | None = Field(default=None, max_length=128)
    account_rank_clicks: int | None = Field(default=None, ge=0, le=9007199254740991)
    account_rank_clicks_formatted: str | None = Field(default=None, max_length=128)
    account_rank_scrolls: int | None = Field(default=None, ge=0, le=9007199254740991)
    account_rank_scrolls_formatted: str | None = Field(default=None, max_length=128)
    account_rank_distance: int | None = Field(default=None, ge=0, le=9007199254740991)
    account_rank_distance_formatted: str | None = Field(default=None, max_length=128)
    account_rank_download: int | None = Field(default=None, ge=0, le=9007199254740991)
    account_rank_download_formatted: str | None = Field(default=None, max_length=128)
    account_rank_upload: int | None = Field(default=None, ge=0, le=9007199254740991)
    account_rank_upload_formatted: str | None = Field(default=None, max_length=128)
    account_rank_uptime: int | None = Field(default=None, ge=0, le=9007199254740991)
    account_rank_uptime_formatted: str | None = Field(default=None, max_length=128)
    realtime_keys: str | None = Field(default=None, max_length=128)
    realtime_clicks: str | None = Field(default=None, max_length=128)
    realtime_download: str | None = Field(default=None, max_length=128)
    realtime_upload: str | None = Field(default=None, max_length=128)
    whatpulse_idle_seconds: int | None = Field(default=None, ge=0, le=9007199254740991)
    whatpulse_last_input: str | None = Field(default=None, max_length=128)
    profiles: list[WhatPulseProfile] | None = Field(default=None, max_length=128)
    profiles_truncated: bool | None = None
    metrics: dict[str, int | float | str | bool] | None = Field(default=None, max_length=64)

    @field_validator("metrics")
    @classmethod
    def validate_metrics(cls, value: dict[str, int | float | str | bool] | None):
        if value is None:
            return value
        if len(value) > 64:
            raise ValueError("Too many metrics entries")
        for key, item in value.items():
            if not isinstance(key, str) or not _METRIC_KEY_RE.fullmatch(key):
                raise ValueError(f"Invalid metric key: {key!r}")
            if isinstance(item, bool):
                continue
            if isinstance(item, int):
                if item < -9007199254740991 or item > 9007199254740991:
                    raise ValueError(f"Metric integer out of range for {key}")
                continue
            if isinstance(item, float):
                if not math.isfinite(item):
                    raise ValueError(f"Metric float must be finite for {key}")
                continue
            if isinstance(item, str):
                if len(item) > 128:
                    raise ValueError(f"Metric string exceeds 128 characters for {key}")
                continue
            raise ValueError(f"Unsupported metric value type for {key}")
        return value


class DeviceState(BaseModel):
    model_config = ConfigDict(extra="forbid")
    battery_present: bool | None = None
    ac_connected: bool | None = None
    battery_percent: int | None = Field(default=None, ge=0, le=100)
    charging: bool | None = None
    screen_on: bool | None = None
    locked: bool | None = None
    power_save: bool | None = None
    battery_temperature_c: float | None = Field(default=None, ge=-50, le=100, allow_inf_nan=False)
    battery_voltage_mv: int | None = Field(default=None, ge=0, le=20000)
    charge_source: Literal["none", "ac", "usb", "wireless", "dock", "unknown"] | None = None
    battery_health: Literal[
        "good", "overheat", "dead", "over_voltage", "failure", "cold", "unknown"
    ] | None = None


class Network(BaseModel):
    model_config = ConfigDict(extra="forbid")
    connected: bool | None = None
    validated: bool | None = None
    metered: bool | None = None
    transports: list[Literal["wifi", "cellular", "ethernet", "vpn", "bluetooth", "other"]] = Field(
        default_factory=list, max_length=6
    )


class Audio(BaseModel):
    default_output_form: Literal["speaker", "headphones", "headset", "line", "digital", "other"] | None = None
    active_output_sessions: int | None = Field(default=None, ge=0, le=4096)
    model_config = ConfigDict(extra="forbid")
    music_volume_percent: int | None = Field(default=None, ge=0, le=100)
    media_muted: bool | None = None
    ringer_mode: Literal["silent", "vibrate", "normal", "unknown"] | None = None
    interruption_filter: Literal["all", "priority", "none", "alarms", "unknown"] | None = None
    connected_output_types: list[
        Literal["speaker", "wired", "bluetooth", "usb", "hdmi", "other"]
    ] = Field(default_factory=list, max_length=6)


class Resources(BaseModel):
    model_config = ConfigDict(extra="forbid")
    available_memory_mib: int | None = Field(default=None, ge=0, le=1073741824)
    total_memory_mib: int | None = Field(default=None, ge=0, le=1073741824)
    low_memory: bool | None = None
    available_storage_mib: int | None = Field(default=None, ge=0, le=1073741824)
    total_storage_mib: int | None = Field(default=None, ge=0, le=1073741824)
    cpu_percent: float | None = Field(default=None, ge=0, le=100, allow_inf_nan=False)
    thermal_status: int | None = Field(default=None, ge=0, le=6)


class CollectorHealth(BaseModel):
    model_config = ConfigDict(extra="forbid")
    version: str = Field(default="", max_length=32)
    sdk: int | None = Field(default=None, ge=26, le=1000)
    notification_access: bool | None = None
    usage_access: bool | None = None
    music_directory_access: bool | None = None
    battery_optimization_exempt: bool | None = None


class AppDetails(BaseModel):
    model_config = ConfigDict(extra="forbid")
    label: str = Field(default="", max_length=120)
    active_for_ms: int | None = Field(default=None, ge=0, le=3600000)
    foreground: bool | None = None
    input_idle: bool | None = None
    z_order: int | None = Field(default=None, ge=0, le=256)
    always_on_top: bool | None = None
    maximized: bool | None = None
    fullscreen: bool | None = None


CONTEXT_FIELDS = (
    "device_state",
    "network",
    "audio",
    "resources",
    "collector_health",
    "app_details",
    "presence",
    "manual_status",
    "display",
    "usage_summary",
)


class Event(BaseModel):
    model_config = ConfigDict(extra="forbid")
    seq: int = Field(ge=0)
    observed_at: float = Field(allow_inf_nan=False)
    hidden: bool = False
    app: str | None = Field(default=None, max_length=120)
    music: Music | None = None
    device_state: DeviceState | None = None
    network: Network | None = None
    audio: Audio | None = None
    resources: Resources | None = None
    collector_health: CollectorHealth | None = None
    app_details: AppDetails | None = None
    presence: Presence | None = None
    manual_status: ManualStatus | None = None
    display: Display | None = None
    usage_summary: UsageSummary | None = None


def active_music(music):
    # Legacy clients omit playback_status; an explicit non-playing state wins.
    return bool(
        music
        and music.get("playing") is True
        and music.get("playback_status", "unknown") in ("playing", "unknown")
    )


def permitted(rule, category, package):
    if not package:
        return False
    mode = rule.get(category + "_mode", "whitelist")
    if mode == "blacklist":
        return package not in rule.get(category + "_blocked", [])
    return mode == "whitelist" and package in rule.get(category, [])


raw_config = server_config.raw_config
db = server_db.db


def config():
    return accounts.enrich(raw_config())


def authenticate(authorization, entries):
    if not authorization or not authorization.startswith("Bearer "):
        raise HTTPException(401, "Bearer credential required")
    token = authorization[7:]
    if len(token) < 24:
        raise HTTPException(401, "Invalid credential")
    for identifier, entry in entries.items():
        candidate = hashlib.sha256(token.encode()).hexdigest()
        expected = entry.get("token_hash", "")
        if entry.get("enabled", True) and hmac.compare_digest(candidate, expected):
            return identifier, entry
    raise HTTPException(401, "Invalid credential")


@app.middleware("http")
async def guard(request: Request, call_next):
    # Never cache personal state, even for unauthenticated public projections.
    maximum = (
        1048576
        if request.url.path == "/v1/usage"
        else 262144 if request.url.path == "/v1/events" else 16384
    )
    length = request.headers.get("content-length")
    if length:
        try:
            if int(length) < 0 or int(length) > maximum:
                return JSONResponse({"detail": "Payload too large"}, status_code=413)
        except ValueError:
            return JSONResponse({"detail": "Invalid content length"}, status_code=400)
    if request.method == "POST":
        body = await request.body()
        if len(body) > maximum:
            return JSONResponse({"detail": "Payload too large"}, status_code=413)
    response = await call_next(request)
    response.headers["Cache-Control"] = "no-store"
    response.headers["X-Content-Type-Options"] = "nosniff"
    response.headers["Referrer-Policy"] = "no-referrer"
    response.headers["Content-Security-Policy"] = (
        "default-src 'self'; script-src 'self'; style-src 'self'; connect-src 'self'; frame-ancestors 'self'"
    )
    return response


def project(cfg, audience):
    now = time.time()
    ttl = min(max(cfg.get("ttl_seconds", 45), 10), 120)
    with db() as conn:
        rows = conn.execute("SELECT device,received,payload FROM snapshots").fetchall()
    result = []
    for identifier, received, payload in rows:
        device = cfg["devices"].get(identifier, {})
        if not device.get("enabled", True) or identifier not in audience.get("devices", []):
            continue
        data = json.loads(payload)
        if now - received > ttl or data["hidden"]:
            continue
        # Apply current rules again: a config change immediately retracts old data.
        fields = audience.get("fields", [])
        item = {
            "device": identifier,
            "age_seconds": round(now - received),
            "expires_in": max(0, round(ttl - (now - received))),
        }
        if device.get("label"):
            item["device_label"] = device["label"]
        if "app" in fields and permitted(device, "apps", data["app"]):
            item["app"] = data["app"]
        music = data.get("music")
        if "music" in fields and active_music(music) and permitted(device, "players", music["player"]):
            music = dict(music)
            # Reception time anchors progress without depending on device wall clocks.
            position = music["position_ms"] + (
                max(0, now - received) * 1000 * music.get("playback_rate", 1)
                if music["playing"] and music.get("position_known", True)
                else 0
            )
            music["position_ms"] = int(min(position, music["duration_ms"] or 604800000))
            window = music.get("lyric_window")
            if window:
                music["lyric"] = None
                if window["start_ms"] <= music["position_ms"] < window["end_ms"]:
                    for line in window["lines"]:
                        if line["at_ms"] <= music["position_ms"]:
                            music["lyric"] = line["text"]
            if "lyric" not in fields or not device.get("lyrics", False):
                music["lyric"] = None
                music["lyric_status"] = "unavailable"
            if (
                "lyric_window" not in fields
                or "lyric" not in fields
                or not device.get("lyrics", False)
            ):
                music["lyric_window"] = None
            item["music"] = music
        for field in CONTEXT_FIELDS:
            if field in fields and device.get(field, False) and data.get(field):
                if field != "app_details" or item.get("app"):
                    value = data[field]
                    if field == "manual_status" and not now < value.get("expires_at", 0) <= now + 86400:
                        continue
                    if field == "usage_summary" and not -5 <= now - value.get("sampled_at", 0) <= 45:
                        continue
                    # Audience subfield scopes prevent a broad category leaking diagnostics.
                    if field + "_fields" in audience:
                        value = {k: v for k, v in value.items() if k in audience[field + "_fields"]}
                    if value:
                        item[field] = value
        if any(item.get(field) for field in ("app", "music", *CONTEXT_FIELDS)):
            result.append(item)
    if "selected_scopes" in audience:
        result = [scopes.project_device(item, audience["selected_scopes"]) for item in result]
        result = [item for item in result if set(item) - {"device", "age_seconds", "expires_in"}]
    return {
        "status": "available" if result else "unavailable",
        "devices": result,
        "refresh_seconds": 5,
        "server_time": now,
    }


from . import accounts, scopes, usage  # noqa: E402

scopes.configure(Event)
accounts.configure(
    lambda: db(),
    lambda: raw_config(),
    lambda c, a: project(c, a),
    lambda h, e: authenticate(h, e),
)
usage.configure(
    lambda: db(),
    lambda: config(),
    lambda h, e: authenticate(h, e),
    accounts,
)

from .routers import accounts as accounts_router  # noqa: E402
from .routers import presence as presence_router  # noqa: E402
from .routers import stream as stream_router  # noqa: E402
from .routers import updates as updates_router  # noqa: E402
from .routers import usage as usage_router  # noqa: E402
from .routers import web as web_router  # noqa: E402

app.include_router(presence_router.router)
app.include_router(accounts_router.router)
app.include_router(usage_router.router)
app.include_router(stream_router.router)
app.include_router(updates_router.router)
app.include_router(web_router.router)
