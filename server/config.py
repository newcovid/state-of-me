"""Stat-cached configuration reader with thread-safe mtime_ns + size invalidation."""
from __future__ import annotations

import copy
import json
import os
import threading
from pathlib import Path
from typing import Any

_MAX_CACHED_PATHS = 32
_cache_lock = threading.RLock()
_cache: dict[str, tuple[tuple[int, int], dict[str, Any]]] = {}


def _current_config_path() -> str | os.PathLike[str]:
    from . import app as app_mod

    return app_mod.CONFIG


def clear_cache() -> None:
    with _cache_lock:
        _cache.clear()


def raw_config(config_path: str | os.PathLike[str] | None = None) -> dict[str, Any]:
    """Read and parse JSON config, caching per resolved path by (st_mtime_ns, st_size)."""
    target = _current_config_path() if config_path is None else config_path
    resolved = str(Path(target).resolve())
    st = os.stat(resolved)
    stat_key = (st.st_mtime_ns, st.st_size)

    with _cache_lock:
        cached = _cache.get(resolved)
        if cached is not None and cached[0] == stat_key:
            return copy.deepcopy(cached[1])

    data = json.loads(Path(resolved).read_text(encoding="utf-8"))
    with _cache_lock:
        if len(_cache) >= _MAX_CACHED_PATHS and resolved not in _cache:
            oldest_key = next(iter(_cache))
            del _cache[oldest_key]
        _cache[resolved] = (stat_key, data)
    return copy.deepcopy(data)
