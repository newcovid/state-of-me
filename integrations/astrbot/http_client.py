"""Shared httpx.AsyncClient connection pool with bounded GET retry and clean shutdown."""
from __future__ import annotations

import json
from typing import Any

import httpx

DEFAULT_TIMEOUT = httpx.Timeout(8.0, connect=4.0)
DEFAULT_LIMITS = httpx.Limits(max_connections=20, max_keepalive_connections=10)


class HttpStatusError(Exception):
    """HTTP 4xx/5xx response returned by the State of Me server."""

    def __init__(self, status_code: int, detail: str = ''):
        super().__init__(f'HTTP {status_code}: {detail}')
        self.status_code = status_code
        self.detail = detail


class PayloadTooLargeError(ValueError):
    """Response exceeded maximum permitted byte budget."""


class BotHttpClient:
    """Async HTTP client wrapping a shared pooled httpx.AsyncClient."""

    def __init__(
        self,
        *,
        timeout: httpx.Timeout = DEFAULT_TIMEOUT,
        limits: httpx.Limits = DEFAULT_LIMITS,
        transport: httpx.AsyncBaseTransport | None = None,
    ):
        self._timeout = timeout
        self._limits = limits
        self._transport = transport
        self._client: httpx.AsyncClient | None = None

    def _ensure_client(self) -> httpx.AsyncClient:
        if self._client is None or self._client.is_closed:
            kwargs: dict[str, Any] = {
                'timeout': self._timeout,
                'limits': self._limits,
            }
            if self._transport is not None:
                kwargs['transport'] = self._transport
            self._client = httpx.AsyncClient(**kwargs)
        return self._client

    @property
    def client(self) -> httpx.AsyncClient:
        return self._ensure_client()

    async def get_json(
        self,
        url: str,
        *,
        headers: dict[str, str] | None = None,
        max_bytes: int = 1048576,
    ) -> dict[str, Any]:
        """Execute an idempotent GET with at most 1 retry on transport timeout/connect error."""
        client = self._ensure_client()
        last_exc: Exception | None = None
        for attempt in range(2):
            try:
                response = await client.get(url, headers=headers)
                if response.status_code >= 400:
                    raise HttpStatusError(response.status_code, _extract_detail(response))
                raw = response.content
                if len(raw) > max_bytes:
                    raise PayloadTooLargeError(f'Response exceeded {max_bytes} bytes')
                return json.loads(raw)
            except (httpx.TimeoutException, httpx.ConnectError) as exc:
                last_exc = exc
                if attempt == 0:
                    continue
                raise
        assert last_exc is not None
        raise last_exc

    async def post_json(
        self,
        url: str,
        *,
        json_body: dict[str, Any],
        headers: dict[str, str] | None = None,
        max_bytes: int = 4096,
    ) -> dict[str, Any]:
        """Execute a non-retried POST request (zero retry for /v1/bot/bind)."""
        client = self._ensure_client()
        response = await client.post(url, json=json_body, headers=headers)
        if response.status_code >= 400:
            raise HttpStatusError(response.status_code, _extract_detail(response))
        raw = response.content
        if len(raw) > max_bytes:
            raise PayloadTooLargeError(f'Response exceeded {max_bytes} bytes')
        return json.loads(raw)

    async def aclose(self) -> None:
        if self._client is not None and not self._client.is_closed:
            await self._client.aclose()
        self._client = None


def _extract_detail(response: httpx.Response) -> str:
    try:
        data = response.json()
        if isinstance(data, dict) and 'detail' in data:
            return str(data['detail'])
    except Exception:
        pass
    return response.text[:200] if response.text else ''
