import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:state_of_me/bridge/android_channel_bridge.dart';
import 'package:state_of_me/bridge/collector_bridge.dart';
import 'package:state_of_me/models/collector_state.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  const methodChannel = MethodChannel('io.github.stateofme/collector');
  const eventChannelName = 'io.github.stateofme/collector_events';

  test('AndroidChannelBridge round-trips MethodChannel and EventChannel', () async {
    final recordedCalls = <MethodCall>[];
    final messenger =
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;

    messenger.setMockMethodCallHandler(methodChannel, (call) async {
      recordedCalls.add(call);
      switch (call.method) {
        case 'engine.init':
        case 'engine.get_state':
        case 'engine.set_collection':
          return <String, Object?>{
            'enabled': false,
            'connected': true,
            'connection_invalid': false,
            'status': '已连接',
            'account': 'alice',
            'endpoint': 'https://status.example.test',
            'native_account': 'alice',
            'native_endpoint': 'https://status.example.test',
            'has_account_session': true,
            'permissions': {
              'usage_access': true,
              'notification_access': false,
            },
            'collection': {
              'apps_mode': (call.arguments as Map?)?['apps_mode'] ?? 'whitelist',
              'apps': ['com.example.app'],
              'players_mode': 'whitelist',
              'players': ['com.example.music'],
              'device_state': true,
              'usage_history': true,
            },
            'settings': {'additional_settings': {}},
          };
        case 'permissions.get':
          return {'usage_access': true, 'notification_access': false};
        case 'usage.get_history':
          return {
            'timezone': 'Asia/Shanghai',
            'first_event_at': 1700000000,
            'days': [
              {
                'date': '2026-12-10',
                'screen_ms': 3600000,
                'unlocked_ms': 3000000,
                'known_ms': 7200000,
                'unlocks': 12,
                'hourly_screen_ms': List<int>.filled(24, 1000),
                'apps': [
                  {
                    'package': 'com.example.app',
                    'label': 'Example',
                    'foreground_ms': 1200000,
                  },
                ],
              },
            ],
          };
        case 'account.request':
          throw PlatformException(
            code: 'http_409',
            message: '分享范围已在其他地方更新',
            details: {'status': 409},
          );
        default:
          return {'ok': true};
      }
    });

    messenger.setMockStreamHandler(
      const EventChannel(eventChannelName),
      MockStreamHandler.inline(
        onListen: (arguments, events) {
          events.success({
            'enabled': true,
            'connected': true,
            'status': '正在同步',
            'account': 'alice',
            'endpoint': 'https://status.example.test',
            'collection': {'apps_mode': 'whitelist'},
            'settings': {},
          });
        },
      ),
    );

    addTearDown(() {
      messenger.setMockMethodCallHandler(methodChannel, null);
      messenger.setMockStreamHandler(const EventChannel(eventChannelName), null);
    });

    final bridge = AndroidChannelBridge();
    final streamed = <CollectorState>[];
    final sub = bridge.stateStream.listen(streamed.add);
    addTearDown(() async {
      await sub.cancel();
      await bridge.dispose();
    });

    final state = await bridge.init();
    expect(state.account, 'alice');
    expect(state.permissions['usage_access'], isTrue);

    final updated = await bridge.setCollection(
      state.collection.copyWith(appMode: 'blacklist'),
    );
    expect(updated.collection.appMode, 'blacklist');

    final history = await bridge.getUsageHistory(forceRefresh: false);
    expect(history.days.length, 1);
    expect(history.days.first.apps.first.label, 'Example');
    final usageCall = recordedCalls.firstWhere(
      (c) => c.method == 'usage.get_history',
    );
    expect((usageCall.arguments as Map)['force'], isFalse);

    await expectLater(
      bridge.accountRequest(
        path: '/v1/accounts/public',
        body: {'fields': ['app'], 'expected_revision': 1},
      ),
      throwsA(
        predicate<BridgeException>(
          (e) => e.isConflict && e.statusCode == 409,
        ),
      ),
    );

    await Future<void>.delayed(Duration.zero);
    expect(streamed, isNotEmpty);
    expect(streamed.first.enabled, isTrue);
    expect(recordedCalls.map((c) => c.method), contains('engine.set_collection'));
  });
}
