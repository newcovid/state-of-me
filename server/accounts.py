"""Tenant accounts, native device enrollment and confirmed QQ bindings."""
from __future__ import annotations

import hashlib
import hmac
import json
import secrets
import sqlite3
import time
from contextlib import contextmanager, nullcontext
from threading import BoundedSemaphore
from typing import Literal

from fastapi import HTTPException
from pydantic import BaseModel, ConfigDict, Field, model_validator

from . import db as server_db
from . import rate_limit, scopes

BASE_FIELDS = [
    "app",
    "app_details",
    "music",
    "lyric",
    "lyric_window",
    "device_state",
    "presence",
    "manual_status",
]
ALL_FIELDS = BASE_FIELDS + [
    "network",
    "audio",
    "resources",
    "display",
    "usage_summary",
    "collector_health",
]
PASSWORD_WORK = BoundedSemaphore(2)
SCHEMA = """
CREATE TABLE IF NOT EXISTS users(id TEXT PRIMARY KEY, name TEXT UNIQUE NOT NULL, salt TEXT NOT NULL, password TEXT NOT NULL, recovery TEXT NOT NULL, public_fields TEXT NOT NULL DEFAULT '[]');
CREATE TABLE IF NOT EXISTS sessions(token_hash TEXT PRIMARY KEY, uid TEXT NOT NULL, expires REAL NOT NULL);
CREATE TABLE IF NOT EXISTS user_devices(id TEXT PRIMARY KEY, uid TEXT NOT NULL, label TEXT NOT NULL, token_hash TEXT NOT NULL, platform TEXT NOT NULL);
CREATE TABLE IF NOT EXISTS qq_bindings(qq TEXT PRIMARY KEY, uid TEXT UNIQUE NOT NULL);
CREATE TABLE IF NOT EXISTS group_grants(uid TEXT NOT NULL, group_id TEXT NOT NULL, fields TEXT NOT NULL, PRIMARY KEY(uid, group_id));
CREATE TABLE IF NOT EXISTS bind_codes(code_hash TEXT PRIMARY KEY, uid TEXT NOT NULL, group_id TEXT NOT NULL, expires REAL NOT NULL, candidate TEXT);
CREATE TABLE IF NOT EXISTS device_enrollments(uid TEXT NOT NULL, enrollment_id TEXT NOT NULL, session_hash TEXT NOT NULL, nonce TEXT NOT NULL, device TEXT NOT NULL, platform TEXT NOT NULL, PRIMARY KEY(uid,enrollment_id));
CREATE TABLE IF NOT EXISTS native_sessions(token_hash TEXT PRIMARY KEY, uid TEXT NOT NULL, expires REAL NOT NULL);
CREATE TABLE IF NOT EXISTS account_revisions(uid TEXT PRIMARY KEY, revision INTEGER NOT NULL DEFAULT 0);
CREATE TABLE IF NOT EXISTS auth_limits(bucket TEXT PRIMARY KEY, count INTEGER NOT NULL, expires REAL NOT NULL);
"""
_db = _config = _project = _authenticate = None


def digest(value):
    return hashlib.sha256(value.encode()).hexdigest()


@contextmanager
def connection():
    db_fn = _db if _db is not None else server_db.db
    with db_fn() as conn:
        yield conn


def raw_config():
    if _config is not None:
        return _config()
    from . import config as server_config

    return server_config.raw_config()


def limit(request, kind, count=20, seconds=300, *, name=None):
    rate_limit.check_limit(
        request,
        kind,
        count=count,
        seconds=seconds,
        name=name,
        cfg=raw_config(),
        conn_factory=connection,
    )


def password_hash(password, salt):
    if not PASSWORD_WORK.acquire(blocking=False):
        raise HTTPException(429, "服务正在处理登录，请稍后重试")
    try:
        return hashlib.pbkdf2_hmac("sha256", password.encode(), bytes.fromhex(salt), 600000).hex()
    finally:
        PASSWORD_WORK.release()


def csrf(request):
    if request.headers.get("x-som-csrf") != "1":
        raise HTTPException(403, "请从账号页面发起操作")
    origin = request.headers.get("origin")
    expected = raw_config().get("accounts", {}).get("origin")
    if origin and expected and origin != expected:
        raise HTTPException(403, "来源不受信任")


def user(request, mutation=False, conn=None):
    authorization = request.headers.get("authorization")
    if authorization is not None:
        if not authorization.startswith("Bearer som_account_"):
            raise HTTPException(401, "需要账号登录会话，设备采集凭据不能管理账号")
        token = authorization[7:]
        table = "native_sessions"
    else:
        if mutation:
            csrf(request)
        token = request.cookies.get("som_session", "")
        table = "sessions"
    with (nullcontext(conn) if conn is not None else connection()) as c:
        row = c.execute(
            f"SELECT users.id,users.name FROM {table} JOIN users ON users.id={table}.uid WHERE token_hash=? AND expires>?",
            (digest(token), time.time()),
        ).fetchone()
    if not row:
        raise HTTPException(401, "账号登录已过期，请重新登录；设备采集未改变")
    if mutation and request.headers.get("x-som-account") and request.headers["x-som-account"] != row[1]:
        raise HTTPException(409, "账号已变化，请重新核对后操作")
    return row


def session(response, uid, native=False, conn=None):
    token = ("som_account_" if native else "") + secrets.token_urlsafe(32)
    table = "native_sessions" if native else "sessions"
    with (nullcontext(conn) if conn is not None else connection()) as c:
        c.execute(f"INSERT INTO {table} VALUES(?,?,?)", (digest(token), uid, time.time() + 30 * 86400))
    if native:
        return dict(access_token=token, expires_in=30 * 86400)
    response.set_cookie(
        "som_session",
        token,
        max_age=30 * 86400,
        httponly=True,
        secure=True,
        samesite="strict",
        path="/",
    )
    return {}


@contextmanager
def write_account(request, uid):
    with connection() as c:
        c.execute("BEGIN IMMEDIATE")
        current, _ = user(request, True, c)
        if current != uid:
            raise HTTPException(409, "账号已变化，请重新登录")
        yield c


def revision(c, uid):
    row = c.execute("SELECT revision FROM account_revisions WHERE uid=?", (uid,)).fetchone()
    return row[0] if row else 0


def check_revision(c, uid, expected):
    if expected is None or expected != revision(c, uid):
        raise HTTPException(409, "分享范围已在其他地方更新，请刷新后重新核对；当前草稿尚未保存")


def bump_revision(c, uid):
    c.execute(
        "INSERT INTO account_revisions VALUES(?,1) ON CONFLICT(uid) DO UPDATE SET revision=revision+1",
        (uid,),
    )
    return revision(c, uid)


def audience(uid, fields=None, group_context=False):
    del group_context
    with connection() as c:
        ids = [x[0] for x in c.execute("SELECT id FROM user_devices WHERE uid=?", (uid,))]
    result = {"devices": ids, "fields": ALL_FIELDS if fields is None else fields}
    if fields is not None:
        result["fields"] = ALL_FIELDS
        result["selected_scopes"] = scopes.canonical(fields)
    return result


def enrich(cfg):
    cfg["devices"] = {}
    with connection() as c:
        for identifier, uid, label, token, platform in c.execute(
            "SELECT id, uid, label, token_hash, platform FROM user_devices"
        ):
            if token:
                cfg["devices"][identifier] = dict(
                    uid=uid,
                    token_hash=token,
                    label=label,
                    platform=platform,
                    apps_mode="blacklist",
                    apps_blocked=[],
                    players_mode="blacklist",
                    players_blocked=[],
                    lyrics=True,
                    **{f: True for f in ALL_FIELDS if f not in ("app", "music", "lyric", "lyric_window")},
                )
    return cfg


class Credentials(BaseModel):
    name: str = Field(pattern=r"^[a-zA-Z0-9_-]{3,32}$")
    password: str = Field(min_length=10, max_length=128)
    client: Literal["web", "native"] = "web"


class Recovery(Credentials):
    recovery: str = Field(min_length=24, max_length=128)


class Code(BaseModel):
    code: str = Field(min_length=8, max_length=8)


class GrantRequest(BaseModel):
    group_id: str = Field(pattern=r"^\d{5,12}$")
    consent: bool = False


class BindClaim(Code):
    group_id: str = Field(pattern=r"^\d{5,12}$")
    qq: str = Field(pattern=r"^(?:\d{5,12}|[A-Fa-f0-9]{16,64})$")


class PublicScope(BaseModel):
    model_config = ConfigDict(extra="forbid")
    fields: list[str] = Field(max_length=200)
    expected_revision: int = Field(ge=0)

    @model_validator(mode="after")
    def valid(self):
        if len(set(self.fields)) != len(self.fields) or set(self.fields) - scopes.KEYS:
            raise ValueError("Unknown or duplicate sharing field")
        return self


class GroupFields(PublicScope):
    group_id: str = Field(pattern=r"^\d{5,12}$")


class Enroll(BaseModel):
    model_config = ConfigDict(extra="forbid")
    enrollment_id: str = Field(pattern=r"^[a-zA-Z0-9_-]{16,80}$")
    label: str = Field(min_length=1, max_length=60)
    platform: Literal["android", "windows"]
    existing_token: str = Field(default="", max_length=256)


class Revoke(BaseModel):
    id: str = Field(max_length=100)


def short_code():
    return "".join(secrets.choice("ABCDEFGHJKLMNPQRSTUVWXYZ23456789") for _ in range(8))


def bot_authorize(request, group_id):
    cfg = raw_config()
    group = cfg.get("accounts", {}).get("bot_groups", {}).get(group_id)
    if not group or not group.get("token"):
        raise HTTPException(403, "本群尚未接入多用户状态服务")
    auth_fn = _authenticate
    if auth_fn is None:
        from . import app as app_mod

        auth_fn = app_mod.authenticate
    auth_fn(request.headers.get("authorization"), {group_id: {"token_hash": digest(group["token"])}})
    return cfg, group


def info_payload():
    from .routers import updates as updates_router

    options = raw_config().get("accounts", {})
    return {
        "registration": options.get("registration", False),
        "groups": list(options.get("bot_groups", {})),
        "scopes": scopes.CATALOG,
        "scope_groups": scopes.CATALOG_GROUPS,
        "native_accounts": True,
        "sse": True,
        "hosted_updates": updates_router.has_hosted_manifest(),
        'version': '0.19.0',
    }


def _project_fn():
    if _project is not None:
        return _project
    from . import app as app_mod

    return app_mod.project


def build_own_payload(uid: str):
    return _project_fn()(enrich(raw_config()), audience(uid))


def build_public_payload(name: str):
    with connection() as c:
        row = c.execute(
            "SELECT id, public_fields FROM users WHERE name=?", (name.lower(),)
        ).fetchone()
    if not row:
        return None
    fields = json.loads(row[1])
    if not fields:
        return None
    uid = row[0]
    result = _project_fn()(enrich(raw_config()), audience(uid, fields))
    from . import usage

    result["history"] = usage.read_history(uid, 30, scopes.canonical(fields))["devices"]
    if result["history"]:
        result["status"] = "available"
    return uid, result


def configure(db, config, project, authenticate):
    global _db, _config, _project, _authenticate
    _db, _config, _project, _authenticate = db, config, project, authenticate


def install(app, db, config, project, authenticate, web):
    del web
    configure(db, config, project, authenticate)
    from .routers import accounts as accounts_router
    from .routers import web as web_router

    app.include_router(accounts_router.router)
    app.include_router(web_router.router)
