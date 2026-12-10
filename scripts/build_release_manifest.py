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


def build_manifest(
    *,
    version: str,
    repo: str,
    installer: Path,
    published_at: str | None = None,
) -> dict:
    tag = f"v{version.lstrip('v')}"
    clean_version = version.lstrip("v")
    ts = published_at or datetime.now(timezone.utc).strftime("%Y-%m-%dT%H:%M:%SZ")
    return {
        "version": clean_version,
        "published_at": ts,
        "windows": {
            "x64": {
                "url": f"https://github.com/{repo}/releases/download/{tag}/{installer.name}",
                "sha256": sha256_file(installer),
            }
        },
    }


def main() -> int:
    parser = argparse.ArgumentParser(description="Build latest.json release manifest")
    parser.add_argument("--version", required=True, help="Release version without v prefix")
    parser.add_argument("--repo", default="newcovid/state-of-me", help="GitHub owner/repo")
    parser.add_argument("--installer", required=True, type=Path, help="Path to Windows installer .exe")
    parser.add_argument("--out", required=True, type=Path, help="Output latest.json path")
    parser.add_argument("--published-at", default=None, help="ISO-8601 UTC timestamp")
    args = parser.parse_args()

    manifest = build_manifest(
        version=args.version,
        repo=args.repo,
        installer=args.installer,
        published_at=args.published_at,
    )
    args.out.parent.mkdir(parents=True, exist_ok=True)
    args.out.write_text(
        json.dumps(manifest, indent=2, ensure_ascii=False) + "\n",
        encoding="utf-8",
    )
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
