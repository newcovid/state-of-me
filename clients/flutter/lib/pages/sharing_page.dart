import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

import '../models/catalog.dart';
import '../state/account_store.dart';
import '../theme/flclash_theme.dart';
import '../widgets/common_card.dart';

class SharingPage extends StatefulWidget {
  const SharingPage({
    super.key,
    required this.store,
    required this.onOpenSettings,
  });

  final AccountStore store;
  final VoidCallback onOpenSettings;

  @override
  State<SharingPage> createState() => _SharingPageState();
}

class _SharingPageState extends State<SharingPage> {
  final TextEditingController _groupController = TextEditingController();

  @override
  void dispose() {
    _groupController.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final store = widget.store;
    final scopeEditor = store.scopeEditor;
    final state = store.state;
    final profile = store.profile;
    final tokens = FlClashTheme.of(context);

    if (!state.hasAccountSession) {
      return CommonCard(
        isHero: true,
        padding: const EdgeInsets.all(20),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              '登录后配置分享范围',
              style: Theme.of(context).textTheme.titleMedium?.copyWith(
                fontWeight: FontWeight.w700,
                color: tokens.fg,
              ),
            ),
            const SizedBox(height: 8),
            Text(
              '公开访客与 QQ 群分别授权，所有设置会应用于同一账号下的全部设备。',
              style: Theme.of(context).textTheme.bodySmall?.copyWith(
                color: tokens.fgMuted,
              ),
            ),
            const SizedBox(height: 14),
            FilledButton.icon(
              onPressed: widget.onOpenSettings,
              icon: const Icon(Icons.login_rounded),
              label: const Text('前往设置登录'),
            ),
          ],
        ),
      );
    }

    if (profile == null) {
      return CommonCard(
        padding: const EdgeInsets.all(20),
        child: Row(
          children: [
            const Expanded(child: Text('正在读取账号分享配置…')),
            FilledButton.tonal(
              onPressed: store.busy ? null : store.refreshAccount,
              child: const Text('刷新'),
            ),
          ],
        ),
      );
    }

    final draft = scopeEditor.draft;

    final gap = tokens.bentoGap;
    final publicCard = CommonCard(
      padding: const EdgeInsets.all(18),
      onTap:
          store.busy
              ? null
              : () {
                scopeEditor.beginEdit(
                  target: 'public',
                  accountIdentity: store.accountIdentity,
                  baseline: profile.publicFields,
                  revision: profile.scopeRevision,
                );
                _openScopeEditorSheet(context, store);
              },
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
                    Icons.public_rounded,
                    size: 18,
                    color: Theme.of(context).colorScheme.primary,
                  ),
                  const SizedBox(width: 8),
                  Expanded(
                    child: Text(
                      '公开访客页面',
                      style: Theme.of(context).textTheme.titleSmall?.copyWith(
                        fontWeight: FontWeight.w700,
                        color: tokens.fg,
                      ),
                    ),
                  ),
                  CountBadge(
                    label: '${profile.publicFields.length} 项',
                    highlighted: profile.publicFields.isNotEmpty,
                  ),
                ],
              ),
              const SizedBox(height: 8),
              Text(
                '网页卡片、SSE 公开流与博客挂件共用此范围；默认全部关闭，新增字段不会自动公开。',
                style: Theme.of(
                  context,
                ).textTheme.bodySmall?.copyWith(color: tokens.fgMuted),
              ),
              const SizedBox(height: 12),
              Text(
                profile.publicFields.isEmpty
                    ? '当前未向访客公开任何字段'
                    : '已允许公开 ${profile.publicFields.length} 项字段',
                style: Theme.of(context).textTheme.titleSmall?.copyWith(
                  fontWeight: FontWeight.w600,
                  color: tokens.fg,
                ),
              ),
            ],
          ),
          Padding(
            padding: const EdgeInsets.only(top: 14),
            child: Row(
              children: [
                Text(
                  '点击编辑公开范围',
                  style: Theme.of(context).textTheme.labelMedium?.copyWith(
                    color: Theme.of(context).colorScheme.primary,
                    fontWeight: FontWeight.w600,
                  ),
                ),
                const SizedBox(width: 4),
                Icon(
                  Icons.chevron_right_rounded,
                  size: 18,
                  color: Theme.of(context).colorScheme.primary,
                ),
              ],
            ),
          ),
        ],
      ),
    );

    final qqCard = CommonCard(
      padding: const EdgeInsets.all(18),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Icon(
                Icons.groups_rounded,
                size: 18,
                color: Theme.of(context).colorScheme.primary,
              ),
              const SizedBox(width: 8),
              Expanded(
                child: Text(
                  profile.qq.isEmpty
                      ? 'QQ 身份与群授权'
                      : '已验证 QQ：${profile.qq.join('、')}',
                  style: Theme.of(context).textTheme.titleSmall?.copyWith(
                    fontWeight: FontWeight.w700,
                    color: tokens.fg,
                  ),
                ),
              ),
              if (profile.qq.isNotEmpty)
                const CountBadge(label: '已绑定', highlighted: true),
            ],
          ),
          const SizedBox(height: 4),
          Text(
            '仅在群内发送验证命令并确认后，该群成员才可查询已授权字段。',
            style: Theme.of(
              context,
            ).textTheme.bodySmall?.copyWith(color: tokens.fgMuted),
          ),
          const SizedBox(height: 12),
          TextField(
            controller: _groupController,
            keyboardType: TextInputType.number,
            decoration: const InputDecoration(
              labelText: '输入已接入的 QQ 群号',
              hintText: '5-12 位数字群号',
            ),
          ),
          if (store.serverInfo?.groups.isNotEmpty ?? false) ...[
            const SizedBox(height: 8),
            Wrap(
              spacing: 6,
              runSpacing: 6,
              children: [
                for (final g in store.serverInfo!.groups.take(6))
                  ActionChip(
                    label: Text('群 $g'),
                    onPressed: () {
                      _groupController.text = g;
                    },
                  ),
              ],
            ),
          ],
          const SizedBox(height: 12),
          Wrap(
            spacing: 8,
            runSpacing: 8,
            children: [
              FilledButton.tonal(
                onPressed:
                    store.busy
                        ? null
                        : () {
                          final gid = _groupController.text.trim();
                          if (!RegExp(r'^\d{5,12}$').hasMatch(gid)) {
                            ScaffoldMessenger.of(context).showSnackBar(
                              const SnackBar(
                                content: Text('请输入 5-12 位 QQ 群号'),
                              ),
                            );
                            return;
                          }
                          store.createBindCode(gid);
                        },
                child: Text(
                  profile.qq.isEmpty ? '生成 QQ 验证命令' : '验证并添加此群',
                ),
              ),
              if (store.bindCommand.isNotEmpty) ...[
                OutlinedButton.icon(
                  onPressed: () {
                    Clipboard.setData(ClipboardData(text: store.bindCommand));
                    ScaffoldMessenger.of(context).showSnackBar(
                      const SnackBar(content: Text('已复制验证命令')),
                    );
                  },
                  icon: const Icon(Icons.copy_rounded, size: 16),
                  label: Text('复制 ${store.bindCommand}'),
                ),
                FilledButton(
                  onPressed: store.busy ? null : store.refreshAccount,
                  child: const Text('我已发送，刷新核对'),
                ),
              ],
            ],
          ),
          for (final pending in profile.pending) ...[
            const Divider(height: 20),
            ListTile(
              contentPadding: EdgeInsets.zero,
              title: Text('待确认：QQ ${pending.qq} · 群 ${pending.groupId}'),
              trailing: FilledButton(
                onPressed:
                    store.busy
                        ? null
                        : () async {
                          await store.confirmPendingBind(
                            pending.id,
                            pending.groupId,
                          );
                          if (context.mounted &&
                              store.scopeEditor.draft != null) {
                            await _openScopeEditorSheet(context, store);
                          }
                        },
                child: const Text('确认绑定'),
              ),
            ),
          ],
          if (profile.groups.isNotEmpty) ...[
            const Divider(height: 20),
            for (final gid in profile.groups) ...[
              Builder(
                builder: (context) {
                  final fields = profile.groupScopes[gid] ?? const <String>{};
                  return ListTile(
                    contentPadding: EdgeInsets.zero,
                    title: Text('QQ 群 $gid'),
                    subtitle: Text(
                      fields.isEmpty
                          ? '尚未分享，点击选择可见范围'
                          : '已分享 ${fields.length} 项字段',
                    ),
                    trailing: Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        CountBadge(
                          label: '${fields.length} 项',
                          highlighted: fields.isNotEmpty,
                        ),
                        IconButton(
                          tooltip: '移除此群授权',
                          icon: const Icon(Icons.delete_outline_rounded),
                          onPressed:
                              store.busy
                                  ? null
                                  : () => store.revokeGroup(gid),
                        ),
                      ],
                    ),
                    onTap: () {
                      scopeEditor.beginEdit(
                        target: gid,
                        accountIdentity: store.accountIdentity,
                        baseline: fields,
                        revision: profile.scopeRevision,
                      );
                      _openScopeEditorSheet(context, store);
                    },
                  );
                },
              ),
            ],
          ],
          if (profile.qq.isNotEmpty) ...[
            const SizedBox(height: 8),
            TextButton(
              onPressed: store.busy ? null : store.unbindQq,
              child: Text(
                '解除 QQ 绑定及全部群授权',
                style: TextStyle(color: tokens.error),
              ),
            ),
          ],
        ],
      ),
    );

    return LayoutBuilder(
      builder: (context, constraints) {
        return Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            if (draft != null) ...[
              CommonCard(
                elevated: true,
                borderColor:
                    scopeEditor.hasConflict ? tokens.warning : tokens.primary,
                padding: const EdgeInsets.all(14),
                onTap: () => _openScopeEditorSheet(context, store),
                child: Row(
                  children: [
                    Icon(
                      scopeEditor.hasConflict
                          ? Icons.sync_problem_rounded
                          : Icons.edit_note_rounded,
                      color:
                          scopeEditor.hasConflict
                              ? tokens.warning
                              : tokens.primary,
                    ),
                    const SizedBox(width: 10),
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            scopeEditor.hasConflict
                                ? '范围修订冲突（草稿已保留）'
                                : '继续编辑未保存的范围草稿',
                            style: Theme.of(context).textTheme.titleSmall
                                ?.copyWith(
                                  fontWeight: FontWeight.w700,
                                  color: tokens.fg,
                                ),
                          ),
                          Text(
                            '${draft.isPublic ? '公开访客' : 'QQ群 ${draft.target}'} · 已选 ${draft.fields.length} 项 (rev ${draft.revision})',
                            style: Theme.of(context).textTheme.bodySmall
                                ?.copyWith(color: tokens.fgMuted),
                          ),
                        ],
                      ),
                    ),
                    const Icon(Icons.open_in_new_rounded, size: 18),
                  ],
                ),
              ),
              SizedBox(height: gap),
            ],
            if (constraints.maxWidth >= 820)
              BentoRow(
                gap: gap,
                cells: [
                  BentoCell(flex: 5, child: publicCard),
                  BentoCell(flex: 7, child: qqCard),
                ],
              )
            else ...[
              publicCard,
              SizedBox(height: gap),
              qqCard,
            ],
          ],
        );
      },
    );
  }

  Future<void> _openScopeEditorSheet(
    BuildContext context,
    AccountStore store,
  ) async {
    await showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      useSafeArea: true,
      builder: (ctx) {
        return DraggableScrollableSheet(
          expand: false,
          initialChildSize: 0.78,
          minChildSize: 0.5,
          maxChildSize: 0.95,
          snap: true,
          snapSizes: const [0.6, 0.95],
          builder: (ctx, scrollController) {
            return _ScopeEditorSheetContent(
              store: store,
              scrollController: scrollController,
            );
          },
        );
      },
    );
  }
}

class _ScopeEditorSheetContent extends StatelessWidget {
  const _ScopeEditorSheetContent({
    required this.store,
    required this.scrollController,
  });

  final AccountStore store;
  final ScrollController scrollController;

  @override
  Widget build(BuildContext context) {
    final scopeEditor = store.scopeEditor;
    final tokens = FlClashTheme.of(context);
    return AnimatedBuilder(
      animation: Listenable.merge([store, scopeEditor]),
      builder: (ctx, _) {
        final draft = scopeEditor.draft;
        if (draft == null) {
          return const SizedBox.shrink();
        }
        final groups = CatalogData.scopeGroups;
        final allKeys = CatalogData.scopeEligibleFields.map((e) => e.key);

        return Column(
          children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(20, 14, 16, 8),
              child: Row(
                children: [
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          draft.isPublic
                              ? '编辑公开访客范围'
                              : '编辑 QQ 群 ${draft.target} 范围',
                          style: Theme.of(ctx).textTheme.titleMedium?.copyWith(
                            fontWeight: FontWeight.w700,
                          ),
                        ),
                        Text(
                          '已选 ${draft.fields.length} 项 · 基线版本 rev ${draft.revision}',
                          style: Theme.of(
                            ctx,
                          ).textTheme.labelSmall?.copyWith(color: tokens.fgMuted),
                        ),
                      ],
                    ),
                  ),
                  TextButton(
                    onPressed: () {
                      scopeEditor.discardDraft();
                      Navigator.of(ctx).pop();
                    },
                    child: const Text('放弃'),
                  ),
                  FilledButton(
                    onPressed:
                        scopeEditor.saving || scopeEditor.hasConflict
                            ? null
                            : () async {
                              final ok = await store.saveActiveScope();
                              if (ok && ctx.mounted) {
                                Navigator.of(ctx).pop();
                              }
                            },
                    child: Text(scopeEditor.saving ? '保存中…' : '保存范围'),
                  ),
                ],
              ),
            ),
            if (scopeEditor.hasConflict)
              Padding(
                padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 4),
                child: CommonCard(
                  elevated: true,
                  borderColor: tokens.warning,
                  padding: const EdgeInsets.all(12),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        '检测到范围修订冲突（HTTP 409）',
                        style: Theme.of(ctx).textTheme.titleSmall?.copyWith(
                          color: tokens.warning,
                          fontWeight: FontWeight.w700,
                        ),
                      ),
                      const SizedBox(height: 4),
                      Text(
                        scopeEditor.errorMessage ??
                            '其他客户端已修改该范围；你当前未保存的草稿已完整保留。',
                        style: Theme.of(ctx).textTheme.bodySmall,
                      ),
                      const SizedBox(height: 8),
                      FilledButton.tonal(
                        onPressed:
                            store.busy
                                ? null
                                : () async {
                                  await store.refreshAccount();
                                  final latest = store.profile;
                                  if (latest != null) {
                                    scopeEditor.reloadFromProfile(
                                      latest,
                                      store.accountIdentity,
                                    );
                                  }
                                },
                        child: const Text('重新读取并替换草稿'),
                      ),
                    ],
                  ),
                ),
              ),
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 4),
              child: Row(
                children: [
                  OutlinedButton(
                    onPressed:
                        scopeEditor.saving
                            ? null
                            : () => scopeEditor.selectAll(allKeys),
                    child: const Text('全选当前目录'),
                  ),
                  const SizedBox(width: 8),
                  OutlinedButton(
                    onPressed:
                        scopeEditor.saving ? null : scopeEditor.clearAll,
                    child: const Text('全部取消'),
                  ),
                ],
              ),
            ),
            Expanded(
              child: ListView.builder(
                controller: scrollController,
                itemCount: groups.length,
                itemBuilder: (ctx, index) {
                  final group = groups[index];
                  final fields =
                      CatalogData.groupedScopeFields[group.id] ?? const [];
                  final count =
                      fields.where((f) => draft.fields.contains(f.key)).length;
                  return ExpansionTile(
                    title: Text(group.label),
                    trailing: CountBadge(
                      label: '$count / ${fields.length}',
                      highlighted: count > 0,
                    ),
                    children: [
                      for (final field in fields)
                        CheckboxListTile(
                          title: Text(field.label),
                          subtitle:
                              field.description.isEmpty
                                  ? null
                                  : Text(field.description),
                          value: draft.fields.contains(field.key),
                          onChanged:
                              scopeEditor.saving
                                  ? null
                                  : (checked) => scopeEditor.toggleField(
                                    field.key,
                                    checked == true,
                                  ),
                        ),
                    ],
                  );
                },
              ),
            ),
          ],
        );
      },
    );
  }
}
