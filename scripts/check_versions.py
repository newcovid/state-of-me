"""Verify VERSION matches every server, client, integration, and spec artifact."""
from __future__ import annotations

import json
import re
import sys
from pathlib import Path

ROOT = Path(__file__).resolve().parent.parent


def parse_version_code(version: str) -> int:
    match = re.fullmatch(r"(\d+)\.(\d+)\.(\d+)(?:[-+].*)?", version)
    if not match:
        raise ValueError(f"Unsupported VERSION format: {version!r}")
    major, minor, patch = (int(x) for x in match.groups())
    if major == 0 and minor <= 18 and patch == 0:
        return minor
    return major * 10000 + minor * 100 + patch


def check_regex(path: Path, pattern: str, expected: str, errors: list[str], label: str) -> None:
    if not path.exists():
        errors.append(f"Missing file for {label}: {path.relative_to(ROOT)}")
        return
    text = path.read_text(encoding="utf-8")
    match = re.search(pattern, text, re.MULTILINE)
    if not match:
        errors.append(f"{path.relative_to(ROOT)}: could not find {label} matching {pattern!r}")
        return
    actual = match.group(1)
    if actual != expected:
        errors.append(f"{path.relative_to(ROOT)} ({label}): expected {expected!r}, got {actual!r}")


def main() -> int:
    version = (ROOT / "VERSION").read_text(encoding="utf-8").strip()
    version_code = str(parse_version_code(version))
    errors: list[str] = []

    check_regex(
        ROOT / "server" / "app.py",
        r'FastAPI\([^)]*version="([^"]+)"',
        version,
        errors,
        "FastAPI version",
    )
    check_regex(
        ROOT / "server" / "app.py",
        r'"version":\s*"([^"]+)"',
        version,
        errors,
        "/health version",
    )
    check_regex(
        ROOT / "server" / "accounts.py",
        r"'version':\s*'([^']+)'",
        version,
        errors,
        "/v1/accounts/info version",
    )
    check_regex(
        ROOT / "clients" / "windows" / "StateOfMe.csproj",
        r"<Version>([^<]+)</Version>",
        version,
        errors,
        "Windows csproj Version",
    )
    check_regex(
        ROOT / "clients" / "windows" / "build.ps1",
        r"dist/windows-([0-9]+\.[0-9]+\.[0-9]+)",
        version,
        errors,
        "Windows build.ps1 output dir",
    )
    check_regex(
        ROOT / "clients" / "android" / "build.gradle.kts",
        r'versionName\s*=\s*"([^"]+)"',
        version,
        errors,
        "Android root versionName",
    )
    check_regex(
        ROOT / "clients" / "android" / "build.gradle.kts",
        r"versionCode\s*=\s*(\d+)",
        version_code,
        errors,
        "Android root versionCode",
    )
    check_regex(
        ROOT / "clients" / "android" / "build.ps1",
        r"state-of-me-([0-9]+\.[0-9]+\.[0-9]+)\.apk",
        version,
        errors,
        "Android build.ps1 apk name",
    )

    for subproject in ("collector", "app"):
        gradle_file = ROOT / "clients" / "android" / subproject / "build.gradle.kts"
        if gradle_file.exists():
            text = gradle_file.read_text(encoding="utf-8")
            if "versionName" in text:
                check_regex(gradle_file, r'versionName\s*=\s*"([^"]+)"', version, errors, f"Android {subproject} versionName")
            if "versionCode" in text:
                check_regex(gradle_file, r"versionCode\s*=\s*(\d+)", version_code, errors, f"Android {subproject} versionCode")

    check_regex(
        ROOT / "integrations" / "astrbot" / "metadata.yaml",
        r"^version:\s*v([^\s]+)",
        version,
        errors,
        "AstrBot metadata.yaml",
    )
    check_regex(
        ROOT / "integrations" / "astrbot" / "main.py",
        r'@register\([^)]*,\s*"([^"]+)"\)',
        version,
        errors,
        "AstrBot @register version",
    )
    check_regex(
        ROOT / "integrations" / "halo" / "embed.html",
        r"widget\.js\?v=([0-9]+\.[0-9]+\.[0-9]+)",
        version,
        errors,
        "Halo embed.html widget.js query",
    )
    check_regex(
        ROOT / "integrations" / "halo" / "README.md",
        r"widget\.js\?v=([0-9]+\.[0-9]+\.[0-9]+)",
        version,
        errors,
        "Halo README.md widget.js query",
    )

    pubspec = ROOT / "clients" / "flutter" / "pubspec.yaml"
    if pubspec.exists():
        check_regex(
            pubspec,
            r"^version:\s*([^\s]+)",
            f"{version}+{version_code}",
            errors,
            "Flutter pubspec.yaml version",
        )

    openapi_path = ROOT / "spec" / "openapi.json"
    if openapi_path.exists():
        openapi = json.loads(openapi_path.read_text(encoding="utf-8"))
        actual_openapi_ver = openapi.get("info", {}).get("version")
        if actual_openapi_ver != version:
            errors.append(
                f"spec/openapi.json (info.version): expected {version!r}, got {actual_openapi_ver!r}"
            )

    if errors:
        for err in errors:
            print(f"[VERSION MISMATCH] {err}", file=sys.stderr)
        return 1

    print(f"All versions match {version} (versionCode={version_code}).")
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
