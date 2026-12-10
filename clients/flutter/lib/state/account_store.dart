import 'dart:async';
import 'dart:io';

import 'package:flutter/foundation.dart';

import '../bridge/collector_bridge.dart';
import '../models/collector_state.dart';
import '../services/update_checker.dart';
import '../theme/flclash_theme.dart';
import 'scope_editor_store.dart';

class AccountStore extends ChangeNotifier {
  AccountStore({
    required this.bridge,
    required this.scopeEditor,
    ThemeModeOption initialTheme = ThemeModeOption.dark,
    SeedPreset initialSeed = SeedPreset.indigoSlate,
  }) : _themeMode = initialTheme,
       _seedPreset = initialSeed {
    _stateSub = bridge.stateStream.listen(_applyState);
  }

  final CollectorBridge bridge;
  final ScopeEditorStore scopeEditor;
  StreamSubscription<CollectorState>? _stateSub;

  CollectorState _state = const CollectorState();
  ServerInfo? _serverInfo;
  AccountProfile? _profile;
  RecoveryInfo? _recovery;
  UsageHistoryData? _usageHistory;
  List<AppPickerItem> _apps = const [];
  List<AppPickerItem> _players = const [];

  ThemeModeOption _themeMode;
  SeedPreset _seedPreset;
  bool _useDynamicColor = false;
  bool _minimizeToTray = true;
  String _customUpdateFeedUrl = '';

  bool _busy = false;
  bool _initialized = false;
  bool _enrollmentConflict = false;
  String _notice = '';
  String _bindCommand = '';
  int _bindExpiresAt = 0;

  CollectorState get state => _state;
  ServerInfo? get serverInfo => _serverInfo;
  AccountProfile? get profile => _profile;
  RecoveryInfo? get recovery => _recovery;
  UsageHistoryData? get usageHistory => _usageHistory;
  List<AppPickerItem> get apps => _apps;
  List<AppPickerItem> get players => _players;

  ThemeModeOption get themeMode => _themeMode;
  SeedPreset get seedPreset => _seedPreset;
  bool get useDynamicColor => _useDynamicColor;
  bool get minimizeToTray => _minimizeToTray;
  String get customUpdateFeedUrl => _customUpdateFeedUrl;

  String get serverEndpointForUpdates =>
      _state.endpoint.isNotEmpty ? _state.endpoint : _state.nativeEndpoint;

  bool get usesAuthenticatedServerUpdates =>
      _customUpdateFeedUrl.isEmpty && serverEndpointForUpdates.isNotEmpty;

  String get updateFeedUrl {
    if (_customUpdateFeedUrl.isNotEmpty) return _customUpdateFeedUrl;
    final ep = serverEndpointForUpdates;
    if (ep.isNotEmpty) return UpdateChecker.serverFeedUrl(ep);
    return UpdateChecker.defaultLatestUrl;
  }

  bool get busy => _busy;
  bool get initialized => _initialized;
  bool get enrollmentConflict => _enrollmentConflict;
  String get notice => _notice;
  String get bindCommand => _bindCommand;
  int get bindExpiresAt => _bindExpiresAt;

  String get accountIdentity {
    final ep =
        _state.nativeEndpoint.isNotEmpty
            ? _state.nativeEndpoint
            : _state.endpoint;
    final acc =
        _state.nativeAccount.isNotEmpty ? _state.nativeAccount : _state.account;
    if (ep.isEmpty || acc.isEmpty) return '';
    return '$ep|$acc';
  }

  Future<void> initialize() async {
    try {
      final s = await bridge.init();
      _applyState(s);
      _recovery = await bridge.getRecovery();
      if (_state.hasAccountSession) {
        await refreshAccountSilently();
      } else if (_state.endpoint.isNotEmpty) {
        try {
          _serverInfo = await bridge.accountInfo(endpoint: _state.endpoint);
        } catch (_) {}
      }
      if (!bridge.isDesktop &&
          (_state.permissions['usage_access'] ?? false)) {
        try {
          _usageHistory = await bridge.getUsageHistory(forceRefresh: false);
        } catch (_) {}
      }
    } catch (e) {
      _notice = e.toString();
    } finally {
      _initialized = true;
      notifyListeners();
    }
  }

  void _applyState(CollectorState next) {
    _state = next;
    final add = next.additionalSettings;
    if (add['theme_mode'] is String) {
      _themeMode = ThemeModeOption.fromString(add['theme_mode'] as String);
    }
    if (add['seed_preset'] is String) {
      _seedPreset = SeedPreset.fromString(add['seed_preset'] as String);
    }
    if (add['use_dynamic_color'] is bool) {
      _useDynamicColor = add['use_dynamic_color'] as bool;
    }
    if (add['minimize_to_tray'] is bool) {
      _minimizeToTray = add['minimize_to_tray'] as bool;
    }
    if (add['update_feed_url'] is String) {
      final saved = (add['update_feed_url'] as String).trim();
      // Migrate legacy hardcoded GitHub default back to authenticated server default.
      if (saved.isEmpty || saved == UpdateChecker.defaultLatestUrl) {
        _customUpdateFeedUrl = '';
      } else {
        _customUpdateFeedUrl = saved;
      }
    }
    scopeEditor.syncRemoteProfile(_profile, accountIdentity);
    notifyListeners();
  }

  void clearNotice() {
    if (_notice.isEmpty) return;
    _notice = '';
    notifyListeners();
  }

  Future<void> setThemeMode(ThemeModeOption mode) async {
    _themeMode = mode;
    notifyListeners();
    await _saveAdditionalSetting({'theme_mode': mode.keyName});
  }

  Future<void> setSeedPreset(SeedPreset preset) async {
    _seedPreset = preset;
    notifyListeners();
    await _saveAdditionalSetting({'seed_preset': preset.keyName});
  }

  Future<void> setUseDynamicColor(bool value) async {
    _useDynamicColor = value;
    notifyListeners();
    await _saveAdditionalSetting({'use_dynamic_color': value});
  }

  Future<void> setMinimizeToTray(bool value) async {
    _minimizeToTray = value;
    notifyListeners();
    await _saveAdditionalSetting({'minimize_to_tray': value});
  }

  Future<void> setUpdateFeedUrl(String url) async {
    final trimmed = url.trim();
    final serverDefault = UpdateChecker.serverFeedUrl(serverEndpointForUpdates);
    if (trimmed.isEmpty ||
        (serverDefault.isNotEmpty && trimmed == serverDefault)) {
      _customUpdateFeedUrl = '';
      notifyListeners();
      await _saveAdditionalSetting({'update_feed_url': null});
      return;
    }
    _customUpdateFeedUrl = trimmed;
    notifyListeners();
    await _saveAdditionalSetting({'update_feed_url': _customUpdateFeedUrl});
  }

  String? _resolveWindowsAutoStartPath() {
    if (!Platform.isWindows) return null;
    final exe = Platform.resolvedExecutable;
    final lower = exe.toLowerCase();
    if (lower.endsWith('stateofme.exe')) {
      return exe;
    }
    final sibling = File(
      '${File(exe).parent.path}${Platform.pathSeparator}StateOfMe.exe',
    );
    if (sibling.existsSync()) {
      return sibling.path;
    }
    if (!lower.endsWith('stateofme.worker.exe')) {
      return exe;
    }
    return null;
  }

  Future<void> setAutoStart(bool enabled) async {
    try {
      final params = <String, dynamic>{
        'auto_start': enabled,
        'auto_start_silent': _state.autoStartSilent,
      };
      final path = _resolveWindowsAutoStartPath();
      if (path != null) {
        params['autostart_path'] = path;
      }
      await bridge.saveSettings(params);
      _applyState(await bridge.getState());
    } catch (e) {
      _notice = e.toString();
      notifyListeners();
    }
  }

  Future<void> setAutoStartSilent(bool silent) async {
    try {
      final params = <String, dynamic>{
        'auto_start': _state.autoStart,
        'auto_start_silent': silent,
      };
      final path = _resolveWindowsAutoStartPath();
      if (path != null) {
        params['autostart_path'] = path;
      }
      await bridge.saveSettings(params);
      _applyState(await bridge.getState());
    } catch (e) {
      _notice = e.toString();
      notifyListeners();
    }
  }

  Future<void> _saveAdditionalSetting(Map<String, dynamic> patch) async {
    try {
      await bridge.saveSettings({'additional_settings': patch});
    } catch (_) {}
  }

  Future<T?> _runBusy<T>(Future<T> Function() action) async {
    if (_busy) return null;
    _busy = true;
    _notice = '';
    notifyListeners();
    try {
      return await action();
    } on BridgeException catch (e) {
      if (e.isUnauthorized) {
        _profile = null;
        _notice = '账号登录已过期，请重新登录；本机采集连接不受影响';
      } else {
        if (e.statusCode == 409) {
          _enrollmentConflict = true;
        }
        _notice = e.message;
      }
      return null;
    } catch (e) {
      _notice = e.toString();
      return null;
    } finally {
      _busy = false;
      notifyListeners();
    }
  }

  Future<void> refreshState() async {
    final s = await bridge.getState();
    _applyState(s);
  }

  Future<void> refreshAccountSilently() async {
    try {
      final res = await bridge.accountMe();
      _profile = res.me;
      _serverInfo = res.info;
      _applyState(res.state);
    } on BridgeException catch (e) {
      if (e.isUnauthorized) {
        _profile = null;
        _applyState(await bridge.getState());
      }
    } catch (_) {}
  }

  Future<bool> toggleSync() async {
    return (await _runBusy(() async {
          final next =
              _state.enabled
                  ? await bridge.pauseSync()
                  : await bridge.startSync();
          _applyState(next);
          return true;
        })) ??
        false;
  }

  Future<bool> pauseTemporarily({int minutes = 15}) async {
    return (await _runBusy(() async {
          final next = await bridge.pauseTemporarily(minutes: minutes);
          _applyState(next);
          return true;
        })) ??
        false;
  }

  Future<bool> setManualStatus(String text, {int minutes = 60}) async {
    return (await _runBusy(() async {
          final next = await bridge.setManualStatus(
            text,
            durationMinutes: minutes,
          );
          _applyState(next);
          _notice = text.trim().isEmpty ? '已清除手动状态' : '已更新手动状态';
          return true;
        })) ??
        false;
  }

  Future<bool> updateCollection(CollectionConfig config) async {
    return (await _runBusy(() async {
          final next = await bridge.setCollection(config);
          _applyState(next);
          return true;
        })) ??
        false;
  }

  Future<void> loadApps({bool includeIcons = true}) async {
    try {
      _apps = await bridge.refreshApps(includeIcons: includeIcons);
      notifyListeners();
    } catch (e) {
      _notice = e.toString();
      notifyListeners();
    }
  }

  Future<void> loadPlayers({bool includeIcons = true}) async {
    try {
      _players = await bridge.refreshPlayers(includeIcons: includeIcons);
      notifyListeners();
    } catch (e) {
      _notice = e.toString();
      notifyListeners();
    }
  }

  Future<void> pickMusicDirectory({String? uri}) async {
    await _runBusy(() async {
      _applyState(await bridge.pickMusicDirectory(uri: uri));
    });
  }

  Future<void> refreshLyrics() async {
    await _runBusy(() async {
      _applyState(await bridge.refreshLyrics());
      _notice = '歌词索引已刷新';
    });
  }

  Future<void> clearMusicLibrary() async {
    await _runBusy(() async {
      _applyState(await bridge.clearMusic());
      _notice = '已移除音乐目录';
    });
  }

  Future<void> loadUsageHistory({bool forceRefresh = true}) async {
    await _runBusy(() async {
      _usageHistory = await bridge.getUsageHistory(forceRefresh: forceRefresh);
    });
  }

  Future<void> clearUsageHistory() async {
    await _runBusy(() async {
      _applyState(await bridge.clearUsageHistory());
      _usageHistory = null;
      _notice = '已清除本机使用统计';
    });
  }

  Future<void> openPermission(String kind) async {
    await bridge.openPermission(kind);
    await refreshState();
  }

  Future<bool> checkServer(String endpoint) async {
    return (await _runBusy(() async {
          _serverInfo = await bridge.accountInfo(endpoint: endpoint);
          await bridge.saveSettings({'endpoint': endpoint});
          await refreshState();
          _notice = '服务连接正常，可登录或管理账号';
          return true;
        })) ??
        false;
  }

  Future<bool> login({
    required String endpoint,
    required String name,
    required String password,
  }) async {
    return (await _runBusy(() async {
          final res = await bridge.accountLogin(
            endpoint: endpoint,
            name: name,
            password: password,
          );
          _serverInfo = res.info;
          _profile = res.me;
          _applyState(res.state);
          _enrollmentConflict = false;
          if (res.recovery.isNotEmpty) {
            _recovery = RecoveryInfo(
              code: res.recovery,
              server: endpoint,
              name: name,
            );
          }
          _notice = '已登录账号 ${res.me.name}';
          return true;
        })) ??
        false;
  }

  Future<bool> register({
    required String endpoint,
    required String name,
    required String password,
  }) async {
    return (await _runBusy(() async {
          final res = await bridge.accountRegister(
            endpoint: endpoint,
            name: name,
            password: password,
          );
          _serverInfo = res.info;
          _profile = res.me;
          _applyState(res.state);
          _recovery =
              res.recovery.isNotEmpty
                  ? RecoveryInfo(code: res.recovery, server: endpoint, name: name)
                  : await bridge.getRecovery();
          _notice = '账号已注册，请妥善保存恢复码';
          return true;
        })) ??
        false;
  }

  Future<bool> recover({
    required String endpoint,
    required String name,
    required String password,
    required String recoveryCode,
  }) async {
    return (await _runBusy(() async {
          final res = await bridge.accountRecover(
            endpoint: endpoint,
            name: name,
            password: password,
            recovery: recoveryCode,
          );
          _profile = null;
          _applyState(res.state);
          _recovery = RecoveryInfo(
            code: res.recovery,
            server: endpoint,
            name: name,
          );
          _notice = '密码已重设，请保存新的恢复码后重新登录';
          return true;
        })) ??
        false;
  }

  Future<void> acknowledgeRecovery() async {
    await _runBusy(() async {
      await bridge.clearRecovery();
      _recovery = null;
      if (_state.hasAccountSession && !_state.connected) {
        _applyState(await bridge.accountEnroll());
        await refreshAccountSilently();
      }
    });
  }

  Future<void> refreshAccount() async {
    await _runBusy(() async {
      final res = await bridge.accountMe();
      _profile = res.me;
      _serverInfo = res.info;
      _applyState(res.state);
    });
  }

  Future<void> enrollDevice({bool forceNew = false}) async {
    await _runBusy(() async {
      _applyState(await bridge.accountEnroll(forceNew: forceNew));
      _enrollmentConflict = false;
      await refreshAccountSilently();
      _notice = '本机设备连接已更新';
    });
  }

  Future<void> logoutAccount() async {
    await _runBusy(() async {
      _applyState(await bridge.accountLogout());
      _profile = null;
      _bindCommand = '';
      scopeEditor.discardDraft();
      _notice = '已退出账号管理会话，本机采集连接保留';
    });
  }

  Future<void> disconnectDevice() async {
    await _runBusy(() async {
      _applyState(await bridge.accountDisconnect(keepAccountSession: true));
      _bindCommand = '';
      _enrollmentConflict = false;
      scopeEditor.discardDraft();
      await refreshAccountSilently();
      _notice = '本机已断开并清除设备凭据';
    });
  }

  Future<void> revokeDevice(String deviceId) async {
    await _runBusy(() async {
      await bridge.accountRequest(
        path: '/v1/accounts/devices/revoke',
        body: {'id': deviceId},
      );
      if (deviceId == _state.deviceId) {
        _applyState(await bridge.accountDisconnect(keepAccountSession: true));
      }
      await refreshAccountSilently();
      _notice = '已移除设备连接';
    });
  }

  Future<void> createBindCode(String groupId) async {
    await _runBusy(() async {
      final res = await bridge.accountRequest(
        path: '/v1/accounts/bind-code',
        body: {'group_id': groupId, 'consent': true},
      );
      final code = res['code'] as String? ?? '';
      final expiresIn = (res['expires_in'] as num?)?.toInt() ?? 600;
      _bindCommand = '/状态绑定 $code';
      _bindExpiresAt =
          DateTime.now().millisecondsSinceEpoch ~/ 1000 + expiresIn;
      _notice = '验证命令已生成，请在目标 QQ 群发送后点击刷新核对';
    });
  }

  Future<void> confirmPendingBind(String bindId, String groupId) async {
    await _runBusy(() async {
      await bridge.accountRequest(
        path: '/v1/accounts/bind-confirm',
        body: {'id': bindId},
      );
      _bindCommand = '';
      await refreshAccountSilently();
      final prof = _profile;
      if (prof != null) {
        scopeEditor.beginEdit(
          target: groupId,
          accountIdentity: accountIdentity,
          baseline: prof.groupScopes[groupId] ?? const <String>{},
          revision: prof.scopeRevision,
        );
      }
      _notice = 'QQ 身份已确认，请继续配置群可见范围';
    });
  }

  Future<void> revokeGroup(String groupId) async {
    await _runBusy(() async {
      await bridge.accountRequest(
        path: '/v1/accounts/groups/revoke',
        body: {'id': groupId},
      );
      await refreshAccountSilently();
      _notice = '已移除群 $groupId 的授权';
    });
  }

  Future<void> unbindQq() async {
    await _runBusy(() async {
      await bridge.accountRequest(
        path: '/v1/accounts/qq/unbind',
        body: <String, dynamic>{},
      );
      _bindCommand = '';
      await refreshAccountSilently();
      _notice = '已解除 QQ 绑定与全部群授权';
    });
  }

  Future<bool> saveActiveScope() async {
    final saved = await scopeEditor.save(
      bridge,
      endpoint:
          _state.nativeEndpoint.isNotEmpty
              ? _state.nativeEndpoint
              : _state.endpoint,
    );
    if (saved) {
      await refreshAccountSilently();
      _notice = '分享范围已保存';
    }
    return saved;
  }

  @override
  void dispose() {
    _stateSub?.cancel();
    super.dispose();
  }
}
