"""Healthcheck and live device presence ingestion routes."""
from __future__ import annotations

import json

from fastapi import APIRouter, Header, HTTPException

from .. import app as app_mod
from .. import pubsub

router = APIRouter()


@router.get("/health")
def health():
    with app_mod.db() as conn:
        conn.execute("SELECT 1")
    return {"ok": True, "version": app_mod.APP_VERSION}


@router.post("/v1/events")
def ingest(event: app_mod.Event, authorization: str | None = Header(default=None)):
    cfg = app_mod.config()
    device, rule = app_mod.authenticate(authorization, cfg["devices"])
    now = app_mod.time.time()
    if abs(now - event.observed_at) > 120:
        raise HTTPException(422, "Clock skew or stale event; synchronize device clock")
    value = event.model_dump()
    # Defense in depth: server allowlists also protect against a broken collector.
    if event.hidden:
        value.update(app=None, music=None, device_state=None)
    else:
        if not app_mod.permitted(rule, "apps", event.app):
            value["app"] = None
        if event.music and not app_mod.permitted(rule, "players", event.music.player):
            value["music"] = None
        elif value["music"] and not rule.get("lyrics", False):
            value["music"]["lyric"] = None
            value["music"]["lyric_status"] = "unavailable"
        if value["music"] and not rule.get("lyrics", False):
            value["music"]["lyric_window"] = None
    if not app_mod.active_music(value.get("music")):
        value["music"] = None
    for field in app_mod.CONTEXT_FIELDS:
        if event.hidden or not rule.get(field, False):
            value[field] = None
    if not value["app"]:
        value["app_details"] = None
    with app_mod.db() as conn:
        conn.execute("BEGIN IMMEDIATE")
        old = conn.execute("SELECT seq, received FROM snapshots WHERE device=?", (device,)).fetchone()
        if old and event.seq <= old[0]:
            raise HTTPException(409, "Out of order sequence")
        if old and now - old[1] < 1 and not event.hidden:
            raise HTTPException(429, "At most one update per second")
        conn.execute(
            "INSERT OR REPLACE INTO snapshots VALUES (?,?,?,?)",
            (device, event.seq, now, json.dumps(value)),
        )
    uid = rule.get("uid")
    if uid:
        pubsub.hub.publish_threadsafe(f"user:{uid}", "snapshot")
    return {"accepted": True}
