"""Historical daily usage upload and scoped read routes."""
from __future__ import annotations

import json
import time

from fastapi import APIRouter, Header, HTTPException, Request

from .. import pubsub, scopes, usage
from ..usage import Upload

router = APIRouter()


@router.post("/v1/usage")
def upload(body: Upload, authorization: str | None = Header(default=None)):
    device, rule = usage.get_authenticate()(authorization, usage.get_config()["devices"])
    if rule.get("platform") != "android":
        raise HTTPException(403, "Android usage source required")
    with usage.get_db()() as c:
        c.execute("BEGIN IMMEDIATE")
        if body.clear:
            c.execute("DELETE FROM usage_history WHERE device=?", (device,))
        else:
            old = c.execute("SELECT payload FROM usage_history WHERE device=?", (device,)).fetchone()
            if old and json.loads(old[0])["sampled_at"] > body.sampled_at:
                raise HTTPException(409, "Older summary cannot replace newer data")
            c.execute(
                "INSERT OR REPLACE INTO usage_history VALUES(?,?,?)",
                (device, time.time(), body.model_dump_json(exclude={"clear"})),
            )
    uid = rule.get("uid")
    if uid:
        pubsub.hub.publish_threadsafe(f"user:{uid}", "snapshot")
    return {"ok": True}


@router.get("/v1/accounts/usage")
def own(request: Request, days: int = 7):
    acct = usage.get_accounts()
    uid, _ = acct.user(request)
    if days not in (1, 7, 30):
        raise HTTPException(422, "days must be 1, 7 or 30")
    return usage.read_history(uid, days)


@router.get("/v1/bot/usage/{qq}")
def bot(qq: str, group_id: str, request: Request, days: int = 7):
    acct = usage.get_accounts()
    acct.bot_authorize(request, group_id)
    if days not in (1, 7, 30):
        raise HTTPException(422, "days must be 1, 7 or 30")
    with acct.connection() as c:
        row = c.execute("SELECT uid FROM qq_bindings WHERE qq=?", (qq.upper(),)).fetchone()
        if not row:
            return {"status": "unbound", "devices": []}
        grant = c.execute(
            "SELECT fields FROM group_grants WHERE uid=? AND group_id=?", (row[0], group_id)
        ).fetchone()
        fields = scopes.canonical(json.loads(grant[0])) if grant else []
        if not any(x.startswith("usage_history.") for x in fields):
            return {"status": "not_shared", "devices": []}
    result = usage.read_history(row[0], days, fields)
    # Keep the agent payload bounded: full daily totals plus one ranking per device.
    for device in result["devices"]:
        ranking = {}
        for day in device["days"]:
            for item in day.pop("apps", []):
                total = ranking.setdefault(
                    item["package"],
                    dict(package=item["package"], label=item["label"], foreground_ms=0, sessions=0),
                )
                total["foreground_ms"] += item["foreground_ms"]
                total["sessions"] += item["sessions"]
        if "usage_history.apps" in fields:
            device["app_ranking"] = sorted(
                ranking.values(), key=lambda x: x["foreground_ms"], reverse=True
            )[:50]
            device["ranking_limit"] = 50
    return result
