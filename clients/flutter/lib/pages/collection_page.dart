import 'dart:convert';

import 'package:material_ui/material_ui.dart';

import '../models/collector_state.dart';
import '../state/account_store.dart';
import '../theme/flclash_theme.dart';
import '../widgets/common_card.dart';

class CollectionPage extends StatefulWidget {
  const CollectionPage({super.key, required this.store});

  final AccountStore store;

  @override
  State<CollectionPage> createState() => _CollectionPageState();
}

class _CollectionPageState extends State<CollectionPage> {
  final TextEditingController _musicDirController = TextEditingController();
  final TextEditingController _whatPulsePortController =
      TextEditingController();
  final TextEditingController _idleMinutesController = TextEditingController();
  String _lastSyncedDir = '';
  int _lastSyncedPort = 3490;
  int _lastSyncedIdle = 3;

  @override
  void dispose() {
    _musicDirController.dispose();
    _whatPulsePortController.dispose();
    _idleMinutesController.dispose();
    super.dispose();
  }

  void _syncControllers(CollectionConfig cfg) {
    if (_lastSyncedDir != cfg.musicDirectory) {
      _lastSyncedDir = cfg.musicDirectory;
      _musicDirController.text = cfg.musicDirectory;
    }
    if (_lastSyncedPort != cfg.whatPulsePort) {
      _lastSyncedPort = cfg.whatPulsePort;
      _whatPulsePortController.text = cfg.whatPulsePort.toString();
    }
    if (_lastSyncedIdle != cfg.idleMinutes) {
      _lastSyncedIdle = cfg.idleMinutes;
      _idleMinutesController.text = cfg.idleMinutes.toString();
    }
  }

  @override
  Widget build(BuildContext context) {
    final store = widget.store;
    final state = store.state;
    final cfg = state.collection;
    final tokens = FlClashTheme.of(context);
    final isDesktop = store.bridge.isDesktop;
    _syncControllers(cfg);

    final selectedAppCount =
        cfg.appMode == 'blacklist' && !isDesktop
            ? cfg.appsBlocked.length
            : cfg.apps.length;
    final selectedPlayerCount =
        cfg.playersMode == 'blacklist' && !isDesktop
            ? cfg.playersBlocked.length
            : cfg.players.length;

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        const SectionHeader(
          title: '应用采集',
          subtitle: '控制前台应用可见名单与过滤模式，修改后立即保存。',
        ),
        CommonCard(
          padding: const EdgeInsets.all(16),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                children: [
                  Expanded(
                    child: Text(
                      '前台应用过滤模式',
                      style: Theme.of(context).textTheme.titleSmall?.copyWith(
                        fontWeight: FontWeight.w600,
                        color: tokens.fg,
                      ),
                    ),
                  ),
                  CountBadge(
                    label:
                        cfg.appMode == 'off'
                            ? '已关闭'
                            : '已选 $selectedAppCount 项',
                    highlighted: cfg.appMode != 'off',
                  ),
                ],
              ),
              const SizedBox(height: 10),
              _ModeChipSelector(
                value: cfg.appMode,
                onChanged: (mode) async {
                  var candidates = cfg.appsCandidates;
                  if (!isDesktop && mode == 'blacklist' && candidates.isEmpty) {
                    if (store.apps.isEmpty) {
                      await store.loadApps(includeIcons: false);
                    }
                    candidates =
                        {
                          ...store.apps.map((e) => e.id),
                          ...cfg.apps,
                          ...cfg.appsBlocked,
                        }.toList()..sort();
                  }
                  await store.updateCollection(
                    cfg.copyWith(appMode: mode, appsCandidates: candidates),
                  );
                },
              ),
              const SizedBox(height: 8),
              ListTile(
                contentPadding: EdgeInsets.zero,
                title: const Text('选择应用名单'),
                subtitle: Text(
                  cfg.appMode == 'blacklist'
                      ? '排除所选应用，其余均可同步'
                      : (cfg.appMode == 'off'
                          ? '当前已关闭应用同步'
                          : '仅同步所选白名单应用'),
                ),
                trailing: const Icon(Icons.chevron_right_rounded),
                onTap: () => _openAppPickerSheet(context, store, isPlayers: false),
              ),
              if (!isDesktop) ...[
                const Divider(height: 16),
                SwitchListTile(
                  contentPadding: EdgeInsets.zero,
                  title: const Text('同步应用名称与前景时长'),
                  value: cfg.appDetails,
                  onChanged:
                      (v) =>
                          store.updateCollection(cfg.copyWith(appDetails: v)),
                ),
                _PermissionTile(
                  title: '使用情况访问权限',
                  granted: state.permissions['usage_access'] ?? false,
                  needed: cfg.appMode != 'off' || cfg.usageHistory,
                  onRequest: () => store.openPermission('usage_access'),
                ),
              ],
            ],
          ),
        ),
        const SizedBox(height: 16),
        const SectionHeader(
          title: '音乐与歌词',
          subtitle: '歌词索引仅在本地匹配，不会上传本地音频文件。',
        ),
        CommonCard(
          padding: const EdgeInsets.all(16),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              if (isDesktop)
                SwitchListTile(
                  contentPadding: EdgeInsets.zero,
                  title: const Text('采集正在播放的媒体'),
                  subtitle: Text(
                    state.mediaCapability.isNotEmpty
                        ? state.mediaCapability
                        : '通过 Windows SMTC 读取播放状态',
                  ),
                  value: cfg.music,
                  onChanged:
                      (v) => store.updateCollection(cfg.copyWith(music: v)),
                )
              else ...[
                Row(
                  children: [
                    Expanded(
                      child: Text(
                        '播放器过滤模式',
                        style: Theme.of(context).textTheme.titleSmall?.copyWith(
                          fontWeight: FontWeight.w600,
                          color: tokens.fg,
                        ),
                      ),
                    ),
                    CountBadge(
                      label:
                          cfg.playersMode == 'off'
                              ? '已关闭'
                              : '已选 $selectedPlayerCount 项',
                      highlighted: cfg.playersMode != 'off',
                    ),
                  ],
                ),
                const SizedBox(height: 10),
                _ModeChipSelector(
                  value: cfg.playersMode,
                  onChanged: (mode) async {
                    var candidates = cfg.playersCandidates;
                    if (mode == 'blacklist' && candidates.isEmpty) {
                      if (store.players.isEmpty) {
                        await store.loadPlayers(includeIcons: false);
                      }
                      candidates =
                          {
                            ...store.players.map((e) => e.id),
                            ...cfg.players,
                            ...cfg.playersBlocked,
                          }.toList()..sort();
                    }
                    await store.updateCollection(
                      cfg.copyWith(
                        playersMode: mode,
                        music: mode != 'off',
                        playersCandidates: candidates,
                      ),
                    );
                  },
                ),
              ],
              ListTile(
                contentPadding: EdgeInsets.zero,
                title: const Text('选择播放器'),
                subtitle: Text('当前已选 ${cfg.players.length} 个播放器'),
                trailing: const Icon(Icons.chevron_right_rounded),
                onTap: () => _openAppPickerSheet(context, store, isPlayers: true),
              ),
              if (!isDesktop)
                _PermissionTile(
                  title: '音乐通知访问权限',
                  granted: state.permissions['notification_access'] ?? false,
                  needed: cfg.playersMode != 'off',
                  onRequest: () => store.openPermission('notification_access'),
                ),
              const Divider(height: 20),
              if (isDesktop) ...[
                TextField(
                  controller: _musicDirController,
                  decoration: const InputDecoration(
                    labelText: '本地音乐歌词目录（可选）',
                    hintText: '例如 D:\\Music',
                  ),
                ),
                const SizedBox(height: 10),
                Wrap(
                  spacing: 8,
                  runSpacing: 8,
                  children: [
                    FilledButton.tonal(
                      onPressed:
                          store.busy
                              ? null
                              : () => store.updateCollection(
                                cfg.copyWith(
                                  musicDirectory:
                                      _musicDirController.text.trim(),
                                ),
                              ),
                      child: const Text('保存目录'),
                    ),
                    OutlinedButton(
                      onPressed: store.busy ? null : store.refreshLyrics,
                      child: const Text('刷新歌词索引'),
                    ),
                  ],
                ),
              ] else ...[
                Text(
                  state.libraryStatus.isNotEmpty
                      ? state.libraryStatus
                      : '选择音乐文件夹后可自动读取内嵌或 LRC 歌词。',
                  style: Theme.of(
                    context,
                  ).textTheme.bodySmall?.copyWith(color: tokens.fgMuted),
                ),
                const SizedBox(height: 10),
                Wrap(
                  spacing: 8,
                  runSpacing: 8,
                  children: [
                    FilledButton.tonalIcon(
                      onPressed:
                          store.busy
                              ? null
                              : () => store.pickMusicDirectory(),
                      icon: const Icon(Icons.folder_open_rounded, size: 18),
                      label: Text(
                        cfg.musicDirectory.isEmpty ? '选择歌词目录' : '更换歌词目录',
                      ),
                    ),
                    if (cfg.musicDirectory.isNotEmpty) ...[
                      OutlinedButton(
                        onPressed: store.busy ? null : store.refreshLyrics,
                        child: const Text('刷新扫描'),
                      ),
                      TextButton(
                        onPressed: store.busy ? null : store.clearMusicLibrary,
                        child: const Text('移除目录'),
                      ),
                    ],
                  ],
                ),
              ],
              if (state.lyricStatus.isNotEmpty || state.lyricLabel.isNotEmpty) ...[
                const SizedBox(height: 6),
                Text(
                  state.lyricLabel.isNotEmpty
                      ? state.lyricLabel
                      : state.lyricStatus,
                  style: Theme.of(
                    context,
                  ).textTheme.labelSmall?.copyWith(color: tokens.fgMuted),
                ),
              ],
            ],
          ),
        ),
        const SizedBox(height: 16),
        const SectionHeader(
          title: '设备与环境指标',
          subtitle: '按需开启设备硬件、网络、音频与资源状态采集。',
        ),
        CommonCard(
          padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 6),
          child: Column(
            children: [
              SwitchListTile(
                contentPadding: EdgeInsets.zero,
                title: const Text('电量与电源状态'),
                value: cfg.device,
                onChanged:
                    (v) => store.updateCollection(cfg.copyWith(device: v)),
              ),
              SwitchListTile(
                contentPadding: EdgeInsets.zero,
                title: const Text('网络状态'),
                value: cfg.network,
                onChanged:
                    (v) => store.updateCollection(cfg.copyWith(network: v)),
              ),
              SwitchListTile(
                contentPadding: EdgeInsets.zero,
                title: const Text('声音与音量'),
                value: cfg.audio,
                onChanged:
                    (v) => store.updateCollection(cfg.copyWith(audio: v)),
              ),
              SwitchListTile(
                contentPadding: EdgeInsets.zero,
                title: const Text('系统资源（CPU / 内存 / 存储）'),
                value: cfg.resources,
                onChanged:
                    (v) => store.updateCollection(cfg.copyWith(resources: v)),
              ),
              if (isDesktop) ...[
                SwitchListTile(
                  contentPadding: EdgeInsets.zero,
                  title: const Text('活跃状态与空闲时长'),
                  value: cfg.presence,
                  onChanged:
                      (v) => store.updateCollection(cfg.copyWith(presence: v)),
                ),
                SwitchListTile(
                  contentPadding: EdgeInsets.zero,
                  title: const Text('显示环境（分辨率 / HDR）'),
                  value: cfg.display,
                  onChanged:
                      (v) => store.updateCollection(cfg.copyWith(display: v)),
                ),
              ] else
                SwitchListTile(
                  contentPadding: EdgeInsets.zero,
                  title: const Text('采集权限诊断'),
                  value: cfg.collectorHealth,
                  onChanged:
                      (v) => store.updateCollection(
                        cfg.copyWith(collectorHealth: v),
                      ),
                ),
            ],
          ),
        ),
        const SizedBox(height: 16),
        SectionHeader(
          title: isDesktop ? 'WhatPulse 与空闲阈值' : '使用统计与系统通知',
        ),
        CommonCard(
          padding: const EdgeInsets.all(16),
          child:
              isDesktop
                  ? Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      SwitchListTile(
                        contentPadding: EdgeInsets.zero,
                        title: const Text('启用 WhatPulse 本地接口采集'),
                        subtitle: Text(
                          state.whatPulseStatus.isNotEmpty
                              ? state.whatPulseStatus
                              : '默认读取本机 WhatPulse Client API',
                        ),
                        value: cfg.whatPulse,
                        onChanged:
                            (v) => store.updateCollection(
                              cfg.copyWith(whatPulse: v),
                            ),
                      ),
                      const SizedBox(height: 8),
                      Row(
                        children: [
                          Expanded(
                            child: TextField(
                              controller: _whatPulsePortController,
                              keyboardType: TextInputType.number,
                              decoration: const InputDecoration(
                                labelText: 'WhatPulse 端口',
                              ),
                            ),
                          ),
                          const SizedBox(width: 12),
                          Expanded(
                            child: TextField(
                              controller: _idleMinutesController,
                              keyboardType: TextInputType.number,
                              decoration: const InputDecoration(
                                labelText: '空闲判定（分钟）',
                              ),
                            ),
                          ),
                        ],
                      ),
                      const SizedBox(height: 10),
                      FilledButton.tonal(
                        onPressed:
                            store.busy
                                ? null
                                : () {
                                  final port =
                                      int.tryParse(
                                        _whatPulsePortController.text.trim(),
                                      ) ??
                                      cfg.whatPulsePort;
                                  final idle =
                                      int.tryParse(
                                        _idleMinutesController.text.trim(),
                                      ) ??
                                      cfg.idleMinutes;
                                  store.updateCollection(
                                    cfg.copyWith(
                                      whatPulsePort: port.clamp(1, 65535),
                                      idleMinutes: idle.clamp(1, 1440),
                                    ),
                                  );
                                },
                        child: const Text('保存参数'),
                      ),
                    ],
                  )
                  : Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      SwitchListTile(
                        contentPadding: EdgeInsets.zero,
                        title: const Text('同步使用统计到账号'),
                        subtitle: Text(state.usageSyncStatus),
                        value: cfg.usageHistory,
                        onChanged:
                            (v) => store.updateCollection(
                              cfg.copyWith(usageHistory: v),
                            ),
                      ),
                      Row(
                        children: [
                          FilledButton.tonal(
                            onPressed:
                                store.busy
                                    ? null
                                    : () => store.loadUsageHistory(),
                            child: const Text('刷新统计'),
                          ),
                          const SizedBox(width: 8),
                          OutlinedButton(
                            onPressed:
                                store.busy ? null : store.clearUsageHistory,
                            child: const Text('清除本机统计'),
                          ),
                        ],
                      ),
                      const Divider(height: 20),
                      _PermissionTile(
                        title: '后台运行通知权限',
                        granted:
                            state.permissions['post_notifications'] ?? false,
                        needed: true,
                        onRequest:
                            () => store.openPermission('app_notifications'),
                      ),
                    ],
                  ),
        ),
      ],
    );
  }

  Future<void> _openAppPickerSheet(
    BuildContext context,
    AccountStore store, {
    required bool isPlayers,
  }) async {
    if (isPlayers) {
      await store.loadPlayers();
    } else {
      await store.loadApps();
    }
    if (!context.mounted) return;

    final cfg = store.state.collection;
    final isDesktop = store.bridge.isDesktop;
    final mode = isPlayers ? (isDesktop ? 'whitelist' : cfg.playersMode) : cfg.appMode;
    final isBlack = mode == 'blacklist' && !isDesktop;
    final initialSelected =
        isPlayers
            ? (isBlack ? cfg.playersBlocked : cfg.players).toSet()
            : (isBlack ? cfg.appsBlocked : cfg.apps).toSet();

    await showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      useSafeArea: true,
      builder: (ctx) {
        final selected = Set<String>.from(initialSelected);
        String query = '';
        return DraggableScrollableSheet(
          expand: false,
          initialChildSize: 0.72,
          minChildSize: 0.45,
          maxChildSize: 0.94,
          snap: true,
          snapSizes: const [0.55, 0.94],
          builder: (ctx, scrollController) {
            return StatefulBuilder(
              builder: (ctx, setSheetState) {
                final items = isPlayers ? store.players : store.apps;
                final filtered = items.where((item) {
                  if (query.isEmpty) return true;
                  final q = query.toLowerCase();
                  return item.label.toLowerCase().contains(q) ||
                      item.id.toLowerCase().contains(q);
                }).toList(growable: false);

                return Column(
                  children: [
                    Padding(
                      padding: const EdgeInsets.fromLTRB(20, 12, 16, 8),
                      child: Row(
                        children: [
                          Expanded(
                            child: Text(
                              isPlayers ? '选择播放器' : '选择应用',
                              style: Theme.of(ctx).textTheme.titleMedium
                                  ?.copyWith(fontWeight: FontWeight.w700),
                            ),
                          ),
                          CountBadge(label: '已选 ${selected.length} 项'),
                          const SizedBox(width: 8),
                          FilledButton(
                            onPressed: () {
                              Navigator.of(ctx).pop();
                              final sorted = selected.toList()..sort();
                              final candidates =
                                  {
                                    ...items.map((e) => e.id),
                                    ...sorted,
                                  }.toList()..sort();
                              if (isPlayers) {
                                store.updateCollection(
                                  isBlack
                                      ? cfg.copyWith(
                                        playersBlocked: sorted,
                                        playersCandidates:
                                            isDesktop
                                                ? cfg.playersCandidates
                                                : candidates,
                                      )
                                      : cfg.copyWith(
                                        players: sorted,
                                        playersCandidates:
                                            isDesktop
                                                ? cfg.playersCandidates
                                                : candidates,
                                      ),
                                );
                              } else {
                                store.updateCollection(
                                  isBlack
                                      ? cfg.copyWith(
                                        appsBlocked: sorted,
                                        appsCandidates:
                                            isDesktop
                                                ? cfg.appsCandidates
                                                : candidates,
                                      )
                                      : cfg.copyWith(
                                        apps: sorted,
                                        appsCandidates:
                                            isDesktop
                                                ? cfg.appsCandidates
                                                : candidates,
                                      ),
                                );
                              }
                            },
                            child: const Text('保存'),
                          ),
                        ],
                      ),
                    ),
                    Padding(
                      padding: const EdgeInsets.symmetric(
                        horizontal: 16,
                        vertical: 4,
                      ),
                      child: TextField(
                        decoration: const InputDecoration(
                          prefixIcon: Icon(Icons.search_rounded),
                          hintText: '搜索名称或标识…',
                        ),
                        onChanged: (v) => setSheetState(() => query = v.trim()),
                      ),
                    ),
                    const SizedBox(height: 6),
                    Expanded(
                      child: ListView.builder(
                        controller: scrollController,
                        itemCount: filtered.length,
                        itemBuilder: (ctx, index) {
                          final item = filtered[index];
                          final checked = selected.contains(item.id);
                          Widget? leading;
                          if (item.iconBase64 != null &&
                              item.iconBase64!.isNotEmpty) {
                            try {
                              leading = ClipRRect(
                                borderRadius: BorderRadius.circular(8),
                                child: Image.memory(
                                  base64Decode(item.iconBase64!),
                                  width: 32,
                                  height: 32,
                                  fit: BoxFit.cover,
                                ),
                              );
                            } catch (_) {}
                          }
                          leading ??= const Icon(Icons.apps_rounded);
                          return CheckboxListTile(
                            secondary: leading,
                            title: Text(item.label),
                            subtitle:
                                item.label == item.id ? null : Text(item.id),
                            value: checked,
                            onChanged: (v) {
                              setSheetState(() {
                                if (v == true) {
                                  selected.add(item.id);
                                } else {
                                  selected.remove(item.id);
                                }
                              });
                            },
                          );
                        },
                      ),
                    ),
                  ],
                );
              },
            );
          },
        );
      },
    );
  }
}

class _ModeChipSelector extends StatelessWidget {
  const _ModeChipSelector({
    required this.value,
    required this.onChanged,
  });

  final String value;
  final ValueChanged<String> onChanged;

  @override
  Widget build(BuildContext context) {
    const options = [
      ('off', '关闭'),
      ('whitelist', '白名单'),
      ('blacklist', '黑名单'),
    ];
    return Wrap(
      spacing: 8,
      children: [
        for (final (key, label) in options)
          ChoiceChip(
            label: Text(label),
            selected: value == key,
            onSelected: (selected) {
              if (selected) onChanged(key);
            },
          ),
      ],
    );
  }
}

class _PermissionTile extends StatelessWidget {
  const _PermissionTile({
    required this.title,
    required this.granted,
    required this.needed,
    required this.onRequest,
  });

  final String title;
  final bool granted;
  final bool needed;
  final VoidCallback onRequest;

  @override
  Widget build(BuildContext context) {
    final tokens = FlClashTheme.of(context);
    return ListTile(
      contentPadding: EdgeInsets.zero,
      leading: Icon(
        granted ? Icons.verified_rounded : Icons.warning_amber_rounded,
        color:
            granted
                ? tokens.success
                : (needed ? tokens.warning : tokens.fgMuted),
      ),
      title: Text(title),
      subtitle: Text(
        granted
            ? '已授权'
            : (needed ? '未授权，点击前往系统设置开启' : '当前未启用对应采集功能'),
      ),
      trailing:
          granted
              ? null
              : TextButton(onPressed: onRequest, child: const Text('去授权')),
    );
  }
}
