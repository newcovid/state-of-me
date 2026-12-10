import 'dart:async';
import 'dart:io';

import 'package:dynamic_color/dynamic_color.dart';
import 'package:material_ui/material_ui.dart';

import 'bridge/android_channel_bridge.dart';
import 'bridge/collector_bridge.dart';
import 'bridge/mock_collector_bridge.dart';
import 'bridge/windows_rpc_bridge.dart';
import 'services/desktop_lifecycle.dart';
import 'services/update_checker.dart';
import 'shell/adaptive_shell.dart';
import 'state/account_store.dart';
import 'state/scope_editor_store.dart';
import 'theme/flclash_theme.dart';

void main(List<String> args) {
  WidgetsFlutterBinding.ensureInitialized();
  final startSilent = args.any(
    (arg) => arg == '--silent' || arg == '--minimized' || arg == '--tray',
  );
  runApp(StateOfMeApp(startSilent: startSilent));
}

class StateOfMeApp extends StatefulWidget {
  const StateOfMeApp({
    super.key,
    this.bridge,
    this.enableDesktopLifecycle = true,
    this.startSilent = false,
    this.updateChecker,
  });

  final CollectorBridge? bridge;
  final bool enableDesktopLifecycle;
  final bool startSilent;
  final UpdateChecker? updateChecker;

  @override
  State<StateOfMeApp> createState() => _StateOfMeAppState();
}

class _StateOfMeAppState extends State<StateOfMeApp> {
  late final CollectorBridge _bridge;
  late final bool _ownsBridge;
  late final ScopeEditorStore _scopeEditor;
  late final AccountStore _accountStore;
  DesktopLifecycleService? _desktopLifecycle;

  @override
  void initState() {
    super.initState();
    _ownsBridge = widget.bridge == null;
    _bridge = widget.bridge ?? _createPlatformBridge();
    _scopeEditor = ScopeEditorStore();
    _accountStore = AccountStore(
      bridge: _bridge,
      scopeEditor: _scopeEditor,
    );
    unawaited(_accountStore.initialize());
    if (widget.enableDesktopLifecycle && Platform.isWindows) {
      _desktopLifecycle = DesktopLifecycleService(
        store: _accountStore,
        startSilent: widget.startSilent,
      );
      unawaited(_desktopLifecycle!.initialize());
    }
  }

  static CollectorBridge _createPlatformBridge() {
    if (Platform.isWindows) {
      return WindowsRpcBridge();
    }
    if (Platform.isAndroid) {
      return AndroidChannelBridge();
    }
    return MockCollectorBridge(isDesktop: false);
  }

  @override
  void dispose() {
    _desktopLifecycle?.dispose();
    _accountStore.dispose();
    _scopeEditor.dispose();
    if (_ownsBridge) {
      unawaited(_bridge.dispose());
    }
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return AnimatedBuilder(
      animation: _accountStore,
      builder: (context, _) {
        return DynamicColorBuilder(
          builder: (lightDynamic, darkDynamic) {
            final theme = FlClashTheme.build(
              mode: _accountStore.themeMode,
              preset: _accountStore.seedPreset,
              dynamicLight: lightDynamic,
              dynamicDark: darkDynamic,
              useDynamicColor: _accountStore.useDynamicColor,
            );
            return MaterialApp(
              title: 'State of Me',
              debugShowCheckedModeBanner: false,
              theme: theme,
              home: AdaptiveShell(
                store: _accountStore,
                desktopLifecycle: _desktopLifecycle,
                updateChecker: widget.updateChecker,
              ),
            );
          },
        );
      },
    );
  }
}
