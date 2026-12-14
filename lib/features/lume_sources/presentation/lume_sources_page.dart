import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../application/lume_source_providers.dart';
import '../domain/lume_source_rule.dart';

/// 音乐源规则管理页。
///
/// 和 Kazumi 的「规则管理」是一个思路：规则是数据不是代码，贴一条链接就能装，
/// 也能从一个镜像仓库整份同步过来；自己改了规则导出成 JSON，扔进 GitHub 就是
/// 一个新的镜像源。
class LumeSourcesPage extends ConsumerStatefulWidget {
  const LumeSourcesPage({super.key});

  @override
  ConsumerState<LumeSourcesPage> createState() => _LumeSourcesPageState();
}

class _LumeSourcesPageState extends ConsumerState<LumeSourcesPage> {
  final TextEditingController _mirrorController = TextEditingController();

  bool _busy = false;
  String? _status;

  @override
  void initState() {
    super.initState();
    final notifier = ref.read(lumeSourcesProvider.notifier);
    _mirrorController.text = notifier.mirror;
  }

  @override
  void dispose() {
    _mirrorController.dispose();
    super.dispose();
  }

  Future<void> _run(Future<String?> Function() action) async {
    if (_busy) return;
    setState(() {
      _busy = true;
      _status = null;
    });
    try {
      final message = await action();
      if (mounted) setState(() => _status = message);
    } catch (error) {
      if (mounted) setState(() => _status = '失败：$error');
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final rulesAsync = ref.watch(lumeSourcesProvider);
    final notifier = ref.read(lumeSourcesProvider.notifier);
    return Scaffold(
      appBar: AppBar(
        title: const Text('音乐源规则'),
        actions: [
          IconButton(
            tooltip: '体检：逐个源跑一次真实请求',
            onPressed: _busy ? null : () => _checkAll(context),
            icon: const Icon(Icons.monitor_heart_outlined),
          ),
          IconButton(
            tooltip: '导出规则 JSON（可发布成镜像）',
            onPressed: () => _showExport(context, notifier.exportJson()),
            icon: const Icon(Icons.ios_share),
          ),
          IconButton(
            tooltip: '从链接添加规则',
            onPressed: _busy ? null : () => _addFromUrl(context),
            icon: const Icon(Icons.add_link),
          ),
        ],
      ),
      body: ListView(
        padding: const EdgeInsets.fromLTRB(16, 12, 16, 32),
        children: [
          if (_busy) const LinearProgressIndicator(),
          if (_status != null)
            Padding(
              padding: const EdgeInsets.only(bottom: 12),
              child: Text(
                _status!,
                style: theme.textTheme.bodySmall?.copyWith(
                  color: theme.colorScheme.primary,
                ),
              ),
            ),
          Card(
            child: Padding(
              padding: const EdgeInsets.all(16),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text('镜像同步', style: theme.textTheme.titleMedium),
                  const SizedBox(height: 4),
                  Text(
                    '规则目录放在 GitHub（或 gitee）上，App 里填镜像地址就能整份拉下来。'
                    '留空则用内置的三个默认镜像（jsDelivr → raw.githubusercontent → gitee）。',
                    style: theme.textTheme.bodySmall,
                  ),
                  const SizedBox(height: 10),
                  TextField(
                    controller: _mirrorController,
                    decoration: const InputDecoration(
                      labelText: '镜像地址（lume-sources.json）',
                      hintText: 'https://cdn.jsdelivr.net/gh/你的名字/lume-sources@main/lume-sources.json',
                      isDense: true,
                      border: OutlineInputBorder(),
                    ),
                  ),
                  const SizedBox(height: 10),
                  Row(
                    children: [
                      FilledButton.tonalIcon(
                        onPressed: _busy
                            ? null
                            : () => _run(() async {
                                  await notifier
                                      .setMirror(_mirrorController.text);
                                  final result = await notifier.syncCatalog();
                                  return '已从 ${result.mirror} 同步 ${result.added} 条规则';
                                }),
                        icon: const Icon(Icons.cloud_download),
                        label: const Text('同步目录'),
                      ),
                      const SizedBox(width: 8),
                      TextButton.icon(
                        onPressed:
                            _busy ? null : () => _addFromJson(context),
                        icon: const Icon(Icons.code),
                        label: const Text('粘贴 JSON'),
                      ),
                    ],
                  ),
                ],
              ),
            ),
          ),
          const SizedBox(height: 8),
          rulesAsync.when(
            data: (rules) {
              if (rules.isEmpty) {
                return Padding(
                  padding: const EdgeInsets.symmetric(vertical: 24),
                  child: Text(
                    '还没有任何规则。点右上角的「+链接」装一条，或者在上面同步内置镜像。',
                    style: theme.textTheme.bodySmall,
                  ),
                );
              }
              return Column(
                children: [
                  for (final rule in rules)
                    Card(
                      child: ListTile(
                        leading: Icon(
                          rule.kind == RuleKind.html
                              ? Icons.web
                              : Icons.api,
                          color: rule.enabled
                              ? theme.colorScheme.primary
                              : theme.colorScheme.outline,
                        ),
                        title: Text(rule.name),
                        subtitle: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            if (rule.description.isNotEmpty)
                              Text(
                                rule.description,
                                style: theme.textTheme.bodySmall,
                              ),
                            Text(
                              '${rule.kind.wireName} · v${rule.version}'
                              ' · ${rule.author.isEmpty ? '本地' : rule.author}'
                              ' · id ${rule.id}',
                              style: theme.textTheme.bodySmall?.copyWith(
                                color: theme.colorScheme.onSurfaceVariant,
                              ),
                            ),
                          ],
                        ),
                        isThreeLine: rule.description.isNotEmpty,
                        trailing: Row(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            Switch(
                              value: rule.enabled,
                              onChanged: _busy
                                  ? null
                                  : (value) => _run(() async {
                                        await notifier.setEnabled(rule, value);
                                        return '${rule.name} 已${value ? '启用' : '停用'}';
                                      }),
                            ),
                            IconButton(
                              tooltip: '删除',
                              onPressed: _busy
                                  ? null
                                  : () => _run(() async {
                                        await notifier.remove(rule.id);
                                        return '已删除 ${rule.name}';
                                      }),
                              icon: const Icon(Icons.delete_outline),
                            ),
                          ],
                        ),
                      ),
                    ),
                ],
              );
            },
            loading: () => const Padding(
              padding: EdgeInsets.symmetric(vertical: 24),
              child: LinearProgressIndicator(),
            ),
            error: (error, _) => Text('规则加载失败：$error'),
          ),
          const SizedBox(height: 16),
          ExpansionTile(
            tilePadding: EdgeInsets.zero,
            title: Text('规则怎么写', style: theme.textTheme.titleSmall),
            childrenPadding: const EdgeInsets.only(bottom: 12),
            children: [
              Text(
                '一条规则就是一个 JSON 文件。api 类型填接口地址和 JSON 字段路径；'
                'html 类型填页面地址和 CSS 选择器（`表达式@text` 取文本、'
                '`表达式@href` 取属性）。播放链接三种解析方式：api 再请求一次接口、'
                'regex 从网页源码里抓直链、template 直接拼。',
                style: theme.textTheme.bodySmall,
              ),
              const SizedBox(height: 8),
              SelectableText(
                '{\n'
                '  "id": "my-source",\n'
                '  "name": "我的源",\n'
                '  "kind": "api",\n'
                '  "enabled": true,\n'
                '  "search": {\n'
                '    "url": "https://example.com/api/search?kw={keyword}&page={page}",\n'
                '    "items": "data.list",\n'
                '    "fields": {"id": "songId", "title": "name", "artist": "singer"}\n'
                '  },\n'
                '  "play": {\n'
                '    "kind": "api",\n'
                '    "url": "https://example.com/api/url?id={id}",\n'
                '    "fields": {"url": "data.url"}\n'
                '  }\n'
                '}',
                style: theme.textTheme.bodySmall?.copyWith(
                  fontFamily: 'monospace',
                ),
              ),
            ],
          ),
        ],
      ),
    );
  }

  /// 体检：对每个源跑一次「搜索 + 解析播放地址」，让用户直接看到哪些源还能用。
  Future<void> _checkAll(BuildContext context) async {
    final rules =
        ref.read(lumeSourcesProvider).valueOrNull ?? const <LumeSourceRule>[];
    if (rules.isEmpty) return;
    final results = <String, LumeSourceHealth>{};
    var index = 0;
    var started = false;
    await showDialog<void>(
      context: context,
      builder: (dialogContext) => StatefulBuilder(
        builder: (context, setDialogState) {
          if (!started) {
            started = true;
            // 对话框首帧之后再开跑，避免在 build 里 setState。
            WidgetsBinding.instance.addPostFrameCallback((_) async {
              for (final rule in rules) {
                final health =
                    await ref.read(lumeSourceHealthProvider(rule.id).future);
                results[rule.id] = health;
                index++;
                if (dialogContext.mounted) setDialogState(() {});
              }
            });
          }
          final theme = Theme.of(context);
          return AlertDialog(
            title: Text('源体检 ${index}/${rules.length}'),
            content: SizedBox(
              width: double.maxFinite,
              child: SingleChildScrollView(
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    for (final rule in rules)
                      ListTile(
                        dense: true,
                        contentPadding: EdgeInsets.zero,
                        leading: _healthIcon(results[rule.id], theme),
                        title: Text(rule.name),
                        subtitle: Text(
                          results[rule.id] == null
                              ? '检测中…'
                              : '${results[rule.id]!.detail}'
                                  ' · ${results[rule.id]!.millis}ms',
                          style: theme.textTheme.bodySmall,
                        ),
                      ),
                  ],
                ),
              ),
            ),
            actions: [
              TextButton(
                onPressed: () => Navigator.of(dialogContext).pop(),
                child: Text(index >= rules.length ? '关闭' : '后台继续'),
              ),
            ],
          );
        },
      ),
    );
  }

  Widget _healthIcon(LumeSourceHealth? health, ThemeData theme) {
    if (health == null) {
      return const SizedBox(
        width: 20,
        height: 20,
        child: CircularProgressIndicator(strokeWidth: 2),
      );
    }
    return Icon(
      health.ok ? Icons.check_circle : Icons.error_outline,
      color: health.ok ? theme.colorScheme.primary : theme.colorScheme.error,
    );
  }

  Future<void> _addFromUrl(BuildContext context) async {
    final url = await _askText(
      context,
      title: '从链接添加规则',
      hint: 'https://github.com/you/rules/blob/main/my-source.json',
      helper: 'GitHub 网页链接会自动转成 raw 地址；gitee 同理。',
    );
    if (url == null || url.trim().isEmpty) return;
    await _run(() async {
      final rule =
          await ref.read(lumeSourcesProvider.notifier).addFromUrl(url.trim());
      return '已添加 ${rule.name}';
    });
  }

  Future<void> _addFromJson(BuildContext context) async {
    final text = await _askText(
      context,
      title: '粘贴规则 JSON',
      hint: '{ "id": "my-source", ... }',
      maxLines: 12,
    );
    if (text == null || text.trim().isEmpty) return;
    await _run(() async {
      final rule =
          await ref.read(lumeSourcesProvider.notifier).addFromText(text.trim());
      return '已添加 ${rule.name}';
    });
  }

  Future<void> _showExport(BuildContext context, String json) async {
    await showDialog<void>(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('规则导出'),
        content: SizedBox(
          width: double.maxFinite,
          child: SingleChildScrollView(
            child: SelectableText(
              json,
              style: const TextStyle(fontFamily: 'monospace', fontSize: 12),
            ),
          ),
        ),
        actions: [
          TextButton(
            onPressed: () async {
              await Clipboard.setData(ClipboardData(text: json));
              if (context.mounted) Navigator.of(context).pop();
              if (mounted) setState(() => _status = '已复制到剪贴板');
            },
            child: const Text('复制'),
          ),
          TextButton(
            onPressed: () => Navigator.of(context).pop(),
            child: const Text('关闭'),
          ),
        ],
      ),
    );
  }

  Future<String?> _askText(
    BuildContext context, {
    required String title,
    String hint = '',
    String helper = '',
    int maxLines = 1,
  }) {
    final controller = TextEditingController();
    return showDialog<String>(
      context: context,
      builder: (context) => AlertDialog(
        title: Text(title),
        content: TextField(
          controller: controller,
          maxLines: maxLines,
          minLines: 1,
          autofocus: true,
          decoration: InputDecoration(hintText: hint, helperText: helper),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(context).pop(),
            child: const Text('取消'),
          ),
          FilledButton(
            onPressed: () => Navigator.of(context).pop(controller.text),
            child: const Text('确定'),
          ),
        ],
      ),
    );
  }
}
