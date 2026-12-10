import 'dart:async';

import 'package:flutter/services.dart';

import '../models/collector_state.dart';
import 'collector_bridge.dart';

class AndroidChannelBridge implements CollectorBridge {
  AndroidChannelBridge({
    MethodChannel? methodChannel,
    EventChannel? eventChannel,
  }) : _methodChannel =
           methodChannel ?? const MethodChannel('io.github.stateofme/collector'),
       _eventChannel =
           eventChannel ??
           const EventChannel('io.github.stateofme/collector_events') {
    _eventSub = _eventChannel.receiveBroadcastStream().listen(
      (event) {
        if (event is Map && !_stateController.isClosed) {
          _stateController.add(
            CollectorState.fromJson(normalizeJsonMap(event)),
          );
        }
      },
      onError: (_) {},
    );
  }

  final MethodChannel _methodChannel;
  final EventChannel _eventChannel;
  final StreamController<CollectorState> _stateController =
      StreamController<CollectorState>.broadcast();
  StreamSubscription<dynamic>? _eventSub;

  @override
  bool get isDesktop => false;

  @override
  Stream<CollectorState> get stateStream => _stateController.stream;

  Future<T?> _invoke<T>(String method, [Map<String, dynamic>? args]) async {
    try {
      return await _methodChannel.invokeMethod<T>(method, args);
    } on PlatformException catch (e) {
      int? statusCode;
      if (e.details is Map) {
        final details = normalizeJsonMap(e.details);
        final statusVal = details['status'];
        if (statusVal is int) statusCode = statusVal;
        if (statusVal is num) statusCode = statusVal.toInt();
      }
      if (statusCode == null && e.code.startsWith('http_')) {
        statusCode = int.tryParse(e.code.substring(5));
      }
      throw BridgeException(
        message: e.message ?? '操作未完成',
        statusCode: statusCode,
        code: e.code,
      );
    }
  }

  Future<CollectorState> _invokeState(
    String method, [
    Map<String, dynamic>? args,
  ]) async {
    final raw = await _invoke<dynamic>(method, args);
    return CollectorState.fromJson(normalizeJsonMap(raw));
  }

  @override
  Future<CollectorState> init({bool startSync = false}) {
    return _invokeState('engine.init', {'start_sync': startSync});
  }

  @override
  Future<void> shutdown({bool pause = false}) async {
    if (pause) {
      try {
        await pauseSync();
      } catch (_) {}
    }
  }

  @override
  Future<CollectorState> getState() => _invokeState('engine.get_state');

  @override
  Future<CollectorState> setCollection(CollectionConfig config) {
    return _invokeState('engine.set_collection', config.toAndroidParams());
  }

  @override
  Future<CollectorState> startSync() => _invokeState('engine.start_sync');

  @override
  Future<CollectorState> pauseSync() => _invokeState('engine.pause_sync');

  @override
  Future<CollectorState> pauseTemporarily({int minutes = 15}) {
    return _invokeState('engine.pause_temporarily', {'minutes': minutes});
  }

  @override
  Future<CollectorState> setManualStatus(
    String text, {
    int durationMinutes = 60,
  }) async {
    // Android collector uses server-side / manual status on desktop; return state cleanly.
    return getState();
  }

  @override
  Future<List<AppPickerItem>> refreshApps({bool includeIcons = true}) async {
    final res = normalizeJsonMap(
      await _invoke<dynamic>('engine.refresh_apps', {
        'include_icons': includeIcons,
      }),
    );
    final list = res['apps'] as List? ?? const [];
    return list
        .whereType<Map>()
        .map((e) => AppPickerItem.fromJson(normalizeJsonMap(e)))
        .toList(growable: false);
  }

  @override
  Future<List<AppPickerItem>> refreshPlayers({bool includeIcons = true}) async {
    final res = normalizeJsonMap(
      await _invoke<dynamic>('engine.refresh_players', {
        'include_icons': includeIcons,
      }),
    );
    final list = res['players'] as List? ?? const [];
    return list
        .whereType<Map>()
        .map((e) => AppPickerItem.fromJson(normalizeJsonMap(e)))
        .toList(growable: false);
  }

  @override
  Future<CollectorState> refreshLyrics() => _invokeState('engine.refresh_lyrics');

  @override
  Future<Map<String, bool>> getPermissions() async {
    final res = normalizeJsonMap(await _invoke<dynamic>('permissions.get'));
    return res.map((k, v) => MapEntry(k, v == true));
  }

  @override
  Future<bool> openPermission(String kind) async {
    final res = normalizeJsonMap(
      await _invoke<dynamic>('permissions.open', {'kind': kind}),
    );
    return res['opened'] == true;
  }

  @override
  Future<UsageHistoryData> getUsageHistory({bool forceRefresh = true}) async {
    final res = normalizeJsonMap(
      await _invoke<dynamic>('usage.get_history', {
        'force': forceRefresh,
      }),
    );
    return UsageHistoryData.fromJson(res);
  }

  @override
  Future<CollectorState> clearUsageHistory() =>
      _invokeState('usage.clear_history');

  @override
  Future<CollectorState> pickMusicDirectory({String? uri}) {
    return _invokeState('music.set_directory', {
      if (uri != null && uri.isNotEmpty) 'uri': uri,
    });
  }

  @override
  Future<CollectorState> refreshMusic() => _invokeState('music.refresh');

  @override
  Future<CollectorState> clearMusic() => _invokeState('music.clear');

  @override
  Future<ServerInfo> accountInfo({String? endpoint}) async {
    final res = normalizeJsonMap(
      await _invoke<dynamic>('account.info', {
        if (endpoint != null && endpoint.isNotEmpty) 'endpoint': endpoint,
      }),
    );
    final info =
        res['info'] is Map ? normalizeJsonMap(res['info']) : res;
    return ServerInfo.fromJson(info);
  }

  @override
  Future<AccountAuthResponse> accountLogin({
    required String endpoint,
    required String name,
    required String password,
    String? label,
  }) async {
    final res = normalizeJsonMap(
      await _invoke<dynamic>('account.login', {
        'endpoint': endpoint,
        'name': name,
        'password': password,
      }),
    );
    return AccountAuthResponse(
      recovery: res['recovery'] as String? ?? '',
      info: ServerInfo.fromJson(normalizeJsonMap(res['info'])),
      me: AccountProfile.fromJson(normalizeJsonMap(res['me'])),
      state: CollectorState.fromJson(normalizeJsonMap(res['state'])),
    );
  }

  @override
  Future<AccountAuthResponse> accountRegister({
    required String endpoint,
    required String name,
    required String password,
    String? label,
  }) async {
    final res = normalizeJsonMap(
      await _invoke<dynamic>('account.register', {
        'endpoint': endpoint,
        'name': name,
        'password': password,
      }),
    );
    return AccountAuthResponse(
      recovery: res['recovery'] as String? ?? '',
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
      await _invoke<dynamic>('account.recover', {
        'endpoint': endpoint,
        'name': name,
        'password': password,
        'recovery': recovery,
      }),
    );
    return (
      recovery: res['recovery'] as String? ?? '',
      state: CollectorState.fromJson(normalizeJsonMap(res['state'])),
    );
  }

  @override
  Future<CollectorState> accountLogout() async {
    final res = normalizeJsonMap(await _invoke<dynamic>('account.logout'));
    return CollectorState.fromJson(normalizeJsonMap(res['state']));
  }

  @override
  Future<AccountMeResponse> accountMe({String? endpoint}) async {
    final res = normalizeJsonMap(await _invoke<dynamic>('account.me'));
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
      await _invoke<dynamic>('account.enroll', {'force_new': forceNew}),
    );
    return CollectorState.fromJson(normalizeJsonMap(res['state']));
  }

  @override
  Future<CollectorState> accountDisconnect({
    bool keepAccountSession = true,
  }) async {
    final res = normalizeJsonMap(await _invoke<dynamic>('account.disconnect'));
    return CollectorState.fromJson(normalizeJsonMap(res['state']));
  }

  @override
  Future<Map<String, dynamic>> accountRequest({
    String? endpoint,
    required String path,
    Map<String, dynamic>? body,
    bool authenticated = true,
  }) async {
    final res = await _invoke<dynamic>('account.request', {
      if (endpoint != null && endpoint.isNotEmpty) 'endpoint': endpoint,
      'path': path,
      'body': ?body,
      'authenticated': authenticated,
    });
    return normalizeJsonMap(res);
  }

  @override
  Future<RecoveryInfo?> getRecovery() async {
    final res = await _invoke<dynamic>('account.get_recovery');
    if (res == null) return null;
    final map = normalizeJsonMap(res);
    final code = map['code'] as String? ?? '';
    if (code.isEmpty) return null;
    return RecoveryInfo(
      code: code,
      server: map['server'] as String? ?? '',
      name: map['name'] as String? ?? '',
    );
  }

  @override
  Future<void> clearRecovery() async {
    await _invoke<dynamic>('account.clear_recovery');
  }

  @override
  Future<Map<String, dynamic>> getSettings() async {
    return normalizeJsonMap(await _invoke<dynamic>('settings.get'));
  }

  @override
  Future<Map<String, dynamic>> saveSettings(Map<String, dynamic> settings) async {
    return normalizeJsonMap(await _invoke<dynamic>('settings.save', settings));
  }

  @override
  Future<UpdateAuthContext> getUpdateAuth() async {
    final res = normalizeJsonMap(await _invoke<dynamic>('updates.auth'));
    return UpdateAuthContext.fromJson(res);
  }

  @override
  Future<ApkInstallResult> installAndroidApk(String filePath) async {
    final res = normalizeJsonMap(
      await _invoke<dynamic>('updates.install_apk', {'path': filePath}),
    );
    return ApkInstallResult(
      launched: res['launched'] == true,
      needsPermission: res['needs_permission'] == true,
    );
  }

  @override
  Future<void> dispose() async {
    await _eventSub?.cancel();
    await _stateController.close();
  }
}
