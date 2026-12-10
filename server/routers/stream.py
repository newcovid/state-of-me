"""Server-Sent Events (SSE) routes for real-time own and public status streaming."""
from __future__ import annotations

import asyncio
import json
import time
from typing import Any

from fastapi import APIRouter, HTTPException, Request
from fastapi.responses import StreamingResponse

from .. import accounts, pubsub

KEEPALIVE_SECONDS = 20.0
_DISCONNECT_POLL_SECONDS = 1.0

router = APIRouter()


def format_sse(event: str, data: Any) -> str:
    return f"event: {event}\ndata: {json.dumps(data, ensure_ascii=False)}\n\n"


async def _wait_for_event_or_keepalive(
    request: Request,
    queue: asyncio.Queue[str],
    last_emit: float,
) -> tuple[bool, bool]:
    """Return (should_emit_snapshot, should_emit_keepalive). Both False means disconnected."""
    while True:
        if await request.is_disconnected():
            return False, False
        elapsed = time.monotonic() - last_emit
        remaining = max(0.0, KEEPALIVE_SECONDS - elapsed)
        wait_timeout = min(remaining, _DISCONNECT_POLL_SECONDS) if remaining > 0 else 0.0
        try:
            await asyncio.wait_for(queue.get(), timeout=wait_timeout)
            return True, False
        except asyncio.TimeoutError:
            if await request.is_disconnected():
                return False, False
            if time.monotonic() - last_emit >= KEEPALIVE_SECONDS:
                return False, True


@router.get("/v1/accounts/stream")
async def accounts_stream(request: Request):
    uid, _ = await asyncio.to_thread(accounts.user, request)
    try:
        sub = pubsub.hub.acquire(f"user:{uid}")
    except pubsub.TooManyConnectionsError as exc:
        raise HTTPException(503, str(exc)) from exc

    async def event_stream():
        try:
            initial_payload = await asyncio.to_thread(accounts.build_own_payload, uid)
            yield format_sse("snapshot", initial_payload)
            last_emit = time.monotonic()
            while True:
                got_event, send_keepalive = await _wait_for_event_or_keepalive(
                    request, sub.queue, last_emit
                )
                if not got_event and not send_keepalive:
                    break
                if send_keepalive:
                    yield ": keepalive\n\n"
                    last_emit = time.monotonic()
                    continue
                while not sub.queue.empty():
                    try:
                        sub.queue.get_nowait()
                    except asyncio.QueueEmpty:
                        break
                payload = await asyncio.to_thread(accounts.build_own_payload, uid)
                yield format_sse("snapshot", payload)
                last_emit = time.monotonic()
        finally:
            pubsub.hub.release(sub)

    return StreamingResponse(
        event_stream(),
        media_type="text/event-stream; charset=utf-8",
        headers={"Cache-Control": "no-store", "X-Accel-Buffering": "no"},
    )


@router.get("/v1/public/users/{name}/stream")
async def public_stream(name: str, request: Request):
    initial_data = await asyncio.to_thread(accounts.build_public_payload, name)
    if initial_data is None:
        raise HTTPException(404, "未开启公开分享")
    uid, initial_payload = initial_data
    try:
        sub = pubsub.hub.acquire(f"public:{name.lower()}", f"user:{uid}")
    except pubsub.TooManyConnectionsError as exc:
        raise HTTPException(503, str(exc)) from exc

    async def event_stream():
        try:
            yield format_sse("snapshot", initial_payload)
            last_emit = time.monotonic()
            while True:
                got_event, send_keepalive = await _wait_for_event_or_keepalive(
                    request, sub.queue, last_emit
                )
                if not got_event and not send_keepalive:
                    break
                if send_keepalive:
                    yield ": keepalive\n\n"
                    last_emit = time.monotonic()
                    continue
                while not sub.queue.empty():
                    try:
                        sub.queue.get_nowait()
                    except asyncio.QueueEmpty:
                        break
                latest = await asyncio.to_thread(accounts.build_public_payload, name)
                if latest is None:
                    yield 'event: unavailable\ndata: {"status":"unavailable"}\n\n'
                    break
                _, payload = latest
                yield format_sse("snapshot", payload)
                last_emit = time.monotonic()
        finally:
            pubsub.hub.release(sub)

    return StreamingResponse(
        event_stream(),
        media_type="text/event-stream; charset=utf-8",
        headers={"Cache-Control": "no-store", "X-Accel-Buffering": "no"},
    )
