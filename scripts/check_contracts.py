"""Validate spec/catalog.json, design tokens, spec/openapi.json, and generated contract parity."""
from __future__ import annotations

import json
import sys
from pathlib import Path
from typing import get_args

ROOT = Path(__file__).resolve().parent.parent
if str(ROOT) not in sys.path:
    sys.path.insert(0, str(ROOT))

from scripts import sync_contracts  # noqa: E402
from server import app as server_app  # noqa: E402
from server import scopes as server_scopes  # noqa: E402


def fail(message: str) -> None:
    print(f"[ERROR] {message}", file=sys.stderr)


def collect_event_field_keys() -> set[str]:
    keys: set[str] = set()
    for name, field in server_app.Event.model_fields.items():
        if name in {"seq", "observed_at", "hidden"}:
            continue
        nested = next((arg for arg in get_args(field.annotation) if hasattr(arg, "model_fields")), None)
        if nested is None:
            keys.add(name)
        else:
            for sub_name in nested.model_fields:
                keys.add(f"{name}.{sub_name}")
    return keys


def validate_catalog(catalog: dict) -> list[str]:
    errors: list[str] = []
    if catalog.get("schema_version") != 1:
        errors.append(f"catalog.schema_version must be 1, got {catalog.get('schema_version')!r}")

    groups = catalog.get("groups")
    if not isinstance(groups, list) or not groups:
        errors.append("catalog.groups must be a non-empty list")
        return errors

    group_ids: set[str] = set()
    for g in groups:
        gid = g.get("id")
        if not gid or not isinstance(gid, str):
            errors.append(f"Invalid group id: {g!r}")
            continue
        if gid in group_ids:
            errors.append(f"Duplicate group id: {gid}")
        group_ids.add(gid)
        if not g.get("label") or not isinstance(g.get("order"), int):
            errors.append(f"Group {gid} missing label or integer order")

    fields = catalog.get("fields")
    if not isinstance(fields, list) or not fields:
        errors.append("catalog.fields must be a non-empty list")
        return errors

    seen_keys: set[str] = set()
    scope_eligible_keys: set[str] = set()
    display_only_leaves: set[str] = set()

    required_keys = (
        "key",
        "group",
        "label",
        "description",
        "unit",
        "format",
        "privacy_tier",
        "platforms",
        "scope_eligible",
    )
    for f in fields:
        for req in required_keys:
            if req not in f:
                errors.append(f"Field {f.get('key', '?')} missing required key {req!r}")
        key = f.get("key")
        if not key or not isinstance(key, str):
            errors.append(f"Invalid field key: {f!r}")
            continue
        if key in seen_keys:
            errors.append(f"Duplicate field key: {key}")
        seen_keys.add(key)
        if f.get("group") not in group_ids:
            errors.append(f"Field {key} references unknown group {f.get('group')!r}")
        platforms = f.get("platforms")
        if not isinstance(platforms, list) or not platforms or not set(platforms).issubset({"android", "windows"}):
            errors.append(f"Field {key} has invalid platforms: {platforms!r}")
        if not isinstance(f.get("scope_eligible"), bool):
            errors.append(f"Field {key} scope_eligible must be bool")
        elif f["scope_eligible"]:
            scope_eligible_keys.add(key)
        else:
            display_only_leaves.add(key.rsplit(".", 1)[-1])

    # Event Pydantic fields coverage
    event_keys = collect_event_field_keys()
    missing_event = sorted(event_keys - seen_keys)
    if missing_event:
        errors.append(f"Event model fields missing from catalog.json: {missing_event}")

    # server.scopes.KEYS coverage
    missing_scopes = sorted(server_scopes.KEYS - scope_eligible_keys)
    if missing_scopes:
        errors.append(f"server.scopes.KEYS missing from catalog scope_eligible fields: {missing_scopes}")

    extra_scopes = scope_eligible_keys - server_scopes.KEYS
    allowed_pre_m1b = set() if "metrics" in server_app.UsageSummary.model_fields else {"usage_summary.metrics"}
    unexpected_extra = sorted(extra_scopes - allowed_pre_m1b)
    if unexpected_extra:
        errors.append(f"catalog scope_eligible fields not in server.scopes.KEYS: {unexpected_extra}")

    # Required display-only entries
    required_display_leaves = {
        "playing",
        "playback_status",
        "position_known",
        "expires_at",
        "date",
        "known_ms",
        "screen_ms",
        "unlocked_ms",
        "unlocks",
        "apps",
        "hourly_screen_ms",
        "package",
        "foreground_ms",
        "sessions",
        "launches",
        "received_at",
        "timezone",
        "first_event_at",
        "apps_truncated",
    }
    missing_display = sorted(required_display_leaves - display_only_leaves)
    if missing_display:
        errors.append(f"Missing required display-only metadata entries: {missing_display}")

    return errors


def validate_tokens(web_slate: dict, flclash: dict) -> list[str]:
    errors: list[str] = []
    required_slate = {
        "bg",
        "surface",
        "surface_subtle",
        "primary",
        "fg",
        "fg_muted",
        "border",
        "border_subtle",
        "input_border",
        "progress_track",
    }
    for mode in ("light", "dark"):
        section = web_slate.get(mode, {})
        missing = sorted(required_slate - set(section))
        if missing:
            errors.append(f"web-slate.json {mode} missing tokens: {missing}")

    modes = flclash.get("modes", {})
    for mode in ("light", "dark", "pure_black"):
        if mode not in modes:
            errors.append(f"flclash.json missing mode {mode!r}")
    if modes.get("pure_black", {}).get("bg") != "#000000":
        errors.append("flclash.json pure_black.bg must be #000000")

    for seed in ("indigo_slate", "teal_mint", "violet_bloom", "amber_warm"):
        if seed not in flclash.get("seeds", {}):
            errors.append(f"flclash.json missing seed {seed!r}")

    geom = flclash.get("geometry", {})
    for key, expected in (
        ("card_radius", 18),
        ("hero_radius", 20),
        ("chip_radius", 999),
        ("border_width", 1),
        ("bento_gap", 12),
    ):
        if geom.get(key) != expected:
            errors.append(f"flclash.json geometry.{key} expected {expected}, got {geom.get(key)!r}")
    return errors


def validate_openapi() -> list[str]:
    openapi_path = ROOT / "spec" / "openapi.json"
    if not openapi_path.exists():
        return ["spec/openapi.json does not exist"]
    expected = json.dumps(server_app.app.openapi(), indent=2, sort_keys=True, ensure_ascii=False) + "\n"
    actual = openapi_path.read_text(encoding="utf-8")
    if actual != expected:
        return ["spec/openapi.json is out of sync with server.app:app.openapi()"]
    return []


def main() -> int:
    _, catalog, web_slate, flclash = sync_contracts.load_inputs()
    errors: list[str] = []
    errors.extend(validate_catalog(catalog))
    errors.extend(validate_tokens(web_slate, flclash))
    errors.extend(validate_openapi())

    for err in errors:
        fail(err)

    sync_status = sync_contracts.main(["--check"])
    if errors or sync_status != 0:
        return 1
    print(f"Contract check passed ({len(catalog['fields'])} catalog fields, OpenAPI & generated files in sync).")
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
