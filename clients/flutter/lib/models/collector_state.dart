import 'dart:convert';

Map<String, dynamic> normalizeJsonMap(Object? raw) {
  if (raw is Map) {
    final out = <String, dynamic>{};
    raw.forEach((key, value) {
      if (key != null) {
        out[key.toString()] = _normalizeValue(value);
      }
    });
    return out;
  }
  return <String, dynamic>{};
}

dynamic _normalizeValue(Object? value) {
  if (value is Map) return normalizeJsonMap(value);
  if (value is List) return value.map(_normalizeValue).toList();
  return value;
}

List<String> _stringList(Object? raw) {
  if (raw is List) {
    return raw.where((e) => e != null).map((e) => e.toString()).toList();
  }
  return const [];
}

Map<String, String> _stringMap(Object? raw) {
  if (raw is Map) {
    final out = <String, String>{};
    raw.forEach((k, v) {
      if (k != null && v != null) {
        out[k.toString()] = v.toString();
      }
    });
    return out;
  }
  return const {};
}

int _intVal(Object? raw, [int fallback = 0]) {
  if (raw is int) return raw;
  if (raw is num) return raw.toInt();
  if (raw is String) return int.tryParse(raw) ?? fallback;
  return fallback;
}

double _doubleVal(Object? raw, [double fallback = 0.0]) {
  if (raw is double) return raw;
  if (raw is num) return raw.toDouble();
  if (raw is String) return double.tryParse(raw) ?? fallback;
  return fallback;
}

bool _boolVal(Object? raw, [bool fallback = false]) {
  if (raw is bool) return raw;
  if (raw is num) return raw != 0;
  if (raw is String) return raw.toLowerCase() == 'true';
  return fallback;
}

class CollectionConfig {
  const CollectionConfig({
    this.appMode = 'whitelist',
    this.apps = const [],
    this.appsBlocked = const [],
    this.appsCandidates = const [],
    this.appAliases = const {},
    this.appDetails = false,
    this.playersMode = 'whitelist',
    this.players = const [],
    this.playersBlocked = const [],
    this.playersCandidates = const [],
    this.preferredPlayer = '',
    this.presence = false,
    this.device = false,
    this.network = false,
    this.audio = false,
    this.resources = false,
    this.display = false,
    this.collectorHealth = false,
    this.whatPulse = false,
    this.whatPulsePort = 3490,
    this.idleMinutes = 3,
    this.music = false,
    this.musicDirectory = '',
    this.usageHistory = false,
    this.usageLocal = false,
  });

  final String appMode;
  final List<String> apps;
  final List<String> appsBlocked;
  final List<String> appsCandidates;
  final Map<String, String> appAliases;
  final bool appDetails;
  final String playersMode;
  final List<String> players;
  final List<String> playersBlocked;
  final List<String> playersCandidates;
  final String preferredPlayer;
  final bool presence;
  final bool device;
  final bool network;
  final bool audio;
  final bool resources;
  final bool display;
  final bool collectorHealth;
  final bool whatPulse;
  final int whatPulsePort;
  final int idleMinutes;
  final bool music;
  final String musicDirectory;
  final bool usageHistory;
  final bool usageLocal;

  CollectionConfig copyWith({
    String? appMode,
    List<String>? apps,
    List<String>? appsBlocked,
    List<String>? appsCandidates,
    Map<String, String>? appAliases,
    bool? appDetails,
    String? playersMode,
    List<String>? players,
    List<String>? playersBlocked,
    List<String>? playersCandidates,
    String? preferredPlayer,
    bool? presence,
    bool? device,
    bool? network,
    bool? audio,
    bool? resources,
    bool? display,
    bool? collectorHealth,
    bool? whatPulse,
    int? whatPulsePort,
    int? idleMinutes,
    bool? music,
    String? musicDirectory,
    bool? usageHistory,
    bool? usageLocal,
  }) {
    return CollectionConfig(
      appMode: appMode ?? this.appMode,
      apps: apps ?? this.apps,
      appsBlocked: appsBlocked ?? this.appsBlocked,
      appsCandidates: appsCandidates ?? this.appsCandidates,
      appAliases: appAliases ?? this.appAliases,
      appDetails: appDetails ?? this.appDetails,
      playersMode: playersMode ?? this.playersMode,
      players: players ?? this.players,
      playersBlocked: playersBlocked ?? this.playersBlocked,
      playersCandidates: playersCandidates ?? this.playersCandidates,
      preferredPlayer: preferredPlayer ?? this.preferredPlayer,
      presence: presence ?? this.presence,
      device: device ?? this.device,
      network: network ?? this.network,
      audio: audio ?? this.audio,
      resources: resources ?? this.resources,
      display: display ?? this.display,
      collectorHealth: collectorHealth ?? this.collectorHealth,
      whatPulse: whatPulse ?? this.whatPulse,
      whatPulsePort: whatPulsePort ?? this.whatPulsePort,
      idleMinutes: idleMinutes ?? this.idleMinutes,
      music: music ?? this.music,
      musicDirectory: musicDirectory ?? this.musicDirectory,
      usageHistory: usageHistory ?? this.usageHistory,
      usageLocal: usageLocal ?? this.usageLocal,
    );
  }

  factory CollectionConfig.fromSources(
    Map<String, dynamic> settings,
    Map<String, dynamic> collection,
  ) {
    final isAndroid = collection.isNotEmpty;
    if (isAndroid) {
      final players = _stringList(collection['players']);
      final playersBlocked = _stringList(collection['players_blocked']);
      final playersMode = collection['players_mode'] as String? ?? 'whitelist';
      return CollectionConfig(
        appMode: collection['apps_mode'] as String? ?? 'whitelist',
        apps: _stringList(collection['apps']),
        appsBlocked: _stringList(collection['apps_blocked']),
        appsCandidates: _stringList(collection['apps_candidates']),
        appDetails: _boolVal(collection['app_details']),
        playersMode: playersMode,
        players: players,
        playersBlocked: playersBlocked,
        playersCandidates: _stringList(collection['players_candidates']),
        music: playersMode != 'off',
        musicDirectory: collection['tree'] as String? ?? '',
        device: _boolVal(collection['device_state']),
        network: _boolVal(collection['network']),
        audio: _boolVal(collection['audio']),
        resources: _boolVal(collection['resources']),
        collectorHealth: _boolVal(collection['collector_health']),
        usageHistory: _boolVal(collection['usage_history']),
        usageLocal: _boolVal(collection['usage_local']),
      );
    }

    return CollectionConfig(
      appMode: settings['app_mode'] as String? ?? 'whitelist',
      apps: _stringList(settings['apps']),
      appAliases: _stringMap(settings['app_aliases']),
      players: _stringList(settings['players']),
      preferredPlayer: settings['preferred_player'] as String? ?? '',
      presence: _boolVal(settings['presence']),
      device: _boolVal(settings['device']),
      network: _boolVal(settings['network']),
      audio: _boolVal(settings['audio']),
      resources: _boolVal(settings['resources']),
      display: _boolVal(settings['display']),
      whatPulse: _boolVal(settings['whatpulse']),
      whatPulsePort: _intVal(settings['whatpulse_port'], 3490),
      idleMinutes: _intVal(settings['idle_minutes'], 3),
      music: _boolVal(settings['music']),
      musicDirectory: settings['music_directory'] as String? ?? '',
    );
  }

  Map<String, dynamic> toWindowsParams() {
    return {
      'app_mode': appMode,
      'apps': apps,
      'app_aliases': appAliases,
      'players': players,
      'preferred_player': preferredPlayer,
      'presence': presence,
      'device': device,
      'network': network,
      'audio': audio,
      'resources': resources,
      'display': display,
      'whatpulse': whatPulse,
      'whatpulse_port': whatPulsePort,
      'idle_minutes': idleMinutes,
      'music': music,
      'music_directory': musicDirectory,
    };
  }

  Map<String, dynamic> toAndroidParams() {
    return {
      'apps_mode': appMode,
      'apps': apps,
      'apps_blocked': appsBlocked,
      'apps_candidates': appsCandidates,
      'app_details': appDetails,
      'players_mode': playersMode,
      'players': players,
      'players_blocked': playersBlocked,
      'players_candidates': playersCandidates,
      'device_state': device,
      'network': network,
      'audio': audio,
      'resources': resources,
      'collector_health': collectorHealth,
      'usage_history': usageHistory,
      'usage_local': usageLocal,
    };
  }
}

class LyricLine {
  const LyricLine({required this.atMs, required this.text});
  final int atMs;
  final String text;

  factory LyricLine.fromJson(Map<String, dynamic> json) {
    return LyricLine(
      atMs: _intVal(json['at_ms']),
      text: json['text'] as String? ?? '',
    );
  }
}

class LyricWindow {
  const LyricWindow({
    required this.startMs,
    required this.endMs,
    required this.lines,
  });

  final int startMs;
  final int endMs;
  final List<LyricLine> lines;

  factory LyricWindow.fromJson(Map<String, dynamic> json) {
    final rawLines = json['lines'] as List? ?? const [];
    return LyricWindow(
      startMs: _intVal(json['start_ms']),
      endMs: _intVal(json['end_ms']),
      lines: rawLines
          .whereType<Map>()
          .map((e) => LyricLine.fromJson(normalizeJsonMap(e)))
          .toList(growable: false),
    );
  }
}

class MusicPreview {
  const MusicPreview({
    required this.playing,
    required this.playbackStatus,
    required this.mediaKind,
    required this.title,
    required this.artist,
    required this.album,
    required this.player,
    required this.positionMs,
    required this.durationMs,
    required this.playbackRate,
    required this.positionKnown,
    required this.lyric,
    required this.lyricStatus,
    this.lyricWindow,
  });

  final bool playing;
  final String playbackStatus;
  final String mediaKind;
  final String title;
  final String artist;
  final String album;
  final String player;
  final int positionMs;
  final int durationMs;
  final double playbackRate;
  final bool positionKnown;
  final String lyric;
  final String lyricStatus;
  final LyricWindow? lyricWindow;

  bool get isActivelyPlaying =>
      playing && (playbackStatus.isEmpty || playbackStatus == 'playing' || playbackStatus == 'unknown');

  factory MusicPreview.fromJson(Map<String, dynamic> json) {
    final lwRaw = json['lyric_window'];
    return MusicPreview(
      playing: _boolVal(json['playing']),
      playbackStatus: json['playback_status'] as String? ?? '',
      mediaKind: json['media_kind'] as String? ?? '',
      title: json['title'] as String? ?? '',
      artist: json['artist'] as String? ?? '',
      album: json['album'] as String? ?? '',
      player: json['player'] as String? ?? '',
      positionMs: _intVal(json['position_ms']),
      durationMs: _intVal(json['duration_ms']),
      playbackRate: _doubleVal(json['playback_rate'], 1.0),
      positionKnown: _boolVal(json['position_known'], true),
      lyric: json['lyric'] as String? ?? '',
      lyricStatus: json['lyric_status'] as String? ?? '',
      lyricWindow:
          lwRaw is Map ? LyricWindow.fromJson(normalizeJsonMap(lwRaw)) : null,
    );
  }
}

class PreviewSnapshot {
  const PreviewSnapshot({
    this.hidden = true,
    this.app = '',
    this.appLabel = '',
    this.activeForMs = 0,
    this.music,
    this.batteryPresent,
    this.batteryPercent,
    this.charging,
    this.acConnected,
    this.powerSave,
    this.screenOn,
    this.locked,
    this.networkSummary = '',
    this.audioSummary = '',
    this.cpuPercent,
    this.memoryPercent,
    this.usageSummary = const {},
    this.raw = const {},
  });

  final bool hidden;
  final String app;
  final String appLabel;
  final int activeForMs;
  final MusicPreview? music;
  final bool? batteryPresent;
  final int? batteryPercent;
  final bool? charging;
  final bool? acConnected;
  final bool? powerSave;
  final bool? screenOn;
  final bool? locked;
  final String networkSummary;
  final String audioSummary;
  final double? cpuPercent;
  final double? memoryPercent;
  final Map<String, dynamic> usageSummary;
  final Map<String, dynamic> raw;

  factory PreviewSnapshot.fromJson(Map<String, dynamic>? rawMap) {
    if (rawMap == null || rawMap.isEmpty) {
      return const PreviewSnapshot();
    }
    final appDetails =
        rawMap['app_details'] is Map
            ? normalizeJsonMap(rawMap['app_details'])
            : const <String, dynamic>{};
    final musicMap =
        rawMap['music'] is Map ? normalizeJsonMap(rawMap['music']) : null;
    final deviceMap =
        rawMap['device_state'] is Map
            ? normalizeJsonMap(rawMap['device_state'])
            : const <String, dynamic>{};
    final networkMap =
        rawMap['network'] is Map
            ? normalizeJsonMap(rawMap['network'])
            : const <String, dynamic>{};
    final audioMap =
        rawMap['audio'] is Map
            ? normalizeJsonMap(rawMap['audio'])
            : const <String, dynamic>{};
    final resourcesMap =
        rawMap['resources'] is Map
            ? normalizeJsonMap(rawMap['resources'])
            : const <String, dynamic>{};
    final usageSummaryMap =
        rawMap['usage_summary'] is Map
            ? normalizeJsonMap(rawMap['usage_summary'])
            : const <String, dynamic>{};

    final netParts = <String>[];
    final transports = _stringList(networkMap['transports']);
    if (networkMap['connected'] == true) {
      if (transports.isNotEmpty) {
        final concrete = transports.where((t) => t != 'other').toList();
        final effective = concrete.isNotEmpty ? concrete : transports;
        netParts.add(effective.map(_transportLabel).toSet().join(' / '));
      } else {
        netParts.add(networkMap['type']?.toString() ?? '已连接');
      }
      if (networkMap['validated'] == false) {
        netParts.add('无互联网');
      }
      if (networkMap['metered'] == true) {
        netParts.add('按流量计费');
      }
    } else if (networkMap.containsKey('connected')) {
      netParts.add('离线');
    }
    if (networkMap['wifi_ssid'] is String &&
        (networkMap['wifi_ssid'] as String).isNotEmpty) {
      netParts.add(networkMap['wifi_ssid'] as String);
    }

    final audioParts = <String>[];
    final isMuted =
        audioMap.containsKey('media_muted')
            ? _boolVal(audioMap['media_muted'])
            : _boolVal(audioMap['muted']);
    final volRaw = audioMap['music_volume_percent'] ?? audioMap['volume_percent'];
    if (isMuted) {
      audioParts.add('静音');
    } else if (volRaw != null) {
      audioParts.add('音量 ${_intVal(volRaw)}%');
    }
    final defaultOutputForm = audioMap['default_output_form'] as String?;
    final legacyOutputDevice = audioMap['output_device'] as String?;
    final outputTypes = _stringList(audioMap['connected_output_types']);
    if (defaultOutputForm != null && defaultOutputForm.isNotEmpty) {
      audioParts.add(_audioOutputLabel(defaultOutputForm));
    } else if (legacyOutputDevice != null && legacyOutputDevice.isNotEmpty) {
      audioParts.add(legacyOutputDevice);
    } else if (outputTypes.isNotEmpty) {
      audioParts.add(outputTypes.map(_audioOutputLabel).join(' / '));
    }
    final ringerMode = audioMap['ringer_mode'] as String?;
    if (ringerMode == 'silent') {
      audioParts.add('响铃静音');
    } else if (ringerMode == 'vibrate') {
      audioParts.add('振动');
    }
    final interruptionFilter = audioMap['interruption_filter'] as String?;
    if (interruptionFilter != null &&
        interruptionFilter.isNotEmpty &&
        interruptionFilter != 'all' &&
        interruptionFilter != 'unknown') {
      audioParts.add('勿扰:$interruptionFilter');
    }
    if (audioMap['active_output_sessions'] != null) {
      final sessions = _intVal(audioMap['active_output_sessions']);
      if (sessions > 0) {
        audioParts.add('$sessions 路活跃输出');
      }
    }

    double? memoryPercent;
    if (resourcesMap.containsKey('memory_percent')) {
      memoryPercent = _doubleVal(resourcesMap['memory_percent']);
    } else if (resourcesMap['total_memory_mib'] != null &&
        resourcesMap['available_memory_mib'] != null) {
      final totalMem = _doubleVal(resourcesMap['total_memory_mib']);
      final availMem = _doubleVal(resourcesMap['available_memory_mib']);
      if (totalMem > 0) {
        memoryPercent = ((totalMem - availMem) / totalMem * 100.0).clamp(
          0.0,
          100.0,
        );
      }
    }

    return PreviewSnapshot(
      hidden: _boolVal(rawMap['hidden'], false),
      app: rawMap['app'] as String? ?? '',
      appLabel: appDetails['label'] as String? ?? '',
      activeForMs: _intVal(appDetails['active_for_ms']),
      music: musicMap == null ? null : MusicPreview.fromJson(musicMap),
      batteryPresent:
          deviceMap.containsKey('battery_present')
              ? _boolVal(deviceMap['battery_present'])
              : null,
      batteryPercent:
          deviceMap.containsKey('battery_percent')
              ? _intVal(deviceMap['battery_percent'])
              : null,
      charging:
          deviceMap.containsKey('charging')
              ? _boolVal(deviceMap['charging'])
              : null,
      acConnected:
          deviceMap.containsKey('ac_connected')
              ? _boolVal(deviceMap['ac_connected'])
              : null,
      powerSave:
          deviceMap.containsKey('power_save')
              ? _boolVal(deviceMap['power_save'])
              : null,
      screenOn:
          deviceMap.containsKey('screen_on')
              ? _boolVal(deviceMap['screen_on'])
              : null,
      locked:
          deviceMap.containsKey('locked')
              ? _boolVal(deviceMap['locked'])
              : null,
      networkSummary: netParts.join(' · '),
      audioSummary: audioParts.join(' · '),
      cpuPercent:
          resourcesMap.containsKey('cpu_percent')
              ? _doubleVal(resourcesMap['cpu_percent'])
              : null,
      memoryPercent: memoryPercent,
      usageSummary: usageSummaryMap,
      raw: rawMap,
    );
  }

  static String _transportLabel(String raw) {
    return switch (raw) {
      'wifi' => 'Wi-Fi',
      'cellular' => '蜂窝网络',
      'ethernet' => '以太网',
      'vpn' => 'VPN',
      'bluetooth' => '蓝牙',
      'other' => '其他网络',
      _ => raw,
    };
  }

  static String _audioOutputLabel(String raw) {
    return switch (raw) {
      'speaker' => '扬声器',
      'headphones' => '耳机',
      'headset' => '耳麦',
      'bluetooth' => '蓝牙音频',
      'wired' => '有线音频',
      'usb' => 'USB 音频',
      'hdmi' => 'HDMI',
      'digital' => '数字输出',
      'line' => '线路输出',
      'other' => '其他设备',
      _ => raw,
    };
  }
}

class CollectorState {
  const CollectorState({
    this.status = '尚未连接账号，请在设置页登录',
    this.enabled = false,
    this.connected = false,
    this.connectionInvalid = false,
    this.account = '',
    this.endpoint = '',
    this.deviceId = '',
    this.nativeAccount = '',
    this.nativeEndpoint = '',
    this.hasAccountSession = false,
    this.accountSessionExpiresAt = 0,
    this.pausedUntil = 0,
    this.collections = 0,
    this.uploads = 0,
    this.skipped = 0,
    this.bytes = 0,
    this.appStatus = '',
    this.mediaCapability = '',
    this.whatPulseStatus = '',
    this.lyricStatus = '',
    this.lyricLabel = '',
    this.libraryStatus = '',
    this.usageSyncStatus = '',
    this.collectionSummary = '',
    this.statisticsSummary = '',
    this.manualText = '',
    this.manualUntil = 0,
    this.autoStart = false,
    this.autoStartSilent = false,
    this.enrollmentId = '',
    this.previewFresh = false,
    this.preview = const PreviewSnapshot(),
    this.collection = const CollectionConfig(),
    this.permissions = const {},
    this.additionalSettings = const {},
  });

  final String status;
  final bool enabled;
  final bool connected;
  final bool connectionInvalid;
  final String account;
  final String endpoint;
  final String deviceId;
  final String nativeAccount;
  final String nativeEndpoint;
  final bool hasAccountSession;
  final int accountSessionExpiresAt;
  final int pausedUntil;
  final int collections;
  final int uploads;
  final int skipped;
  final int bytes;
  final String appStatus;
  final String mediaCapability;
  final String whatPulseStatus;
  final String lyricStatus;
  final String lyricLabel;
  final String libraryStatus;
  final String usageSyncStatus;
  final String collectionSummary;
  final String statisticsSummary;
  final String manualText;
  final int manualUntil;
  final bool autoStart;
  final bool autoStartSilent;
  final String enrollmentId;
  final bool previewFresh;
  final PreviewSnapshot preview;
  final CollectionConfig collection;
  final Map<String, bool> permissions;
  final Map<String, dynamic> additionalSettings;

  bool get isTemporarilyPaused =>
      !enabled && pausedUntil > DateTime.now().millisecondsSinceEpoch ~/ 1000;

  factory CollectorState.fromJson(Map<String, dynamic> json) {
    final settings =
        json['settings'] is Map
            ? normalizeJsonMap(json['settings'])
            : const <String, dynamic>{};
    final collectionMap =
        json['collection'] is Map
            ? normalizeJsonMap(json['collection'])
            : const <String, dynamic>{};
    final previewMap =
        json['preview'] is Map ? normalizeJsonMap(json['preview']) : null;
    final permsRaw =
        json['permissions'] is Map
            ? normalizeJsonMap(json['permissions'])
            : const <String, dynamic>{};
    final perms = <String, bool>{
      for (final entry in permsRaw.entries) entry.key: _boolVal(entry.value),
    };
    final additional =
        settings['additional_settings'] is Map
            ? normalizeJsonMap(settings['additional_settings'])
            : const <String, dynamic>{};

    return CollectorState(
      status: json['status'] as String? ?? '',
      enabled: _boolVal(json['enabled']),
      connected: _boolVal(json['connected']),
      connectionInvalid: _boolVal(json['connection_invalid']),
      account: json['account'] as String? ?? '',
      endpoint: json['endpoint'] as String? ?? '',
      deviceId: json['device_id'] as String? ?? '',
      nativeAccount: json['native_account'] as String? ?? '',
      nativeEndpoint: json['native_endpoint'] as String? ?? '',
      hasAccountSession: _boolVal(json['has_account_session']),
      accountSessionExpiresAt: _intVal(json['account_session_expires_at']),
      pausedUntil: _intVal(json['paused_until']),
      collections: _intVal(json['collections']),
      uploads: _intVal(json['uploads']),
      skipped: _intVal(json['skipped']),
      bytes: _intVal(json['bytes']),
      appStatus: json['app_status'] as String? ?? '',
      mediaCapability: json['media_capability'] as String? ?? '',
      whatPulseStatus: json['whatpulse_status'] as String? ?? '',
      lyricStatus: json['lyric_status'] as String? ?? '',
      lyricLabel: json['lyric_label'] as String? ?? '',
      libraryStatus: json['library_status'] as String? ?? '',
      usageSyncStatus: json['usage_sync_status'] as String? ?? '',
      collectionSummary: json['collection_summary'] as String? ?? '',
      statisticsSummary: json['statistics_summary'] as String? ?? '',
      manualText: settings['manual_text'] as String? ?? '',
      manualUntil: _intVal(settings['manual_until']),
      autoStart: _boolVal(settings['auto_start']),
      autoStartSilent: _boolVal(settings['auto_start_silent']),
      enrollmentId: settings['enrollment_id'] as String? ?? '',
      previewFresh: _boolVal(json['preview_fresh'], previewMap != null && !(previewMap['hidden'] == true)),
      preview: PreviewSnapshot.fromJson(previewMap),
      collection: CollectionConfig.fromSources(settings, collectionMap),
      permissions: perms,
      additionalSettings: additional,
    );
  }
}

class AppPickerItem {
  const AppPickerItem({
    required this.id,
    required this.label,
    required this.selected,
    this.blocked = false,
    this.alias = '',
    this.iconBase64,
  });

  final String id;
  final String label;
  final bool selected;
  final bool blocked;
  final String alias;
  final String? iconBase64;

  factory AppPickerItem.fromJson(Map<String, dynamic> json) {
    return AppPickerItem(
      id: (json['id'] ?? json['package'] ?? '') as String,
      label: (json['label'] ?? json['id'] ?? json['package'] ?? '') as String,
      selected: _boolVal(json['selected']),
      blocked: _boolVal(json['blocked']),
      alias: json['alias'] as String? ?? '',
      iconBase64: json['icon_base64'] as String?,
    );
  }
}

class DeviceInfo {
  const DeviceInfo({
    required this.id,
    required this.label,
    required this.platform,
    required this.phase,
  });

  final String id;
  final String label;
  final String platform;
  final String phase;

  factory DeviceInfo.fromJson(Map<String, dynamic> json) {
    return DeviceInfo(
      id: json['id'] as String? ?? '',
      label: json['label'] as String? ?? '',
      platform: json['platform'] as String? ?? '',
      phase: json['phase'] as String? ?? '',
    );
  }
}

class PendingBind {
  const PendingBind({
    required this.id,
    required this.qq,
    required this.groupId,
  });

  final String id;
  final String qq;
  final String groupId;

  factory PendingBind.fromJson(Map<String, dynamic> json) {
    return PendingBind(
      id: json['id'] as String? ?? '',
      qq: json['qq'] as String? ?? '',
      groupId: json['group_id'] as String? ?? '',
    );
  }
}

class AccountProfile {
  const AccountProfile({
    required this.name,
    required this.scopeRevision,
    required this.publicFields,
    required this.groups,
    required this.groupScopes,
    required this.qq,
    required this.pending,
    required this.devices,
  });

  final String name;
  final int scopeRevision;
  final Set<String> publicFields;
  final List<String> groups;
  final Map<String, Set<String>> groupScopes;
  final List<String> qq;
  final List<PendingBind> pending;
  final List<DeviceInfo> devices;

  factory AccountProfile.fromJson(Map<String, dynamic> json) {
    final rawGroupScopes =
        json['group_scopes'] is Map
            ? normalizeJsonMap(json['group_scopes'])
            : const <String, dynamic>{};
    final groupScopes = <String, Set<String>>{};
    rawGroupScopes.forEach((k, v) {
      groupScopes[k] = _stringList(v).toSet();
    });

    final rawPending = json['pending'] as List? ?? const [];
    final rawDevices = json['devices'] as List? ?? const [];

    return AccountProfile(
      name: json['name'] as String? ?? '',
      scopeRevision: _intVal(json['scope_revision']),
      publicFields: _stringList(json['public_fields']).toSet(),
      groups: _stringList(json['groups']),
      groupScopes: groupScopes,
      qq: _stringList(json['qq']),
      pending: rawPending
          .whereType<Map>()
          .map((e) => PendingBind.fromJson(normalizeJsonMap(e)))
          .toList(growable: false),
      devices: rawDevices
          .whereType<Map>()
          .map((e) => DeviceInfo.fromJson(normalizeJsonMap(e)))
          .toList(growable: false),
    );
  }
}

class ServerInfo {
  const ServerInfo({
    required this.registration,
    required this.groups,
    required this.version,
    required this.sse,
    this.hostedUpdates = false,
  });

  final bool registration;
  final List<String> groups;
  final String version;
  final bool sse;
  final bool hostedUpdates;

  factory ServerInfo.fromJson(Map<String, dynamic> json) {
    return ServerInfo(
      registration: _boolVal(json['registration']),
      groups: _stringList(json['groups']),
      version: json['version'] as String? ?? '',
      sse: _boolVal(json['sse']),
      hostedUpdates: _boolVal(json['hosted_updates']),
    );
  }
}

class RecoveryInfo {
  const RecoveryInfo({
    required this.code,
    this.server = '',
    this.name = '',
  });

  final String code;
  final String server;
  final String name;
}

class UsageAppEntry {
  const UsageAppEntry({
    required this.packageName,
    required this.label,
    required this.foregroundMs,
  });

  final String packageName;
  final String label;
  final int foregroundMs;

  factory UsageAppEntry.fromJson(Map<String, dynamic> json) {
    return UsageAppEntry(
      packageName: json['package'] as String? ?? '',
      label: (json['label'] ?? json['package'] ?? '') as String,
      foregroundMs: _intVal(json['foreground_ms']),
    );
  }
}

class UsageDayRecord {
  const UsageDayRecord({
    required this.date,
    required this.screenMs,
    required this.unlockedMs,
    required this.knownMs,
    required this.unlocks,
    required this.hourlyScreenMs,
    required this.apps,
  });

  final String date;
  final int screenMs;
  final int unlockedMs;
  final int knownMs;
  final int unlocks;
  final List<int> hourlyScreenMs;
  final List<UsageAppEntry> apps;

  factory UsageDayRecord.fromJson(Map<String, dynamic> json) {
    final rawHourly = json['hourly_screen_ms'] as List? ?? const [];
    final rawApps = json['apps'] as List? ?? const [];
    return UsageDayRecord(
      date: json['date'] as String? ?? '',
      screenMs: _intVal(json['screen_ms']),
      unlockedMs: _intVal(json['unlocked_ms']),
      knownMs: _intVal(json['known_ms']),
      unlocks: _intVal(json['unlocks']),
      hourlyScreenMs: rawHourly.map((e) => _intVal(e)).toList(growable: false),
      apps: rawApps
          .whereType<Map>()
          .map((e) => UsageAppEntry.fromJson(normalizeJsonMap(e)))
          .toList(growable: false),
    );
  }
}

class UsageHistoryData {
  const UsageHistoryData({
    required this.timezone,
    required this.firstEventAt,
    required this.days,
  });

  final String timezone;
  final int firstEventAt;
  final List<UsageDayRecord> days;

  factory UsageHistoryData.fromJson(Map<String, dynamic> json) {
    final rawDays = json['days'] as List? ?? const [];
    return UsageHistoryData(
      timezone: json['timezone'] as String? ?? 'UTC',
      firstEventAt: _intVal(json['first_event_at']),
      days: rawDays
          .whereType<Map>()
          .map((e) => UsageDayRecord.fromJson(normalizeJsonMap(e)))
          .toList(growable: false),
    );
  }

  static UsageHistoryData? tryParse(String raw) {
    try {
      final decoded = jsonDecode(raw);
      if (decoded is Map) {
        return UsageHistoryData.fromJson(normalizeJsonMap(decoded));
      }
    } catch (_) {}
    return null;
  }
}
