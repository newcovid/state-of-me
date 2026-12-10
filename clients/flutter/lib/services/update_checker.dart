import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:http/http.dart' as http;

import '../bridge/collector_bridge.dart';
import '../generated/contracts.dart';

class UpdateArtifact {
  const UpdateArtifact({
    required this.url,
    required this.sha256,
  });

  final String url;
  final String sha256;
}

class UpdateManifest {
  const UpdateManifest({
    required this.version,
    required this.publishedAt,
    this.windowsX64,
  });

  final String version;
  final String publishedAt;
  final UpdateArtifact? windowsX64;

  bool isNewerThan(String currentVersion) =>
      UpdateChecker.compareSemver(version, currentVersion) > 0;
}

class UpdateCheckResult {
  const UpdateCheckResult({
    required this.currentVersion,
    required this.manifest,
    required this.updateAvailable,
  });

  final String currentVersion;
  final UpdateManifest manifest;
  final bool updateAvailable;
}

class UpdateChecker {
  UpdateChecker({http.Client? client}) : _client = client ?? http.Client();

  static const String defaultLatestUrl =
      'https://github.com/newcovid/state-of-me/releases/latest/download/latest.json';

  final http.Client _client;

  static Uri validateHttpsUrl(String raw) {
    final uri = Uri.tryParse(raw.trim());
    if (uri == null ||
        uri.scheme != 'https' ||
        uri.host.isEmpty ||
        uri.userInfo.isNotEmpty) {
      throw const FormatException('更新地址必须是安全的 HTTPS 链接，且不能包含账号凭据。');
    }
    return uri;
  }

  static List<int> parseSemver(String raw) {
    final clean = raw.trim().replaceFirst(RegExp(r'^[vV]'), '').split('+').first;
    final core = clean.split('-').first;
    final parts = core.split('.');
    if (parts.length < 3) {
      throw FormatException('无效版本号: $raw');
    }
    return [
      int.parse(parts[0]),
      int.parse(parts[1]),
      int.parse(parts[2]),
    ];
  }

  static int compareSemver(String a, String b) {
    final pa = parseSemver(a);
    final pb = parseSemver(b);
    for (var i = 0; i < 3; i++) {
      if (pa[i] != pb[i]) return pa[i].compareTo(pb[i]);
    }
    return 0;
  }

  /// Pure Dart FIPS 180-4 SHA-256 hex digest.
  static String sha256Hex(List<int> input) {
    const k = <int>[
      0x428a2f98, 0x71374491, 0xb5c0fbcf, 0xe9b5dba5, 0x3956c25b, 0x59f111f1,
      0x923f82a4, 0xab1c5ed5, 0xd807aa98, 0x12835b01, 0x243185be, 0x550c7dc3,
      0x72be5d74, 0x80deb1fe, 0x9bdc06a7, 0xc19bf174, 0xe49b69c1, 0xefbe4786,
      0x0fc19dc6, 0x240ca1cc, 0x2de92c6f, 0x4a7484aa, 0x5cb0a9dc, 0x76f988da,
      0x983e5152, 0xa831c66d, 0xb00327c8, 0xbf597fc7, 0xc6e00bf3, 0xd5a79147,
      0x06ca6351, 0x14292967, 0x27b70a85, 0x2e1b2138, 0x4d2c6dfc, 0x53380d13,
      0x650a7354, 0x766a0abb, 0x81c2c92e, 0x92722c85, 0xa2bfe8a1, 0xa81a664b,
      0xc24b8b70, 0xc76c51a3, 0xd192e819, 0xd6990624, 0xf40e3585, 0x106aa070,
      0x19a4c116, 0x1e376c08, 0x2748774c, 0x34b0bcb5, 0x391c0cb3, 0x4ed8aa4a,
      0x5b9cca4f, 0x682e6ff3, 0x748f82ee, 0x78a5636f, 0x84c87814, 0x8cc70208,
      0x90befffa, 0xa4506ceb, 0xbef9a3f7, 0xc67178f2,
    ];
    final h = <int>[
      0x6a09e667, 0xbb67ae85, 0x3c6ef372, 0xa54ff53a,
      0x510e527f, 0x9b05688c, 0x1f83d9ab, 0x5be0cd19,
    ];

    final bitLen = input.length * 8;
    final padLen = ((input.length + 8) ~/ 64 + 1) * 64;
    final padded = Uint8List(padLen)..setAll(0, input);
    padded[input.length] = 0x80;
    final bd = ByteData.sublistView(padded);
    bd.setUint64(padLen - 8, bitLen, Endian.big);

    int rotr(int x, int n) => ((x & 0xffffffff) >>> n) | ((x << (32 - n)) & 0xffffffff);

    final w = List<int>.filled(64, 0);
    for (var offset = 0; offset < padLen; offset += 64) {
      for (var i = 0; i < 16; i++) {
        w[i] = bd.getUint32(offset + i * 4, Endian.big);
      }
      for (var i = 16; i < 64; i++) {
        final s0 = rotr(w[i - 15], 7) ^ rotr(w[i - 15], 18) ^ (w[i - 15] >>> 3);
        final s1 = rotr(w[i - 2], 17) ^ rotr(w[i - 2], 19) ^ (w[i - 2] >>> 10);
        w[i] = (w[i - 16] + s0 + w[i - 7] + s1) & 0xffffffff;
      }

      var a = h[0], b = h[1], c = h[2], d = h[3];
      var e = h[4], f = h[5], g = h[6], hh = h[7];

      for (var i = 0; i < 64; i++) {
        final s1 = rotr(e, 6) ^ rotr(e, 11) ^ rotr(e, 25);
        final ch = (e & f) ^ ((~e & 0xffffffff) & g);
        final temp1 = (hh + s1 + ch + k[i] + w[i]) & 0xffffffff;
        final s0 = rotr(a, 2) ^ rotr(a, 13) ^ rotr(a, 22);
        final maj = (a & b) ^ (a & c) ^ (b & c);
        final temp2 = (s0 + maj) & 0xffffffff;

        hh = g;
        g = f;
        f = e;
        e = (d + temp1) & 0xffffffff;
        d = c;
        c = b;
        b = a;
        a = (temp1 + temp2) & 0xffffffff;
      }

      h[0] = (h[0] + a) & 0xffffffff;
      h[1] = (h[1] + b) & 0xffffffff;
      h[2] = (h[2] + c) & 0xffffffff;
      h[3] = (h[3] + d) & 0xffffffff;
      h[4] = (h[4] + e) & 0xffffffff;
      h[5] = (h[5] + f) & 0xffffffff;
      h[6] = (h[6] + g) & 0xffffffff;
      h[7] = (h[7] + hh) & 0xffffffff;
    }

    return h.map((v) => v.toRadixString(16).padLeft(8, '0')).join();
  }

  Future<UpdateCheckResult> check({
    String feedUrl = defaultLatestUrl,
    String currentVersion = appVersion,
  }) async {
    final uri = validateHttpsUrl(feedUrl);
    final response = await _client
        .get(uri, headers: const {'Accept': 'application/json'})
        .timeout(const Duration(seconds: 12));
    if (response.statusCode != 200) {
      throw HttpException(
        '获取更新信息失败 (HTTP ${response.statusCode})',
        uri: uri,
      );
    }
    final decoded = jsonDecode(response.body);
    if (decoded is! Map) {
      throw const FormatException('更新清单格式无效');
    }
    final version = decoded['version'] as String? ?? '';
    parseSemver(version);
    final publishedAt = decoded['published_at'] as String? ?? '';
    UpdateArtifact? winX64;
    final windows = decoded['windows'];
    if (windows is Map && windows['x64'] is Map) {
      final x64 = windows['x64'] as Map;
      final url = x64['url'] as String? ?? '';
      final sha = (x64['sha256'] as String? ?? '').toLowerCase();
      if (url.isNotEmpty) {
        validateHttpsUrl(url);
        if (!RegExp(r'^[0-9a-f]{64}$').hasMatch(sha)) {
          throw const FormatException('更新清单缺少有效的 SHA-256 校验值');
        }
        winX64 = UpdateArtifact(url: url, sha256: sha);
      }
    }
    final manifest = UpdateManifest(
      version: version,
      publishedAt: publishedAt,
      windowsX64: winX64,
    );
    return UpdateCheckResult(
      currentVersion: currentVersion,
      manifest: manifest,
      updateAvailable: manifest.isNewerThan(currentVersion),
    );
  }

  Future<File> downloadAndVerify(
    UpdateArtifact artifact, {
    Directory? targetDir,
  }) async {
    final uri = validateHttpsUrl(artifact.url);
    final resp = await _client.get(uri).timeout(const Duration(minutes: 2));
    if (resp.statusCode != 200) {
      throw HttpException('下载安装包失败 (HTTP ${resp.statusCode})', uri: uri);
    }
    final actualSha = sha256Hex(resp.bodyBytes);
    if (actualSha != artifact.sha256.toLowerCase()) {
      throw StateError(
        '安装包 SHA-256 校验失败: 期望 ${artifact.sha256}, 实际 $actualSha',
      );
    }
    final dir = targetDir ?? Directory.systemTemp;
    final fileName =
        uri.pathSegments.isNotEmpty && uri.pathSegments.last.endsWith('.exe')
            ? uri.pathSegments.last
            : 'StateOfMe-Setup-update.exe';
    final outFile = File('${dir.path}${Platform.pathSeparator}$fileName');
    await outFile.writeAsBytes(resp.bodyBytes, flush: true);
    return outFile;
  }

  Future<void> installWindowsUpdate(
    File installer,
    CollectorBridge bridge, {
    bool exitAfterLaunch = true,
    void Function(int code)? exitProcess,
  }) async {
    await bridge.shutdown(pause: false);
    await Process.start(
      installer.path,
      const ['/SILENT', '/RELAUNCH'],
      mode: ProcessStartMode.detached,
    );
    if (exitAfterLaunch) {
      (exitProcess ?? exit)(0);
    }
  }

  void close() => _client.close();
}
