import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:state_of_me/bridge/collector_bridge.dart';
import 'package:state_of_me/bridge/windows_rpc_bridge.dart';
import 'package:state_of_me/models/collector_state.dart';

void main() {
  final workerCandidates = <String>[
    '${Directory.current.path}\\..\\windows-worker\\bin\\Release\\net8.0-windows10.0.19041.0\\StateOfMe.Worker.exe',
    '${Directory.current.path}\\clients\\windows-worker\\bin\\Release\\net8.0-windows10.0.19041.0\\StateOfMe.Worker.exe',
  ];
  final workerExe = workerCandidates.firstWhere(
    (p) => File(p).existsSync(),
    orElse: () => '',
  );

  test(
    'WindowsRpcBridge talks to real StateOfMe.Worker.exe subprocess',
    () async {
      final tempDir = await Directory.systemTemp.createTemp('som_flutter_rpc_');
      final bridge = WindowsRpcBridge(
        executablePath: workerExe,
        settingsDir: tempDir.path,
      );

      final notifications = <CollectorState>[];
      final sub = bridge.stateStream.listen(notifications.add);

      try {
        final initState = await bridge.init();
        expect(initState.enabled, isFalse);
        expect(initState.collection.appMode, 'whitelist');

        final updated = await bridge.setCollection(
          initState.collection.copyWith(
            appMode: 'blacklist',
            apps: ['secret.exe'],
            music: true,
            whatPulse: true,
            whatPulsePort: 3490,
            idleMinutes: 5,
          ),
        );
        expect(updated.collection.appMode, 'blacklist');
        expect(updated.collection.apps, ['secret.exe']);
        expect(updated.collection.whatPulse, isTrue);

        final manual = await bridge.setManualStatus(
          'Deep focus',
          durationMinutes: 30,
        );
        expect(manual.manualText, 'Deep focus');

        final saved = await bridge.saveSettings({
          'auto_start': false,
          'update_registry': false,
          'additional_settings': {'theme_mode': 'pure_black'},
        });
        expect(
          (saved['additional_settings'] as Map)['theme_mode'],
          'pure_black',
        );
        expect(saved.containsKey('ProtectedToken'), isFalse);

        final apps = await bridge.refreshApps();
        expect(apps, isA<List<AppPickerItem>>());

        await expectLater(
          bridge.startSync(),
          throwsA(isA<BridgeException>()),
        );

        await Future<void>.delayed(const Duration(milliseconds: 50));
        expect(notifications, isNotEmpty);

        await bridge.shutdown();
      } finally {
        await sub.cancel();
        await bridge.dispose();
        if (tempDir.existsSync()) {
          await tempDir.delete(recursive: true);
        }
      }
    },
    skip:
        !Platform.isWindows || workerExe.isEmpty
            ? 'Requires Windows and built StateOfMe.Worker.exe'
            : false,
  );
}
