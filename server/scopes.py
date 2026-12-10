"""One explicit field catalog for native clients, web and audience projection."""
from __future__ import annotations

import copy
import json
from pathlib import Path
from typing import Any

SPEC_CATALOG_PATH = Path(__file__).resolve().parent.parent / "spec" / "catalog.json"
GENERATED_CATALOG_PATH = Path(__file__).resolve().parent / "generated_catalog.json"

CATALOG: list[dict[str, Any]] = []
CATALOG_GROUPS: list[dict[str, Any]] = []
KEYS: set[str] = set()
GROUPS: dict[str, str] = {}
LABELS: dict[str, str] = {}


def _load_catalog_json() -> dict[str, Any]:
    path = SPEC_CATALOG_PATH if SPEC_CATALOG_PATH.is_file() else GENERATED_CATALOG_PATH
    return json.loads(path.read_text(encoding="utf-8"))


def configure(event_model: Any = None) -> None:
    """Populate CATALOG, CATALOG_GROUPS, KEYS, GROUPS, and LABELS from catalog JSON."""
    del event_model  # Schema parity is enforced by scripts/check_contracts.py
    data = _load_catalog_json()

    CATALOG.clear()
    CATALOG_GROUPS.clear()
    KEYS.clear()
    GROUPS.clear()
    LABELS.clear()

    groups = data.get("groups", [])
    CATALOG_GROUPS.extend(copy.deepcopy(groups))
    group_by_id: dict[str, dict[str, Any]] = {}
    for group in groups:
        gid = group["id"]
        group_by_id[gid] = group
        GROUPS[gid] = group["label"]
        if group.get("category") and group.get("category_label"):
            GROUPS.setdefault(group["category"], group["category_label"])

    fields = data.get("fields", [])
    for field in fields:
        key = field["key"]
        leaf = key.rsplit(".", 1)[-1]
        LABELS[leaf] = field["label"]
        if not field.get("scope_eligible", True):
            continue
        group_id = field["group"]
        group_label = group_by_id.get(group_id, {}).get("label", group_id)
        CATALOG.append(
            {
                "key": key,
                "label": field["label"],
                "group": group_label,
                "group_id": group_id,
                "description": field["description"],
                "unit": field.get("unit", ""),
                "format": field.get("format", "string"),
                "privacy_tier": field.get("privacy_tier", "standard"),
                "platforms": list(field.get("platforms", [])),
            }
        )
    KEYS.update(item["key"] for item in CATALOG)


def canonical(fields):
    """Accept only exact catalog keys; no aliases or implicit grants."""
    return sorted(set(fields) & KEYS)


def project_device(item, fields):
    selected = set(fields)
    result = {k: item[k] for k in ("device", "age_seconds", "expires_in") if k in item}
    if "device_label" in selected and "device_label" in item:
        result["device_label"] = item["device_label"]
    for key in selected:
        if key in ("app",):
            if item.get(key) is not None:
                result[key] = item[key]
        elif "." in key:
            parent, leaf = key.split(".", 1)
            if parent == "usage_history":
                continue
            if isinstance(item.get(parent), dict) and item[parent].get(leaf) is not None:
                result.setdefault(parent, {})[leaf] = copy.deepcopy(item[parent][leaf])
    if "music" in result:
        result["music"]["playing"] = True  # structural fact: only active media reaches this projection
        result["music"]["playback_status"] = "playing"
        result["music"]["position_known"] = (
            bool(item["music"].get("position_known", False))
            if "position_ms" in result["music"]
            else False
        )
    if "manual_status" in result and item.get("manual_status", {}).get("expires_at"):
        result["manual_status"]["expires_at"] = item["manual_status"]["expires_at"]
    return result


def project_history(device, fields):
    selected = set(fields)
    if not selected.intersection({"usage_history.summary", "usage_history.apps", "usage_history.hourly"}):
        return None
    result = {
        k: copy.deepcopy(device[k])
        for k in ("device", "source", "timezone", "sampled_at", "first_event_at", "received_at")
        if k in device
    }
    if "device_label" in selected and "device_label" in device:
        result["device_label"] = device["device_label"]
    result["days"] = []
    for day in device.get("days", []):
        row = {k: day[k] for k in ("date", "known_ms") if k in day}
        if "usage_history.summary" in selected:
            row.update({k: day[k] for k in ("screen_ms", "unlocked_ms", "unlocks") if k in day})
        if "usage_history.apps" in selected:
            row.update({k: copy.deepcopy(day[k]) for k in ("apps", "apps_truncated") if k in day})
        if "usage_history.hourly" in selected:
            row["hourly_screen_ms"] = copy.deepcopy(day.get("hourly_screen_ms", []))
        result["days"].append(row)
    return result


configure()
