import 'dart:async';

import '../models/collector_state.dart';
import 'collector_bridge.dart';

class MockCollectorBridge implements CollectorBridge {
  MockCollectorBridge({
    this.isDesktop = true,
    CollectorState? initialState,
    AccountProfile? initialProfile,
    ServerInfo? initialInfo,
    UsageHistoryData? initialUsageHistory,
  }) : _state =
           initialState ??
           const CollectorState(
             status: '已暂停',
             enabled: false,
             connected: true,
             account: 'alice',
             endpoint: 'https://status.example.test',
             nativeAccount: 'alice',
             nativeEndpoint: 'https://status.example.test',
             hasAccountSession: true,
             previewFresh: true,
             collection: CollectionConfig(
               appMode: 'whitelist',
               apps: ['code.exe'],
               players: ['Spotify'],
               music: true,
               device: true,
               network: true,
               resources: true,
               whatPulse: true,
             ),
             preview: PreviewSnapshot(
               hidden: false,
               app: 'code.exe',
               appLabel: 'Visual Studio Code',
               batteryPercent: 86,
               charging: true,
               networkSummary: 'wifi · StudioNet',
               audioSummary: '音量 42% · Headphones',
               cpuPercent: 18.4,
               memoryPercent: 54.0,
               music: MusicPreview(
                 playing: true,
                 playbackStatus: 'playing',
                 mediaKind: 'music',
                 title: 'Nocturne in E-flat',
                 artist: 'Chopin',
                 album: 'Nocturnes',
                 player: 'Spotify',
                 positionMs: 42000,
                 durationMs: 180000,
                 playbackRate: 1.0,
                 positionKnown: true,
                 lyric: '夜色微凉，指尖流淌',
                 lyricStatus: 'synced',
               ),
               usageSummary: {
                 'keys': 12480,
                 'clicks': 3820,
                 'keys_per_second': 3.4,
                 'clicks_per_second': 1.1,
                 'scope': 'since_pulse',
               },
             ),
           ),
       _profile =
           initialProfile ??
           const AccountProfile(
             name: 'alice',
             scopeRevision: 3,
             publicFields: {'app', 'music.title'},
             groups: ['10001'],
             groupScopes: {
               '10001': {'app', 'device_state.battery_percent'},
             },
             qq: ['123456'],
             pending: [],
             devices: [
               DeviceInfo(
                 id: 'dev-1',
                 label: 'Workstation',
                 platform: 'windows',
                 phase: 'synced',
               ),
             ],
           ),
       _info =
           initialInfo ??
           const ServerInfo(
             registration: true,
             groups: ['10001', '10002'],
             version: '0.19.0',
             sse: true,
           ),
       _usageHistory =
           initialUsageHistory ??
           const UsageHistoryData(
             timezone: 'Asia/Shanghai',
             firstEventAt: 1700000000,
             days: [
               UsageDayRecord(
                 date: '2026-12-10',
                 screenMs: 9600000,
                 unlockedMs: 8400000,
                 knownMs: 43200000,
                 unlocks: 28,
                 hourlyScreenMs: [
                   0, 0, 0, 0, 0, 0, 0, 0,
                   1200000, 1800000, 2400000, 900000,
                   600000, 1100000, 900000, 700000,
                   0, 0, 0, 0, 0, 0, 0, 0,
                 ],
                 apps: [
                   UsageAppEntry(
                     packageName: 'com.example.reader',
                     label: '阅读器',
                     foregroundMs: 4200000,
                   ),
                   UsageAppEntry(
                     packageName: 'com.example.music',
                     label: '音乐',
                     foregroundMs: 2600000,
                   ),
                 ],
               ),
             ],
           );

  @override
  final bool isDesktop;

  final StreamController<CollectorState> _stateController =
      StreamController<CollectorState>.broadcast();

  CollectorState _state;
  AccountProfile _profile;
  final ServerInfo _info;
  final UsageHistoryData _usageHistory;
  RecoveryInfo? _recovery;
  bool nextScopeConflict = false;
  int callCount = 0;
  String mockAuthToken = 'som_account_mock_token_1234567890abcdef';
  List<String> mockAndroidAbis = const ['arm64-v8a', 'armeabi-v7a'];
  String mockUpdateCacheDir = '';
  String? lastInstalledApkPath;
  bool mockNeedsInstallPermission = false;

  void pushState(CollectorState next) {
    _state = next;
    if (!_stateController.isClosed) {
      _stateController.add(_state);
    }
  }

  void setProfile(AccountProfile profile) {
    _profile = profile;
  }

  @override
  Stream<CollectorState> get stateStream => _stateController.stream;

  @override
  Future<CollectorState> init({bool startSync = false}) async {
    callCount++;
    if (startSync && _state.connected) {
      return this.startSync();
    }
    return _state;
  }

  @override
  Future<void> shutdown({bool pause = false}) async {
    if (pause) {
      await pauseSync();
    }
  }

  @override
  Future<CollectorState> getState() async => _state;

  @override
  Future<CollectorState> setCollection(CollectionConfig config) async {
    _state = CollectorState(
      status: _state.status,
      enabled: _state.enabled,
      connected: _state.connected,
      connectionInvalid: _state.connectionInvalid,
      account: _state.account,
      endpoint: _state.endpoint,
      deviceId: _state.deviceId,
      nativeAccount: _state.nativeAccount,
      nativeEndpoint: _state.nativeEndpoint,
      hasAccountSession: _state.hasAccountSession,
      accountSessionExpiresAt: _state.accountSessionExpiresAt,
      pausedUntil: _state.pausedUntil,
      collections: _state.collections,
      uploads: _state.uploads,
      skipped: _state.skipped,
      bytes: _state.bytes,
      appStatus: _state.appStatus,
      mediaCapability: _state.mediaCapability,
      whatPulseStatus: _state.whatPulseStatus,
      lyricStatus: _state.lyricStatus,
      lyricLabel: _state.lyricLabel,
      libraryStatus: _state.libraryStatus,
      usageSyncStatus: _state.usageSyncStatus,
      collectionSummary: _state.collectionSummary,
      statisticsSummary: _state.statisticsSummary,
      manualText: _state.manualText,
      manualUntil: _state.manualUntil,
      autoStart: _state.autoStart,
      enrollmentId: _state.enrollmentId,
      previewFresh: _state.previewFresh,
      preview: _state.preview,
      collection: config,
      permissions: _state.permissions,
      additionalSettings: _state.additionalSettings,
    );
    pushState(_state);
    return _state;
  }

  @override
  Future<CollectorState> startSync() async {
    if (!_state.connected) {
      throw const BridgeException(
        message: '请先在设置页登录并连接本机。',
        code: 'not_connected',
      );
    }
    _state = CollectorState(
      status: '正在同步',
      enabled: true,
      connected: _state.connected,
      account: _state.account,
      endpoint: _state.endpoint,
      nativeAccount: _state.nativeAccount,
      nativeEndpoint: _state.nativeEndpoint,
      hasAccountSession: _state.hasAccountSession,
      collection: _state.collection,
      previewFresh: _state.previewFresh,
      preview: _state.preview,
      permissions: _state.permissions,
      additionalSettings: _state.additionalSettings,
      autoStart: _state.autoStart,
    );
    pushState(_state);
    return _state;
  }

  @override
  Future<CollectorState> pauseSync() async {
    _state = CollectorState(
      status: '已暂停',
      enabled: false,
      connected: _state.connected,
      account: _state.account,
      endpoint: _state.endpoint,
      nativeAccount: _state.nativeAccount,
      nativeEndpoint: _state.nativeEndpoint,
      hasAccountSession: _state.hasAccountSession,
      collection: _state.collection,
      previewFresh: _state.previewFresh,
      preview: _state.preview,
      permissions: _state.permissions,
      additionalSettings: _state.additionalSettings,
      autoStart: _state.autoStart,
    );
    pushState(_state);
    return _state;
  }

  @override
  Future<CollectorState> pauseTemporarily({int minutes = 15}) async {
    final until =
        DateTime.now().millisecondsSinceEpoch ~/ 1000 + minutes * 60;
    _state = CollectorState(
      status: '已暂停同步，将在 $minutes 分钟后恢复',
      enabled: false,
      connected: _state.connected,
      account: _state.account,
      endpoint: _state.endpoint,
      nativeAccount: _state.nativeAccount,
      nativeEndpoint: _state.nativeEndpoint,
      hasAccountSession: _state.hasAccountSession,
      pausedUntil: until,
      collection: _state.collection,
      previewFresh: _state.previewFresh,
      preview: _state.preview,
      permissions: _state.permissions,
      additionalSettings: _state.additionalSettings,
      autoStart: _state.autoStart,
    );
    pushState(_state);
    return _state;
  }

  @override
  Future<CollectorState> setManualStatus(
    String text, {
    int durationMinutes = 60,
  }) async {
    _state = CollectorState(
      status: _state.status,
      enabled: _state.enabled,
      connected: _state.connected,
      account: _state.account,
      endpoint: _state.endpoint,
      nativeAccount: _state.nativeAccount,
      nativeEndpoint: _state.nativeEndpoint,
      hasAccountSession: _state.hasAccountSession,
      manualText: text,
      manualUntil:
          text.isEmpty
              ? 0
              : DateTime.now().millisecondsSinceEpoch ~/ 1000 +
                  durationMinutes * 60,
      collection: _state.collection,
      previewFresh: _state.previewFresh,
      preview: _state.preview,
      permissions: _state.permissions,
      additionalSettings: _state.additionalSettings,
      autoStart: _state.autoStart,
    );
    pushState(_state);
    return _state;
  }

  @override
  Future<List<AppPickerItem>> refreshApps({bool includeIcons = false}) async {
    return [
      AppPickerItem(
        id: 'code.exe',
        label: 'Visual Studio Code',
        selected: _state.collection.apps.contains('code.exe'),
      ),
      AppPickerItem(
        id: 'chrome.exe',
        label: 'Google Chrome',
        selected: _state.collection.apps.contains('chrome.exe'),
      ),
    ];
  }

  @override
  Future<List<AppPickerItem>> refreshPlayers({bool includeIcons = false}) async {
    return [
      AppPickerItem(
        id: 'Spotify',
        label: 'Spotify',
        selected: _state.collection.players.contains('Spotify'),
      ),
      AppPickerItem(
        id: 'MusicBee',
        label: 'MusicBee',
        selected: _state.collection.players.contains('MusicBee'),
      ),
    ];
  }

  @override
  Future<CollectorState> refreshLyrics() async => _state;

  @override
  Future<Map<String, bool>> getPermissions() async => _state.permissions;

  @override
  Future<bool> openPermission(String kind) async => true;

  @override
  Future<UsageHistoryData> getUsageHistory({bool forceRefresh = true}) async =>
      _usageHistory;

  @override
  Future<CollectorState> clearUsageHistory() async => _state;

  @override
  Future<CollectorState> pickMusicDirectory({String? uri}) async => _state;

  @override
  Future<CollectorState> refreshMusic() async => _state;

  @override
  Future<CollectorState> clearMusic() async => _state;

  @override
  Future<ServerInfo> accountInfo({String? endpoint}) async => _info;

  @override
  Future<AccountAuthResponse> accountLogin({
    required String endpoint,
    required String name,
    required String password,
    String? label,
  }) async {
    _profile = AccountProfile(
      name: name,
      scopeRevision: _profile.scopeRevision,
      publicFields: _profile.publicFields,
      groups: _profile.groups,
      groupScopes: _profile.groupScopes,
      qq: _profile.qq,
      pending: _profile.pending,
      devices: _profile.devices,
    );
    _state = CollectorState(
      status: '已连接 $name',
      enabled: _state.enabled,
      connected: true,
      account: name,
      endpoint: endpoint,
      nativeAccount: name,
      nativeEndpoint: endpoint,
      hasAccountSession: true,
      collection: _state.collection,
      preview: _state.preview,
      additionalSettings: _state.additionalSettings,
    );
    pushState(_state);
    return AccountAuthResponse(
      recovery: '',
      info: _info,
      me: _profile,
      state: _state,
    );
  }

  @override
  Future<AccountAuthResponse> accountRegister({
    required String endpoint,
    required String name,
    required String password,
    String? label,
  }) async {
    _recovery = RecoveryInfo(
      code: 'MOCK-RECOVERY-CODE-1234',
      server: endpoint,
      name: name,
    );
    return AccountAuthResponse(
      recovery: _recovery!.code,
      info: _info,
      me: _profile,
      state: _state,
    );
  }

  @override
  Future<({String recovery, CollectorState state})> accountRecover({
    required String endpoint,
    required String name,
    required String password,
    required String recovery,
  }) async {
    _recovery = RecoveryInfo(
      code: 'NEW-RECOVERY-CODE-5678',
      server: endpoint,
      name: name,
    );
    return (recovery: _recovery!.code, state: _state);
  }

  @override
  Future<CollectorState> accountLogout() async {
    _state = CollectorState(
      status: _state.status,
      enabled: _state.enabled,
      connected: _state.connected,
      account: _state.account,
      endpoint: _state.endpoint,
      hasAccountSession: false,
      collection: _state.collection,
      preview: _state.preview,
      additionalSettings: _state.additionalSettings,
    );
    pushState(_state);
    return _state;
  }

  @override
  Future<AccountMeResponse> accountMe({String? endpoint}) async {
    return AccountMeResponse(me: _profile, info: _info, state: _state);
  }

  @override
  Future<CollectorState> accountEnroll({
    bool forceNew = false,
    String? label,
  }) async {
    return _state;
  }

  @override
  Future<CollectorState> accountDisconnect({
    bool keepAccountSession = true,
  }) async {
    _state = CollectorState(
      status: '未连接',
      enabled: false,
      connected: false,
      hasAccountSession: keepAccountSession && _state.hasAccountSession,
      nativeAccount: keepAccountSession ? _state.nativeAccount : '',
      nativeEndpoint: keepAccountSession ? _state.nativeEndpoint : '',
      endpoint: _state.endpoint,
      additionalSettings: _state.additionalSettings,
    );
    pushState(_state);
    return _state;
  }

  @override
  Future<Map<String, dynamic>> accountRequest({
    String? endpoint,
    required String path,
    Map<String, dynamic>? body,
    bool authenticated = true,
  }) async {
    if (path == '/v1/accounts/public' || path == '/v1/accounts/groups/scope') {
      if (nextScopeConflict) {
        nextScopeConflict = false;
        throw const BridgeException(
          message: '分享范围已在其他地方更新，请刷新后重新核对；当前草稿尚未保存',
          statusCode: 409,
          code: 'http_409',
        );
      }
      final expectedRev = body?['expected_revision'] as int? ?? 0;
      if (expectedRev != _profile.scopeRevision) {
        throw const BridgeException(
          message: '分享范围已在其他地方更新，请刷新后重新核对；当前草稿尚未保存',
          statusCode: 409,
          code: 'http_409',
        );
      }
      final fields =
          (body?['fields'] as List? ?? const [])
              .map((e) => e.toString())
              .toSet();
      final nextRev = _profile.scopeRevision + 1;
      if (path == '/v1/accounts/public') {
        _profile = AccountProfile(
          name: _profile.name,
          scopeRevision: nextRev,
          publicFields: fields,
          groups: _profile.groups,
          groupScopes: _profile.groupScopes,
          qq: _profile.qq,
          pending: _profile.pending,
          devices: _profile.devices,
        );
      } else {
        final gid = body?['group_id'] as String? ?? '';
        final updated = Map<String, Set<String>>.from(_profile.groupScopes);
        updated[gid] = fields;
        _profile = AccountProfile(
          name: _profile.name,
          scopeRevision: nextRev,
          publicFields: _profile.publicFields,
          groups: _profile.groups,
          groupScopes: updated,
          qq: _profile.qq,
          pending: _profile.pending,
          devices: _profile.devices,
        );
      }
      return {'ok': true, 'scope_revision': nextRev};
    }

    if (path == '/v1/accounts/bind-code') {
      return {'code': 'AB12CD34', 'expires_in': 600};
    }
    return {'ok': true};
  }

  @override
  Future<RecoveryInfo?> getRecovery() async => _recovery;

  @override
  Future<void> clearRecovery() async {
    _recovery = null;
  }

  @override
  Future<Map<String, dynamic>> getSettings() async {
    return {
      'endpoint': _state.endpoint,
      'auto_start': _state.autoStart,
      'auto_start_silent': _state.autoStartSilent,
      'additional_settings': _state.additionalSettings,
    };
  }

  @override
  Future<Map<String, dynamic>> saveSettings(
    Map<String, dynamic> settings,
  ) async {
    final merged = Map<String, dynamic>.from(_state.additionalSettings);
    if (settings['additional_settings'] is Map) {
      merged.addAll(normalizeJsonMap(settings['additional_settings']));
    }
    _state = CollectorState(
      status: _state.status,
      enabled: _state.enabled,
      connected: _state.connected,
      account: _state.account,
      endpoint: (settings['endpoint'] as String?) ?? _state.endpoint,
      nativeAccount: _state.nativeAccount,
      nativeEndpoint: _state.nativeEndpoint,
      hasAccountSession: _state.hasAccountSession,
      autoStart: (settings['auto_start'] as bool?) ?? _state.autoStart,
      autoStartSilent:
          (settings['auto_start_silent'] as bool?) ?? _state.autoStartSilent,
      collection: _state.collection,
      previewFresh: _state.previewFresh,
      preview: _state.preview,
      permissions: _state.permissions,
      additionalSettings: merged,
    );
    pushState(_state);
    return getSettings();
  }

  @override
  Future<UpdateAuthContext> getUpdateAuth() async {
    return UpdateAuthContext(
      endpoint:
          _state.endpoint.isNotEmpty ? _state.endpoint : _state.nativeEndpoint,
      token: mockAuthToken,
      platform: isDesktop ? 'windows' : 'android',
      arch: isDesktop ? 'x64' : (mockAndroidAbis.isNotEmpty ? mockAndroidAbis.first : ''),
      abis: isDesktop ? const [] : mockAndroidAbis,
      cacheDir: mockUpdateCacheDir,
    );
  }

  @override
  Future<ApkInstallResult> installAndroidApk(String filePath) async {
    lastInstalledApkPath = filePath;
    return ApkInstallResult(
      launched: !mockNeedsInstallPermission,
      needsPermission: mockNeedsInstallPermission,
    );
  }

  @override
  Future<void> dispose() async {
    await _stateController.close();
  }
}
