"""Historical daily aggregates: private by default, independent of live presence TTL."""
from __future__ import annotations

import json
import time
from datetime import date, datetime, timedelta
from typing import Literal
from zoneinfo import ZoneInfo, ZoneInfoNotFoundError

from pydantic import BaseModel, ConfigDict, Field, model_validator

from . import accounts as accounts_mod
from . import db as server_db
from . import scopes

_reader = None
_db = _config = _authenticate = _accounts = None


def read_history(uid, days=30, fields=None):
    return _reader(uid, days, fields)


class AppUsage(BaseModel):
    model_config = ConfigDict(extra="forbid")
    package: str = Field(min_length=1, max_length=200)
    label: str = Field(max_length=120)
    foreground_ms: int = Field(ge=0, le=90000000)
    sessions: int = Field(ge=0, le=1000000)


class DayUsage(BaseModel):
    model_config = ConfigDict(extra="forbid")
    date: date
    screen_ms: int = Field(ge=0, le=90000000)
    unlocked_ms: int = Field(ge=0, le=90000000)
    known_ms: int = Field(ge=0, le=90000000)
    unlocks: int = Field(ge=0, le=1000000)
    hourly_screen_ms: list[int] = Field(min_length=24, max_length=24)
    apps: list[AppUsage] = Field(max_length=50)
    apps_truncated: bool = False

    @model_validator(mode="after")
    def validate_intervals(self):
        if (
            self.unlocked_ms > self.screen_ms
            or any(not 0 <= x <= 7200000 for x in self.hourly_screen_ms)
            or sum(self.hourly_screen_ms) != self.screen_ms
        ):
            raise ValueError("Invalid duration totals")
        if len({a.package for a in self.apps}) != len(self.apps):
            raise ValueError("Duplicate application")
        return self


class Upload(BaseModel):
    model_config = ConfigDict(extra="forbid")
    clear: bool = False
    source: Literal["android_usage_events"] = "android_usage_events"
    timezone: str = Field(default="UTC", max_length=80)
    sampled_at: int = Field(default=0, ge=0)
    first_event_at: int = Field(default=0, ge=0)
    days: list[DayUsage] = Field(default_factory=list, max_length=30)

    @model_validator(mode="after")
    def validate_dates(self):
        if self.clear:
            if self.days:
                raise ValueError("Clear must not include records")
            return self
        try:
            zone = ZoneInfo(self.timezone)
        except (ZoneInfoNotFoundError, ValueError):
            raise ValueError("Unknown timezone")
        if abs(time.time() - self.sampled_at) > 1800 or self.first_event_at > self.sampled_at:
            raise ValueError("Stale or future sample")
        today = datetime.fromtimestamp(self.sampled_at, zone).date()
        if len({d.date for d in self.days}) != len(self.days) or any(
            not today - timedelta(days=29) <= d.date <= today for d in self.days
        ):
            raise ValueError("Dates outside retention window or duplicated")
        return self


def schema(c):
    """Retained for backwards compatibility; schema creation and >30d pruning run in server/db.py."""
    del c
    return None


def _read(uid, days, fields=None):
    acct = _accounts if _accounts is not None else accounts_mod
    if fields is not None and not any(x.startswith("usage_history.") for x in fields):
        return dict(status="unavailable", devices=[], requested_days=days, server_time=time.time())
    with acct.connection() as c:
        rows = c.execute(
            "SELECT d.id,d.label,h.received,h.payload FROM user_devices d JOIN usage_history h ON h.device=d.id WHERE d.uid=?",
            (uid,),
        ).fetchall()
    result = []
    for identifier, label, received, payload in rows:
        data = json.loads(payload)
        zone = ZoneInfo(data["timezone"])
        cutoff = datetime.now(zone).date() - timedelta(days=days - 1)
        data["days"] = [d for d in data["days"] if date.fromisoformat(d["date"]) >= cutoff]
        if data["days"]:
            result.append(dict(device=identifier, device_label=label, received_at=received, **data))
    if fields is not None:
        result = [scopes.project_history(device, fields) for device in result]
        result = [device for device in result if device]
    return dict(
        status="available" if result else "unavailable",
        devices=result,
        server_time=time.time(),
        requested_days=days,
    )


def configure(db, config, authenticate, accounts):
    global _reader, _db, _config, _authenticate, _accounts
    _db, _config, _authenticate, _accounts = db, config, authenticate, accounts
    _reader = _read


def get_db():
    return _db if _db is not None else server_db.db


def get_config():
    if _config is not None:
        return _config()
    from . import app as app_mod

    return app_mod.config()


def get_authenticate():
    if _authenticate is not None:
        return _authenticate
    from . import app as app_mod

    return app_mod.authenticate


def get_accounts():
    return _accounts if _accounts is not None else accounts_mod


def install(app, db, config, authenticate, accounts):
    configure(db, config, authenticate, accounts)
    from .routers import usage as usage_router

    app.include_router(usage_router.router)
