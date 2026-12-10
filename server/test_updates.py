"""Tests for authenticated self-hosted update manifest and binary downloads."""
from __future__ import annotations

import hashlib
import json
import os
import tempfile
import unittest
from pathlib import Path

from fastapi.testclient import TestClient

from server import app as server_app


class UpdatesRouteTests(unittest.TestCase):
    def setUp(self) -> None:
        self.tmp = tempfile.TemporaryDirectory()
        self.root = Path(self.tmp.name)
        self.db_path = self.root / "state.db"
        self.cfg_path = self.root / "config.json"
        self.rel_dir = self.root / "releases"
        self.rel_dir.mkdir(parents=True, exist_ok=True)

        self.cfg_path.write_text(
            json.dumps({"accounts": {"registration": True}}),
            encoding="utf-8",
        )
        self.orig_db = server_app.DB
        self.orig_cfg = server_app.CONFIG
        self.orig_rel_env = os.environ.get("SOM_RELEASES_DIR")
        server_app.DB = str(self.db_path)
        server_app.CONFIG = str(self.cfg_path)
        os.environ["SOM_RELEASES_DIR"] = str(self.rel_dir)

        self.client = TestClient(server_app.app)
        reg = self.client.post(
            "/v1/accounts/register",
            headers={"x-som-csrf": "1"},
            json={"name": "alice", "password": "super-secret-password", "client": "native"},
        )
        self.assertEqual(reg.status_code, 200, reg.text)
        self.account_token = reg.json()["access_token"]

        enroll = self.client.post(
            "/v1/accounts/devices/enroll",
            headers={"Authorization": f"Bearer {self.account_token}"},
            json={
                "enrollment_id": "enr_test_device_0001",
                "label": "Test PC",
                "platform": "windows",
            },
        )
        self.assertEqual(enroll.status_code, 200, enroll.text)
        self.device_token = enroll.json()["token"]

        self.exe_bytes = b"MZ-fake-windows-installer-payload" * 64
        self.apk_bytes = b"PK-fake-android-apk-payload" * 64
        (self.rel_dir / "StateOfMe-Setup-v0.19.0-win-x64.exe").write_bytes(self.exe_bytes)
        (self.rel_dir / "state-of-me-android-v0.19.0-arm64-v8a.apk").write_bytes(self.apk_bytes)
        (self.rel_dir / "latest.json").write_text(
            json.dumps(
                {
                    "version": "0.19.0",
                    "published_at": "2026-12-10T10:00:00Z",
                    "windows": {
                        "x64": {
                            "filename": "StateOfMe-Setup-v0.19.0-win-x64.exe",
                            "sha256": hashlib.sha256(self.exe_bytes).hexdigest(),
                        }
                    },
                    "android": {
                        "arm64-v8a": {
                            "filename": "state-of-me-android-v0.19.0-arm64-v8a.apk",
                            "sha256": hashlib.sha256(self.apk_bytes).hexdigest(),
                        }
                    },
                }
            ),
            encoding="utf-8",
        )

    def tearDown(self) -> None:
        server_app.DB = self.orig_db
        server_app.CONFIG = self.orig_cfg
        if self.orig_rel_env is None:
            os.environ.pop("SOM_RELEASES_DIR", None)
        else:
            os.environ["SOM_RELEASES_DIR"] = self.orig_rel_env
        self.tmp.cleanup()

    def test_requires_authentication(self) -> None:
        r1 = self.client.get("/v1/updates/latest")
        self.assertEqual(r1.status_code, 401)
        r2 = self.client.get("/v1/updates/download/StateOfMe-Setup-v0.19.0-win-x64.exe")
        self.assertEqual(r2.status_code, 401)

    def test_account_and_device_tokens_can_fetch_manifest_and_download(self) -> None:
        for token in (self.account_token, self.device_token):
            headers = {"Authorization": f"Bearer {token}"}
            manifest_resp = self.client.get("/v1/updates/latest", headers=headers)
            self.assertEqual(manifest_resp.status_code, 200, manifest_resp.text)
            body = manifest_resp.json()
            self.assertEqual(body["version"], "0.19.0")
            self.assertTrue(body["hosted"])
            self.assertEqual(
                body["windows"]["x64"]["path"],
                "/v1/updates/download/StateOfMe-Setup-v0.19.0-win-x64.exe",
            )
            self.assertEqual(body["windows"]["x64"]["size"], len(self.exe_bytes))
            self.assertEqual(
                body["android"]["arm64-v8a"]["path"],
                "/v1/updates/download/state-of-me-android-v0.19.0-arm64-v8a.apk",
            )

            win_dl = self.client.get(body["windows"]["x64"]["path"], headers=headers)
            self.assertEqual(win_dl.status_code, 200)
            self.assertEqual(win_dl.content, self.exe_bytes)

            apk_dl = self.client.get(body["android"]["arm64-v8a"]["path"], headers=headers)
            self.assertEqual(apk_dl.status_code, 200)
            self.assertEqual(apk_dl.content, self.apk_bytes)
            self.assertEqual(
                apk_dl.headers["content-type"],
                "application/vnd.android.package-archive",
            )

    def test_rejects_traversal_and_invalid_extensions(self) -> None:
        headers = {"Authorization": f"Bearer {self.account_token}"}
        for bad in ("latest.json", "secret.txt", "..\\state.db"):
            resp = self.client.get(f"/v1/updates/download/{bad}", headers=headers)
            self.assertIn(resp.status_code, (400, 404))

    def test_info_reports_hosted_updates_flag(self) -> None:
        info = self.client.get("/v1/accounts/info").json()
        self.assertTrue(info["hosted_updates"])
        (self.rel_dir / "latest.json").unlink()
        info2 = self.client.get("/v1/accounts/info").json()
        self.assertFalse(info2["hosted_updates"])


if __name__ == "__main__":
    unittest.main()
