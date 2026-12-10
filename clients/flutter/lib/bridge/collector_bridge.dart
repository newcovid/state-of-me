import '../models/collector_state.dart';

class BridgeException implements Exception {
  const BridgeException({
    required this.message,
    this.statusCode,
    this.code,
    this.errorType,
  });

  final String message;
  final int? statusCode;
  final String? code;
  final String? errorType;

  bool get isConflict =>
      statusCode == 409 ||
      code == 'http_409' ||
      message.contains('其他地方更新') ||
      message.contains('冲突') ||
      message.contains('409');

  bool get isUnauthorized {
    if (statusCode == 401 || code == 'http_401') return true;
    if (statusCode != null || (code != null && code!.startsWith('http_'))) {
      return false;
    }
    return message.contains('登录已过期') || message.contains('已失效');
  }

  @override
  String toString() => message;
}

class AccountAuthResponse {
  const AccountAuthResponse({
    required this.recovery,
    required this.info,
    required this.me,
    required this.state,
  });

  final String recovery;
  final ServerInfo info;
  final AccountProfile me;
  final CollectorState state;
}

class AccountMeResponse {
  const AccountMeResponse({
    required this.me,
    required this.info,
    required this.state,
  });

  final AccountProfile me;
  final ServerInfo info;
  final CollectorState state;
}

class UpdateAuthContext {
  const UpdateAuthContext({
    this.endpoint = '',
    this.token = '',
    this.platform = '',
    this.arch = '',
    this.abis = const [],
    this.cacheDir = '',
  });

  final String endpoint;
  final String token;
  final String platform;
  final String arch;
  final List<String> abis;
  final String cacheDir;

  bool get hasAuth => endpoint.isNotEmpty && token.length >= 24;

  factory UpdateAuthContext.fromJson(Map<String, dynamic> json) {
    final rawAbis = json['abis'] as List? ?? const [];
    return UpdateAuthContext(
      endpoint: json['endpoint'] as String? ?? '',
      token: json['token'] as String? ?? '',
      platform: json['platform'] as String? ?? '',
      arch: json['arch'] as String? ?? '',
      abis: rawAbis.map((e) => e.toString()).where((e) => e.isNotEmpty).toList(growable: false),
      cacheDir: json['cache_dir'] as String? ?? '',
    );
  }
}

class ApkInstallResult {
  const ApkInstallResult({
    required this.launched,
    required this.needsPermission,
  });

  final bool launched;
  final bool needsPermission;
}

abstract class CollectorBridge {
  bool get isDesktop;
  Stream<CollectorState> get stateStream;

  Future<CollectorState> init({bool startSync = false});
  Future<void> shutdown({bool pause = false});
  Future<CollectorState> getState();
  Future<CollectorState> setCollection(CollectionConfig config);
  Future<CollectorState> startSync();
  Future<CollectorState> pauseSync();
  Future<CollectorState> pauseTemporarily({int minutes = 15});
  Future<CollectorState> setManualStatus(String text, {int durationMinutes = 60});
  Future<List<AppPickerItem>> refreshApps({bool includeIcons = false});
  Future<List<AppPickerItem>> refreshPlayers({bool includeIcons = false});
  Future<CollectorState> refreshLyrics();

  Future<Map<String, bool>> getPermissions();
  Future<bool> openPermission(String kind);
  Future<UsageHistoryData> getUsageHistory({bool forceRefresh = true});
  Future<CollectorState> clearUsageHistory();

  Future<CollectorState> pickMusicDirectory({String? uri});
  Future<CollectorState> refreshMusic();
  Future<CollectorState> clearMusic();

  Future<ServerInfo> accountInfo({String? endpoint});
  Future<AccountAuthResponse> accountLogin({
    required String endpoint,
    required String name,
    required String password,
    String? label,
  });
  Future<AccountAuthResponse> accountRegister({
    required String endpoint,
    required String name,
    required String password,
    String? label,
  });
  Future<({String recovery, CollectorState state})> accountRecover({
    required String endpoint,
    required String name,
    required String password,
    required String recovery,
  });
  Future<CollectorState> accountLogout();
  Future<AccountMeResponse> accountMe({String? endpoint});
  Future<CollectorState> accountEnroll({bool forceNew = false, String? label});
  Future<CollectorState> accountDisconnect({bool keepAccountSession = true});
  Future<Map<String, dynamic>> accountRequest({
    String? endpoint,
    required String path,
    Map<String, dynamic>? body,
    bool authenticated = true,
  });
  Future<RecoveryInfo?> getRecovery();
  Future<void> clearRecovery();

  Future<Map<String, dynamic>> getSettings();
  Future<Map<String, dynamic>> saveSettings(Map<String, dynamic> settings);

  Future<UpdateAuthContext> getUpdateAuth();
  Future<ApkInstallResult> installAndroidApk(String filePath);

  Future<void> dispose();
}
