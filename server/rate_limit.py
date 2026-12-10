"""Reverse-proxy-aware, non-DoS authentication rate limiter."""
from __future__ import annotations

import hashlib
import ipaddress
import time
from functools import lru_cache
from typing import Any

from fastapi import HTTPException, Request


def digest(value: str) -> str:
    return hashlib.sha256(value.encode()).hexdigest()


def normalize_ip(raw: str | None) -> str:
    """Normalize IPv4/IPv6 addresses, unwrapping IPv4-mapped IPv6 (e.g. ::ffff:127.0.0.1)."""
    if not raw:
        return "unknown"
    text = raw.strip()
    if text.startswith("[") and text.endswith("]"):
        text = text[1:-1]
    if "%" in text:
        text = text.split("%", 1)[0]
    if not text:
        return "unknown"
    try:
        addr = ipaddress.ip_address(text)
    except ValueError:
        if ":" in text and text.count(":") == 1:
            host, _, port = text.partition(":")
            if port.isdigit():
                try:
                    addr = ipaddress.ip_address(host)
                except ValueError:
                    return text
            else:
                return text
        else:
            return text
    if isinstance(addr, ipaddress.IPv6Address) and addr.ipv4_mapped is not None:
        return str(addr.ipv4_mapped)
    return str(addr)


def _try_parse_ip(raw: str) -> ipaddress.IPv4Address | ipaddress.IPv6Address | None:
    normalized = normalize_ip(raw)
    if normalized == "unknown":
        return None
    try:
        return ipaddress.ip_address(normalized)
    except ValueError:
        return None


@lru_cache(maxsize=32)
def _parse_trusted_networks(
    proxies: tuple[str, ...],
) -> tuple[ipaddress.IPv4Network | ipaddress.IPv6Network, ...]:
    nets: list[ipaddress.IPv4Network | ipaddress.IPv6Network] = []
    for entry in proxies:
        if not isinstance(entry, str):
            continue
        text = entry.strip()
        if not text:
            continue
        try:
            net = ipaddress.ip_network(text, strict=False)
        except ValueError:
            continue
        if (
            isinstance(net, ipaddress.IPv6Network)
            and net.prefixlen >= 96
            and net.network_address.ipv4_mapped is not None
        ):
            net = ipaddress.ip_network(
                f"{net.network_address.ipv4_mapped}/{net.prefixlen - 96}", strict=False
            )
        nets.append(net)
    return tuple(nets)


def _is_trusted_proxy(
    ip_str: str,
    trusted_nets: tuple[ipaddress.IPv4Network | ipaddress.IPv6Network, ...],
) -> bool:
    if not trusted_nets:
        return False
    addr = _try_parse_ip(ip_str)
    if addr is None:
        return False
    return any(addr in net for net in trusted_nets)


def extract_client_ip(request: Request, cfg: dict[str, Any] | None = None) -> str:
    """Extract client IP, honoring forwarded headers only when peer matches `trusted_proxies`."""
    peer_raw = request.client.host if request.client else None
    peer_ip = normalize_ip(peer_raw)

    raw_proxies = (cfg or {}).get("trusted_proxies") or []
    if not isinstance(raw_proxies, list):
        return peer_ip
    trusted_nets = _parse_trusted_networks(tuple(str(x) for x in raw_proxies))
    if not _is_trusted_proxy(peer_ip, trusted_nets):
        return peer_ip

    xff = request.headers.get("x-forwarded-for")
    if xff:
        hops = [part.strip() for part in xff.split(",") if part.strip()]
        valid_hops: list[str] = []
        for hop in reversed(hops):
            parsed = _try_parse_ip(hop)
            if parsed is None:
                return peer_ip
            hop_ip = str(parsed)
            valid_hops.append(hop_ip)
            if not _is_trusted_proxy(hop_ip, trusted_nets):
                return hop_ip
        if valid_hops:
            return valid_hops[-1]

    x_real_ip = request.headers.get("x-real-ip")
    if x_real_ip:
        parsed = _try_parse_ip(x_real_ip)
        if parsed is not None:
            return str(parsed)

    return peer_ip


def check_limit(
    request: Request,
    kind: str,
    count: int = 20,
    seconds: int = 300,
    *,
    name: str | None = None,
    cfg: dict[str, Any] | None = None,
    conn_factory: Any = None,
    global_multiplier: int = 5,
) -> None:
    """Enforce reverse-proxy-aware non-DoS rate limits inside an immediate SQLite transaction."""
    if cfg is None:
        from . import app as app_mod

        cfg = app_mod.raw_config()
    if conn_factory is None:
        from . import db as db_mod

        conn_factory = db_mod.db

    client_ip = extract_client_ip(request, cfg)
    buckets: list[tuple[str, int]] = [
        (digest(f"{kind}:ip:{client_ip}"), count),
    ]
    if name:
        normalized_name = name.strip().lower()
        if normalized_name:
            buckets.append((digest(f"{kind}:ip_acct:{client_ip}:{normalized_name}"), count))
            buckets.append(
                (digest(f"{kind}:acct_global:{normalized_name}"), count * global_multiplier)
            )

    now = time.time()
    new_expires = now + seconds
    with conn_factory() as conn:
        conn.execute("BEGIN IMMEDIATE")
        for bucket_key, bucket_limit in buckets:
            row = conn.execute(
                "SELECT count, expires FROM auth_limits WHERE bucket=?", (bucket_key,)
            ).fetchone()
            if row and row[1] > now and row[0] >= bucket_limit:
                raise HTTPException(429, "尝试过于频繁，请稍后再试")
        for bucket_key, _ in buckets:
            conn.execute(
                """
                INSERT INTO auth_limits (bucket, count, expires) VALUES (?, 1, ?)
                ON CONFLICT(bucket) DO UPDATE SET
                    count = CASE WHEN auth_limits.expires <= ? THEN 1 ELSE auth_limits.count + 1 END,
                    expires = CASE WHEN auth_limits.expires <= ? THEN ? ELSE auth_limits.expires END
                """,
                (bucket_key, new_expires, now, now, new_expires),
            )
