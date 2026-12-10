import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:state_of_me/bridge/collector_bridge.dart';
import 'package:state_of_me/bridge/mock_collector_bridge.dart';
import 'package:state_of_me/models/collector_state.dart';
import 'package:state_of_me/services/update_checker.dart';
import 'package:state_of_me/state/account_store.dart';
import 'package:state_of_me/state/scope_editor_store.dart';

class _ConflictEnrollBridge extends MockCollectorBridge {
  @override
  Future<CollectorState> accountEnroll({
    bool forceNew = false,
    String? label,
  }) async {
    if (!forceNew) {
      // Exact HTTP 409 payload from server/routers/accounts.py:382
      throw const BridgeException(
        message: '旧设备连接不属于此账号或已失效，请先断开旧设备；本次未修改连接',
        statusCode: 409,
        code: 'http_409',
      );
    }
    return super.accountEnroll(forceNew: forceNew, label: label);
  }
}

class _RecordingShutdownBridge extends MockCollectorBridge {
  _RecordingShutdownBridge(this.events);

  final List<String> events;

  @override
  Future<void> shutdown({bool pause = false}) async {
    events.add('shutdown:$pause');
    await super.shutdown(pause: pause);
  }
}

void main() {
  group('ScopeEditorStore & AccountStore edge probes', () {
    test(
      'preserves dirty draft across background stateStream refreshes and remote revision advances',
      () async {
        final bridge = MockCollectorBridge();
        addTearDown(bridge.dispose);
        final scopeEditor = ScopeEditorStore();
        final store = AccountStore(bridge: bridge, scopeEditor: scopeEditor);
        addTearDown(store.dispose);

        await store.initialize();
        await store.login(
          endpoint: 'https://status.example.test',
          name: 'alice',
          password: 'correct-horse-battery',
        );
        expect(store.profile, isNotNull);

        scopeEditor.beginEdit(
          target: 'public',
          accountIdentity: store.accountIdentity,
          baseline: store.profile!.publicFields,
          revision: store.profile!.scopeRevision,
        );
        scopeEditor.toggleField('network.connected', true);
        expect(scopeEditor.hasDirtyDraft, isTrue);

        // Background stateStream notification arrives via collector update.
        await bridge.setManualStatus('Writing code');
        await Future<void>.delayed(const Duration(milliseconds: 20));
        expect(scopeEditor.draft, isNotNull);
        expect(scopeEditor.draft!.fields.contains('network.connected'), isTrue);
        expect(scopeEditor.remoteAhead, isFalse);

        // Remote profile revision advances in background.
        bridge.setProfile(
          AccountProfile(
            name: 'alice',
            scopeRevision: store.profile!.scopeRevision + 1,
            publicFields: const {'app'},
            groups: store.profile!.groups,
            groupScopes: store.profile!.groupScopes,
            qq: store.profile!.qq,
            pending: store.profile!.pending,
            devices: store.profile!.devices,
          ),
        );
        await store.refreshAccountSilently();
        expect(scopeEditor.draft, isNotNull);
        expect(scopeEditor.draft!.fields.contains('network.connected'), isTrue);
        expect(scopeEditor.remoteAhead, isTrue);
      },
    );

    test(
      'HTTP 409 enrollment conflict is not misclassified as 401 unauthorized',
      () async {
        const err = BridgeException(
          message: '旧设备连接不属于此账号或已失效，请先断开旧设备；本次未修改连接',
          statusCode: 409,
          code: 'http_409',
        );
        expect(err.isConflict, isTrue);
        expect(err.isUnauthorized, isFalse);

        final bridge = _ConflictEnrollBridge();
        addTearDown(bridge.dispose);
        final scopeEditor = ScopeEditorStore();
        final store = AccountStore(bridge: bridge, scopeEditor: scopeEditor);
        addTearDown(store.dispose);

        await store.initialize();
        await store.login(
          endpoint: 'https://status.example.test',
          name: 'alice',
          password: 'correct-horse-battery',
        );
        expect(store.profile, isNotNull);

        await store.enrollDevice(forceNew: false);
        expect(store.enrollmentConflict, isTrue);
        expect(store.profile, isNotNull);
      },
    );
  });

  group('UpdateChecker edge probes', () {
    test('rejects http:// manifest and installer URLs', () async {
      final checker = UpdateChecker(
        client: MockClient(
          (_) async => http.Response(
            jsonEncode({
              'version': '0.19.0',
              'published_at': '2026-12-15T00:00:00Z',
              'windows': {
                'x64': {
                  'url': 'http://updates.example.test/StateOfMe-Setup.exe',
                  'sha256': 'a' * 64,
                },
              },
            }),
            200,
          ),
        ),
      );
      addTearDown(checker.close);

      await expectLater(
        checker.check(feedUrl: 'http://updates.example.test/latest.json'),
        throwsFormatException,
      );
      await expectLater(
        checker.check(
          feedUrl: 'https://updates.example.test/latest.json',
          currentVersion: '0.18.0',
        ),
        throwsFormatException,
      );
    });

    test('rejects same-version and downgrade semver', () async {
      for (final candidate in ['0.18.0', '0.17.9']) {
        final checker = UpdateChecker(
          client: MockClient(
            (_) async => http.Response(
              jsonEncode({
                'version': candidate,
                'published_at': '2026-12-15T00:00:00Z',
              }),
              200,
            ),
          ),
        );
        final res = await checker.check(
          feedUrl: 'https://updates.example.test/latest.json',
          currentVersion: '0.18.0',
        );
        checker.close();
        expect(res.updateAvailable, isFalse);
      }
    });

    test('calls bridge.shutdown before launching installer', () async {
      final events = <String>[];
      final bridge = _RecordingShutdownBridge(events);
      addTearDown(bridge.dispose);
      final checker = UpdateChecker(client: MockClient((_) async => http.Response('', 200)));
      addTearDown(checker.close);

      final tmpDir = await Directory.systemTemp.createTemp('som_upd_launch_');
      addTearDown(() => tmpDir.delete(recursive: true));
      final fakeInstaller = File(
        '${tmpDir.path}${Platform.pathSeparator}'
        '${Platform.isWindows ? 'fake_installer.bat' : 'fake_installer.sh'}',
      );
      if (Platform.isWindows) {
        fakeInstaller.writeAsStringSync('@echo off\r\nexit /b 0\r\n');
      } else {
        fakeInstaller.writeAsStringSync('#!/bin/sh\nexit 0\n');
        await Process.run('chmod', ['+x', fakeInstaller.path]);
      }

      await checker.installWindowsUpdate(
        fakeInstaller,
        bridge,
        exitAfterLaunch: true,
        exitProcess: (code) => events.add('exit:$code'),
      );
      expect(events, ['shutdown:false', 'exit:0']);
    });
  });
}
