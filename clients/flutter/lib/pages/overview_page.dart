import 'dart:async';
import 'dart:math' as math;

import 'package:material_ui/material_ui.dart';

import '../models/collector_state.dart';
import '../state/account_store.dart';
import '../theme/flclash_theme.dart';
import '../widgets/common_card.dart';
import '../widgets/usage_charts.dart';

class OverviewPage extends StatefulWidget {
  const OverviewPage({
    super.key,
    required this.store,
    required this.onOpenSettings,
    required this.onOpenCollection,
    this.nowProvider,
  });

  final AccountStore store;
  final VoidCallback onOpenSettings;
  final VoidCallback onOpenCollection;
  final DateTime Function()? nowProvider;

  @override
  State<OverviewPage> createState() => _OverviewPageState();
}

class _OverviewPageState extends State<OverviewPage>
    with WidgetsBindingObserver {
  Timer? _lyricTicker;
  late DateTime _snapshotAt = _readNow();
  late DateTime _now = _snapshotAt;
  MusicPreview? _lastMusic;
  int _usageRangeIndex = 0; // 0: 1d, 1: 7d, 2: 30d
  final List<double> _rateHistory = <double>[];
  final TextEditingController _manualController = TextEditingController();
  bool _appVisible = true;

  DateTime _readNow() => (widget.nowProvider ?? DateTime.now)();

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    widget.store.addListener(_onStoreChanged);
    _lastMusic = widget.store.state.preview.music;
    _snapshotAt = _readNow();
    _now = _snapshotAt;
    _syncTicker();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    _appVisible = state == AppLifecycleState.resumed;
    _syncTicker();
  }

  void _onStoreChanged() {
    final summary = widget.store.state.preview.usageSummary;
    final kps = (summary['keys_per_second'] as num?)?.toDouble();
    if (kps != null) {
      _rateHistory.add(kps);
      if (_rateHistory.length > 20) {
        _rateHistory.removeAt(0);
      }
    }
    final music = widget.store.state.preview.music;
    if (music?.title != _lastMusic?.title ||
        music?.positionMs != _lastMusic?.positionMs ||
        music?.playing != _lastMusic?.playing ||
        music?.playbackStatus != _lastMusic?.playbackStatus ||
        music?.playbackRate != _lastMusic?.playbackRate) {
      _lastMusic = music;
      _snapshotAt = _readNow();
      _now = _snapshotAt;
    }
    _syncTicker();
  }

  void _syncTicker() {
    final music = widget.store.state.preview.music;
    final shouldTick =
        _appVisible &&
        widget.store.state.previewFresh &&
        music != null &&
        music.isActivelyPlaying &&
        music.positionKnown;

    if (shouldTick && _lyricTicker == null) {
      _lyricTicker = Timer.periodic(const Duration(milliseconds: 500), (_) {
        if (mounted) {
          setState(() {
            _now = _readNow();
          });
        }
      });
    } else if (!shouldTick && _lyricTicker != null) {
      _lyricTicker?.cancel();
      _lyricTicker = null;
    }
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    widget.store.removeListener(_onStoreChanged);
    _lyricTicker?.cancel();
    _manualController.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final store = widget.store;
    final state = store.state;
    final tokens = FlClashTheme.of(context);
    final gap = tokens.bentoGap;

    return LayoutBuilder(
      builder: (context, constraints) {
        final width = constraints.maxWidth;
        final isWide = width >= 860;
        final isMedium = width >= 640;
        final heroCard = _buildHeroCard(context, store, state, tokens);
        final mediaCard = _buildMediaCard(context, state, tokens);
        final metricsGrid = _buildMetricTiles(context, state, tokens, isWide);
        final usageCard = _buildUsageAndWhatPulseCard(
          context,
          store,
          state,
          tokens,
          fourMiniCols: isWide || width >= 500,
        );
        final collectionCard = _buildCollectionQuickCard(
          context,
          store,
          state,
          tokens,
        );

        if (isWide) {
          return Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              BentoRow(
                gap: gap,
                cells: [
                  BentoCell(flex: 7, child: heroCard),
                  BentoCell(flex: 5, child: mediaCard),
                ],
              ),
              SizedBox(height: gap),
              metricsGrid,
              SizedBox(height: gap),
              BentoRow(
                gap: gap,
                cells: [
                  BentoCell(flex: 8, child: usageCard),
                  BentoCell(flex: 4, child: collectionCard),
                ],
              ),
            ],
          );
        }

        if (isMedium) {
          return Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              BentoRow(
                gap: gap,
                cells: [
                  BentoCell(flex: 6, child: heroCard),
                  BentoCell(flex: 5, child: mediaCard),
                ],
              ),
              SizedBox(height: gap),
              metricsGrid,
              SizedBox(height: gap),
              usageCard,
              SizedBox(height: gap),
              collectionCard,
            ],
          );
        }

        return Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            heroCard,
            SizedBox(height: gap),
            mediaCard,
            SizedBox(height: gap),
            metricsGrid,
            SizedBox(height: gap),
            usageCard,
            SizedBox(height: gap),
            collectionCard,
          ],
        );
      },
    );
  }

  Widget _buildHeroCard(
    BuildContext context,
    AccountStore store,
    CollectorState state,
    FlClashColors tokens,
  ) {
    final scheme = Theme.of(context).colorScheme;
    final modeColor =
        state.connectionInvalid
            ? tokens.error
            : state.enabled
            ? tokens.success
            : state.isTemporarilyPaused
            ? tokens.warning
            : tokens.fgMuted;

    final modeLabel =
        state.connectionInvalid
            ? '连接失效'
            : state.enabled
            ? 'Syncing · 运行中'
            : state.isTemporarilyPaused
            ? '已暂停 15 分钟'
            : 'Paused · 已暂停';

    return CommonCard(
      isHero: true,
      padding: const EdgeInsets.all(20),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        mainAxisAlignment: MainAxisAlignment.spaceBetween,
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                children: [
                  Container(
                    padding: const EdgeInsets.symmetric(
                      horizontal: 10,
                      vertical: 5,
                    ),
                    decoration: BoxDecoration(
                      color: modeColor.withValues(alpha: 0.14),
                      borderRadius: BorderRadius.circular(tokens.chipRadius),
                    ),
                    child: Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Container(
                          width: 8,
                          height: 8,
                          decoration: BoxDecoration(
                            color: modeColor,
                            shape: BoxShape.circle,
                          ),
                        ),
                        const SizedBox(width: 6),
                        Text(
                          modeLabel,
                          style: Theme.of(context).textTheme.labelMedium?.copyWith(
                            color: modeColor,
                            fontWeight: FontWeight.w700,
                          ),
                        ),
                      ],
                    ),
                  ),
                  const Spacer(),
                  if (state.connected)
                    CountBadge(
                      label: state.account,
                      highlighted: state.enabled,
                    )
                  else
                    TextButton.icon(
                      onPressed: widget.onOpenSettings,
                      icon: const Icon(Icons.link_rounded, size: 16),
                      label: const Text('连接账号'),
                    ),
                ],
              ),
              const SizedBox(height: 14),
              Text(
                state.status.isEmpty ? '准备就绪' : state.status,
                style: Theme.of(context).textTheme.titleMedium?.copyWith(
                  color: tokens.fg,
                  fontWeight: FontWeight.w700,
                ),
              ),
              const SizedBox(height: 6),
              Text(
                state.endpoint.isNotEmpty
                    ? state.endpoint
                    : '尚未配置服务端地址，请在设置页登录并连接本机。',
                style: Theme.of(context).textTheme.bodySmall?.copyWith(
                  color: tokens.fgMuted,
                ),
              ),
              const SizedBox(height: 16),
              Wrap(
                spacing: 8,
                runSpacing: 8,
                children: [
                  FilledButton.icon(
                    onPressed:
                        store.busy
                            ? null
                            : () {
                              if (!state.connected || state.connectionInvalid) {
                                widget.onOpenSettings();
                              } else {
                                store.toggleSync();
                              }
                            },
                    icon: Icon(
                      state.enabled
                          ? Icons.pause_rounded
                          : Icons.play_arrow_rounded,
                    ),
                    label: Text(
                      !state.connected
                          ? '前往连接'
                          : (state.enabled ? '暂停同步' : '开始同步'),
                    ),
                  ),
                  if (state.connected && state.enabled)
                    OutlinedButton.icon(
                      onPressed:
                          store.busy
                              ? null
                              : () => store.pauseTemporarily(minutes: 15),
                      icon: const Icon(Icons.timer_outlined, size: 18),
                      label: const Text('暂停 15 分钟'),
                    ),
                  if (store.bridge.isDesktop)
                    OutlinedButton.icon(
                      onPressed:
                          store.busy
                              ? null
                              : () => _showManualStatusDialog(context, store),
                      icon: const Icon(Icons.edit_note_rounded, size: 18),
                      label: Text(
                        state.manualText.isEmpty ? '手动状态' : state.manualText,
                      ),
                    ),
                ],
              ),
            ],
          ),
          if (store.bridge.isDesktop && state.collections > 0)
            Padding(
              padding: const EdgeInsets.only(top: 14),
              child: Container(
                padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
                decoration: BoxDecoration(
                  color: tokens.cardSurfaceElevated,
                  borderRadius: BorderRadius.circular(12),
                  border: Border.all(
                    color: tokens.border,
                    width: tokens.borderWidth,
                  ),
                ),
                child: Row(
                  children: [
                    Icon(Icons.bolt_rounded, size: 16, color: scheme.primary),
                    const SizedBox(width: 8),
                    Expanded(
                      child: Text(
                        '采集 ${state.collections} · 上传 ${state.uploads} · 去重跳过 ${state.skipped}',
                        style: Theme.of(context).textTheme.labelMedium?.copyWith(
                          color: tokens.fgMuted,
                          fontFeatures: const [FontFeature.tabularFigures()],
                        ),
                      ),
                    ),
                  ],
                ),
              ),
            ),
        ],
      ),
    );
  }

  Widget _buildMediaCard(
    BuildContext context,
    CollectorState state,
    FlClashColors tokens,
  ) {
    final music = state.preview.music;
    final fresh = state.previewFresh && music != null && music.title.isNotEmpty;
    final scheme = Theme.of(context).colorScheme;

    if (!fresh) {
      return CommonCard(
        isHero: true,
        padding: const EdgeInsets.all(20),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          mainAxisAlignment: MainAxisAlignment.spaceBetween,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  children: [
                    Icon(
                      Icons.music_note_rounded,
                      color: scheme.primary,
                      size: 20,
                    ),
                    const SizedBox(width: 8),
                    Expanded(
                      child: Text(
                        '媒体与同步歌词',
                        style: Theme.of(context).textTheme.titleSmall?.copyWith(
                          fontWeight: FontWeight.w700,
                          color: tokens.fg,
                        ),
                      ),
                    ),
                    const CountBadge(label: '待机'),
                  ],
                ),
                const SizedBox(height: 14),
                Row(
                  children: [
                    Container(
                      width: 42,
                      height: 42,
                      decoration: BoxDecoration(
                        color: tokens.cardSurfaceElevated,
                        borderRadius: BorderRadius.circular(12),
                        border: Border.all(
                          color: tokens.border,
                          width: tokens.borderWidth,
                        ),
                      ),
                      child: Icon(
                        Icons.album_rounded,
                        color: tokens.fgMuted,
                        size: 22,
                      ),
                    ),
                    const SizedBox(width: 12),
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            '当前无活跃媒体播放',
                            style: Theme.of(context).textTheme.titleSmall?.copyWith(
                              color: tokens.fg,
                              fontWeight: FontWeight.w700,
                            ),
                          ),
                          const SizedBox(height: 3),
                          Text(
                            state.lyricLabel.isNotEmpty
                                ? state.lyricLabel
                                : '启用播放器与歌词目录后，播放时将在此实时展示进度与同步歌词。',
                            maxLines: 2,
                            overflow: TextOverflow.ellipsis,
                            style: Theme.of(context).textTheme.bodySmall?.copyWith(
                              color: tokens.fgMuted,
                            ),
                          ),
                        ],
                      ),
                    ),
                  ],
                ),
              ],
            ),
            Padding(
              padding: const EdgeInsets.only(top: 14),
              child: Align(
                alignment: Alignment.centerLeft,
                child: FilledButton.tonalIcon(
                  onPressed: widget.onOpenCollection,
                  icon: const Icon(Icons.tune_rounded, size: 16),
                  label: const Text('配置播放器与歌词'),
                ),
              ),
            ),
          ],
        ),
      );
    }

    final durationMs = math.max(1, music.durationMs);
    var elapsedMs = 0;
    if (music.playing && music.isActivelyPlaying && music.positionKnown) {
      final deltaMs = math.max(0, _now.difference(_snapshotAt).inMilliseconds);
      elapsedMs = (deltaMs * music.playbackRate).round();
    }
    final posMs = (music.positionMs + elapsedMs).clamp(0, durationMs);
    final progress =
        music.durationMs > 0 ? (posMs / durationMs).clamp(0.0, 1.0) : 0.0;

    return CommonCard(
      isHero: true,
      padding: const EdgeInsets.all(20),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Icon(
                music.isActivelyPlaying
                    ? Icons.graphic_eq_rounded
                    : Icons.pause_circle_outline_rounded,
                color: scheme.primary,
                size: 20,
              ),
              const SizedBox(width: 8),
              Expanded(
                child: Text(
                  music.player.isNotEmpty ? music.player : '正在播放',
                  style: Theme.of(context).textTheme.labelMedium?.copyWith(
                    color: scheme.primary,
                    fontWeight: FontWeight.w700,
                  ),
                ),
              ),
              CountBadge(
                label: music.isActivelyPlaying ? '播放中' : '已暂停',
                highlighted: music.isActivelyPlaying,
              ),
            ],
          ),
          const SizedBox(height: 12),
          Text(
            music.title,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: Theme.of(context).textTheme.titleMedium?.copyWith(
              color: tokens.fg,
              fontWeight: FontWeight.w700,
            ),
          ),
          if (music.artist.isNotEmpty || music.album.isNotEmpty) ...[
            const SizedBox(height: 3),
            Text(
              [music.artist, music.album]
                  .where((e) => e.isNotEmpty)
                  .join(' · '),
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: Theme.of(context).textTheme.bodySmall?.copyWith(
                color: tokens.fgMuted,
              ),
            ),
          ],
          if (music.lyric.isNotEmpty) ...[
            const SizedBox(height: 10),
            Container(
              width: double.infinity,
              padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
              decoration: BoxDecoration(
                color: tokens.cardSurfaceElevated,
                borderRadius: BorderRadius.circular(12),
              ),
              child: Text(
                music.lyric,
                maxLines: 2,
                overflow: TextOverflow.ellipsis,
                style: Theme.of(context).textTheme.bodyMedium?.copyWith(
                  color: tokens.fg,
                  fontWeight: FontWeight.w500,
                ),
              ),
            ),
          ],
          if (music.durationMs > 0 && music.positionKnown) ...[
            const SizedBox(height: 12),
            ClipRRect(
              borderRadius: BorderRadius.circular(999),
              child: LinearProgressIndicator(
                value: progress,
                minHeight: 5,
                backgroundColor: tokens.cardSurfaceElevated,
              ),
            ),
            const SizedBox(height: 4),
            Row(
              mainAxisAlignment: MainAxisAlignment.spaceBetween,
              children: [
                Text(
                  _formatClock(posMs),
                  style: Theme.of(context).textTheme.labelSmall?.copyWith(
                    color: tokens.fgMuted,
                  ),
                ),
                Text(
                  _formatClock(music.durationMs),
                  style: Theme.of(context).textTheme.labelSmall?.copyWith(
                    color: tokens.fgMuted,
                  ),
                ),
              ],
            ),
          ],
        ],
      ),
    );
  }

  Widget _buildMetricTiles(
    BuildContext context,
    CollectorState state,
    FlClashColors tokens,
    bool fourCols,
  ) {
    final p = state.preview;
    final hasFresh = state.previewFresh;
    final appValue =
        hasFresh && (p.appLabel.isNotEmpty || p.app.isNotEmpty)
            ? (p.appLabel.isNotEmpty ? p.appLabel : p.app)
            : '未展示';

    final bool noBatteryDesktop =
        hasFresh &&
        (p.batteryPresent == false ||
            (p.batteryPercent == 0 && p.acConnected == true && p.charging != true));
    final String batteryValue;
    final String batterySubtitle;
    final double? batteryFraction;
    if (!hasFresh || (p.batteryPercent == null && p.acConnected == null && p.batteryPresent == null)) {
      batteryValue = '未采集';
      batterySubtitle = '电源采集未开启';
      batteryFraction = null;
    } else if (noBatteryDesktop) {
      batteryValue = '外接电源';
      batterySubtitle = p.powerSave == true ? '桌面供电 · 节能模式' : '无电池 · 桌面供电';
      batteryFraction = null;
    } else if (p.batteryPercent != null) {
      batteryValue = '${p.batteryPercent}%${p.charging == true ? ' · 充电中' : ''}';
      batterySubtitle =
          p.powerSave == true
              ? '省电模式已开启'
              : (p.acConnected == true ? '已接通电源' : '电池供电');
      batteryFraction = (p.batteryPercent! / 100.0).clamp(0.0, 1.0);
    } else {
      batteryValue = p.acConnected == true ? '已接通电源' : '电池供电';
      batterySubtitle = p.powerSave == true ? '省电模式已开启' : '常规供电';
      batteryFraction = null;
    }

    final netValue =
        hasFresh && p.networkSummary.isNotEmpty ? p.networkSummary : '未采集';
    final resParts = <String>[
      if (p.cpuPercent != null) 'CPU ${p.cpuPercent!.toStringAsFixed(0)}%',
      if (p.memoryPercent != null) '内存 ${p.memoryPercent!.toStringAsFixed(0)}%',
    ];
    final resValue = hasFresh && resParts.isNotEmpty ? resParts.join(' · ') : '未采集';

    final tiles = <Widget>[
      _MetricTile(
        icon: Icons.apps_rounded,
        title: '前台应用',
        value: appValue,
        subtitle:
            hasFresh && p.activeForMs > 0
                ? '已停留 ${_formatDurationMs(p.activeForMs)}'
                : '受白名单/黑名单过滤',
      ),
      _MetricTile(
        icon:
            noBatteryDesktop
                ? Icons.power_rounded
                : Icons.battery_charging_full_rounded,
        title: '电量与电源',
        value: batteryValue,
        subtitle: batterySubtitle,
        progressBars:
            batteryFraction != null
                ? [(label: '电量', fraction: batteryFraction)]
                : const [],
      ),
      _MetricTile(
        icon: Icons.wifi_rounded,
        title: '网络与音频',
        value: netValue,
        subtitle:
            hasFresh && p.audioSummary.isNotEmpty ? p.audioSummary : '音频状态未启用',
      ),
      _MetricTile(
        icon: Icons.memory_rounded,
        title: '系统资源',
        value: resValue,
        subtitle:
            p.usageSummary['keys'] != null
                ? 'WhatPulse 按键 ${p.usageSummary['keys']}'
                : (state.whatPulseStatus.isNotEmpty
                    ? state.whatPulseStatus
                    : '实时资源概览'),
        progressBars: [
          if (hasFresh && p.cpuPercent != null)
            (label: 'CPU', fraction: (p.cpuPercent! / 100.0).clamp(0.0, 1.0)),
          if (hasFresh && p.memoryPercent != null)
            (
              label: '内存',
              fraction: (p.memoryPercent! / 100.0).clamp(0.0, 1.0),
            ),
        ],
      ),
    ];

    final gap = tokens.bentoGap;
    if (fourCols) {
      return BentoRow(
        gap: gap,
        cells: [for (final t in tiles) BentoCell(child: t)],
      );
    }
    return Column(
      children: [
        BentoRow(
          gap: gap,
          cells: [BentoCell(child: tiles[0]), BentoCell(child: tiles[1])],
        ),
        SizedBox(height: gap),
        BentoRow(
          gap: gap,
          cells: [BentoCell(child: tiles[2]), BentoCell(child: tiles[3])],
        ),
      ],
    );
  }

  Widget _buildCollectionQuickCard(
    BuildContext context,
    AccountStore store,
    CollectorState state,
    FlClashColors tokens,
  ) {
    final cfg = state.collection;
    final scheme = Theme.of(context).colorScheme;
    final activeModules = <String>[
      if (cfg.appMode != 'off') '前台应用',
      if (cfg.music || (!store.bridge.isDesktop && cfg.playersMode != 'off'))
        '媒体与歌词',
      if (cfg.device) '电源',
      if (cfg.network) '网络',
      if (cfg.audio) '音频',
      if (cfg.resources) '系统资源',
      if (store.bridge.isDesktop && cfg.presence) '活跃状态',
      if (store.bridge.isDesktop && cfg.display) '显示环境',
      if (store.bridge.isDesktop && cfg.whatPulse) 'WhatPulse',
      if (!store.bridge.isDesktop && cfg.usageHistory) '使用统计',
    ];

    return CommonCard(
      padding: const EdgeInsets.all(20),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        mainAxisAlignment: MainAxisAlignment.spaceBetween,
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                children: [
                  Icon(Icons.widgets_rounded, size: 18, color: scheme.primary),
                  const SizedBox(width: 8),
                  Expanded(
                    child: Text(
                      '本机采集范围',
                      style: Theme.of(context).textTheme.titleMedium?.copyWith(
                        fontWeight: FontWeight.w700,
                        color: tokens.fg,
                      ),
                    ),
                  ),
                  CountBadge(
                    label: '${activeModules.length} 项',
                    highlighted: activeModules.isNotEmpty,
                  ),
                ],
              ),
              const SizedBox(height: 10),
              Text(
                state.collectionSummary.isNotEmpty
                    ? state.collectionSummary
                    : '本机采集决定上传到你账号的数据；公开与 QQ 群范围在分享页独立控制。',
                maxLines: 3,
                overflow: TextOverflow.ellipsis,
                style: Theme.of(context).textTheme.bodySmall?.copyWith(
                  color: tokens.fgMuted,
                ),
              ),
              const SizedBox(height: 12),
              if (activeModules.isEmpty)
                Text(
                  '尚未开启任何采集模块',
                  style: Theme.of(context).textTheme.bodySmall?.copyWith(
                    color: tokens.fgMuted,
                  ),
                )
              else
                Wrap(
                  spacing: 6,
                  runSpacing: 6,
                  children: [
                    for (final item in activeModules)
                      CountBadge(label: item, highlighted: true),
                  ],
                ),
            ],
          ),
          Padding(
            padding: const EdgeInsets.only(top: 14),
            child: SizedBox(
              width: double.infinity,
              child: FilledButton.tonalIcon(
                onPressed: widget.onOpenCollection,
                icon: const Icon(Icons.tune_rounded, size: 16),
                label: const Text('管理采集项'),
              ),
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildUsageAndWhatPulseCard(
    BuildContext context,
    AccountStore store,
    CollectorState state,
    FlClashColors tokens, {
    required bool fourMiniCols,
  }) {
    final history = store.usageHistory;
    final wp = state.preview.usageSummary;

    if (store.bridge.isDesktop) {
      final kps = wp['keys_per_second'];
      final cps = wp['clicks_per_second'];
      String fmtRate(Object? raw) {
        if (raw is num) {
          return '${raw.toStringAsFixed(raw == raw.roundToDouble() ? 0 : 1)}/s';
        }
        return '$raw/s';
      }

      final miniCards = <Widget>[
        if (wp['keys'] != null)
          BentoMiniStat(
            icon: Icons.keyboard_rounded,
            label: '未 Pulse 按键',
            value: '${wp['keys']} 次',
          ),
        if (wp['clicks'] != null)
          BentoMiniStat(
            icon: Icons.mouse_rounded,
            label: '未 Pulse 点击',
            value: '${wp['clicks']} 次',
          ),
        if (kps != null)
          BentoMiniStat(
            icon: Icons.speed_rounded,
            label: '按键速率',
            value: fmtRate(kps),
          ),
        if (cps != null)
          BentoMiniStat(
            icon: Icons.touch_app_rounded,
            label: '点击速率',
            value: fmtRate(cps),
          ),
      ];

      return CommonCard(
        padding: const EdgeInsets.all(20),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                Text(
                  'WhatPulse 实时统计',
                  style: Theme.of(context).textTheme.titleMedium?.copyWith(
                    fontWeight: FontWeight.w700,
                    color: tokens.fg,
                  ),
                ),
                const Spacer(),
                CountBadge(
                  label: state.collection.whatPulse ? '已启用' : '未启用',
                  highlighted: state.collection.whatPulse,
                ),
              ],
            ),
            const SizedBox(height: 8),
            Text(
              state.statisticsSummary.isNotEmpty
                  ? state.statisticsSummary
                  : '在采集页开启 WhatPulse 后可读取本地按键/点击速率与未 Pulse 累计量。',
              style: Theme.of(context).textTheme.bodySmall?.copyWith(
                color: tokens.fgMuted,
              ),
            ),
            if (wp.isNotEmpty) ...[
              const SizedBox(height: 14),
              SparklineChart(
                points:
                    _rateHistory.length >= 2
                        ? List<double>.of(_rateHistory)
                        : <double>[
                          (_rateHistory.isNotEmpty ? _rateHistory.last : 0.0),
                          (_rateHistory.isNotEmpty ? _rateHistory.last : 0.0),
                        ],
                height: 60,
              ),
              if (miniCards.isNotEmpty) ...[
                const SizedBox(height: 12),
                if (fourMiniCols && miniCards.length <= 4)
                  BentoRow(
                    gap: 10,
                    cells: [for (final c in miniCards) BentoCell(child: c)],
                  )
                else
                  Column(
                    children: [
                      for (int i = 0; i < miniCards.length; i += 2) ...[
                        if (i > 0) const SizedBox(height: 8),
                        BentoRow(
                          gap: 8,
                          cells: [
                            BentoCell(child: miniCards[i]),
                            if (i + 1 < miniCards.length)
                              BentoCell(child: miniCards[i + 1]),
                          ],
                        ),
                      ],
                    ],
                  ),
              ],
            ],
          ],
        ),
      );
    }

    final rangeDays = const [1, 7, 30][_usageRangeIndex];
    final days = history?.days ?? const <UsageDayRecord>[];
    final selectedDays =
        days.length <= rangeDays ? days : days.sublist(days.length - rangeDays);

    final screenTotal = selectedDays.fold<int>(0, (s, d) => s + d.screenMs);
    final unlockedTotal = selectedDays.fold<int>(0, (s, d) => s + d.unlockedMs);
    final unlocksTotal = selectedDays.fold<int>(0, (s, d) => s + d.unlocks);

    final chartData =
        rangeDays == 1 && selectedDays.isNotEmpty
            ? List<UsageBarDatum>.generate(
              selectedDays.last.hourlyScreenMs.length,
              (i) => UsageBarDatum(
                label: '${i}h',
                value: selectedDays.last.hourlyScreenMs[i].toDouble(),
              ),
            )
            : selectedDays
                .map(
                  (d) => UsageBarDatum(
                    label: d.date.length >= 10 ? d.date.substring(5) : d.date,
                    value: d.screenMs.toDouble(),
                  ),
                )
                .toList(growable: false);

    final appTotals = <String, ({String label, int ms})>{};
    for (final day in selectedDays) {
      for (final app in day.apps) {
        final prev = appTotals[app.packageName];
        appTotals[app.packageName] = (
          label: app.label,
          ms: (prev?.ms ?? 0) + app.foregroundMs,
        );
      }
    }
    final topApps =
        appTotals.values.toList()..sort((a, b) => b.ms.compareTo(a.ms));
    final maxAppMs = topApps.isEmpty ? 1 : math.max(1, topApps.first.ms);

    return CommonCard(
      padding: const EdgeInsets.all(20),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Text(
                '手机使用统计',
                style: Theme.of(context).textTheme.titleMedium?.copyWith(
                  fontWeight: FontWeight.w700,
                  color: tokens.fg,
                ),
              ),
              const Spacer(),
              IconButton(
                tooltip: '刷新统计',
                onPressed:
                    store.busy ? null : () => store.loadUsageHistory(),
                icon: const Icon(Icons.refresh_rounded, size: 20),
              ),
            ],
          ),
          const SizedBox(height: 8),
          SegmentedButton<int>(
            segments: const [
              ButtonSegment(value: 0, label: Text('今天')),
              ButtonSegment(value: 1, label: Text('7天')),
              ButtonSegment(value: 2, label: Text('30天')),
            ],
            selected: {_usageRangeIndex},
            onSelectionChanged: (val) {
              setState(() => _usageRangeIndex = val.first);
            },
          ),
          const SizedBox(height: 14),
          if (selectedDays.isEmpty)
            Text(
              (state.permissions['usage_access'] ?? false)
                  ? '暂无使用统计数据，点击右上角刷新读取本机记录。'
                  : '尚未授予“使用情况访问”权限，请前往采集页授权后查看。',
              style: Theme.of(context).textTheme.bodySmall?.copyWith(
                color: tokens.fgMuted,
              ),
            )
          else ...[
            Wrap(
              spacing: 8,
              runSpacing: 8,
              children: [
                CountBadge(label: '屏幕 ${_formatDurationMs(screenTotal)}'),
                CountBadge(label: '解锁 ${_formatDurationMs(unlockedTotal)}'),
                CountBadge(label: '解锁 $unlocksTotal 次'),
              ],
            ),
            const SizedBox(height: 14),
            UsageBarChart(data: chartData),
            if (topApps.isNotEmpty) ...[
              const SizedBox(height: 16),
              for (final item in topApps.take(6))
                TopAppProgressBar(
                  label: item.label,
                  durationText: _formatDurationMs(item.ms),
                  fraction: item.ms / maxAppMs,
                ),
            ],
            const SizedBox(height: 8),
            Text(
              '时区 ${history?.timezone ?? 'UTC'} · 缺失记录的日期不代表没有使用。',
              style: Theme.of(context).textTheme.labelSmall?.copyWith(
                color: tokens.fgMuted,
              ),
            ),
          ],
        ],
      ),
    );
  }

  Future<void> _showManualStatusDialog(
    BuildContext context,
    AccountStore store,
  ) async {
    _manualController.text = store.state.manualText;
    int duration = 60;
    await showDialog<void>(
      context: context,
      builder: (ctx) {
        return StatefulBuilder(
          builder: (ctx, setDialogState) {
            return AlertDialog(
              title: const Text('设置临时手动状态'),
              content: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  TextField(
                    controller: _manualController,
                    decoration: const InputDecoration(
                      labelText: '状态内容（留空清除）',
                    ),
                  ),
                  const SizedBox(height: 12),
                  DropdownButtonFormField<int>(
                    initialValue: duration,
                    decoration: const InputDecoration(labelText: '持续时间'),
                    items: const [
                      DropdownMenuItem(value: 30, child: Text('30 分钟')),
                      DropdownMenuItem(value: 60, child: Text('1 小时')),
                      DropdownMenuItem(value: 180, child: Text('3 小时')),
                    ],
                    onChanged: (v) {
                      if (v != null) setDialogState(() => duration = v);
                    },
                  ),
                ],
              ),
              actions: [
                TextButton(
                  onPressed: () => Navigator.of(ctx).pop(),
                  child: const Text('取消'),
                ),
                FilledButton(
                  onPressed: () {
                    Navigator.of(ctx).pop();
                    store.setManualStatus(
                      _manualController.text,
                      minutes: duration,
                    );
                  },
                  child: const Text('保存'),
                ),
              ],
            );
          },
        );
      },
    );
  }

  static String _formatClock(int ms) {
    final totalSec = ms ~/ 1000;
    final m = totalSec ~/ 60;
    final s = totalSec % 60;
    return '$m:${s.toString().padLeft(2, '0')}';
  }

  static String _formatDurationMs(int ms) {
    final mins = ms ~/ 60000;
    if (mins >= 60) {
      return '${mins ~/ 60}小时${mins % 60}分';
    }
    return '$mins分';
  }
}

class _MetricTile extends StatelessWidget {
  const _MetricTile({
    required this.icon,
    required this.title,
    required this.value,
    required this.subtitle,
    this.progressBars = const [],
  });

  final IconData icon;
  final String title;
  final String value;
  final String subtitle;
  final List<({String label, double fraction})> progressBars;

  @override
  Widget build(BuildContext context) {
    final tokens = FlClashTheme.of(context);
    final primary = Theme.of(context).colorScheme.primary;
    return CommonCard(
      padding: const EdgeInsets.all(16),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        mainAxisAlignment: MainAxisAlignment.spaceBetween,
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                children: [
                  Container(
                    width: 26,
                    height: 26,
                    decoration: BoxDecoration(
                      color: primary.withValues(alpha: 0.14),
                      borderRadius: BorderRadius.circular(8),
                    ),
                    child: Icon(icon, size: 15, color: primary),
                  ),
                  const SizedBox(width: 8),
                  Expanded(
                    child: Text(
                      title,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: Theme.of(context).textTheme.labelMedium?.copyWith(
                        color: tokens.fgMuted,
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 12),
              Text(
                value,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: Theme.of(context).textTheme.titleMedium?.copyWith(
                  color: tokens.fg,
                  fontWeight: FontWeight.w700,
                  fontFeatures: const [FontFeature.tabularFigures()],
                ),
              ),
              const SizedBox(height: 4),
              Text(
                subtitle,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: Theme.of(context).textTheme.bodySmall?.copyWith(
                  color: tokens.fgMuted,
                ),
              ),
            ],
          ),
          if (progressBars.isNotEmpty)
            Padding(
              padding: const EdgeInsets.only(top: 10),
              child: Row(
                children: [
                  for (int i = 0; i < progressBars.length; i++) ...[
                    if (i > 0) const SizedBox(width: 8),
                    Expanded(
                      child: ClipRRect(
                        borderRadius: BorderRadius.circular(999),
                        child: LinearProgressIndicator(
                          value: progressBars[i].fraction,
                          minHeight: 4,
                          backgroundColor: tokens.cardSurfaceElevated,
                        ),
                      ),
                    ),
                  ],
                ],
              ),
            ),
        ],
      ),
    );
  }
}
