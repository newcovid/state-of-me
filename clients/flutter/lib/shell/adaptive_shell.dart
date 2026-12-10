import 'dart:io';

import 'package:material_ui/material_ui.dart';

import '../pages/collection_page.dart';
import '../pages/overview_page.dart';
import '../pages/settings_page.dart';
import '../pages/sharing_page.dart';
import '../services/desktop_lifecycle.dart';
import '../services/update_checker.dart';
import '../state/account_store.dart';
import '../theme/flclash_theme.dart';
import '../widgets/flclash_sidebar.dart';

class AdaptiveShell extends StatefulWidget {
  const AdaptiveShell({
    super.key,
    required this.store,
    this.desktopLifecycle,
    this.updateChecker,
  });

  final AccountStore store;
  final DesktopLifecycleService? desktopLifecycle;
  final UpdateChecker? updateChecker;

  @override
  State<AdaptiveShell> createState() => _AdaptiveShellState();
}

class _AdaptiveShellState extends State<AdaptiveShell> {
  int _selectedIndex = 0;
  bool _railExtended = false;

  static const _destinations = <FlClashSidebarDestination>[
    FlClashSidebarDestination(
      label: '概览',
      icon: Icons.dashboard_outlined,
      selectedIcon: Icons.dashboard_rounded,
    ),
    FlClashSidebarDestination(
      label: '采集',
      icon: Icons.tune_outlined,
      selectedIcon: Icons.tune_rounded,
    ),
    FlClashSidebarDestination(
      label: '分享',
      icon: Icons.share_outlined,
      selectedIcon: Icons.share_rounded,
    ),
    FlClashSidebarDestination(
      label: '设置',
      icon: Icons.settings_outlined,
      selectedIcon: Icons.settings_rounded,
    ),
  ];

  void _cycleThemeMode() {
    const order = ThemeModeOption.values;
    final nextIndex = (order.indexOf(widget.store.themeMode) + 1) % order.length;
    widget.store.setThemeMode(order[nextIndex]);
  }

  Widget _buildPageContent(BuildContext context) {
    return switch (_selectedIndex) {
      0 => OverviewPage(
        store: widget.store,
        onOpenSettings: () => setState(() => _selectedIndex = 3),
        onOpenCollection: () => setState(() => _selectedIndex = 1),
      ),
      1 => CollectionPage(store: widget.store),
      2 => SharingPage(
        store: widget.store,
        onOpenSettings: () => setState(() => _selectedIndex = 3),
      ),
      _ => SettingsPage(
        store: widget.store,
        updateChecker: widget.updateChecker,
      ),
    };
  }

  Color _healthColor(FlClashColors tokens) {
    final s = widget.store.state;
    if (s.connectionInvalid) return tokens.error;
    if (s.enabled) return tokens.success;
    if (s.connected) return tokens.warning;
    return tokens.fgMuted;
  }

  @override
  Widget build(BuildContext context) {
    return AnimatedBuilder(
      animation: Listenable.merge([widget.store, widget.store.scopeEditor]),
      builder: (context, _) {
        final tokens = FlClashTheme.of(context);
        final state = widget.store.state;
        final notice = widget.store.notice;

        return LayoutBuilder(
          builder: (context, constraints) {
            final isWide = constraints.maxWidth >= 720;
            final canExpandInline = constraints.maxWidth >= 960;
            if (isWide) {
              return Scaffold(
                body: Row(
                  children: [
                    FlClashSidebar(
                      destinations: _destinations,
                      selectedIndex: _selectedIndex,
                      expanded: _railExtended,
                      canExpandInline: canExpandInline,
                      themeMode: widget.store.themeMode,
                      healthColor: _healthColor(tokens),
                      healthLabel: state.enabled ? '正在同步' : '已暂停',
                      onDestinationSelected:
                          (i) => setState(() => _selectedIndex = i),
                      onToggleExpanded:
                          () => setState(() => _railExtended = !_railExtended),
                      onCycleTheme: _cycleThemeMode,
                    ),
                    VerticalDivider(width: 1, thickness: 1, color: tokens.border),
                    Expanded(
                      child: Column(
                        children: [
                          _DesktopHeaderBar(
                            title: _destinations[_selectedIndex].label,
                            statusText: state.status,
                            healthColor: _healthColor(tokens),
                            lifecycle: widget.desktopLifecycle,
                          ),
                          if (notice.isNotEmpty)
                            _NoticeBanner(
                              message: notice,
                              onDismiss: widget.store.clearNotice,
                            ),
                          Expanded(
                            child: Align(
                              alignment: Alignment.topCenter,
                              child: ConstrainedBox(
                                constraints: const BoxConstraints(
                                  maxWidth: 1240,
                                ),
                                child: SingleChildScrollView(
                                  padding: const EdgeInsets.fromLTRB(
                                    20,
                                    16,
                                    20,
                                    24,
                                  ),
                                  child: _buildPageContent(context),
                                ),
                              ),
                            ),
                          ),
                        ],
                      ),
                    ),
                  ],
                ),
              );
            }

            return Scaffold(
              body: CustomScrollView(
                slivers: [
                  SliverAppBar(
                    floating: true,
                    snap: true,
                    expandedHeight: 88,
                    flexibleSpace: FlexibleSpaceBar(
                      titlePadding: const EdgeInsetsDirectional.only(
                        start: 20,
                        bottom: 14,
                      ),
                      title: Text(
                        _destinations[_selectedIndex].label,
                        style: Theme.of(context).textTheme.titleLarge?.copyWith(
                          color: tokens.fg,
                          fontWeight: FontWeight.w700,
                        ),
                      ),
                    ),
                    actions: [
                      Padding(
                        padding: const EdgeInsets.only(right: 4),
                        child: Row(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            Container(
                              width: 9,
                              height: 9,
                              decoration: BoxDecoration(
                                color: _healthColor(tokens),
                                shape: BoxShape.circle,
                              ),
                            ),
                            IconButton(
                              tooltip: '切换主题模式',
                              onPressed: _cycleThemeMode,
                              icon: Icon(switch (widget.store.themeMode) {
                                ThemeModeOption.light =>
                                  Icons.light_mode_rounded,
                                ThemeModeOption.dark => Icons.dark_mode_rounded,
                                ThemeModeOption.pureBlack =>
                                  Icons.contrast_rounded,
                              }),
                            ),
                          ],
                        ),
                      ),
                    ],
                  ),
                  if (notice.isNotEmpty)
                    SliverToBoxAdapter(
                      child: Padding(
                        padding: const EdgeInsets.fromLTRB(16, 0, 16, 8),
                        child: _NoticeBanner(
                          message: notice,
                          onDismiss: widget.store.clearNotice,
                        ),
                      ),
                    ),
                  SliverPadding(
                    padding: const EdgeInsets.fromLTRB(16, 4, 16, 96),
                    sliver: SliverToBoxAdapter(
                      child: _buildPageContent(context),
                    ),
                  ),
                ],
              ),
              floatingActionButton: FloatingActionButton.extended(
                onPressed:
                    widget.store.busy
                        ? null
                        : () {
                          if (!state.connected || state.connectionInvalid) {
                            setState(() => _selectedIndex = 3);
                          } else {
                            widget.store.toggleSync();
                          }
                        },
                icon: Icon(
                  state.enabled
                      ? Icons.pause_rounded
                      : Icons.play_arrow_rounded,
                ),
                label: Text(
                  !state.connected
                      ? '去连接'
                      : (state.enabled ? '暂停同步' : '开始同步'),
                ),
              ),
              bottomNavigationBar: NavigationBar(
                selectedIndex: _selectedIndex,
                onDestinationSelected:
                    (i) => setState(() => _selectedIndex = i),
                destinations: [
                  for (final dest in _destinations)
                    NavigationDestination(
                      icon: Icon(dest.icon),
                      selectedIcon: Icon(dest.selectedIcon),
                      label: dest.label,
                    ),
                ],
              ),
            );
          },
        );
      },
    );
  }
}

class _DesktopHeaderBar extends StatelessWidget {
  const _DesktopHeaderBar({
    required this.title,
    required this.statusText,
    required this.healthColor,
    required this.lifecycle,
  });

  final String title;
  final String statusText;
  final Color healthColor;
  final DesktopLifecycleService? lifecycle;

  @override
  Widget build(BuildContext context) {
    final tokens = FlClashTheme.of(context);
    final showWinButtons = lifecycle != null && Platform.isWindows;
    return GestureDetector(
      behavior: HitTestBehavior.translucent,
      onPanStart: showWinButtons ? (_) => lifecycle!.startWindowDrag() : null,
      child: Container(
        height: 48,
        padding: const EdgeInsets.symmetric(horizontal: 20),
        decoration: BoxDecoration(
          border: Border(bottom: BorderSide(color: tokens.border)),
        ),
        child: Row(
          children: [
            Text(
              title,
              style: Theme.of(context).textTheme.titleMedium?.copyWith(
                fontWeight: FontWeight.w700,
                color: tokens.fg,
              ),
            ),
            const SizedBox(width: 12),
            Container(
              width: 7,
              height: 7,
              decoration: BoxDecoration(
                color: healthColor,
                shape: BoxShape.circle,
              ),
            ),
            const SizedBox(width: 8),
            Expanded(
              child: Text(
                statusText,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: Theme.of(context).textTheme.bodySmall?.copyWith(
                  color: tokens.fgMuted,
                ),
              ),
            ),
            if (showWinButtons) ...[
              IconButton(
                tooltip: '最小化',
                icon: const Icon(Icons.minimize_rounded, size: 18),
                onPressed: lifecycle!.minimizeWindow,
              ),
              IconButton(
                tooltip: '最大化 / 还原',
                icon: const Icon(Icons.crop_square_rounded, size: 16),
                onPressed: lifecycle!.toggleMaximize,
              ),
              IconButton(
                tooltip: '关闭',
                icon: const Icon(Icons.close_rounded, size: 18),
                onPressed: lifecycle!.requestCloseWindow,
              ),
            ],
          ],
        ),
      ),
    );
  }
}

class _NoticeBanner extends StatelessWidget {
  const _NoticeBanner({
    required this.message,
    required this.onDismiss,
  });

  final String message;
  final VoidCallback onDismiss;

  @override
  Widget build(BuildContext context) {
    final tokens = FlClashTheme.of(context);
    return Container(
      margin: const EdgeInsets.fromLTRB(20, 10, 20, 4),
      padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 8),
      decoration: BoxDecoration(
        color: tokens.primaryContainer.withValues(alpha: 0.7),
        borderRadius: BorderRadius.circular(12),
        border: Border.all(color: tokens.border),
      ),
      child: Row(
        children: [
          Expanded(
            child: Text(
              message,
              style: Theme.of(context).textTheme.bodySmall?.copyWith(
                color: tokens.onPrimaryContainer,
                fontWeight: FontWeight.w600,
              ),
            ),
          ),
          IconButton(
            visualDensity: VisualDensity.compact,
            onPressed: onDismiss,
            icon: Icon(
              Icons.close_rounded,
              size: 16,
              color: tokens.onPrimaryContainer,
            ),
          ),
        ],
      ),
    );
  }
}
