import 'dart:async';
import 'dart:convert';

import 'package:dio/dio.dart';

import '../domain/lume_source_rule.dart';

/// 规则目录里的一条：指向一份规则 JSON。
class LumeCatalogEntry {
  const LumeCatalogEntry({
    this.id = '',
    required this.name,
    required this.url,
    this.description = '',
    this.version = 1,
    this.author = '',
    this.category = LumeSourceCategory.audio,
  });

  /// 索引里声明的规则 id。老索引没写 id 时为空串：这种条目没法和本地规则
  /// 对账，管理页只显示「添加」按钮，不出「更新」角标。
  final String id;

  final String name;
  final String url;
  final String description;
  final int version;
  final String author;

  /// 仓库里这条源声明的用途分类（索引 JSON 的 `category` 字段，
  /// 缺省按音频源处理）。
  final LumeSourceCategory category;

  factory LumeCatalogEntry.fromJson(Map<String, dynamic> json, Uri base) {
    final rawUrl = json['url']?.toString() ?? '';
    final resolved = rawUrl.isEmpty ? rawUrl : base.resolve(rawUrl).toString();
    return LumeCatalogEntry(
      id: json['id']?.toString() ?? '',
      name: json['name']?.toString() ?? '未命名源',
      url: resolved,
      description: json['description']?.toString() ?? '',
      version: json['version'] is int
          ? json['version'] as int
          : int.tryParse(json['version']?.toString() ?? '') ?? 1,
      author: json['author']?.toString() ?? '',
      category: LumeSourceCategory.parse(json['category']?.toString()),
    );
  }
}

/// 规则目录：从 GitHub（或任何静态托管）拉一份索引，再把索引里的规则装进来。
///
/// 索引格式（可以自己 fork 一份丢到仓库根目录，App 里改镜像地址即可）：
/// ```json
/// {
///   "version": 1,
///   "name": "Lume 源规则",
///   "sources": [
///     {"name": "示例站", "url": "rules/example.json", "description": "..."}
///   ]
/// }
/// ```
class LumeSourceCatalog {
  LumeSourceCatalog({Dio? dio})
    : _dio =
          dio ??
          Dio(
            BaseOptions(
              connectTimeout: const Duration(seconds: 12),
              receiveTimeout: const Duration(seconds: 20),
              responseType: ResponseType.plain,
              validateStatus: (status) => status != null && status < 500,
              headers: const {
                'User-Agent':
                    'Mozilla/5.0 (Linux; Android 14) Lumen/1.0 (+rules)',
              },
            ),
          );

  final Dio _dio;

  /// 默认镜像：gh-proxy → raw.githubusercontent → jsDelivr，按顺序试。
  ///
  /// 指向本应用的官方规则仓库 XiaoC-pro/lumen（docs/lume-sources/）。
  /// 应用不内置任何规则；这里是「用户自己从仓库拉取」的默认下载地址，
  /// 也可以在 App 里填自定义镜像，不用改代码。
  static const List<String> defaultMirrors = <String>[
    'https://gh-proxy.com/https://raw.githubusercontent.com/XiaoC-pro/lumen/main/docs/lume-sources/lume-sources.json',
    'https://raw.githubusercontent.com/XiaoC-pro/lumen/main/docs/lume-sources/lume-sources.json',
    // main 分支会被 CDN 缓存旧索引，兜底使用当前 release tag。
    'https://cdn.jsdelivr.net/gh/XiaoC-pro/lumen@v1.0.3/docs/lume-sources/lume-sources.json',
  ];

  Future<String> _get(String url) async {
    final response = await _dio.get<String>(url);
    final data = response.data;
    if (response.statusCode != null && response.statusCode! >= 400) {
      throw Exception('HTTP ${response.statusCode}');
    }
    return data ?? '';
  }

  /// 依次尝试镜像，返回第一个成功的。
  Future<({String mirror, List<LumeCatalogEntry> entries})> fetchIndex({
    List<String>? mirrors,
    String? preferredMirror,
  }) async {
    final candidates = <String>[
      if (preferredMirror != null && preferredMirror.trim().isNotEmpty)
        preferredMirror.trim(),
      ...(mirrors ?? defaultMirrors),
    ];
    Object? lastError;
    for (final mirror in candidates) {
      try {
        final raw = await _get(mirror);
        final decoded = jsonDecode(raw);
        if (decoded is! Map) throw const FormatException('索引不是对象');
        final base = Uri.parse(mirror);
        final list = decoded['sources'];
        final entries = <LumeCatalogEntry>[];
        if (list is List) {
          for (final item in list) {
            if (item is Map) {
              entries.add(
                LumeCatalogEntry.fromJson(
                  Map<String, dynamic>.from(item),
                  base,
                ),
              );
            }
          }
        }
        return (mirror: mirror, entries: entries);
      } catch (error) {
        lastError = error;
      }
    }
    throw Exception('所有镜像都失败：$lastError');
  }

  /// 把索引里的规则逐个拉下来，坏掉的单条跳过，不影响其它。
  Future<List<LumeSourceRule>> fetchRules(
    Iterable<LumeCatalogEntry> entries, {
    LumeSourceCategory? category,
  }) async {
    final rules = <LumeSourceRule>[];
    for (final entry in entries) {
      if (category != null && entry.category != category) continue;
      try {
        final raw = await _get(normalizeUrl(entry.url));
        final rule = LumeSourceRule.tryParse(raw);
        if (rule != null) rules.add(rule);
      } catch (_) {}
    }
    return rules;
  }

  /// 用户直接贴一条 GitHub 链接也能装。
  Future<LumeSourceRule?> fetchRuleFromUrl(String url) async {
    final raw = await _get(normalizeUrl(url));
    return LumeSourceRule.tryParse(raw);
  }

  /// 把 GitHub 的网页链接（blob）转成 raw，gist 也顺手处理。
  static String normalizeUrl(String url) {
    var normalized = url.trim();
    if (normalized.isEmpty) return normalized;
    if (normalized.contains('github.com') && normalized.contains('/blob/')) {
      normalized = normalized
          .replaceFirst('github.com', 'raw.githubusercontent.com')
          .replaceFirst('/blob/', '/');
    }
    if (normalized.contains('gitee.com') && normalized.contains('/blob/')) {
      normalized = normalized.replaceFirst('/blob/', '/raw/');
    }
    if (normalized.startsWith('github.com/')) {
      normalized = 'https://$normalized';
    }
    return normalized;
  }
}
