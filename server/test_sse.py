"""Tests for SSE streaming, PubSubHub bounds, DB migrations, config cache, lifespan, web routing, and metrics."""
from __future__ import annotations

import asyncio
import json
import sqlite3
import tempfile
import time
import unittest
import uuid
from contextlib import asynccontextmanager
from pathlib import Path
from unittest.mock import patch

from fastapi.testclient import TestClient

from server import app as m
from server import config as server_config
from server import db as server_db
from server import pubsub, usage
from server.routers import stream as stream_router


class _AsgiSseStream:
    """Lightweight async ASGI stream client for incremental SSE frame testing."""

    def __init__(self, asgi_app, path: str, headers: dict[str, str] | None = None):
        self.asgi_app = asgi_app
        self.path = path
        self.req_headers = headers or {}
        self.in_queue: asyncio.Queue[dict] = asyncio.Queue()
        self.out_queue: asyncio.Queue[dict | None] = asyncio.Queue()
        self.status_code: int | None = None
        self.headers: dict[str, str] = {}
        self._buffer = ""
        self._task: asyncio.Task | None = None
        self._closed_by_server = False

    async def start(self) -> None:
        raw_headers = [
            (b"host", b"testserver"),
            *((k.lower().encode("latin-1"), v.encode("latin-1")) for k, v in self.req_headers.items()),
        ]
        scope = {
            "type": "http",
            "asgi": {"version": "3.0", "spec_version": "2.3"},
            "http_version": "1.1",
            "method": "GET",
            "scheme": "https",
            "path": self.path,
            "raw_path": self.path.encode("ascii"),
            "query_string": b"",
            "headers": raw_headers,
            "client": ("127.0.0.1", 50000),
            "server": ("testserver", 443),
        }
        await self.in_queue.put({"type": "http.request", "body": b"", "more_body": False})

        async def receive():
            return await self.in_queue.get()

        async def send(message):
            await self.out_queue.put(message)

        async def runner():
            try:
                await self.asgi_app(scope, receive, send)
            finally:
                await self.out_queue.put(None)

        self._task = asyncio.create_task(runner())
        start_msg = await asyncio.wait_for(self.out_queue.get(), timeout=5.0)
        assert start_msg is not None and start_msg["type"] == "http.response.start"
        self.status_code = start_msg["status"]
        self.headers = {
            k.decode("latin-1").lower(): v.decode("latin-1")
            for k, v in start_msg.get("headers", [])
        }

    async def read_frame(self, timeout: float = 5.0) -> tuple[str | None, str | None]:
        while True:
            if "\n\n" in self._buffer:
                raw_frame, self._buffer = self._buffer.split("\n\n", 1)
                if raw_frame.startswith(":"):
                    return "__comment__", raw_frame
                event_name = None
                data_line = None
                for line in raw_frame.splitlines():
                    if line.startswith("event:"):
                        event_name = line[6:].strip()
                    elif line.startswith("data:"):
                        data_line = line[5:].strip()
                return event_name, data_line

            if self._closed_by_server:
                return None, None

            msg = await asyncio.wait_for(self.out_queue.get(), timeout=timeout)
            if msg is None:
                self._closed_by_server = True
                return None, None
            if msg["type"] == "http.response.body":
                chunk = msg.get("body", b"").decode("utf-8")
                self._buffer += chunk
                if not msg.get("more_body", False):
                    self._closed_by_server = True

    async def close(self) -> None:
        await self.in_queue.put({"type": "http.disconnect"})
        if self._task is not None:
            try:
                await asyncio.wait_for(self._task, timeout=5.0)
            except asyncio.TimeoutError:
                self._task.cancel()
                await asyncio.gather(self._task, return_exceptions=True)


@asynccontextmanager
async def _open_sse(asgi_app, path: str, headers: dict[str, str] | None = None):
    stream = _AsgiSseStream(asgi_app, path, headers)
    await stream.start()
    try:
        yield stream
    finally:
        await stream.close()


class PubSubUnitTests(unittest.TestCase):
    def test_queue_overflow_drops_oldest_and_limits_enforced(self):
        async def scenario():
            hub = pubsub.PubSubHub(max_queue_size=4, max_per_topic=2, max_total=3)
            s1 = hub.acquire("user:1")
            try:
                for idx in range(6):
                    hub.publish_threadsafe("user:1", f"ev-{idx}")
                await asyncio.sleep(0)
                items = []
                while not s1.queue.empty():
                    items.append(s1.queue.get_nowait())
                self.assertEqual(items, ["ev-2", "ev-3", "ev-4", "ev-5"])

                s2 = hub.acquire("user:1")
                try:
                    with self.assertRaises(pubsub.TooManyConnectionsError):
                        hub.acquire("user:1")
                    s3 = hub.acquire("user:2")
                    try:
                        with self.assertRaises(pubsub.TooManyConnectionsError):
                            hub.acquire("user:3")
                    finally:
                        hub.release(s3)
                finally:
                    hub.release(s2)
            finally:
                hub.release(s1)
            self.assertEqual(hub.active_connections, 0)

        asyncio.run(scenario())


class SseAndCoreRefactorTests(unittest.TestCase):
    def setUp(self):
        self.tmp = tempfile.TemporaryDirectory()
        self.old = m.DB, m.CONFIG, m.WEB
        m.DB = str(Path(self.tmp.name) / "state.db")
        m.CONFIG = str(Path(self.tmp.name) / "config.json")
        server_db.clear_cache()
        server_config.clear_cache()
        self.cfg = {
            "ttl_seconds": 45,
            "accounts": {
                "registration": True,
                "origin": "https://testserver",
                "bot_groups": {},
            },
        }
        Path(m.CONFIG).write_text(json.dumps(self.cfg), encoding="utf-8")
        self.client = TestClient(
            m.app, base_url="https://testserver", headers={"X-SOM-CSRF": "1"}
        )

    def tearDown(self):
        self.client.close()
        m.DB, m.CONFIG, m.WEB = self.old
        server_db.clear_cache()
        server_config.clear_cache()
        self.tmp.cleanup()

    def _register_and_enroll(self, name="alice"):
        self.client.post(
            "/v1/accounts/register",
            json={"name": name, "password": f"password-{name}"},
        ).raise_for_status()
        native = self.client.post(
            "/v1/accounts/login",
            json={"name": name, "password": f"password-{name}", "client": "native"},
        )
        native.raise_for_status()
        access_token = native.json()["access_token"]
        auth = {"Authorization": "Bearer " + access_token}
        dev = self.client.post(
            "/v1/accounts/devices/enroll",
            headers=auth,
            json={"label": "Laptop", "platform": "windows", "enrollment_id": uuid.uuid4().hex},
        )
        dev.raise_for_status()
        return dev.json(), auth

    def test_sse_auth_headers_live_push_and_public_unavailable(self):
        anon = TestClient(m.app, base_url="https://testserver")
        try:
            self.assertEqual(anon.get("/v1/accounts/stream").status_code, 401)
            self.assertEqual(anon.get("/v1/public/users/alice/stream").status_code, 404)
        finally:
            anon.close()

        device, auth_headers = self._register_and_enroll("alice")
        device2, _ = self._register_and_enroll("bob")
        rev = self.client.get("/v1/accounts/me").json()["scope_revision"]
        self.client.post(
            "/v1/accounts/public",
            json={"fields": ["app"], "expected_revision": rev},
        ).raise_for_status()

        async def scenario():
            async with _open_sse(m.app, "/v1/accounts/stream", auth_headers) as stream:
                self.assertEqual(stream.status_code, 200)
                self.assertEqual(
                    stream.headers["content-type"], "text/event-stream; charset=utf-8"
                )
                self.assertEqual(stream.headers["cache-control"], "no-store")
                self.assertEqual(stream.headers["x-accel-buffering"], "no")

                ev, raw = await stream.read_frame()
                self.assertEqual(ev, "snapshot")
                self.assertEqual(json.loads(raw)["status"], "unavailable")

                await asyncio.to_thread(
                    lambda: self.client.post(
                        "/v1/events",
                        headers={"Authorization": "Bearer " + device["token"]},
                        json={"seq": 1, "observed_at": time.time(), "app": "code"},
                    ).raise_for_status()
                )

                ev, raw = await stream.read_frame()
                self.assertEqual(ev, "snapshot")
                payload = json.loads(raw)
                self.assertEqual(payload["status"], "available")
                self.assertEqual(payload["devices"][0]["app"], "code")

                await asyncio.to_thread(
                    lambda: self.client.post(
                        "/v1/device/disconnect",
                        headers={"Authorization": "Bearer " + device["token"]},
                    ).raise_for_status()
                )
                ev, raw = await stream.read_frame()
                self.assertEqual(ev, "snapshot")
                self.assertEqual(json.loads(raw)["status"], "unavailable")

            self.assertEqual(pubsub.hub.active_connections, 0)

            async with _open_sse(m.app, "/v1/public/users/bob/stream") as stream:
                self.assertEqual(stream.status_code, 200)
                self.assertEqual(stream.headers["x-accel-buffering"], "no")
                ev, raw = await stream.read_frame()
                self.assertEqual(ev, "snapshot")
                self.assertEqual(json.loads(raw)["devices"], [])

                await asyncio.to_thread(
                    lambda: self.client.post(
                        "/v1/events",
                        headers={"Authorization": "Bearer " + device2["token"]},
                        json={"seq": 1, "observed_at": time.time(), "app": "browser"},
                    ).raise_for_status()
                )
                ev, raw = await stream.read_frame()
                self.assertEqual(ev, "snapshot")
                self.assertEqual(json.loads(raw)["devices"][0]["app"], "browser")

                rev2 = await asyncio.to_thread(
                    lambda: self.client.get("/v1/accounts/me").json()["scope_revision"]
                )
                await asyncio.to_thread(
                    lambda: self.client.post(
                        "/v1/accounts/public",
                        json={"fields": [], "expected_revision": rev2},
                    ).raise_for_status()
                )
                ev, raw = await stream.read_frame()
                self.assertEqual(ev, "unavailable")
                self.assertEqual(json.loads(raw), {"status": "unavailable"})
                self.assertEqual(await stream.read_frame(), (None, None))

            self.assertEqual(pubsub.hub.active_connections, 0)

        asyncio.run(scenario())

    def test_sse_keepalive_and_503_when_capacity_exceeded(self):
        _, auth_headers = self._register_and_enroll("alice")

        async def scenario():
            with patch.object(stream_router, "KEEPALIVE_SECONDS", 0.05):
                async with _open_sse(m.app, "/v1/accounts/stream", auth_headers) as stream:
                    ev, _ = await stream.read_frame()
                    self.assertEqual(ev, "snapshot")
                    ev, raw = await stream.read_frame()
                    self.assertEqual(ev, "__comment__")
                    self.assertEqual(raw, ": keepalive")

        asyncio.run(scenario())

        with patch.object(
            pubsub.hub,
            "acquire",
            side_effect=pubsub.TooManyConnectionsError("Too many active SSE connections"),
        ):
            self.assertEqual(
                self.client.get("/v1/accounts/stream", headers=auth_headers).status_code, 503
            )

    def test_db_migration_caching_and_recreate_reinit(self):
        with patch.object(
            server_db, "run_migrations", wraps=server_db.run_migrations
        ) as spy:
            self.assertEqual(self.client.get("/health").status_code, 200)
            self.assertEqual(spy.call_count, 1)
            self.assertEqual(self.client.get("/health").status_code, 200)
            self.assertEqual(spy.call_count, 1)

            with m.db() as conn:
                self.assertEqual(conn.execute("PRAGMA user_version").fetchone()[0], 1)
                tables = {
                    row[0]
                    for row in conn.execute(
                        "SELECT name FROM sqlite_master WHERE type='table'"
                    ).fetchall()
                }
                self.assertTrue(
                    {
                        "snapshots",
                        "users",
                        "sessions",
                        "user_devices",
                        "qq_bindings",
                        "group_grants",
                        "bind_codes",
                        "device_enrollments",
                        "native_sessions",
                        "account_revisions",
                        "auth_limits",
                        "usage_history",
                    }.issubset(tables)
                )

            # Deleting and recreating DB at same path re-initializes cleanly.
            for suffix in ("", "-wal", "-shm"):
                p = Path(m.DB + suffix)
                if p.exists():
                    p.unlink()
            self.assertEqual(self.client.get("/health").status_code, 200)
            self.assertEqual(spy.call_count, 2)

        # Sequential v1 -> v2 migration check
        raw_conn = sqlite3.connect(":memory:")
        try:
            steps = list(server_db.MIGRATIONS) + [
                (2, lambda c: c.execute("CREATE TABLE v2_marker (id INTEGER PRIMARY KEY)"))
            ]
            final = server_db.run_migrations(raw_conn, steps)
            self.assertEqual(final, 2)
            self.assertEqual(raw_conn.execute("PRAGMA user_version").fetchone()[0], 2)
        finally:
            raw_conn.close()

    def test_config_hot_cache_hit_invalidation_and_copy_isolation(self):
        server_config.clear_cache()
        first = m.raw_config()
        first["mutated"] = True
        with patch.object(json, "loads", wraps=json.loads) as spy:
            second = m.raw_config()
            self.assertEqual(spy.call_count, 0)
            self.assertNotIn("mutated", second)

        # Updating file size/mtime invalidates cache
        self.cfg["ttl_seconds"] = 60
        Path(m.CONFIG).write_text(json.dumps(self.cfg, indent=2), encoding="utf-8")
        third = m.raw_config()
        self.assertEqual(third["ttl_seconds"], 60)

    def test_lifespan_and_cleanup_expired(self):
        # Verify lifespan context runs cleanly without leaking background task.
        with TestClient(m.app, base_url="https://testserver") as client:
            self.assertEqual(client.get("/health").status_code, 200)

        now = time.time()
        with m.db() as conn:
            conn.execute(
                "INSERT INTO usage_history VALUES (?, ?, ?)",
                ("old-dev", now - 31 * 86400, "{}"),
            )
            conn.execute(
                "INSERT INTO usage_history VALUES (?, ?, ?)",
                ("fresh-dev", now - 5 * 86400, "{}"),
            )
            conn.execute("INSERT INTO sessions VALUES (?, ?, ?)", ("s-old", "u1", now - 10))
            conn.execute("INSERT INTO sessions VALUES (?, ?, ?)", ("s-new", "u1", now + 100))
            conn.execute("INSERT INTO native_sessions VALUES (?, ?, ?)", ("n-old", "u1", now - 10))
            conn.execute(
                "INSERT INTO bind_codes VALUES (?, ?, ?, ?, NULL)",
                ("b-old", "u1", "12345", now - 10),
            )
            conn.execute("INSERT INTO auth_limits VALUES (?, ?, ?)", ("l-old", 5, now - 10))

            # usage.schema(conn) must NOT delete usage_history per request.
            usage.schema(conn)
            self.assertEqual(
                conn.execute("SELECT COUNT(*) FROM usage_history").fetchone()[0], 2
            )

            counts = server_db.cleanup_expired(conn, now=now)
            self.assertEqual(counts["usage_history"], 1)
            self.assertEqual(counts["sessions"], 1)
            self.assertEqual(counts["native_sessions"], 1)
            self.assertEqual(counts["bind_codes"], 1)
            self.assertEqual(counts["auth_limits"], 1)
            self.assertEqual(
                conn.execute("SELECT device FROM usage_history").fetchall(), [("fresh-dev",)]
            )

    def test_web_dist_isolation_and_assets_traversal_guard(self):
        web_root = Path(self.tmp.name) / "web"
        dist_root = web_root / "dist"
        (web_root / "assets").mkdir(parents=True)
        (dist_root / "assets").mkdir(parents=True)
        (web_root / "index.html").write_text("legacy-index", encoding="utf-8")
        (web_root / "widget.js").write_text("legacy-widget", encoding="utf-8")
        (Path(self.tmp.name) / "secret.txt").write_text("secret", encoding="utf-8")

        m.WEB = web_root
        self.assertEqual(self.client.get("/").text, "legacy-index")
        self.assertEqual(self.client.get("/widget.js").text, "legacy-widget")

        # Once dist/index.html exists, strictly serve from dist/ without falling back to legacy WEB.
        (dist_root / "index.html").write_text("dist-index", encoding="utf-8")
        (dist_root / "assets" / "chunk.js").write_text("chunk", encoding="utf-8")
        self.assertEqual(self.client.get("/").text, "dist-index")
        self.assertEqual(self.client.get("/widget.js").status_code, 404)
        self.assertEqual(self.client.get("/assets/chunk.js").text, "chunk")
        self.assertEqual(self.client.get("/assets/../../secret.txt").status_code, 404)
        self.assertEqual(self.client.get("/assets/%2e%2e/%2e%2e/secret.txt").status_code, 404)

    def test_usage_summary_metrics_and_accounts_info_catalog_metadata(self):
        info = self.client.get("/v1/accounts/info").json()
        self.assertTrue(info["sse"])
        self.assertTrue(info["native_accounts"])
        self.assertEqual(info["version"], "0.18.0")
        self.assertIn("scope_groups", info)
        self.assertTrue(any(s["key"] == "usage_summary.metrics" for s in info["scopes"]))

        device, _ = self._register_and_enroll("alice")
        now = int(time.time())
        good = {
            "seq": 1,
            "observed_at": now,
            "usage_summary": {
                "sampled_at": now,
                "metrics": {"custom_score": 42, "rate": 1.25, "mode": "focus", "active": True},
            },
        }
        self.client.post(
            "/v1/events", headers={"Authorization": "Bearer " + device["token"]}, json=good
        ).raise_for_status()

        rev = self.client.get("/v1/accounts/me").json()["scope_revision"]
        self.client.post(
            "/v1/accounts/public",
            json={"fields": ["usage_summary.metrics"], "expected_revision": rev},
        ).raise_for_status()
        public_metrics = self.client.get("/v1/public/users/alice").json()["devices"][0][
            "usage_summary"
        ]["metrics"]
        self.assertEqual(
            public_metrics,
            {"custom_score": 42, "rate": 1.25, "mode": "focus", "active": True},
        )

        # Invalid metric key, too long string, >64 keys, non-finite float -> 422
        for bad_metrics in (
            {"Bad-Key": 1},
            {"ok_key": "x" * 129},
            {f"k_{i}": i for i in range(65)},
        ):
            resp = self.client.post(
                "/v1/events",
                headers={"Authorization": "Bearer " + device["token"]},
                json={"seq": 2, "observed_at": now, "usage_summary": {"sampled_at": now, "metrics": bad_metrics}},
            )
            self.assertEqual(resp.status_code, 422)
        with self.assertRaises(ValueError):
            m.UsageSummary(sampled_at=now, metrics={"bad_float": float("nan")})

    def test_non_finite_json_metrics_returns_422_not_500(self):
        device, _ = self._register_and_enroll("alice")
        now = int(time.time())
        http = TestClient(
            m.app,
            base_url="https://testserver",
            headers={"X-SOM-CSRF": "1"},
            raise_server_exceptions=False,
        )
        try:
            for bad_token in ("NaN", "Infinity", "-Infinity"):
                body = (
                    f'{{"seq": 1, "observed_at": {now}, '
                    f'"usage_summary": {{"sampled_at": {now}, "metrics": {{"bad_float": {bad_token}}}}}}}'
                )
                resp = http.post(
                    "/v1/events",
                    headers={
                        "Authorization": "Bearer " + device["token"],
                        "Content-Type": "application/json",
                    },
                    content=body,
                )
                self.assertEqual(resp.status_code, 422, f"{bad_token} returned {resp.status_code}")
        finally:
            http.close()


if __name__ == "__main__":
    unittest.main()
