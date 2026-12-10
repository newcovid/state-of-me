"""Static Web UI & Halo widget serving with strict dist/legacy separation and traversal guard."""
from __future__ import annotations

from pathlib import Path

from fastapi import APIRouter, HTTPException
from fastapi.responses import FileResponse

from .. import app as app_mod

router = APIRouter()


def _active_web_root() -> Path:
    web_dir = Path(app_mod.WEB)
    dist_dir = web_dir / "dist"
    if (dist_dir / "index.html").is_file():
        return dist_dir
    return web_dir


def _serve_root_file(filename: str, media_type: str | None = None) -> FileResponse:
    root = _active_web_root().resolve()
    try:
        target = (root / filename).resolve()
    except (ValueError, OSError) as exc:
        raise HTTPException(404, "Not found") from exc
    if not target.is_relative_to(root) or not target.is_file():
        raise HTTPException(404, "Not found")
    return FileResponse(target, media_type=media_type)


@router.get("/")
def index():
    return _serve_root_file("index.html")


@router.get("/account")
def account_page():
    return _serve_root_file("account.html")


@router.get("/ui.js")
def javascript():
    return _serve_root_file("ui.js", media_type="text/javascript")


@router.get("/account.js")
def account_javascript():
    return _serve_root_file("account.js", media_type="text/javascript")


@router.get("/style.css")
def css():
    return _serve_root_file("style.css", media_type="text/css")


@router.get("/playback.js")
def playback_javascript():
    return _serve_root_file("playback.js", media_type="text/javascript")


@router.get("/widget.js")
def widget_javascript():
    return _serve_root_file("widget.js", media_type="text/javascript")


@router.get("/assets/{path:path}")
def asset(path: str):
    root = _active_web_root()
    assets_root = (root / "assets").resolve()
    if not assets_root.is_dir():
        raise HTTPException(404, "Not found")
    try:
        target = (assets_root / path).resolve()
    except (ValueError, OSError) as exc:
        raise HTTPException(404, "Not found") from exc
    if not target.is_relative_to(assets_root) or target == assets_root or not target.is_file():
        raise HTTPException(404, "Not found")
    return FileResponse(target)
