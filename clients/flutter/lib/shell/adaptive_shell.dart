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

  static const _destinations = <(String label, IconData icon, IconData active)>[
    ('概览', Icons.dashboard_outlined, Icons.dashboard_rounded),
    ('采集', Icons.tune_outlined, Icons.tune_rounded),
    ('分享', Icons.share_outlined, Icons.share_rounded),
    ('设置', Icons.settings_outlined, Icons.settings_rounded),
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
            if (isWide) {
              return Scaffold(
                body: Row(
                  children: [
                    _DesktopNavigationRail(
                      selectedIndex: _selectedIndex,
                      extended: _railExtended,
                      themeMode: widget.store.themeMode,
                      healthColor: _healthColor(tokens),
                      healthLabel: state.enabled ? '正在同步' : '已暂停',
                      onDestinationSelected:
                          (i) => setState(() => _selectedIndex = i),
                      onToggleExtended:
                          () => setState(() => _railExtended = !_railExtended),
                      onCycleTheme: _cycleThemeMode,
                    ),
                    VerticalDivider(width: 1, thickness: 1, color: tokens.border),
                    Expanded(
                      child: Column(
                        children: [
                          _DesktopHeaderBar(
                            title: _destinations[_selectedIndex].$1,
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
                        _destinations[_selectedIndex].$1,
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
                  for (final (label, icon, active) in _destinations)
                    NavigationDestination(
                      icon: Icon(icon),
                      selectedIcon: Icon(active),
                      label: label,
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

class _DesktopNavigationRail extends StatelessWidget {
  const _DesktopNavigationRail({
    required this.selectedIndex,
    required this.extended,
    required this.themeMode,
    required this.healthColor,
    required this.healthLabel,
    required this.onDestinationSelected,
    required this.onToggleExtended,
    required this.onCycleTheme,
  });

  final int selectedIndex;
  final bool extended;
  final ThemeModeOption themeMode;
  final Color healthColor;
  final String healthLabel;
  final ValueChanged<int> onDestinationSelected;
  final VoidCallback onToggleExtended;
  final VoidCallback onCycleTheme;

  @override
  Widget build(BuildContext context) {
    final tokens = FlClashTheme.of(context);
    final scheme = Theme.of(context).colorScheme;
    return NavigationRail(
      extended: extended,
      minWidth: 74,
      minExtendedWidth: 164,
      labelType:
          extended
              ? NavigationRailLabelType.none
              : NavigationRailLabelType.all,
      groupAlignment: -1.0,
      selectedIndex: selectedIndex,
      onDestinationSelected: onDestinationSelected,
      leading: Padding(
        padding: EdgeInsets.fromLTRB(
          extended ? 12 : 8,
          12,
          extended ? 8 : 8,
          12,
        ),
        child:
            extended
                ? SizedBox(
                  width: 144,
                  child: Row(
                    children: [
                      Container(
                        width: 28,
                        height: 28,
                        decoration: BoxDecoration(
                          color: scheme.primaryContainer,
                          borderRadius: BorderRadius.circular(8),
                        ),
                        child: Icon(
                          Icons.radar_rounded,
                          color: scheme.onPrimaryContainer,
                          size: 16,
                        ),
                      ),
                      const SizedBox(width: 8),
                      Expanded(
                        child: Text(
                          'State of Me',
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: Theme.of(context).textTheme.labelLarge
                              ?.copyWith(
                                fontWeight: FontWeight.w800,
                                color: tokens.fg,
                              ),
                        ),
                      ),
                      const SizedBox(width: 2),
                      IconButton(
                        padding: EdgeInsets.zero,
                        constraints: const BoxConstraints.tightFor(
                          width: 28,
                          height: 28,
                        ),
                        tooltip: '收起导航栏',
                        onPressed: onToggleExtended,
                        icon: const Icon(Icons.menu_open_rounded, size: 17),
                      ),
                    ],
                  ),
                )
                : Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    InkWell(
                      onTap: onToggleExtended,
                      borderRadius: BorderRadius.circular(11),
                      child: Tooltip(
                        message: '展开导航栏',
                        child: Container(
                          width: 36,
                          height: 36,
                          decoration: BoxDecoration(
                            color: scheme.primaryContainer,
                            borderRadius: BorderRadius.circular(11),
                          ),
                          child: Icon(
                            Icons.radar_rounded,
                            color: scheme.onPrimaryContainer,
                            size: 20,
                          ),
                        ),
                      ),
                    ),
                    const SizedBox(height: 4),
                  ],
                ),
      ),
      trailing: Expanded(
        child: Align(
          alignment: Alignment.bottomCenter,
          child: Padding(
            padding: const EdgeInsets.only(bottom: 14),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                Tooltip(
                  message: '服务健康状态：$healthLabel',
                  child: Container(
                    padding: EdgeInsets.symmetric(
                      horizontal: extended ? 10 : 8,
                      vertical: 6,
                    ),
                    decoration: BoxDecoration(
                      color: tokens.cardSurfaceElevated,
                      borderRadius: BorderRadius.circular(tokens.chipRadius),
                      border: Border.all(color: tokens.border),
                    ),
                    child: Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Container(
                          width: 8,
                          height: 8,
                          decoration: BoxDecoration(
                            color: healthColor,
                            shape: BoxShape.circle,
                          ),
                        ),
                        if (extended) ...[
                          const SizedBox(width: 6),
                          Text(
                            healthLabel,
                            style: Theme.of(context).textTheme.labelSmall
                                ?.copyWith(color: tokens.fgMuted),
                          ),
                        ],
                      ],
                    ),
                  ),
                ),
                const SizedBox(height: 6),
                IconButton(
                  visualDensity: VisualDensity.compact,
                  tooltip: '主题：${themeMode.label}',
                  onPressed: onCycleTheme,
                  icon: Icon(
                    switch (themeMode) {
                      ThemeModeOption.light => Icons.light_mode_rounded,
                      ThemeModeOption.dark => Icons.dark_mode_rounded,
                      ThemeModeOption.pureBlack => Icons.contrast_rounded,
                    },
                    size: 20,
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
      destinations: [
        for (final (label, icon, active) in _AdaptiveShellState._destinations)
          NavigationRailDestination(
            padding: const EdgeInsets.symmetric(vertical: 2),
            icon: Icon(icon, size: 21),
            selectedIcon: Icon(active, size: 21),
            label: Text(label),
          ),
      ],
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
