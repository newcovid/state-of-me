import 'dart:async';
import 'dart:io';
import 'dart:ui';

import 'package:tray_manager/tray_manager.dart';
import 'package:window_manager/window_manager.dart';

import '../state/account_store.dart';

class DesktopLifecycleService with WindowListener, TrayListener {
  DesktopLifecycleService({
    required this.store,
    this.startSilent = false,
  });

  final AccountStore store;
  final bool startSilent;

  String _currentIconName = '';
  bool _initialized = false;
  bool _exiting = false;

  Future<void> initialize() async {
    if (_initialized || !Platform.isWindows) return;
    _initialized = true;
    try {
      await windowManager.ensureInitialized();
      const windowOptions = WindowOptions(
        size: Size(1180, 760),
        minimumSize: Size(760, 560),
        center: true,
        title: 'State of Me',
        titleBarStyle: TitleBarStyle.hidden,
      );
      await windowManager.waitUntilReadyToShow(windowOptions, () async {
        await windowManager.setPreventClose(true);
        if (startSilent) {
          await windowManager.hide();
        } else {
          await windowManager.show();
          await windowManager.focus();
        }
      });
      windowManager.addListener(this);
    } catch (_) {
      // Headless or test environments without native window plugin.
    }
    try {
      trayManager.addListener(this);
      store.addListener(_syncTrayState);
      await _syncTrayState();
    } catch (_) {
      // Headless or test environments without native tray plugin.
    }
  }

  Future<void> _syncTrayState() async {
    if (_exiting) return;
    final state = store.state;
    final iconName =
        state.connectionInvalid
            ? 'tray-error.ico'
            : (state.enabled ? 'tray-active.ico' : 'tray-paused.ico');
    try {
      if (iconName != _currentIconName) {
        _currentIconName = iconName;
        await trayManager.setIcon('assets/icons/$iconName');
      }
      await trayManager.setToolTip(
        state.enabled
            ? 'State of Me · 正在同步 (${state.account})'
            : 'State of Me · ${state.status}',
      );
      await _rebuildMenu();
    } catch (_) {}
  }

  Future<void> _rebuildMenu() async {
    final menu = Menu(
      items: [
        MenuItem(
          key: 'show',
          label: '显示主窗口',
          onClick: (_) => showMainWindow(),
        ),
        MenuItem(
          key: 'toggle',
          label: store.state.enabled ? '暂停同步' : '开始同步',
          onClick: (_) => unawaited(store.toggleSync()),
        ),
        MenuItem(
          key: 'pause15',
          label: '暂停 15 分钟',
          onClick: (_) => unawaited(store.pauseTemporarily(minutes: 15)),
        ),
        MenuItem.separator(),
        MenuItem(
          key: 'quit',
          label: '退出',
          onClick: (_) => unawaited(quitApp()),
        ),
      ],
    );
    await trayManager.setContextMenu(menu);
  }

  @override
  void onTrayIconMouseDown() {
    showMainWindow();
  }

  @override
  void onTrayIconRightMouseDown() {
    unawaited(trayManager.popUpContextMenu());
  }

  @override
  void onWindowClose() {
    if (!_exiting && store.minimizeToTray) {
      unawaited(windowManager.hide());
    } else if (!_exiting) {
      unawaited(quitApp());
    }
  }

  void showMainWindow() {
    unawaited(() async {
      await windowManager.show();
      await windowManager.focus();
    }());
  }

  void minimizeWindow() {
    unawaited(windowManager.minimize());
  }

  void toggleMaximize() {
    unawaited(() async {
      if (await windowManager.isMaximized()) {
        await windowManager.unmaximize();
      } else {
        await windowManager.maximize();
      }
    }());
  }

  void requestCloseWindow() {
    if (store.minimizeToTray) {
      unawaited(windowManager.hide());
    } else {
      unawaited(quitApp());
    }
  }

  void startWindowDrag() {
    unawaited(windowManager.startDragging());
  }

  Future<void> quitApp() async {
    if (_exiting) return;
    _exiting = true;
    try {
      await store.bridge.shutdown(pause: false);
    } catch (_) {}
    try {
      await trayManager.destroy();
    } catch (_) {}
    dispose();
    exit(0);
  }

  void dispose() {
    store.removeListener(_syncTrayState);
    windowManager.removeListener(this);
    trayManager.removeListener(this);
  }
}
