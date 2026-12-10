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

    test('attaches Bearer token only for matching authenticated server origin and resolves hosted Android APK', () async {
      final apkBytes = utf8.encode('PK-fake-arm64-apk-content-for-streaming-hash' * 16);
      final apkDigest = UpdateChecker.sha256Hex(apkBytes);
      final seenAuth = <String, String?>{};

      final client = MockClient((req) async {
        seenAuth[req.url.toString()] = req.headers['Authorization'];
        if (req.url.toString() == 'https://mchaut.top/presence/v1/updates/latest') {
          if (req.headers['Authorization'] != 'Bearer som_account_secret_token_123456') {
            return http.Response('unauthorized', 401);
          }
          return http.Response(
            jsonEncode({
              'version': '0.19.0',
              'published_at': '2026-12-10T10:00:00Z',
              'hosted': true,
              'android': {
                'arm64-v8a': {
                  'filename': 'state-of-me-android-v0.19.0-arm64-v8a.apk',
                  'path': '/v1/updates/download/state-of-me-android-v0.19.0-arm64-v8a.apk',
                  'size': apkBytes.length,
                  'sha256': apkDigest,
                },
              },
            }),
            200,
          );
        }
        if (req.url.toString() ==
            'https://mchaut.top/presence/v1/updates/download/state-of-me-android-v0.19.0-arm64-v8a.apk') {
          if (req.headers['Authorization'] != 'Bearer som_account_secret_token_123456') {
            return http.Response('unauthorized', 401);
          }
          return http.Response.bytes(apkBytes, 200);
        }
        return http.Response(
          jsonEncode({'version': '0.19.0', 'published_at': '2026-12-10T10:00:00Z'}),
          200,
        );
      });

      final checker = UpdateChecker(client: client);
      addTearDown(checker.close);

      // Never leaks auth token to a third-party host like github.com
      await checker.check(
        feedUrl: UpdateChecker.defaultLatestUrl,
        currentVersion: '0.18.1',
        authToken: 'som_account_secret_token_123456',
        allowedAuthEndpoint: 'https://mchaut.top/presence',
      );
      expect(seenAuth[UpdateChecker.defaultLatestUrl], isNull);

      // Authenticated server check + streaming download + SHA-256 + progress
      final res = await checker.check(
        feedUrl: UpdateChecker.serverFeedUrl('https://mchaut.top/presence'),
        currentVersion: '0.18.1',
        authToken: 'som_account_secret_token_123456',
        allowedAuthEndpoint: 'https://mchaut.top/presence',
      );
      expect(res.updateAvailable, isTrue);
      expect(res.authenticatedServer, isTrue);
      final apkArtifact = res.manifest.selectAndroidArtifact(const ['arm64-v8a', 'armeabi-v7a']);
      expect(apkArtifact, isNotNull);

      final tmpDir = await Directory.systemTemp.createTemp('som_apk_upd_');
      addTearDown(() => tmpDir.delete(recursive: true));
      final progressEvents = <int>[];
      final apkFile = await checker.downloadAndVerify(
        apkArtifact!,
        targetDir: tmpDir,
        feedUri: res.feedUri,
        serverEndpoint: 'https://mchaut.top/presence',
        authToken: 'som_account_secret_token_123456',
        onProgress: (received, _) => progressEvents.add(received),
      );
      expect(apkFile.path.endsWith('state-of-me-android-v0.19.0-arm64-v8a.apk'), isTrue);
      expect(await apkFile.length(), apkBytes.length);
      expect(progressEvents.last, apkBytes.length);
    });
  });
}
