import 'dart:io';

import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

import '../bridge/collector_bridge.dart';
import '../generated/contracts.dart';
import '../services/update_checker.dart';
import '../state/account_store.dart';
import '../theme/flclash_theme.dart';
import '../widgets/common_card.dart';

class SettingsPage extends StatefulWidget {
  const SettingsPage({
    super.key,
    required this.store,
    this.updateChecker,
  });

  final AccountStore store;
  final UpdateChecker? updateChecker;

  @override
  State<SettingsPage> createState() => _SettingsPageState();
}

class _SettingsPageState extends State<SettingsPage> {
  final TextEditingController _endpointController = TextEditingController();
  final TextEditingController _usernameController = TextEditingController();
  final TextEditingController _passwordController = TextEditingController();
  final TextEditingController _recoveryController = TextEditingController();
  final TextEditingController _feedUrlController = TextEditingController();

  String _authMode = 'login'; // login | register | recover
  bool _checkingUpdate = false;
  bool _downloadingUpdate = false;
  double? _downloadProgress;
  UpdateCheckResult? _updateResult;
  UpdateAuthContext? _lastUpdateAuth;
  File? _verifiedDownloadedFile;
  String _verifiedDownloadedSha = '';
  String _updateMessage = '';
  bool _syncedEndpoint = false;
  bool _syncedFeedUrl = false;

  late final UpdateChecker _checker = widget.updateChecker ?? UpdateChecker();
  late final bool _ownsChecker = widget.updateChecker == null;

  @override
  void initState() {
    super.initState();
    _feedUrlController.text = widget.store.customUpdateFeedUrl;
  }

  @override
  void dispose() {
    _endpointController.dispose();
    _usernameController.dispose();
    _passwordController.dispose();
    _recoveryController.dispose();
    _feedUrlController.dispose();
    if (_ownsChecker) {
      _checker.close();
    }
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final store = widget.store;
    final state = store.state;
    final tokens = FlClashTheme.of(context);

    if (!_syncedEndpoint && state.endpoint.isNotEmpty) {
      _syncedEndpoint = true;
      _endpointController.text = state.endpoint;
    }
    if (!_syncedFeedUrl && store.customUpdateFeedUrl.isNotEmpty) {
      _syncedFeedUrl = true;
      _feedUrlController.text = store.customUpdateFeedUrl;
    }
    if (_usernameController.text.isEmpty && state.account.isNotEmpty) {
      _usernameController.text = state.account;
    }

    final gap = tokens.bentoGap;
    final accountCard = CommonCard(
      padding: const EdgeInsets.all(18),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Icon(
                Icons.cloud_done_rounded,
                size: 18,
                color: Theme.of(context).colorScheme.primary,
              ),
              const SizedBox(width: 8),
              Expanded(
                child: Text(
                  '服务与账号连接',
                  style: Theme.of(context).textTheme.titleSmall?.copyWith(
                    fontWeight: FontWeight.w700,
                    color: tokens.fg,
                  ),
                ),
              ),
              if (store.serverInfo != null)
                CountBadge(
                  label: 'v${store.serverInfo!.version}',
                  highlighted: true,
                ),
            ],
          ),
          const SizedBox(height: 4),
          Text(
            '账号会话与本机设备采集凭据相互隔离，均可独立撤销。',
            style: Theme.of(
              context,
            ).textTheme.bodySmall?.copyWith(color: tokens.fgMuted),
          ),
          const SizedBox(height: 12),
          TextField(
            controller: _endpointController,
            enabled: !store.busy && !state.connected,
            decoration: const InputDecoration(
              labelText: 'HTTPS 服务地址',
              hintText: 'https://status.example.com',
            ),
          ),
          const SizedBox(height: 10),
          FilledButton.tonal(
            onPressed:
                store.busy
                    ? null
                    : () => store.checkServer(_endpointController.text),
            child: const Text('检查服务'),
          ),
          if (state.connectionInvalid) ...[
            const SizedBox(height: 12),
            Container(
              padding: const EdgeInsets.all(12),
              decoration: BoxDecoration(
                color: tokens.error.withValues(alpha: 0.12),
                borderRadius: BorderRadius.circular(12),
              ),
              child: Row(
                children: [
                  Icon(Icons.error_outline_rounded, color: tokens.error),
                  const SizedBox(width: 8),
                  const Expanded(
                    child: Text('本机连接已失效，请断开旧设备后重新登录并登记。'),
                  ),
                ],
              ),
            ),
          ],
          const Divider(height: 24),
          if (!state.hasAccountSession) ...[
            Wrap(
              spacing: 8,
              children: [
                ChoiceChip(
                  label: const Text('登录'),
                  selected: _authMode == 'login',
                  onSelected: (_) => setState(() => _authMode = 'login'),
                ),
                if (!state.connected && (store.serverInfo?.registration ?? true))
                  ChoiceChip(
                    label: const Text('注册'),
                    selected: _authMode == 'register',
                    onSelected: (_) => setState(() => _authMode = 'register'),
                  ),
                ChoiceChip(
                  label: const Text('恢复密码'),
                  selected: _authMode == 'recover',
                  onSelected: (_) => setState(() => _authMode = 'recover'),
                ),
              ],
            ),
            const SizedBox(height: 12),
            TextField(
              controller: _usernameController,
              enabled: !store.busy && !state.connected,
              decoration: const InputDecoration(labelText: '账号名'),
            ),
            const SizedBox(height: 10),
            TextField(
              controller: _passwordController,
              obscureText: true,
              decoration: InputDecoration(
                labelText:
                    _authMode == 'recover' ? '新密码（至少 10 位）' : '密码（至少 10 位）',
              ),
            ),
            if (_authMode == 'recover') ...[
              const SizedBox(height: 10),
              TextField(
                controller: _recoveryController,
                obscureText: true,
                decoration: const InputDecoration(labelText: '账号恢复码'),
              ),
            ],
            const SizedBox(height: 12),
            SizedBox(
              width: double.infinity,
              child: FilledButton(
                onPressed:
                    store.busy
                        ? null
                        : () async {
                          final ep = _endpointController.text.trim();
                          final name = _usernameController.text.trim();
                          final pwd = _passwordController.text;
                          final rec = _recoveryController.text.trim();
                          bool ok = false;
                          if (_authMode == 'register') {
                            ok = await store.register(
                              endpoint: ep,
                              name: name,
                              password: pwd,
                            );
                          } else if (_authMode == 'recover') {
                            ok = await store.recover(
                              endpoint: ep,
                              name: name,
                              password: pwd,
                              recoveryCode: rec,
                            );
                          } else {
                            ok = await store.login(
                              endpoint: ep,
                              name: name,
                              password: pwd,
                            );
                          }
                          if (ok) {
                            _passwordController.clear();
                            _recoveryController.clear();
                          }
                        },
                child: Text(switch (_authMode) {
                  'register' => '注册账号',
                  'recover' => '重设密码并撤销旧设备',
                  _ => '登录并连接本机',
                }),
              ),
            ),
          ] else ...[
            ListTile(
              contentPadding: EdgeInsets.zero,
              leading: const Icon(Icons.account_circle_rounded),
              title: Text('已登录账号：${state.nativeAccount}'),
              subtitle: Text(
                state.connected ? '本机已连接 (${state.account})' : '本机尚未登记连接',
              ),
              trailing: Wrap(
                spacing: 8,
                children: [
                  if (!state.connected || state.connectionInvalid)
                    FilledButton.tonal(
                      onPressed:
                          store.busy
                              ? null
                              : () => store.enrollDevice(
                                forceNew: store.enrollmentConflict,
                              ),
                      child: Text(
                        store.enrollmentConflict ? '重新登记本机' : '连接本机',
                      ),
                    ),
                  OutlinedButton(
                    onPressed: store.busy ? null : store.logoutAccount,
                    child: const Text('退出账号'),
                  ),
                ],
              ),
            ),
            if (store.profile != null) ...[
              const Divider(height: 20),
              Text(
                '已登记设备 (${store.profile!.devices.length})',
                style: Theme.of(context).textTheme.titleSmall?.copyWith(
                  fontWeight: FontWeight.w600,
                ),
              ),
              const SizedBox(height: 6),
              for (final dev in store.profile!.devices)
                ListTile(
                  contentPadding: EdgeInsets.zero,
                  leading: Icon(
                    dev.platform == 'android'
                        ? Icons.smartphone_rounded
                        : Icons.desktop_windows_rounded,
                  ),
                  title: Text(
                    dev.id == state.deviceId ? '${dev.label}（本机）' : dev.label,
                  ),
                  subtitle: Text('${dev.platform} · ${dev.phase}'),
                  trailing: IconButton(
                    tooltip: '移除设备',
                    icon: const Icon(Icons.link_off_rounded),
                    onPressed:
                        store.busy ? null : () => store.revokeDevice(dev.id),
                  ),
                ),
            ],
          ],
          if (state.connected) ...[
            const SizedBox(height: 8),
            TextButton(
              onPressed: store.busy ? null : store.disconnectDevice,
              child: Text(
                '停止并断开本机连接',
                style: TextStyle(color: tokens.error),
              ),
            ),
          ],
        ],
      ),
    );

    final themeCard = CommonCard(
      padding: const EdgeInsets.all(18),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Icon(
                Icons.palette_rounded,
                size: 18,
                color: Theme.of(context).colorScheme.primary,
              ),
              const SizedBox(width: 8),
              Expanded(
                child: Text(
                  '外观与 FlClash 主题',
                  style: Theme.of(context).textTheme.titleSmall?.copyWith(
                    fontWeight: FontWeight.w700,
                    color: tokens.fg,
                  ),
                ),
              ),
            ],
          ),
          const SizedBox(height: 4),
          Text(
            '支持浅色、深色与 Pure Black OLED 三态主题，以及 Material 3 动态取色。',
            style: Theme.of(
              context,
            ).textTheme.bodySmall?.copyWith(color: tokens.fgMuted),
          ),
          const SizedBox(height: 14),
          Text(
            '主题模式',
            style: Theme.of(context).textTheme.titleSmall?.copyWith(
              fontWeight: FontWeight.w600,
            ),
          ),
          const SizedBox(height: 10),
          Wrap(
            spacing: 8,
            runSpacing: 8,
            children: [
              for (final option in ThemeModeOption.values)
                ChoiceChip(
                  label: Text(option.label),
                  selected: store.themeMode == option,
                  onSelected: (_) => store.setThemeMode(option),
                ),
            ],
          ),
          const SizedBox(height: 14),
          Text(
            '主题种子色',
            style: Theme.of(context).textTheme.titleSmall?.copyWith(
              fontWeight: FontWeight.w600,
            ),
          ),
          const SizedBox(height: 10),
          Wrap(
            spacing: 8,
            runSpacing: 8,
            children: [
              for (final preset in SeedPreset.values)
                ChoiceChip(
                  avatar: CircleAvatar(
                    backgroundColor: preset.color,
                    radius: 8,
                  ),
                  label: Text(preset.label),
                  selected: store.seedPreset == preset,
                  onSelected: (_) => store.setSeedPreset(preset),
                ),
            ],
          ),
          const SizedBox(height: 8),
          SwitchListTile(
            contentPadding: EdgeInsets.zero,
            title: const Text('使用系统动态取色 (Dynamic Color)'),
            subtitle: const Text('跟随 Android Material You / Windows 强调色'),
            value: store.useDynamicColor,
            onChanged: store.setUseDynamicColor,
          ),
        ],
      ),
    );

    final desktopCard =
        store.bridge.isDesktop
            ? CommonCard(
              padding: const EdgeInsets.all(18),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Row(
                    children: [
                      Icon(
                        Icons.desktop_windows_rounded,
                        size: 18,
                        color: Theme.of(context).colorScheme.primary,
                      ),
                      const SizedBox(width: 8),
                      Expanded(
                        child: Text(
                          '桌面端与托盘偏好',
                          style: Theme.of(context).textTheme.titleSmall
                              ?.copyWith(
                                fontWeight: FontWeight.w700,
                                color: tokens.fg,
                              ),
                        ),
                      ),
                    ],
                  ),
                  const SizedBox(height: 8),
                  SwitchListTile(
                    contentPadding: EdgeInsets.zero,
                    visualDensity: VisualDensity.compact,
                    title: const Text('开机自动启动'),
                    value: state.autoStart,
                    onChanged: store.setAutoStart,
                  ),
                  SwitchListTile(
                    contentPadding: EdgeInsets.zero,
                    visualDensity: VisualDensity.compact,
                    title: const Text('开机自启时静默启动到系统托盘'),
                    subtitle: const Text(
                      '登录后直接隐藏到托盘，不弹出主窗口',
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                    ),
                    value: state.autoStartSilent,
                    onChanged: store.setAutoStartSilent,
                  ),
                  SwitchListTile(
                    contentPadding: EdgeInsets.zero,
                    visualDensity: VisualDensity.compact,
                    title: const Text('关闭主窗口时最小化到系统托盘'),
                    value: store.minimizeToTray,
                    onChanged: store.setMinimizeToTray,
                  ),
                ],
              ),
            )
            : null;

    final targetArtifact = _selectTargetArtifact(store);
    final updateBusy = _checkingUpdate || _downloadingUpdate;
    final sourceBadgeLabel =
        store.usesAuthenticatedServerUpdates
            ? '已鉴权服务器'
            : (store.customUpdateFeedUrl.isNotEmpty ? '自定义清单' : 'GitHub 源');

    final updateCard = CommonCard(
      padding: const EdgeInsets.all(18),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Icon(
                Icons.system_update_alt_rounded,
                size: 18,
                color: Theme.of(context).colorScheme.primary,
              ),
              const SizedBox(width: 8),
              Expanded(
                child: Text(
                  '版本与更新检查 · v$appVersion',
                  style: Theme.of(context).textTheme.titleSmall?.copyWith(
                    fontWeight: FontWeight.w700,
                    color: tokens.fg,
                  ),
                ),
              ),
              CountBadge(
                label: sourceBadgeLabel,
                highlighted: store.usesAuthenticatedServerUpdates,
              ),
              const SizedBox(width: 8),
              FilledButton.tonalIcon(
                onPressed: updateBusy ? null : _checkUpdate,
                icon: const Icon(Icons.refresh_rounded, size: 16),
                label: Text(_checkingUpdate ? '检查中…' : '检查更新'),
              ),
            ],
          ),
          const SizedBox(height: 6),
          Text(
            store.usesAuthenticatedServerUpdates
                ? '默认从已鉴权服务器 ${store.updateFeedUrl} 获取更新清单，下载并校验 SHA-256 后唤起系统安装窗口。'
                : '校验 HTTPS 清单与 SHA-256 安装包摘要后唤起系统安装窗口。',
            style: Theme.of(
              context,
            ).textTheme.bodySmall?.copyWith(color: tokens.fgMuted),
          ),
          const SizedBox(height: 12),
          TextField(
            controller: _feedUrlController,
            enabled: !updateBusy,
            decoration: InputDecoration(
              labelText: '自定义更新清单地址（留空则默认使用已鉴权服务器）',
              hintText: store.updateFeedUrl,
              suffixIcon:
                  store.customUpdateFeedUrl.isNotEmpty
                      ? IconButton(
                        tooltip: '恢复默认服务器更新源',
                        onPressed:
                            updateBusy
                                ? null
                                : () {
                                  _feedUrlController.clear();
                                  store.setUpdateFeedUrl('');
                                },
                        icon: const Icon(Icons.restore_rounded, size: 18),
                      )
                      : null,
            ),
            onSubmitted: store.setUpdateFeedUrl,
          ),
          if (_downloadingUpdate) ...[
            const SizedBox(height: 12),
            ClipRRect(
              borderRadius: BorderRadius.circular(999),
              child: LinearProgressIndicator(
                value: _downloadProgress,
                minHeight: 6,
                backgroundColor: tokens.cardSurfaceElevated,
              ),
            ),
          ],
          if (_updateMessage.isNotEmpty) ...[
            const SizedBox(height: 10),
            Text(
              _updateMessage,
              style: Theme.of(
                context,
              ).textTheme.bodySmall?.copyWith(color: tokens.fgMuted),
            ),
          ],
          if (_updateResult != null &&
              _updateResult!.updateAvailable &&
              targetArtifact != null) ...[
            const SizedBox(height: 12),
            Wrap(
              spacing: 8,
              runSpacing: 8,
              crossAxisAlignment: WrapCrossAlignment.center,
              children: [
                FilledButton.icon(
                  onPressed: updateBusy ? null : _downloadAndInstall,
                  icon: const Icon(Icons.download_rounded, size: 18),
                  label: Text(
                    _verifiedDownloadedFile != null &&
                            _verifiedDownloadedSha == targetArtifact.sha256
                        ? '唤起系统安装 v${_updateResult!.manifest.version}'
                        : '下载并安装 v${_updateResult!.manifest.version}',
                  ),
                ),
                if (targetArtifact.size != null && targetArtifact.size! > 0)
                  CountBadge(label: _formatSize(targetArtifact.size!)),
              ],
            ),
          ],
        ],
      ),
    );

    return LayoutBuilder(
      builder: (context, constraints) {
        final isWide = constraints.maxWidth >= 820;
        return Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            if (store.recovery != null) ...[
              CommonCard(
                elevated: true,
                borderColor: tokens.warning,
                padding: const EdgeInsets.all(16),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      '请保存账号恢复码',
                      style: Theme.of(context).textTheme.titleSmall?.copyWith(
                        fontWeight: FontWeight.w700,
                        color: tokens.warning,
                      ),
                    ),
                    const SizedBox(height: 6),
                    SelectableText(
                      store.recovery!.code,
                      style: Theme.of(context).textTheme.titleMedium?.copyWith(
                        fontWeight: FontWeight.w700,
                        color: tokens.fg,
                      ),
                    ),
                    const SizedBox(height: 10),
                    Wrap(
                      spacing: 8,
                      children: [
                        OutlinedButton.icon(
                          onPressed: () {
                            Clipboard.setData(
                              ClipboardData(text: store.recovery!.code),
                            );
                            ScaffoldMessenger.of(context).showSnackBar(
                              const SnackBar(content: Text('已复制恢复码')),
                            );
                          },
                          icon: const Icon(Icons.copy_rounded, size: 16),
                          label: const Text('复制恢复码'),
                        ),
                        FilledButton(
                          onPressed:
                              store.busy ? null : store.acknowledgeRecovery,
                          child: const Text('我已保存，继续'),
                        ),
                      ],
                    ),
                  ],
                ),
              ),
              SizedBox(height: gap),
            ],
            if (isWide) ...[
              BentoRow(
                gap: gap,
                cells: [
                  BentoCell(flex: 6, child: accountCard),
                  BentoCell(flex: 6, child: themeCard),
                ],
              ),
              SizedBox(height: gap),
              if (desktopCard != null)
                BentoRow(
                  gap: gap,
                  cells: [
                    BentoCell(flex: 5, child: desktopCard),
                    BentoCell(flex: 7, child: updateCard),
                  ],
                )
              else
                updateCard,
            ] else ...[
              accountCard,
              SizedBox(height: gap),
              themeCard,
              if (desktopCard != null) ...[
                SizedBox(height: gap),
                desktopCard,
              ],
              SizedBox(height: gap),
              updateCard,
            ],
          ],
        );
      },
    );
  }

  UpdateArtifact? _selectTargetArtifact(AccountStore store) {
    final manifest = _updateResult?.manifest;
    if (manifest == null) return null;
    if (store.bridge.isDesktop) {
      return manifest.windowsX64;
    }
    return manifest.selectAndroidArtifact(
      _lastUpdateAuth?.abis ?? const ['arm64-v8a', 'armeabi-v7a'],
    );
  }

  static String _formatSize(int bytes) {
    final mb = bytes / (1024 * 1024);
    if (mb >= 1) return '${mb.toStringAsFixed(1)} MB';
    return '${(bytes / 1024).toStringAsFixed(0)} KB';
  }

  Future<void> _checkUpdate() async {
    setState(() {
      _checkingUpdate = true;
      _updateMessage = '';
      _downloadProgress = null;
    });
    try {
      await widget.store.setUpdateFeedUrl(_feedUrlController.text.trim());
      UpdateAuthContext auth = const UpdateAuthContext();
      try {
        auth = await widget.store.bridge.getUpdateAuth();
      } catch (_) {}
      final feedUrl = widget.store.updateFeedUrl;
      final res = await _checker.check(
        feedUrl: feedUrl,
        authToken: auth.token,
        allowedAuthEndpoint: auth.endpoint,
      );
      if (!mounted) return;
      final artifact =
          widget.store.bridge.isDesktop
              ? res.manifest.windowsX64
              : res.manifest.selectAndroidArtifact(auth.abis);
      setState(() {
        _lastUpdateAuth = auth;
        _updateResult = res;
        if (_verifiedDownloadedSha != (artifact?.sha256 ?? '')) {
          _verifiedDownloadedFile = null;
          _verifiedDownloadedSha = '';
        }
        if (res.updateAvailable) {
          final sizeHint =
              artifact?.size != null ? ' · ${_formatSize(artifact!.size!)}' : '';
          _updateMessage =
              artifact == null
                  ? '发现新版本 v${res.manifest.version}，但当前平台暂无托管安装包'
                  : '发现新版本 v${res.manifest.version}（当前 v${res.currentVersion}$sizeHint）';
        } else {
          _updateMessage = '当前已是最新版本 v${res.currentVersion}';
        }
      });
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _updateMessage = '检查更新失败：$e';
      });
    } finally {
      if (mounted) {
        setState(() => _checkingUpdate = false);
      }
    }
  }

  Future<void> _downloadAndInstall() async {
    final res = _updateResult;
    final artifact = _selectTargetArtifact(widget.store);
    if (res == null || artifact == null) return;

    setState(() {
      _downloadingUpdate = true;
      _downloadProgress = null;
      _updateMessage = '正在连接更新服务器…';
    });

    try {
      final auth = _lastUpdateAuth ?? await widget.store.bridge.getUpdateAuth();
      File installerFile;
      if (_verifiedDownloadedFile != null &&
          _verifiedDownloadedFile!.existsSync() &&
          _verifiedDownloadedSha == artifact.sha256) {
        installerFile = _verifiedDownloadedFile!;
      } else {
        final targetDir =
            (!widget.store.bridge.isDesktop && auth.cacheDir.isNotEmpty)
                ? Directory(auth.cacheDir)
                : null;
        installerFile = await _checker.downloadAndVerify(
          artifact,
          targetDir: targetDir,
          feedUri: res.feedUri,
          serverEndpoint: auth.endpoint,
          authToken: auth.token,
          onProgress: (received, total) {
            if (!mounted) return;
            final ratio =
                (total != null && total > 0)
                    ? (received / total).clamp(0.0, 1.0)
                    : null;
            final pct = ratio != null ? ' ${(ratio * 100).toStringAsFixed(0)}%' : '';
            final totalStr = total != null ? ' / ${_formatSize(total)}' : '';
            setState(() {
              _downloadProgress = ratio;
              _updateMessage =
                  '正在下载 ${_formatSize(received)}$totalStr$pct…';
            });
          },
        );
        _verifiedDownloadedFile = installerFile;
        _verifiedDownloadedSha = artifact.sha256;
      }

      if (!mounted) return;
      setState(() {
        _downloadProgress = 1.0;
        _updateMessage = 'SHA-256 校验通过，正在唤起系统安装窗口…';
      });

      if (widget.store.bridge.isDesktop) {
        await _checker.installWindowsUpdate(installerFile, widget.store.bridge);
      } else {
        final installRes = await _checker.installAndroidUpdate(
          installerFile,
          widget.store.bridge,
        );
        if (!mounted) return;
        setState(() {
          _updateMessage =
              installRes.needsPermission
                  ? '已打开系统“安装未知应用”授权页，开启权限后返回再次点击按钮即可安装。'
                  : '已唤起系统安装窗口，请按提示完成升级。';
        });
      }
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _updateMessage = '更新安装失败：$e';
      });
    } finally {
      if (mounted) {
        setState(() {
          _downloadingUpdate = false;
        });
      }
    }
  }
}
