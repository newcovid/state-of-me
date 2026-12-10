"""Authenticated self-hosted client update manifest & binary download routes."""
from __future__ import annotations

import json
import os
import re
from pathlib import Path

from fastapi import APIRouter, HTTPException, Request
from fastapi.responses import FileResponse

from .. import accounts

router = APIRouter()

_FILENAME_RE = re.compile(r"^[A-Za-z0-9._-]{1,128}\.(?:exe|apk)$")


def releases_dir() -> Path:
    from .. import app as app_mod

    env_dir = os.getenv("SOM_RELEASES_DIR", "").strip()
    if env_dir:
        return Path(env_dir)
    cfg_dir = app_mod.raw_config().get("updates", {}).get("dir")
    if isinstance(cfg_dir, str) and cfg_dir.strip():
        return Path(cfg_dir.strip())
    return Path(app_mod.DB).resolve().parent / "releases"


def has_hosted_manifest() -> bool:
    try:
        return (releases_dir() / "latest.json").is_file()
    except OSError:
        return False


def authenticate_update_client(request: Request) -> tuple[str, str]:
    """Allow either an active account session (native/web) or an enrolled device token."""
    from .. import app as app_mod

    accounts.limit(request, "updates", count=120, seconds=300)
    authorization = request.headers.get("authorization")
    if authorization and authorization.startswith("Bearer "):
        if authorization.startswith("Bearer som_account_"):
            uid, name = accounts.user(request, mutation=False)
            return ("account", f"{uid}:{name}")
        device_id, _ = app_mod.authenticate(authorization, app_mod.config()["devices"])
        return ("device", device_id)

    if request.cookies.get("som_session"):
        uid, name = accounts.user(request, mutation=False)
        return ("web_session", f"{uid}:{name}")

    raise HTTPException(401, "需要已登录账号或已登记设备凭据才能检查或下载更新")


def _safe_artifact_file(base_dir: Path, filename: str) -> Path:
    if not _FILENAME_RE.fullmatch(filename):
        raise HTTPException(400, "无效的安装包文件名")
    resolved_base = base_dir.resolve()
    target = (resolved_base / filename).resolve()
    if target.parent != resolved_base or not target.is_file():
        raise HTTPException(404, "未找到对应的安装包文件")
    return target


def _normalize_artifact(entry: object, base_dir: Path) -> dict | None:
    if not isinstance(entry, dict):
        return None
    sha256 = str(entry.get("sha256") or "").strip().lower()
    if not re.fullmatch(r"[0-9a-f]{64}", sha256):
        return None

    out: dict[str, object] = {"sha256": sha256}
    filename = str(entry.get("filename") or "").strip()
    if filename and _FILENAME_RE.fullmatch(filename):
        resolved_base = base_dir.resolve()
        candidate = (resolved_base / filename).resolve()
        if candidate.parent == resolved_base and candidate.is_file():
            out["filename"] = filename
            out["path"] = f"/v1/updates/download/{filename}"
            out["size"] = candidate.stat().st_size

    raw_url = str(entry.get("url") or "").strip()
    if raw_url:
        out["url"] = raw_url
    if "size" not in out and isinstance(entry.get("size"), int) and entry["size"] >= 0:
        out["size"] = entry["size"]
    if "path" not in out and "url" not in out:
        return None
    return out


@router.get("/v1/updates/latest")
def get_latest_update(request: Request):
    authenticate_update_client(request)
    base_dir = releases_dir()
    manifest_path = base_dir / "latest.json"
    if not manifest_path.is_file():
        raise HTTPException(404, "服务器尚未托管客户端更新包")
    try:
        raw = json.loads(manifest_path.read_text(encoding="utf-8"))
    except (OSError, json.JSONDecodeError) as exc:
        raise HTTPException(500, "服务器更新清单格式无效") from exc
    if not isinstance(raw, dict) or not isinstance(raw.get("version"), str):
        raise HTTPException(500, "服务器更新清单缺少版本号")

    result: dict[str, object] = {
        "version": raw["version"].strip(),
        "published_at": str(raw.get("published_at") or ""),
        "hosted": True,
    }
    if isinstance(raw.get("notes"), str) and raw["notes"].strip():
        result["notes"] = raw["notes"].strip()

    windows_raw = raw.get("windows")
    if isinstance(windows_raw, dict):
        win_out: dict[str, object] = {}
        for arch in ("x64", "arm64"):
            item = _normalize_artifact(windows_raw.get(arch), base_dir)
            if item is not None:
                win_out[arch] = item
        if win_out:
            result["windows"] = win_out

    android_raw = raw.get("android")
    if isinstance(android_raw, dict):
        android_out: dict[str, object] = {}
        for abi in ("arm64-v8a", "armeabi-v7a", "x86_64", "universal"):
            item = _normalize_artifact(android_raw.get(abi), base_dir)
            if item is not None:
                android_out[abi] = item
        if android_out:
            result["android"] = android_out

    return result


@router.get("/v1/updates/download/{filename}")
def download_update_artifact(filename: str, request: Request):
    authenticate_update_client(request)
    target = _safe_artifact_file(releases_dir(), filename)
    media_type = (
        "application/vnd.android.package-archive"
        if filename.lower().endswith(".apk")
        else "application/vnd.microsoft.portable-executable"
    )
    return FileResponse(
        path=target,
        media_type=media_type,
        filename=filename,
    )
