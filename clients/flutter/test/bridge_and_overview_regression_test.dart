import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:state_of_me/bridge/collector_bridge.dart';
import 'package:state_of_me/bridge/mock_collector_bridge.dart';
import 'package:state_of_me/models/collector_state.dart';
import 'package:state_of_me/pages/collection_page.dart';
import 'package:state_of_me/pages/overview_page.dart';
import 'package:state_of_me/state/account_store.dart';
import 'package:state_of_me/state/scope_editor_store.dart';
import 'package:state_of_me/theme/flclash_theme.dart';

class _AutoStartSpyBridge extends MockCollectorBridge {
  _AutoStartSpyBridge({super.isDesktop = true});

  Map<String, dynamic>? lastSavedSettings;

  @override
  Future<Map<String, dynamic>> saveSettings(
    Map<String, dynamic> settings,
  ) async {
    lastSavedSettings = Map<String, dynamic>.from(settings);
    return super.saveSettings(settings);
  }
}

void main() {
  group('PreviewSnapshot catalog.json schema & OverviewPage', () {
    test('parses real Windows & Android network, audio, and resources payloads', () {
      final winSnap = PreviewSnapshot.fromJson({
        'hidden': false,
        'app': 'Code',
        'app_details': {'label': 'Visual Studio Code', 'active_for_ms': 12000},
        'network': {
          'connected': true,
          'validated': true,
          'metered': false,
          'transports': ['ethernet', 'vpn'],
        },
        'audio': {
          'default_output_form': 'headphones',
          'active_output_sessions': 2,
          'music_volume_percent': 65,
          'media_muted': false,
        },
        'resources': {
          'cpu_percent': 24.6,
          'available_memory_mib': 8192,
          'total_memory_mib': 32768,
        },
      });
      expect(winSnap.networkSummary, '以太网 / VPN');
      expect(winSnap.audioSummary, contains('音量 65%'));
      expect(winSnap.audioSummary, contains('耳机'));
      expect(winSnap.audioSummary, contains('2 路活跃输出'));
      expect(winSnap.cpuPercent, closeTo(24.6, 0.01));
      expect(winSnap.memoryPercent, closeTo(75.0, 0.01));

      final androidSnap = PreviewSnapshot.fromJson({
        'hidden': false,
        'app': 'com.example.reader',
        'network': {
          'connected': true,
          'validated': false,
          'metered': true,
          'transports': ['cellular'],
        },
        'audio': {
          'music_volume_percent': 0,
          'media_muted': true,
          'ringer_mode': 'vibrate',
          'connected_output_types': ['bluetooth'],
        },
        'resources': {
          'available_memory_mib': 2048,
          'total_memory_mib': 8192,
        },
      });
      expect(androidSnap.networkSummary, '蜂窝网络 · 无互联网 · 按流量计费');
      expect(androidSnap.audioSummary, contains('静音'));
      expect(androidSnap.audioSummary, contains('蓝牙音频'));
      expect(androidSnap.audioSummary, contains('振动'));
      expect(androidSnap.cpuPercent, isNull);
      expect(androidSnap.memoryPercent, closeTo(75.0, 0.01));

      // Desktop without battery + redundant 'other' transport
      final desktopNoBattery = PreviewSnapshot.fromJson({
        'hidden': false,
        'app': 'QQ',
        'device_state': {
          'battery_present': false,
          'battery_percent': 0,
          'ac_connected': true,
          'charging': false,
        },
        'network': {
          'connected': true,
          'validated': true,
          'metered': false,
          'transports': ['other', 'ethernet'],
        },
      });
      expect(desktopNoBattery.batteryPresent, isFalse);
      expect(desktopNoBattery.networkSummary, '以太网');

      final otherOnlyNet = PreviewSnapshot.fromJson({
        'hidden': false,
        'network': {
          'connected': true,
          'validated': true,
          'metered': false,
          'transports': ['other'],
        },
      });
      expect(otherOnlyNet.networkSummary, '其他网络');
    });

    testWidgets('OverviewPage desktop Bento renders AC power for battery-less PC', (
      tester,
    ) async {
      await tester.binding.setSurfaceSize(const Size(1280, 800));
      addTearDown(() => tester.binding.setSurfaceSize(null));

      final snap = PreviewSnapshot.fromJson({
        'hidden': false,
        'app': 'QQ',
        'device_state': {
          'battery_present': false,
          'battery_percent': 0,
          'ac_connected': true,
          'charging': false,
        },
        'network': {
          'connected': true,
          'validated': true,
          'metered': false,
          'transports': ['other', 'ethernet'],
        },
        'resources': {
          'cpu_percent': 13.0,
          'available_memory_mib': 8960,
          'total_memory_mib': 16000,
        },
        'usage_summary': {
          'keys': 2051,
          'clicks': 989,
          'keys_per_second': 0.0,
          'clicks_per_second': 0.0,
        },
      });

      final bridge = MockCollectorBridge(
        isDesktop: true,
        initialState: CollectorState(
          status: '已同步 16:37:17',
          enabled: true,
          connected: true,
          account: '280310454',
          endpoint: 'https://mchaut.top/presence',
          previewFresh: true,
          preview: snap,
        ),
      );
      addTearDown(bridge.dispose);
      final store = AccountStore(
        bridge: bridge,
        scopeEditor: ScopeEditorStore(),
      );
      addTearDown(store.dispose);
      await store.initialize();

      await tester.pumpWidget(
        MaterialApp(
          theme: FlClashTheme.build(
            mode: ThemeModeOption.pureBlack,
            preset: SeedPreset.indigoSlate,
          ),
          home: Scaffold(
            body: SingleChildScrollView(
              padding: const EdgeInsets.all(20),
              child: OverviewPage(
                store: store,
                onOpenSettings: () {},
                onOpenCollection: () {},
              ),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();

      expect(find.text('外接电源'), findsOneWidget);
      expect(find.text('无电池 · 桌面供电'), findsOneWidget);
      expect(find.text('0%'), findsNothing);
      expect(find.text('以太网'), findsOneWidget);
      expect(find.text('本机采集范围'), findsOneWidget);
      expect(find.text('2051 次'), findsOneWidget);
      expect(find.text('989 次'), findsOneWidget);
    });

    testWidgets('OverviewPage renders real catalog metrics and advances playing progress', (
      tester,
    ) async {
      var fakeNow = DateTime(2026, 12, 10, 12, 0, 0);
      final initialSnap = PreviewSnapshot.fromJson({
        'hidden': false,
        'app': 'Code',
        'app_details': {'label': 'Visual Studio Code', 'active_for_ms': 60000},
        'network': {
          'connected': true,
          'validated': true,
          'metered': false,
          'transports': ['wifi'],
        },
        'audio': {
          'default_output_form': 'headphones',
          'music_volume_percent': 48,
          'media_muted': false,
        },
        'resources': {
          'available_memory_mib': 4096,
          'total_memory_mib': 16384,
        },
        'music': {
          'playing': true,
          'playback_status': 'playing',
          'media_kind': 'music',
          'title': 'Studio Track',
          'artist': 'Artist',
          'player': 'Player',
          'position_ms': 10000,
          'duration_ms': 120000,
          'playback_rate': 1.5,
          'position_known': true,
        },
      });

      final bridge = MockCollectorBridge(
        isDesktop: false,
        initialState: CollectorState(
          status: '正在同步',
          enabled: true,
          connected: true,
          account: 'alice',
          endpoint: 'https://status.example.test',
          previewFresh: true,
          preview: initialSnap,
        ),
      );
      addTearDown(bridge.dispose);
      final scopeEditor = ScopeEditorStore();
      final store = AccountStore(bridge: bridge, scopeEditor: scopeEditor);
      addTearDown(store.dispose);
      await store.initialize();

      await tester.pumpWidget(
        MaterialApp(
          theme: FlClashTheme.build(
            mode: ThemeModeOption.dark,
            preset: SeedPreset.indigoSlate,
          ),
          home: Scaffold(
            body: SingleChildScrollView(
              child: OverviewPage(
                store: store,
                onOpenSettings: () {},
                onOpenCollection: () {},
                nowProvider: () => fakeNow,
              ),
            ),
          ),
        ),
      );
      await tester.pump();

      expect(find.text('Wi-Fi'), findsOneWidget);
      expect(find.textContaining('音量 48%'), findsOneWidget);
      expect(find.text('内存 75%'), findsOneWidget);
      expect(find.text('音频状态未启用'), findsNothing);
      expect(find.text('0:10'), findsOneWidget);

      // Advance fake clock + timer ticks by 4 seconds (1.5x rate -> +6s => 0:16).
      fakeNow = fakeNow.add(const Duration(seconds: 4));
      await tester.pump(const Duration(milliseconds: 500));
      expect(find.text('0:16'), findsOneWidget);

      // Pause playback: position must freeze and ignore subsequent clock advances.
      bridge.pushState(
        CollectorState(
          status: '正在同步',
          enabled: true,
          connected: true,
          account: 'alice',
          endpoint: 'https://status.example.test',
          previewFresh: true,
          preview: PreviewSnapshot.fromJson({
            ...initialSnap.raw,
            'music': {
              ...(initialSnap.raw['music'] as Map),
              'playing': false,
              'playback_status': 'paused',
              'position_ms': 16000,
            },
          }),
        ),
      );
      await tester.pump();
      expect(find.text('0:16'), findsOneWidget);

      fakeNow = fakeNow.add(const Duration(seconds: 10));
      await tester.pump(const Duration(seconds: 2));
      expect(find.text('0:16'), findsOneWidget);
    });

    testWidgets('OverviewPage freezes progress when positionKnown is false', (
      tester,
    ) async {
      var fakeNow = DateTime(2026, 12, 10, 12, 0, 0);
      final bridge = MockCollectorBridge(
        isDesktop: true,
        initialState: CollectorState(
          status: '正在同步',
          enabled: true,
          connected: true,
          account: 'alice',
          endpoint: 'https://status.example.test',
          previewFresh: true,
          preview: PreviewSnapshot.fromJson({
            'hidden': false,
            'music': {
              'playing': true,
              'playback_status': 'playing',
              'media_kind': 'music',
              'title': 'Stream Track',
              'position_ms': 20000,
              'duration_ms': 180000,
              'playback_rate': 1.0,
              'position_known': false,
            },
          }),
        ),
      );
      addTearDown(bridge.dispose);
      final store = AccountStore(
        bridge: bridge,
        scopeEditor: ScopeEditorStore(),
      );
      addTearDown(store.dispose);
      await store.initialize();

      await tester.pumpWidget(
        MaterialApp(
          theme: FlClashTheme.build(
            mode: ThemeModeOption.dark,
            preset: SeedPreset.indigoSlate,
          ),
          home: Scaffold(
            body: SingleChildScrollView(
              child: OverviewPage(
                store: store,
                onOpenSettings: () {},
                onOpenCollection: () {},
                nowProvider: () => fakeNow,
              ),
            ),
          ),
        ),
      );
      await tester.pump();
      expect(find.text('0:20'), findsNothing);
    });
  });

  group('Android blacklist candidates & Windows autostart path', () {
    testWidgets('CollectionPage populates appsCandidates when switching to blacklist on Android', (
      tester,
    ) async {
      final bridge = MockCollectorBridge(
        isDesktop: false,
        initialState: const CollectorState(
          status: '已连接',
          connected: true,
          account: 'alice',
          endpoint: 'https://status.example.test',
          collection: CollectionConfig(appMode: 'whitelist'),
        ),
      );
      addTearDown(bridge.dispose);
      final store = AccountStore(
        bridge: bridge,
        scopeEditor: ScopeEditorStore(),
      );
      addTearDown(store.dispose);
      await store.initialize();

      await tester.pumpWidget(
        MaterialApp(
          theme: FlClashTheme.build(
            mode: ThemeModeOption.dark,
            preset: SeedPreset.indigoSlate,
          ),
          home: Scaffold(
            body: SingleChildScrollView(
              child: CollectionPage(store: store),
            ),
          ),
        ),
      );
      await tester.pump();

      await tester.tap(find.text('黑名单').first);
      await tester.pumpAndSettle();

      expect(store.state.collection.appMode, 'blacklist');
      expect(store.state.collection.appsCandidates, isNotEmpty);
      expect(store.state.collection.appsCandidates, contains('code.exe'));
    });

    test('AccountStore.setAutoStart passes non-worker autostart_path on Windows', () async {
      final bridge = _AutoStartSpyBridge(isDesktop: true);
      addTearDown(bridge.dispose);
      final store = AccountStore(
        bridge: bridge,
        scopeEditor: ScopeEditorStore(),
      );
      addTearDown(store.dispose);

      await store.setAutoStart(true);
      expect(bridge.lastSavedSettings, isNotNull);
      expect(bridge.lastSavedSettings!['auto_start'], isTrue);
      expect(bridge.lastSavedSettings!['auto_start_silent'], isFalse);
      if (Platform.isWindows) {
        final path = bridge.lastSavedSettings!['autostart_path'] as String?;
        expect(path, isNotNull);
        expect(path!.toLowerCase(), isNot(endsWith('stateofme.worker.exe')));
      }

      await store.setAutoStartSilent(true);
      expect(bridge.lastSavedSettings!['auto_start'], isTrue);
      expect(bridge.lastSavedSettings!['auto_start_silent'], isTrue);
      expect(store.state.autoStartSilent, isTrue);

      // Default update feed points to authenticated server and migrates legacy GitHub default
      expect(
        store.updateFeedUrl,
        'https://status.example.test/v1/updates/latest',
      );
      expect(store.usesAuthenticatedServerUpdates, isTrue);
    });

    test('BridgeException.isUnauthorized never misclassifies HTTP 409', () {
      const err409 = BridgeException(
        message: '旧设备连接不属于此账号或已失效',
        statusCode: 409,
        code: 'http_409',
      );
      expect(err409.isUnauthorized, isFalse);
      expect(err409.isConflict, isTrue);

      const err401 = BridgeException(
        message: '账号登录已过期',
        statusCode: 401,
        code: 'http_401',
      );
      expect(err401.isUnauthorized, isTrue);
    });
  });
}
