"""Account management, device enrollment, QQ bot bindings, and public user views."""
from __future__ import annotations

import hmac
import json
import secrets
import sqlite3
import time

from fastapi import APIRouter, HTTPException, Request, Response

from .. import accounts, pubsub
from ..accounts import (
    BindClaim,
    Credentials,
    Enroll,
    GrantRequest,
    GroupFields,
    PublicScope,
    Recovery,
    Revoke,
)

router = APIRouter()


@router.get("/v1/accounts/info")
def info():
    return accounts.info_payload()


@router.post("/v1/accounts/register")
def register(body: Credentials, request: Request, response: Response):
    accounts.csrf(request)
    accounts.limit(request, "register", 6)
    options = accounts.raw_config().get("accounts", {})
    if not options.get("registration", False):
        raise HTTPException(403, "此服务暂未开放注册")
    uid = secrets.token_hex(16)
    salt = secrets.token_hex(16)
    recovery = secrets.token_urlsafe(32)
    hashed = accounts.password_hash(body.password, salt)
    with accounts.connection() as c:
        c.execute("BEGIN IMMEDIATE")
        if c.execute("SELECT COUNT(*) FROM users").fetchone()[0] >= options.get("max_users", 100):
            raise HTTPException(403, "账号名额已满，请联系服务维护者")
        try:
            c.execute(
                "INSERT INTO users(id,name,salt,password,recovery) VALUES(?,?,?,?,?)",
                (uid, body.name.lower(), salt, hashed, accounts.digest(recovery)),
            )
        except sqlite3.IntegrityError:
            raise HTTPException(409, "这个账号名已被使用")
    auth = accounts.session(response, uid, body.client == "native")
    return {"name": body.name.lower(), "recovery": recovery, **auth}


@router.post("/v1/accounts/login")
def login(body: Credentials, request: Request, response: Response):
    accounts.csrf(request)
    accounts.limit(request, "login", 20, name=body.name)
    with accounts.connection() as c:
        row = c.execute(
            "SELECT id,salt,password FROM users WHERE name=?", (body.name.lower(),)
        ).fetchone()
    calculated = accounts.password_hash(body.password, row[1] if row else "00" * 16)
    if not row or not hmac.compare_digest(calculated, row[2]):
        raise HTTPException(401, "账号或密码不正确")
    with accounts.connection() as c:
        c.execute("BEGIN IMMEDIATE")
        current = c.execute(
            "SELECT salt,password FROM users WHERE id=?", (row[0],)
        ).fetchone()
        if not current or current != (row[1], row[2]):
            raise HTTPException(401, "账号凭据已变化，请重新登录")
        auth = accounts.session(response, row[0], body.client == "native", c)
    return {"ok": True, "name": body.name.lower(), **auth}


@router.post("/v1/accounts/recover")
def recover(body: Recovery, request: Request):
    accounts.csrf(request)
    accounts.limit(request, "recover", 6, name=body.name)
    salt = secrets.token_hex(16)
    replacement = secrets.token_urlsafe(32)
    hashed = accounts.password_hash(body.password, salt)
    with accounts.connection() as c:
        c.execute("BEGIN IMMEDIATE")
        row = c.execute(
            "SELECT id,recovery FROM users WHERE name=?", (body.name.lower(),)
        ).fetchone()
        if not row or not hmac.compare_digest(row[1], accounts.digest(body.recovery)):
            raise HTTPException(401, "账号或恢复码不正确")
        uid = row[0]
        c.execute(
            "UPDATE users SET salt=?,password=?,recovery=? WHERE id=?",
            (salt, hashed, accounts.digest(replacement), uid),
        )
        c.execute("DELETE FROM sessions WHERE uid=?", (uid,))
        c.execute("DELETE FROM native_sessions WHERE uid=?", (uid,))
        c.execute(
            "DELETE FROM usage_history WHERE device IN (SELECT id FROM user_devices WHERE uid=?)",
            (uid,),
        )
        for (device,) in c.execute("SELECT id FROM user_devices WHERE uid=?", (uid,)).fetchall():
            c.execute("DELETE FROM snapshots WHERE device=?", (device,))
        c.execute("DELETE FROM user_devices WHERE uid=?", (uid,))
        c.execute("DELETE FROM bind_codes WHERE uid=?", (uid,))
    pubsub.hub.publish_threadsafe(f"user:{uid}", "snapshot")
    return {
        "recovery": replacement,
        "detail": "密码已重设，旧登录和设备已撤销，请重新登录并登记设备",
    }


@router.post("/v1/accounts/logout")
def logout(request: Request, response: Response):
    accounts.user(request, True)
    with accounts.connection() as c:
        if request.headers.get("authorization"):
            c.execute(
                "DELETE FROM native_sessions WHERE token_hash=?",
                (accounts.digest(request.headers["authorization"][7:]),),
            )
        else:
            c.execute(
                "DELETE FROM sessions WHERE token_hash=?",
                (accounts.digest(request.cookies.get("som_session", "")),),
            )
    response.delete_cookie("som_session", path="/")
    return {"ok": True}


@router.get("/v1/accounts/me")
def me(request: Request):
    uid, name = accounts.user(request)
    with accounts.connection() as c:
        c.execute("BEGIN")
        devices = [
            dict(
                id=r[0],
                label=r[1],
                platform=r[2],
                phase="waiting" if not r[3] else "synced" if r[4] else "paired",
            )
            for r in c.execute(
                "SELECT id,label,platform,token_hash,EXISTS(SELECT 1 FROM snapshots WHERE device=user_devices.id) FROM user_devices WHERE uid=?",
                (uid,),
            )
        ]
        bindings = [r[0] for r in c.execute("SELECT qq FROM qq_bindings WHERE uid=?", (uid,))]
        groups = [r[0] for r in c.execute("SELECT group_id FROM group_grants WHERE uid=?", (uid,))]
        pending = [
            dict(id=r[0], group_id=r[1], qq=r[2])
            for r in c.execute(
                "SELECT code_hash,group_id,candidate FROM bind_codes WHERE uid=? AND expires>? AND candidate IS NOT NULL",
                (uid, time.time()),
            )
        ]
        public = json.loads(
            c.execute("SELECT public_fields FROM users WHERE id=?", (uid,)).fetchone()[0]
        )
        group_scopes = {
            r[0]: accounts.scopes.canonical(json.loads(r[1]))
            for r in c.execute("SELECT group_id,fields FROM group_grants WHERE uid=?", (uid,))
        }
        usage_groups = [
            group
            for group, fields in group_scopes.items()
            if any(x.startswith("usage_history.") for x in fields)
        ]
        current_revision = accounts.revision(c, uid)
    return dict(
        name=name,
        devices=devices,
        qq=bindings,
        groups=groups,
        usage_groups=usage_groups,
        pending=pending,
        public=bool(public),
        public_fields=accounts.scopes.canonical(public),
        group_scopes=group_scopes,
        scope_revision=current_revision,
    )


@router.get("/v1/accounts/status")
def own_status(request: Request):
    uid, _ = accounts.user(request)
    return accounts.build_own_payload(uid)


@router.post("/v1/accounts/devices/revoke")
def revoke_device(body: Revoke, request: Request):
    uid, _ = accounts.user(request, True)
    with accounts.write_account(request, uid) as c:
        if not c.execute(
            "SELECT 1 FROM user_devices WHERE id=? AND uid=?", (body.id, uid)
        ).fetchone():
            raise HTTPException(404, "没有找到此设备")
        c.execute("DELETE FROM usage_history WHERE device=?", (body.id,))
        c.execute("DELETE FROM snapshots WHERE device=?", (body.id,))
        c.execute("DELETE FROM user_devices WHERE id=?", (body.id,))
    pubsub.hub.publish_threadsafe(f"user:{uid}", "snapshot")
    return {"ok": True}


@router.post("/v1/device/disconnect")
def disconnect(request: Request):
    from .. import app as app_mod

    auth_fn = accounts._authenticate or app_mod.authenticate
    identifier, rule = auth_fn(
        request.headers.get("authorization"),
        accounts.enrich(accounts.raw_config())["devices"],
    )
    uid = rule.get("uid")
    with accounts.connection() as c:
        if not uid:
            row = c.execute("SELECT uid FROM user_devices WHERE id=?", (identifier,)).fetchone()
            uid = row[0] if row else None
        c.execute("DELETE FROM usage_history WHERE device=?", (identifier,))
        c.execute("DELETE FROM snapshots WHERE device=?", (identifier,))
        c.execute("DELETE FROM user_devices WHERE id=?", (identifier,))
    if uid:
        pubsub.hub.publish_threadsafe(f"user:{uid}", "snapshot")
    return {"ok": True}


@router.post("/v1/accounts/bind-code")
def bind_code(body: GrantRequest, request: Request):
    uid, _ = accounts.user(request, True)
    accounts.limit(request, "bind-code", 10)
    if not body.consent:
        raise HTTPException(400, "请先确认在此群验证本人的 QQ 身份")
    if body.group_id not in accounts.raw_config().get("accounts", {}).get("bot_groups", {}):
        raise HTTPException(400, "此群尚未接入本服务，请联系机器人维护者添加该群后重试")
    code = accounts.short_code()
    with accounts.write_account(request, uid) as c:
        c.execute("DELETE FROM bind_codes WHERE expires<? OR uid=?", (time.time(), uid))
        c.execute(
            "INSERT INTO bind_codes VALUES(?,?,?,?,NULL)",
            (accounts.digest(code), uid, body.group_id, time.time() + 600),
        )
    return {"code": code, "expires_in": 600}


@router.post("/v1/bot/bind")
def claim(body: BindClaim, request: Request):
    accounts.bot_authorize(request, body.group_id)
    accounts.limit(request, "bot-bind", 60)
    member_id = body.qq.upper()
    with accounts.connection() as c:
        c.execute("BEGIN IMMEDIATE")
        row = c.execute(
            "SELECT candidate,group_id FROM bind_codes WHERE code_hash=? AND expires>?",
            (accounts.digest(body.code.upper()), time.time()),
        ).fetchone()
        if not row or row[1] != body.group_id:
            raise HTTPException(404, "绑定码错误、过期或不属于此群")
        if row[0] and row[0] != member_id:
            raise HTTPException(409, "此码已提交，请重新生成")
        c.execute(
            "UPDATE bind_codes SET candidate=? WHERE code_hash=?",
            (member_id, accounts.digest(body.code.upper())),
        )
    return {"detail": "身份已提交。请回到客户端或网页账号中心核对 QQ 与群号，点击确认后才会绑定。"}


@router.post("/v1/accounts/bind-confirm")
def confirm(body: Revoke, request: Request):
    uid, _ = accounts.user(request, True)
    with accounts.write_account(request, uid) as c:
        row = c.execute(
            "SELECT group_id,candidate FROM bind_codes WHERE code_hash=? AND uid=? AND expires>?",
            (body.id, uid, time.time()),
        ).fetchone()
        if not row or not row[1]:
            raise HTTPException(404, "没有待确认的身份，请重新生成绑定码")
        try:
            existing = c.execute("SELECT qq FROM qq_bindings WHERE uid=?", (uid,)).fetchone()
            if existing and existing[0] != row[1]:
                raise HTTPException(409, "此账号已绑定其他 QQ，请先解除旧绑定")
            c.execute("INSERT INTO qq_bindings VALUES(?,?) ON CONFLICT(qq) DO NOTHING", (row[1], uid))
            if c.execute("SELECT uid FROM qq_bindings WHERE qq=?", (row[1],)).fetchone()[0] != uid:
                raise HTTPException(409, "此 QQ 已绑定其他账号")
            c.execute(
                "INSERT INTO group_grants VALUES(?,?,?) ON CONFLICT(uid,group_id) DO NOTHING",
                (uid, row[0], "[]"),
            )
            accounts.bump_revision(c, uid)
            c.execute("DELETE FROM bind_codes WHERE code_hash=?", (body.id,))
        except sqlite3.IntegrityError:
            raise HTTPException(409, "绑定冲突，请先解除旧绑定")
    return {"ok": True}


@router.post("/v1/accounts/groups/revoke")
def revoke_group(body: Revoke, request: Request):
    uid, _ = accounts.user(request, True)
    with accounts.write_account(request, uid) as c:
        c.execute("DELETE FROM group_grants WHERE uid=? AND group_id=?", (uid, body.id))
        accounts.bump_revision(c, uid)
        c.execute("DELETE FROM bind_codes WHERE uid=? AND group_id=?", (uid, body.id))
    pubsub.hub.publish_threadsafe(f"user:{uid}", "snapshot")
    return {"ok": True}


@router.post("/v1/accounts/qq/unbind")
def unbind(request: Request):
    uid, _ = accounts.user(request, True)
    with accounts.write_account(request, uid) as c:
        c.execute("DELETE FROM qq_bindings WHERE uid=?", (uid,))
        accounts.bump_revision(c, uid)
        c.execute("DELETE FROM group_grants WHERE uid=?", (uid,))
        c.execute("DELETE FROM bind_codes WHERE uid=?", (uid,))
    pubsub.hub.publish_threadsafe(f"user:{uid}", "snapshot")
    return {"ok": True}


@router.get("/v1/bot/status/{qq}")
def bot_status(qq: str, group_id: str, request: Request):
    cfg, _ = accounts.bot_authorize(request, group_id)
    member_id = qq.upper()
    with accounts.connection() as c:
        row = c.execute("SELECT uid FROM qq_bindings WHERE qq=?", (member_id,)).fetchone()
        if row:
            grant = c.execute(
                "SELECT fields FROM group_grants WHERE uid=? AND group_id=?",
                (row[0], group_id),
            ).fetchone()
            if not grant or not json.loads(grant[0]):
                return {"status": "not_shared", "devices": []}
            scope = accounts.audience(row[0], json.loads(grant[0]), group_context=True)
        else:
            return {"status": "unbound", "devices": []}
    return accounts._project_fn()(accounts.enrich(cfg), scope)


@router.post("/v1/accounts/public")
def public_scope(body: PublicScope, request: Request):
    uid, name = accounts.user(request, True)
    with accounts.write_account(request, uid) as c:
        accounts.check_revision(c, uid, body.expected_revision)
        selected = body.fields
        c.execute("UPDATE users SET public_fields=? WHERE id=?", (json.dumps(selected), uid))
        updated = accounts.bump_revision(c, uid)
    pubsub.hub.publish_threadsafe(f"public:{name.lower()}", "snapshot")
    return {"ok": True, "scope_revision": updated}


@router.post("/v1/accounts/groups/scope")
def group_scope(body: GroupFields, request: Request):
    uid, _ = accounts.user(request, True)
    with accounts.write_account(request, uid) as c:
        accounts.check_revision(c, uid, body.expected_revision)
        if not c.execute(
            "SELECT 1 FROM group_grants WHERE uid=? AND group_id=?", (uid, body.group_id)
        ).fetchone():
            raise HTTPException(404, "请先验证 QQ 并关联此群")
        c.execute(
            "UPDATE group_grants SET fields=? WHERE uid=? AND group_id=?",
            (json.dumps(body.fields), uid, body.group_id),
        )
        updated = accounts.bump_revision(c, uid)
    pubsub.hub.publish_threadsafe(f"user:{uid}", "snapshot")
    return {"ok": True, "scope_revision": updated}


@router.post("/v1/accounts/devices/enroll")
def enroll(body: Enroll, request: Request):
    uid, name = accounts.user(request, True)
    authorization = request.headers.get("authorization", "")
    if not authorization.startswith("Bearer som_account_"):
        raise HTTPException(403, "此接口需要原生账号登录")
    with accounts.write_account(request, uid) as c:
        if body.existing_token:
            old = c.execute(
                "SELECT id,uid,label,platform FROM user_devices WHERE token_hash=?",
                (accounts.digest(body.existing_token),),
            ).fetchone()
            if not old or old[1] != uid or old[3] != body.platform:
                raise HTTPException(
                    409, "旧设备连接不属于此账号或已失效，请先断开旧设备；本次未修改连接"
                )
            return dict(token=body.existing_token, device=old[0], account=name, label=old[2])
        prior = c.execute(
            "SELECT session_hash,nonce,device,platform FROM device_enrollments WHERE uid=? AND enrollment_id=?",
            (uid, body.enrollment_id),
        ).fetchone()
        if prior:
            existing = c.execute(
                "SELECT label FROM user_devices WHERE id=? AND uid=?", (prior[2], uid)
            ).fetchone()
            if (
                not existing
                or prior[0] != accounts.digest(authorization[7:])
                or prior[3] != body.platform
            ):
                raise HTTPException(409, "此登记请求已撤销或会话已变化，请重新开始设备登记")
            nonce, device, label = prior[1], prior[2], existing[0]
        else:
            if c.execute("SELECT COUNT(*) FROM user_devices WHERE uid=?", (uid,)).fetchone()[0] >= 20:
                raise HTTPException(409, "设备数量已达上限，请先移除不用的设备")
            nonce = secrets.token_urlsafe(32)
            device = "d_" + secrets.token_hex(16)
            label = body.label
            c.execute(
                "INSERT INTO device_enrollments VALUES(?,?,?,?,?,?)",
                (uid, body.enrollment_id, accounts.digest(authorization[7:]), nonce, device, body.platform),
            )
        token = hmac.new(authorization[7:].encode(), nonce.encode(), "sha256").hexdigest()
        if not prior:
            c.execute(
                "INSERT INTO user_devices VALUES(?,?,?,?,?)",
                (device, uid, label, accounts.digest(token), body.platform),
            )
    return dict(token=token, device=device, account=name, label=label)


@router.get("/v1/public/users/{name}")
def public_user(name: str):
    data = accounts.build_public_payload(name)
    if data is None:
        raise HTTPException(404, "未开启公开分享")
    _, result = data
    return result
