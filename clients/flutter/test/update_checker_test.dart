import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:state_of_me/services/update_checker.dart';

void main() {
  group('UpdateChecker', () {
    test('computes standard FIPS 180-4 SHA-256 digests', () {
      expect(
        UpdateChecker.sha256Hex(utf8.encode('')),
        'e3b0c44298fc1c149afbf4c8996fb92427ae41e4649b934ca495991b7852b855',
      );
      expect(
        UpdateChecker.sha256Hex(utf8.encode('abc')),
        'ba7816bf8f01cfea414140de5dae2223b00361a396177a9cb410ff61f20015ad',
      );
    });

    test('compares semver and enforces HTTPS URLs', () {
      expect(UpdateChecker.compareSemver('0.18.1', '0.18.0'), 1);
      expect(UpdateChecker.compareSemver('0.18.0', '0.18.0'), 0);
      expect(UpdateChecker.compareSemver('0.17.9', '0.18.0'), -1);
      expect(
        () => UpdateChecker.validateHttpsUrl('http://insecure.example/latest.json'),
        throwsFormatException,
      );
    });

    test('checks manifest and verifies downloaded SHA-256', () async {
      final installerBytes = utf8.encode('fake-installer-binary-payload');
      final digest = UpdateChecker.sha256Hex(installerBytes);

      final client = MockClient((req) async {
        if (req.url.path.endsWith('latest.json')) {
          return http.Response(
            jsonEncode({
              'version': '0.19.0',
              'published_at': '2026-12-15T00:00:00Z',
              'windows': {
                'x64': {
                  'url': 'https://updates.example.test/StateOfMe-Setup-v0.19.0-win-x64.exe',
                  'sha256': digest,
                },
              },
            }),
            200,
          );
        }
        return http.Response.bytes(installerBytes, 200);
      });

      final checker = UpdateChecker(client: client);
      addTearDown(checker.close);

      final result = await checker.check(
        feedUrl: 'https://updates.example.test/latest.json',
        currentVersion: '0.18.0',
      );
      expect(result.updateAvailable, isTrue);
      expect(result.manifest.version, '0.19.0');

      final tempDir = await Directory.systemTemp.createTemp('som_upd_');
      addTearDown(() => tempDir.delete(recursive: true));

      final downloaded = await checker.downloadAndVerify(
        result.manifest.windowsX64!,
        targetDir: tempDir,
      );
      expect(await downloaded.exists(), isTrue);

      await expectLater(
        checker.downloadAndVerify(
          UpdateArtifact(
            url: 'https://updates.example.test/StateOfMe-Setup-v0.19.0-win-x64.exe',
            sha256: '0' * 64,
          ),
          targetDir: tempDir,
        ),
        throwsStateError,
      );
    });
  });
}
