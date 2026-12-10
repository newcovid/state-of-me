import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:http/http.dart' as http;

import '../bridge/collector_bridge.dart';
import '../generated/contracts.dart';

class UpdateArtifact {
  const UpdateArtifact({
    this.url = '',
    this.path = '',
    this.filename = '',
    required this.sha256,
    this.size,
  });

  final String url;
  final String path;
  final String filename;
  final String sha256;
  final int? size;

  String suggestedFilename({required String fallback}) {
    if (filename.isNotEmpty) return filename;
    if (path.isNotEmpty) {
      final seg = Uri.tryParse(path)?.pathSegments.lastOrNull ?? '';
      if (seg.isNotEmpty) return seg;
    }
    if (url.isNotEmpty) {
      final seg = Uri.tryParse(url)?.pathSegments.lastOrNull ?? '';
      if (seg.isNotEmpty) return seg;
    }
    return fallback;
  }
}

class UpdateManifest {
  const UpdateManifest({
    required this.version,
    required this.publishedAt,
    this.hosted = false,
    this.notes = '',
    this.windowsX64,
    this.androidApks = const {},
  });

  final String version;
  final String publishedAt;
  final bool hosted;
  final String notes;
  final UpdateArtifact? windowsX64;
  final Map<String, UpdateArtifact> androidApks;

  bool isNewerThan(String currentVersion) =>
      UpdateChecker.compareSemver(version, currentVersion) > 0;

  UpdateArtifact? selectAndroidArtifact(List<String> deviceAbis) {
    for (final abi in deviceAbis) {
      final match = androidApks[abi];
      if (match != null) return match;
    }
    return androidApks['universal'] ??
        androidApks['arm64-v8a'] ??
        androidApks['armeabi-v7a'];
  }
}

class UpdateCheckResult {
  const UpdateCheckResult({
    required this.currentVersion,
    required this.manifest,
    required this.updateAvailable,
    required this.feedUri,
    this.authenticatedServer = false,
  });

  final String currentVersion;
  final UpdateManifest manifest;
  final bool updateAvailable;
  final Uri feedUri;
  final bool authenticatedServer;
}

/// Streaming FIPS 180-4 SHA-256 accumulator so large installers verify in constant RAM.
class _Sha256Accumulator {
  static const List<int> _k = <int>[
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

  final List<int> _h = <int>[
    0x6a09e667, 0xbb67ae85, 0x3c6ef372, 0xa54ff53a,
    0x510e527f, 0x9b05688c, 0x1f83d9ab, 0x5be0cd19,
  ];
  final Uint8List _block = Uint8List(64);
  final List<int> _w = List<int>.filled(64, 0);
  int _blockLen = 0;
  int _totalBytes = 0;

  static int _rotr(int x, int n) =>
      ((x & 0xffffffff) >>> n) | ((x << (32 - n)) & 0xffffffff);

  void add(List<int> data) {
    var offset = 0;
    final len = data.length;
    _totalBytes += len;
    if (_blockLen > 0) {
      final need = 64 - _blockLen;
      final take = len < need ? len : need;
      _block.setRange(_blockLen, _blockLen + take, data, 0);
      _blockLen += take;
      offset += take;
      if (_blockLen == 64) {
        _compress(_block, 0);
        _blockLen = 0;
      }
    }
    while (offset + 64 <= len) {
      if (data is Uint8List) {
        _compress(data, offset);
      } else {
        _block.setRange(0, 64, data, offset);
        _compress(_block, 0);
      }
      offset += 64;
    }
    if (offset < len) {
      final rem = len - offset;
      _block.setRange(0, rem, data, offset);
      _blockLen = rem;
    }
  }

  void _compress(Uint8List buf, int offset) {
    final bd = ByteData.sublistView(buf, offset, offset + 64);
    for (var i = 0; i < 16; i++) {
      _w[i] = bd.getUint32(i * 4, Endian.big);
    }
    for (var i = 16; i < 64; i++) {
      final s0 =
          _rotr(_w[i - 15], 7) ^ _rotr(_w[i - 15], 18) ^ (_w[i - 15] >>> 3);
      final s1 =
          _rotr(_w[i - 2], 17) ^ _rotr(_w[i - 2], 19) ^ (_w[i - 2] >>> 10);
      _w[i] = (_w[i - 16] + s0 + _w[i - 7] + s1) & 0xffffffff;
    }
    var a = _h[0], b = _h[1], c = _h[2], d = _h[3];
    var e = _h[4], f = _h[5], g = _h[6], hh = _h[7];
    for (var i = 0; i < 64; i++) {
      final s1 = _rotr(e, 6) ^ _rotr(e, 11) ^ _rotr(e, 25);
      final ch = (e & f) ^ ((~e & 0xffffffff) & g);
      final temp1 = (hh + s1 + ch + _k[i] + _w[i]) & 0xffffffff;
      final s0 = _rotr(a, 2) ^ _rotr(a, 13) ^ _rotr(a, 22);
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
    _h[0] = (_h[0] + a) & 0xffffffff;
    _h[1] = (_h[1] + b) & 0xffffffff;
    _h[2] = (_h[2] + c) & 0xffffffff;
    _h[3] = (_h[3] + d) & 0xffffffff;
    _h[4] = (_h[4] + e) & 0xffffffff;
    _h[5] = (_h[5] + f) & 0xffffffff;
    _h[6] = (_h[6] + g) & 0xffffffff;
    _h[7] = (_h[7] + hh) & 0xffffffff;
  }

  String digestHex() {
    final bitLen = _totalBytes * 8;
    _block[_blockLen++] = 0x80;
    if (_blockLen > 56) {
      _block.fillRange(_blockLen, 64, 0);
      _compress(_block, 0);
      _blockLen = 0;
    }
    _block.fillRange(_blockLen, 56, 0);
    final bd = ByteData.sublistView(_block);
    bd.setUint64(56, bitLen, Endian.big);
    _compress(_block, 0);
    return _h.map((v) => v.toRadixString(16).padLeft(8, '0')).join();
  }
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

  static String serverFeedUrl(String endpoint) {
    final trimmed = endpoint.trim().replaceFirst(RegExp(r'/+$'), '');
    if (trimmed.isEmpty) return '';
    return '$trimmed/v1/updates/latest';
  }

  static bool isSameHttpsOrigin(Uri target, String? allowedEndpoint) {
    if (allowedEndpoint == null || allowedEndpoint.trim().isEmpty) return false;
    final allowed = Uri.tryParse(allowedEndpoint.trim());
    if (allowed == null || allowed.scheme != 'https' || target.scheme != 'https') {
      return false;
    }
    final targetPort = target.hasPort ? target.port : 443;
    final allowedPort = allowed.hasPort ? allowed.port : 443;
    return target.host.toLowerCase() == allowed.host.toLowerCase() &&
        targetPort == allowedPort;
  }

  static Map<String, String> buildHeaders(
    Uri targetUri, {
    String? authToken,
    String? allowedAuthEndpoint,
    String accept = 'application/json',
  }) {
    final headers = <String, String>{'Accept': accept};
    if (authToken != null &&
        authToken.trim().isNotEmpty &&
        isSameHttpsOrigin(targetUri, allowedAuthEndpoint)) {
      headers['Authorization'] = 'Bearer ${authToken.trim()}';
    }
    return headers;
  }

  static Uri resolveArtifactUri(
    UpdateArtifact artifact, {
    Uri? feedUri,
    String? serverEndpoint,
  }) {
    if (artifact.path.isNotEmpty) {
      if (!artifact.path.startsWith('/v1/updates/download/') ||
          artifact.path.contains('..')) {
        throw const FormatException('更新包下载路径不受信任');
      }
      final baseRaw = serverEndpoint?.trim().replaceFirst(RegExp(r'/+$'), '') ?? '';
      if (baseRaw.isNotEmpty) {
        return validateHttpsUrl('$baseRaw${artifact.path}');
      }
      if (feedUri != null) {
        final feedStr = feedUri.toString();
        final idx = feedStr.indexOf('/v1/updates/latest');
        if (idx > 0) {
          return validateHttpsUrl('${feedStr.substring(0, idx)}${artifact.path}');
        }
        return validateHttpsUrl(feedUri.resolve(artifact.path).toString());
      }
    }
    return validateHttpsUrl(artifact.url);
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
    final acc = _Sha256Accumulator()..add(input);
    return acc.digestHex();
  }

  static UpdateArtifact? _parseArtifact(Object? raw) {
    if (raw is! Map) return null;
    final url = (raw['url'] as String? ?? '').trim();
    final path = (raw['path'] as String? ?? '').trim();
    final filename = (raw['filename'] as String? ?? '').trim();
    final sha = (raw['sha256'] as String? ?? '').trim().toLowerCase();
    final sizeRaw = raw['size'];
    final size = sizeRaw is num ? sizeRaw.toInt() : null;
    if (url.isEmpty && path.isEmpty) return null;
    if (url.isNotEmpty) {
      validateHttpsUrl(url);
    }
    if (path.isNotEmpty &&
        (!path.startsWith('/v1/updates/download/') || path.contains('..'))) {
      throw const FormatException('更新清单包含非法下载路径');
    }
    if (!RegExp(r'^[0-9a-f]{64}$').hasMatch(sha)) {
      throw const FormatException('更新清单缺少有效的 SHA-256 校验值');
    }
    return UpdateArtifact(
      url: url,
      path: path,
      filename: filename,
      sha256: sha,
      size: size,
    );
  }

  Future<UpdateCheckResult> check({
    String feedUrl = defaultLatestUrl,
    String currentVersion = appVersion,
    String? authToken,
    String? allowedAuthEndpoint,
  }) async {
    final uri = validateHttpsUrl(feedUrl);
    final headers = buildHeaders(
      uri,
      authToken: authToken,
      allowedAuthEndpoint: allowedAuthEndpoint,
    );
    final response = await _client
        .get(uri, headers: headers)
        .timeout(const Duration(seconds: 15));
    if (response.statusCode == 401) {
      throw HttpException('服务器鉴权失败，请先在设置页登录账号或连接本机 (HTTP 401)', uri: uri);
    }
    if (response.statusCode == 404) {
      throw HttpException('服务器尚未托管更新清单或安装包 (HTTP 404)', uri: uri);
    }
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
    final hosted = decoded['hosted'] == true;
    final notes = decoded['notes'] as String? ?? '';

    UpdateArtifact? winX64;
    final windows = decoded['windows'];
    if (windows is Map) {
      winX64 = _parseArtifact(windows['x64']);
    }

    final androidApks = <String, UpdateArtifact>{};
    final android = decoded['android'];
    if (android is Map) {
      for (final entry in android.entries) {
        final key = entry.key.toString();
        final parsed = _parseArtifact(entry.value);
        if (parsed != null) {
          androidApks[key] = parsed;
        }
      }
    }

    final manifest = UpdateManifest(
      version: version,
      publishedAt: publishedAt,
      hosted: hosted,
      notes: notes,
      windowsX64: winX64,
      androidApks: androidApks,
    );
    return UpdateCheckResult(
      currentVersion: currentVersion,
      manifest: manifest,
      updateAvailable: manifest.isNewerThan(currentVersion),
      feedUri: uri,
      authenticatedServer: headers.containsKey('Authorization'),
    );
  }

  Future<File> downloadAndVerify(
    UpdateArtifact artifact, {
    Directory? targetDir,
    Uri? feedUri,
    String? serverEndpoint,
    String? authToken,
    void Function(int receivedBytes, int? totalBytes)? onProgress,
  }) async {
    final uri = resolveArtifactUri(
      artifact,
      feedUri: feedUri,
      serverEndpoint: serverEndpoint,
    );
    final headers = buildHeaders(
      uri,
      authToken: authToken,
      allowedAuthEndpoint: serverEndpoint,
      accept: '*/*',
    );

    final req = http.Request('GET', uri)..headers.addAll(headers);
    final streamed = await _client.send(req).timeout(const Duration(minutes: 5));
    if (streamed.statusCode == 401) {
      throw HttpException('下载安装包鉴权失败 (HTTP 401)', uri: uri);
    }
    if (streamed.statusCode != 200) {
      throw HttpException('下载安装包失败 (HTTP ${streamed.statusCode})', uri: uri);
    }

    final dir = targetDir ?? Directory.systemTemp;
    if (!dir.existsSync()) {
      await dir.create(recursive: true);
    }
    final fallbackName =
        artifact.suggestedFilename(fallback: 'StateOfMe-Setup-update.exe');
    final safeName =
        RegExp(r'^[A-Za-z0-9._-]{1,128}\.(?:exe|apk)$').hasMatch(fallbackName)
            ? fallbackName
            : (uri.pathSegments.lastOrNull?.endsWith('.apk') == true
                ? 'state-of-me-update.apk'
                : 'StateOfMe-Setup-update.exe');
    final outFile = File('${dir.path}${Platform.pathSeparator}$safeName');
    final partFile = File('${outFile.path}.part');
    final sink = partFile.openWrite();
    final hasher = _Sha256Accumulator();
    final total = streamed.contentLength ?? artifact.size;
    var received = 0;

    try {
      await for (final chunk in streamed.stream) {
        sink.add(chunk);
        hasher.add(chunk);
        received += chunk.length;
        onProgress?.call(received, total);
      }
      await sink.flush();
      await sink.close();
    } catch (_) {
      await sink.close();
      if (partFile.existsSync()) {
        await partFile.delete();
      }
      rethrow;
    }

    final actualSha = hasher.digestHex();
    if (actualSha != artifact.sha256.toLowerCase()) {
      if (partFile.existsSync()) {
        await partFile.delete();
      }
      throw StateError(
        '安装包 SHA-256 校验失败: 期望 ${artifact.sha256}, 实际 $actualSha',
      );
    }
    if (outFile.existsSync()) {
      await outFile.delete();
    }
    return partFile.rename(outFile.path);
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

  Future<ApkInstallResult> installAndroidUpdate(
    File apkFile,
    CollectorBridge bridge,
  ) {
    return bridge.installAndroidApk(apkFile.path);
  }

  void close() => _client.close();
}
