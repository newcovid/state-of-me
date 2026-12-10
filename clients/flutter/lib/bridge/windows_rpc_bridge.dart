import 'dart:async';
import 'dart:convert';
import 'dart:io';

import '../models/collector_state.dart';
import 'collector_bridge.dart';

class WindowsRpcBridge implements CollectorBridge {
  WindowsRpcBridge({
    this.executablePath,
    this.settingsDir,
  });

  final String? executablePath;
  final String? settingsDir;

  final StreamController<CollectorState> _stateController =
      StreamController<CollectorState>.broadcast();
  final Map<int, Completer<Object?>> _pending = <int, Completer<Object?>>{};

  Process? _process;
  StreamSubscription<String>? _stdoutSub;
  StreamSubscription<String>? _stderrSub;
  Future<void>? _startFuture;
  int _nextId = 1;
  bool _disposed = false;
  String? _recoveryCode;
  String _recoveryServer = '';
  String _recoveryAccount = '';

  @override
  bool get isDesktop => true;

  @override
  Stream<CollectorState> get stateStream => _stateController.stream;

  String resolveWorkerExecutable() {
    if (executablePath != null && executablePath!.isNotEmpty) {
      return executablePath!;
    }
    final exeDir = File(Platform.resolvedExecutable).parent.path;
    final candidates = <String>[
      '$exeDir${Platform.pathSeparator}StateOfMe.Worker.exe',
      '${Directory.current.path}${Platform.pathSeparator}clients${Platform.pathSeparator}windows-worker${Platform.pathSeparator}bin${Platform.pathSeparator}Release${Platform.pathSeparator}net8.0-windows10.0.19041.0${Platform.pathSeparator}win-x64${Platform.pathSeparator}publish${Platform.pathSeparator}StateOfMe.Worker.exe',
      '${Directory.current.path}${Platform.pathSeparator}clients${Platform.pathSeparator}windows-worker${Platform.pathSeparator}bin${Platform.pathSeparator}Release${Platform.pathSeparator}net8.0-windows10.0.19041.0${Platform.pathSeparator}StateOfMe.Worker.exe',
      '${Directory.current.path}${Platform.pathSeparator}clients${Platform.pathSeparator}windows-worker${Platform.pathSeparator}bin${Platform.pathSeparator}Debug${Platform.pathSeparator}net8.0-windows10.0.19041.0${Platform.pathSeparator}StateOfMe.Worker.exe',
      '${Directory.current.parent.path}${Platform.pathSeparator}windows-worker${Platform.pathSeparator}bin${Platform.pathSeparator}Release${Platform.pathSeparator}net8.0-windows10.0.19041.0${Platform.pathSeparator}StateOfMe.Worker.exe',
    ];
    for (final path in candidates) {
      if (File(path).existsSync()) {
        return path;
      }
    }
    throw const BridgeException(
      message: '未找到 StateOfMe.Worker.exe，请先构建 Windows 采集引擎。',
      code: 'worker_not_found',
    );
  }

  Future<void> _ensureStarted() {
    if (_disposed) {
      throw const BridgeException(message: 'Windows 采集桥接已关闭');
    }
    if (_process != null) {
      return Future<void>.value();
    }
    return _startFuture ??= _startProcess();
  }

  Future<void> _startProcess() async {
    try {
      final workerExe = resolveWorkerExecutable();
      final args = <String>[
        if (settingsDir != null && settingsDir!.isNotEmpty) ...[
          '--settings-dir',
          settingsDir!,
        ],
      ];
      final proc = await Process.start(
        workerExe,
        args,
        mode: ProcessStartMode.normal,
      );
      _process = proc;

      _stdoutSub = utf8.decoder
          .bind(proc.stdout)
          .transform(const LineSplitter())
          .listen(_handleStdoutLine, onError: (_) {}, onDone: _handleWorkerExit);

      _stderrSub = utf8.decoder
          .bind(proc.stderr)
          .transform(const LineSplitter())
          .listen((_) {});

      unawaited(
        proc.exitCode.then((_) {
          _handleWorkerExit();
        }),
      );
    } finally {
      _startFuture = null;
    }
  }

  void _handleStdoutLine(String line) {
    final trimmed = line.trim();
    if (trimmed.isEmpty) return;
    Object? decoded;
    try {
      decoded = jsonDecode(trimmed);
    } catch (_) {
      return;
    }
    if (decoded is! Map) return;
    final map = normalizeJsonMap(decoded);

    if (map['method'] == 'event.state_changed') {
      final params = map['params'];
      if (params is Map && !_stateController.isClosed) {
        _stateController.add(
          CollectorState.fromJson(normalizeJsonMap(params)),
        );
      }
      return;
    }

    final idRaw = map['id'];
    if (idRaw is! int) return;
    final completer = _pending.remove(idRaw);
    if (completer == null || completer.isCompleted) return;

    final err = map['error'];
    if (err is Map) {
      final errMap = normalizeJsonMap(err);
      final msg = errMap['message'] as String? ?? '操作失败';
      final data = errMap['data'] is Map ? normalizeJsonMap(errMap['data']) : null;
      final type = data?['type'] as String?;
      final codeNum = errMap['code'] as int?;
      final rawStatus = data?['status'];
      int? httpStatus = rawStatus is num ? rawStatus.toInt() : null;
      if (httpStatus == null) {
        if (msg.contains('409') ||
            msg.contains('其他地方更新') ||
            msg.contains('请先断开旧设备')) {
          httpStatus = 409;
        } else if (msg.contains('401') || msg.contains('登录已过期')) {
          httpStatus = 401;
        }
      }
      completer.completeError(
        BridgeException(
          message: msg,
          statusCode: httpStatus,
          code: httpStatus != null ? 'http_$httpStatus' : codeNum?.toString(),
          errorType: type,
        ),
      );
      return;
    }

    completer.complete(map['result']);
  }

  void _handleWorkerExit() {
    _process = null;
    final remaining = Map<int, Completer<Object?>>.from(_pending);
    _pending.clear();
    for (final entry in remaining.entries) {
      if (!entry.value.isCompleted) {
        entry.value.completeError(
          const BridgeException(
            message: 'Windows 采集进程已退出',
            code: 'worker_exited',
          ),
        );
      }
    }
  }

  Future<Object?> _call(
    String method, [
    Map<String, dynamic>? params,
    Duration timeout = const Duration(seconds: 20),
  ]) async {
    await _ensureStarted();
    final proc = _process;
    if (proc == null) {
      throw const BridgeException(message: 'Windows 采集进程未运行');
    }
    final id = _nextId++;
    final completer = Completer<Object?>();
    _pending[id] = completer;

    final payload = jsonEncode(<String, dynamic>{
      'jsonrpc': '2.0',
      'id': id,
      'method': method,
      'params': params ?? const <String, dynamic>{},
    });
    proc.stdin.writeln(payload);
    await proc.stdin.flush();

    return completer.future.timeout(
      timeout,
      onTimeout: () {
        _pending.remove(id);
        throw BridgeException(
          message: '调用 $method 超时',
          code: 'rpc_timeout',
        );
      },
    );
  }

  Future<CollectorState> _callState(
    String method, [
    Map<String, dynamic>? params,
  ]) async {
    final res = await _call(method, params);
    return CollectorState.fromJson(normalizeJsonMap(res));
  }

  @override
  Future<CollectorState> init({bool startSync = false}) {
    return _callState('engine.init', {'start_sync': startSync});
  }

  @override
  Future<void> shutdown({bool pause = false}) async {
    final proc = _process;
    if (proc == null) return;
    try {
      await _call(
        'engine.shutdown',
        {'pause': pause},
        const Duration(seconds: 4),
      );
    } catch (_) {
    }
    try {
      await proc.stdin.close();
    } catch (_) {}
    try {
      await proc.exitCode.timeout(const Duration(seconds: 3));
    } catch (_) {
      proc.kill();
    }
    _process = null;
  }

  @override
  Future<CollectorState> getState() => _callState('engine.get_state');

  @override
  Future<CollectorState> setCollection(CollectionConfig config) {
    return _callState('engine.set_collection', config.toWindowsParams());
  }

  @override
  Future<CollectorState> startSync() => _callState('engine.start_sync');

  @override
  Future<CollectorState> pauseSync() => _callState('engine.pause_sync');

  @override
  Future<CollectorState> pauseTemporarily({int minutes = 15}) {
    return _callState('engine.pause_temporarily', {'minutes': minutes});
  }

  @override
  Future<CollectorState> setManualStatus(
    String text, {
    int durationMinutes = 60,
  }) {
    return _callState('engine.set_manual_status', {
      'text': text,
      'duration_minutes': durationMinutes,
    });
  }

  @override
  Future<List<AppPickerItem>> refreshApps({bool includeIcons = false}) async {
    final res = normalizeJsonMap(await _call('engine.refresh_apps'));
    final items = res['apps'] as List? ?? const [];
    return items
        .whereType<Map>()
        .map((e) => AppPickerItem.fromJson(normalizeJsonMap(e)))
        .toList(growable: false);
  }

  @override
  Future<List<AppPickerItem>> refreshPlayers({bool includeIcons = false}) async {
    final res = normalizeJsonMap(await _call('engine.refresh_players'));
    final items = res['players'] as List? ?? const [];
    return items
        .whereType<Map>()
        .map((e) => AppPickerItem.fromJson(normalizeJsonMap(e)))
        .toList(growable: false);
  }

  @override
  Future<CollectorState> refreshLyrics() => _callState('engine.refresh_lyrics');

  @override
  Future<Map<String, bool>> getPermissions() async => const {};

  @override
  Future<bool> openPermission(String kind) async => false;

  @override
  Future<UsageHistoryData> getUsageHistory({bool forceRefresh = true}) async {
    return const UsageHistoryData(timezone: 'UTC', firstEventAt: 0, days: []);
  }

  @override
  Future<CollectorState> clearUsageHistory() => getState();

  @override
  Future<CollectorState> pickMusicDirectory({String? uri}) async {
    if (uri == null) return getState();
    return _callState('engine.set_collection', {'music_directory': uri});
  }

  @override
  Future<CollectorState> refreshMusic() => refreshLyrics();

  @override
  Future<CollectorState> clearMusic() {
    return _callState('engine.set_collection', {'music_directory': ''});
  }

  @override
  Future<ServerInfo> accountInfo({String? endpoint}) async {
    final res = normalizeJsonMap(
      await _call('account.request', {
        if (endpoint != null && endpoint.isNotEmpty) 'endpoint': endpoint,
        'path': '/v1/accounts/info',
        'authenticated': false,
      }),
    );
    return ServerInfo.fromJson(res);
  }

  @override
  Future<AccountAuthResponse> accountLogin({
    required String endpoint,
    required String name,
    required String password,
    String? label,
  }) async {
    final res = normalizeJsonMap(
      await _call('account.login', {
        'endpoint': endpoint,
        'name': name,
        'password': password,
        if (label != null && label.isNotEmpty) 'label': label,
      }),
    );
    return _parseAuthResponse(endpoint, name, res);
  }

  @override
  Future<AccountAuthResponse> accountRegister({
    required String endpoint,
    required String name,
    required String password,
    String? label,
  }) async {
    final res = normalizeJsonMap(
      await _call('account.register', {
        'endpoint': endpoint,
        'name': name,
        'password': password,
        if (label != null && label.isNotEmpty) 'label': label,
      }),
    );
    return _parseAuthResponse(endpoint, name, res);
  }

  AccountAuthResponse _parseAuthResponse(
    String endpoint,
    String name,
    Map<String, dynamic> res,
  ) {
    final recovery = res['recovery'] as String? ?? '';
    if (recovery.isNotEmpty) {
      _recoveryCode = recovery;
      _recoveryServer = endpoint;
      _recoveryAccount = name;
    }
    return AccountAuthResponse(
      recovery: recovery,
      info: ServerInfo.fromJson(normalizeJsonMap(res['info'])),
      me: AccountProfile.fromJson(normalizeJsonMap(res['me'])),
      state: CollectorState.fromJson(normalizeJsonMap(res['state'])),
    );
  }

  @override
  Future<({String recovery, CollectorState state})> accountRecover({
    required String endpoint,
    required String name,
    required String password,
    required String recovery,
  }) async {
    final res = normalizeJsonMap(
      await _call('account.recover', {
        'endpoint': endpoint,
        'name': name,
        'password': password,
        'recovery': recovery,
      }),
    );
    final nextCode = res['recovery'] as String? ?? '';
    if (nextCode.isNotEmpty) {
      _recoveryCode = nextCode;
      _recoveryServer = endpoint;
      _recoveryAccount = name;
    }
    return (
      recovery: nextCode,
      state: CollectorState.fromJson(normalizeJsonMap(res['state'])),
    );
  }

  @override
  Future<CollectorState> accountLogout() async {
    final res = normalizeJsonMap(await _call('account.logout'));
    return CollectorState.fromJson(normalizeJsonMap(res['state']));
  }

  @override
  Future<AccountMeResponse> accountMe({String? endpoint}) async {
    final res = normalizeJsonMap(
      await _call('account.me', {
        if (endpoint != null && endpoint.isNotEmpty) 'endpoint': endpoint,
      }),
    );
    return AccountMeResponse(
      me: AccountProfile.fromJson(normalizeJsonMap(res['me'])),
      info: ServerInfo.fromJson(normalizeJsonMap(res['info'])),
      state: CollectorState.fromJson(normalizeJsonMap(res['state'])),
    );
  }

  @override
  Future<CollectorState> accountEnroll({
    bool forceNew = false,
    String? label,
  }) async {
    final res = normalizeJsonMap(
      await _call('account.enroll', {
        'reset_enrollment_id': forceNew,
        if (label != null && label.isNotEmpty) 'label': label,
      }),
    );
    return CollectorState.fromJson(normalizeJsonMap(res['state']));
  }

  @override
  Future<CollectorState> accountDisconnect({
    bool keepAccountSession = true,
  }) async {
    final res = normalizeJsonMap(
      await _call('account.disconnect', {
        'keep_account_session': keepAccountSession,
      }),
    );
    return CollectorState.fromJson(normalizeJsonMap(res['state']));
  }

  @override
  Future<Map<String, dynamic>> accountRequest({
    String? endpoint,
    required String path,
    Map<String, dynamic>? body,
    bool authenticated = true,
  }) async {
    final res = await _call('account.request', {
      if (endpoint != null && endpoint.isNotEmpty) 'endpoint': endpoint,
      'path': path,
      'body': ?body,
      'authenticated': authenticated,
    });
    return normalizeJsonMap(res);
  }

  @override
  Future<RecoveryInfo?> getRecovery() async {
    if (_recoveryCode == null || _recoveryCode!.isEmpty) return null;
    return RecoveryInfo(
      code: _recoveryCode!,
      server: _recoveryServer,
      name: _recoveryAccount,
    );
  }

  @override
  Future<void> clearRecovery() async {
    _recoveryCode = null;
    _recoveryServer = '';
    _recoveryAccount = '';
  }

  @override
  Future<Map<String, dynamic>> getSettings() async {
    return normalizeJsonMap(await _call('settings.get'));
  }

  @override
  Future<Map<String, dynamic>> saveSettings(Map<String, dynamic> settings) async {
    return normalizeJsonMap(await _call('settings.save', settings));
  }

  @override
  Future<UpdateAuthContext> getUpdateAuth() async {
    final res = normalizeJsonMap(await _call('updates.auth'));
    return UpdateAuthContext.fromJson(res);
  }

  @override
  Future<ApkInstallResult> installAndroidApk(String filePath) async {
    return const ApkInstallResult(launched: false, needsPermission: false);
  }

  @override
  Future<void> dispose() async {
    if (_disposed) return;
    _disposed = true;
    await shutdown(pause: false);
    await _stdoutSub?.cancel();
    await _stderrSub?.cancel();
    await _stateController.close();
  }
}
