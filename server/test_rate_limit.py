"""Tests for reverse-proxy-aware, non-DoS authentication rate limiting."""
from __future__ import annotations

import json
import tempfile
import unittest
from pathlib import Path

from fastapi.testclient import TestClient
from starlette.requests import Request

from server import app as m
from server import config as server_config
from server import db as server_db
from server import rate_limit


def _fake_request(
    peer: str | None,
    *,
    xff: str | None = None,
    x_real_ip: str | None = None,
) -> Request:
    headers: list[tuple[bytes, bytes]] = []
    if xff is not None:
        headers.append((b"x-forwarded-for", xff.encode("latin-1")))
    if x_real_ip is not None:
        headers.append((b"x-real-ip", x_real_ip.encode("latin-1")))
    scope = {
        "type": "http",
        "method": "POST",
        "path": "/v1/accounts/login",
        "headers": headers,
        "client": (peer, 12345) if peer is not None else None,
    }
    return Request(scope)


class RateLimitUnitTests(unittest.TestCase):
    def test_normalize_ip_unwraps_ipv4_mapped_ipv6(self):
        self.assertEqual(rate_limit.normalize_ip("::ffff:127.0.0.1"), "127.0.0.1")
        self.assertEqual(rate_limit.normalize_ip("::ffff:10.20.30.40"), "10.20.30.40")
        self.assertEqual(rate_limit.normalize_ip("[::1]"), "::1")
        self.assertEqual(rate_limit.normalize_ip("0:0:0:0:0:0:0:1"), "::1")
        self.assertEqual(rate_limit.normalize_ip(None), "unknown")

    def test_untrusted_peer_cannot_spoof_forwarded_headers(self):
        req = _fake_request(
            "198.51.100.10",
            xff="203.0.113.5",
            x_real_ip="203.0.113.6",
        )
        cfg = {"trusted_proxies": ["127.0.0.1", "10.0.0.0/8"]}
        self.assertEqual(rate_limit.extract_client_ip(req, cfg), "198.51.100.10")
        self.assertEqual(rate_limit.extract_client_ip(req, {}), "198.51.100.10")

    def test_trusted_proxy_extracts_rightmost_non_trusted_hop_and_real_ip(self):
        cfg = {"trusted_proxies": ["127.0.0.1", "10.0.0.0/8", "::1"]}
        req_xff = _fake_request(
            "::ffff:127.0.0.1",
            xff="spoofed.invalid, 1.2.3.4, 203.0.113.9, 10.1.2.3",
        )
        self.assertEqual(rate_limit.extract_client_ip(req_xff, cfg), "203.0.113.9")

        req_real = _fake_request("::ffff:10.0.0.5", x_real_ip="::ffff:203.0.113.42")
        self.assertEqual(rate_limit.extract_client_ip(req_real, cfg), "203.0.113.42")

        req_bad_xff = _fake_request("127.0.0.1", xff="not-an-ip")
        self.assertEqual(rate_limit.extract_client_ip(req_bad_xff, cfg), "127.0.0.1")

        cidr_v6_mapped = {"trusted_proxies": ["::ffff:10.0.0.0/104"]}
        req_cidr = _fake_request("10.42.0.5", xff="203.0.113.77, 10.1.1.1")
        self.assertEqual(rate_limit.extract_client_ip(req_cidr, cidr_v6_mapped), "203.0.113.77")


class RateLimitIntegrationTests(unittest.TestCase):
    def setUp(self):
        self.tmp = tempfile.TemporaryDirectory()
        self.old = m.DB, m.CONFIG
        m.DB = str(Path(self.tmp.name) / "db")
        m.CONFIG = str(Path(self.tmp.name) / "config.json")
        server_db.clear_cache()
        server_config.clear_cache()
        self.cfg = {
            "trusted_proxies": ["127.0.0.1/32"],
            "accounts": {
                "registration": True,
                "origin": "https://testserver",
                "bot_groups": {},
            },
        }
        Path(m.CONFIG).write_text(json.dumps(self.cfg), encoding="utf-8")
        self.client = TestClient(
            m.app,
            base_url="https://testserver",
            client=("127.0.0.1", 50000),
            headers={"X-SOM-CSRF": "1"},
        )
        self.client.post(
            "/v1/accounts/register",
            json={"name": "alice", "password": "password-alice"},
            headers={"X-Forwarded-For": "198.51.100.200"},
        ).raise_for_status()
        self.client.post(
            "/v1/accounts/register",
            json={"name": "bob", "password": "password-bob"},
            headers={"X-Forwarded-For": "198.51.100.201"},
        ).raise_for_status()

    def tearDown(self):
        self.client.close()
        m.DB, m.CONFIG = self.old
        server_db.clear_cache()
        server_config.clear_cache()
        self.tmp.cleanup()

    def test_single_attacker_ip_cannot_lock_out_victim_from_other_ip(self):
        for _ in range(20):
            resp = self.client.post(
                "/v1/accounts/login",
                json={"name": "alice", "password": "wrong-password-1"},
                headers={"X-Forwarded-For": "198.51.100.1"},
            )
            self.assertEqual(resp.status_code, 401)

        blocked = self.client.post(
            "/v1/accounts/login",
            json={"name": "alice", "password": "wrong-password-1"},
            headers={"X-Forwarded-For": "198.51.100.1"},
        )
        self.assertEqual(blocked.status_code, 429)

        # Legitimate Alice from a different client IP can still log in.
        ok = self.client.post(
            "/v1/accounts/login",
            json={"name": "alice", "password": "password-alice"},
            headers={"X-Forwarded-For": "198.51.100.2"},
        )
        self.assertEqual(ok.status_code, 200, ok.text)

    def test_distributed_stuffing_triggers_global_account_backoff(self):
        # 5 distinct IPs * 20 attempts = 100 (= 5x base login limit of 20)
        for ip_last in range(10, 15):
            ip = f"198.51.100.{ip_last}"
            for _ in range(20):
                resp = self.client.post(
                    "/v1/accounts/login",
                    json={"name": "alice", "password": "wrong-password-1"},
                    headers={"X-Forwarded-For": ip},
                )
                self.assertEqual(resp.status_code, 401)

        # A brand-new IP hitting alice now trips global account backoff (5x).
        global_blocked = self.client.post(
            "/v1/accounts/login",
            json={"name": "alice", "password": "password-alice"},
            headers={"X-Forwarded-For": "198.51.100.99"},
        )
        self.assertEqual(global_blocked.status_code, 429)

        # Other accounts remain unaffected.
        bob_ok = self.client.post(
            "/v1/accounts/login",
            json={"name": "bob", "password": "password-bob"},
            headers={"X-Forwarded-For": "198.51.100.99"},
        )
        self.assertEqual(bob_ok.status_code, 200)

    def test_untrusted_proxy_ignores_spoofed_xff_headers(self):
        self.cfg["trusted_proxies"] = []
        Path(m.CONFIG).write_text(json.dumps(self.cfg), encoding="utf-8")
        untrusted_client = TestClient(
            m.app,
            base_url="https://testserver",
            client=("203.0.113.50", 50000),
            headers={"X-SOM-CSRF": "1"},
        )
        try:
            for idx in range(20):
                resp = untrusted_client.post(
                    "/v1/accounts/login",
                    json={"name": "alice", "password": "wrong-password-1"},
                    headers={"X-Forwarded-For": f"198.51.100.{idx + 1}"},
                )
                self.assertEqual(resp.status_code, 401)
            blocked = untrusted_client.post(
                "/v1/accounts/login",
                json={"name": "alice", "password": "wrong-password-1"},
                headers={"X-Forwarded-For": "198.51.100.250"},
            )
            self.assertEqual(blocked.status_code, 429)
        finally:
            untrusted_client.close()


if __name__ == "__main__":
    unittest.main()
