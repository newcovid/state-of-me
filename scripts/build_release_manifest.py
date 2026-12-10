"""Generate auto-update latest.json manifest for State of Me releases."""
from __future__ import annotations

import argparse
import hashlib
import json
from datetime import datetime, timezone
from pathlib import Path


def sha256_file(path: Path) -> str:
    digest = hashlib.sha256()
    with path.open("rb") as fh:
        for chunk in iter(lambda: fh.read(65536), b""):
            digest.update(chunk)
    return digest.hexdigest()


def _artifact_entry(
    path: Path,
    *,
    tag: str,
    repo: str,
    hosted_only: bool = False,
) -> dict[str, object]:
    entry: dict[str, object] = {
        "filename": path.name,
        "size": path.stat().st_size,
        "sha256": sha256_file(path),
    }
    if hosted_only:
        entry["path"] = f"/v1/updates/download/{path.name}"
    else:
        entry["url"] = f"https://github.com/{repo}/releases/download/{tag}/{path.name}"
    return entry


def build_manifest(
    *,
    version: str,
    repo: str,
    installer: Path | None = None,
    android_arm64: Path | None = None,
    android_armeabi_v7a: Path | None = None,
    android_universal: Path | None = None,
    hosted_only: bool = False,
    published_at: str | None = None,
    notes: str | None = None,
) -> dict:
    clean_version = version.lstrip("v")
    tag = f"v{clean_version}"
    ts = published_at or datetime.now(timezone.utc).strftime("%Y-%m-%dT%H:%M:%SZ")
    manifest: dict[str, object] = {
        "version": clean_version,
        "published_at": ts,
    }
    if notes and notes.strip():
        manifest["notes"] = notes.strip()
    if installer is not None:
        manifest["windows"] = {
            "x64": _artifact_entry(
                installer, tag=tag, repo=repo, hosted_only=hosted_only
            ),
        }
    android: dict[str, object] = {}
    if android_arm64 is not None:
        android["arm64-v8a"] = _artifact_entry(
            android_arm64, tag=tag, repo=repo, hosted_only=hosted_only
        )
    if android_armeabi_v7a is not None:
        android["armeabi-v7a"] = _artifact_entry(
            android_armeabi_v7a, tag=tag, repo=repo, hosted_only=hosted_only
        )
    if android_universal is not None:
        android["universal"] = _artifact_entry(
            android_universal, tag=tag, repo=repo, hosted_only=hosted_only
        )
    if android:
        manifest["android"] = android
    return manifest


def main() -> int:
    parser = argparse.ArgumentParser(description="Build latest.json release manifest")
    parser.add_argument("--version", required=True, help="Release version without v prefix")
    parser.add_argument("--repo", default="newcovid/state-of-me", help="GitHub owner/repo")
    parser.add_argument("--installer", default=None, type=Path, help="Path to Windows installer .exe")
    parser.add_argument("--android-arm64", default=None, type=Path, help="Path to Android arm64-v8a .apk")
    parser.add_argument("--android-armeabi-v7a", default=None, type=Path, help="Path to Android armeabi-v7a .apk")
    parser.add_argument("--android-universal", default=None, type=Path, help="Path to universal Android .apk")
    parser.add_argument("--hosted-only", action="store_true", help="Emit self-hosted /v1/updates/download paths instead of GitHub URLs")
    parser.add_argument("--notes", default=None, help="Optional release summary notes")
    parser.add_argument("--out", required=True, type=Path, help="Output latest.json path")
    parser.add_argument("--published-at", default=None, help="ISO-8601 UTC timestamp")
    args = parser.parse_args()

    manifest = build_manifest(
        version=args.version,
        repo=args.repo,
        installer=args.installer,
        android_arm64=args.android_arm64,
        android_armeabi_v7a=args.android_armeabi_v7a,
        android_universal=args.android_universal,
        hosted_only=args.hosted_only,
        published_at=args.published_at,
        notes=args.notes,
    )
    args.out.parent.mkdir(parents=True, exist_ok=True)
    args.out.write_text(
        json.dumps(manifest, indent=2, ensure_ascii=False) + "\n",
        encoding="utf-8",
    )
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
