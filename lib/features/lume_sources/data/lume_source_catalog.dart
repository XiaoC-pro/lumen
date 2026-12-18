import 'dart:async';
import 'dart:convert';

import 'package:dio/dio.dart';

import '../domain/lume_source_rule.dart';

/// 瑙勫垯鐩綍閲岀殑涓€鏉★細鎸囧悜涓€浠借鍒?JSON銆?class LumeCatalogEntry {
  const LumeCatalogEntry({
    this.id = '',
    required this.name,
    required this.url,
    this.description = '',
    this.version = 1,
    this.author = '',
    this.category = LumeSourceCategory.audio,
  });

  /// 绱㈠紩閲屽０鏄庣殑瑙勫垯 id銆傝€佺储寮曟病鍐?id 鏃朵负绌轰覆锛氳繖绉嶆潯鐩病娉曞拰鏈湴瑙勫垯
  /// 瀵硅处锛岀鐞嗛〉鍙樉绀恒€屾坊鍔犮€嶆寜閽紝涓嶅嚭銆屾洿鏂般€嶈鏍囥€?  final String id;

  final String name;
  final String url;
  final String description;
  final int version;
  final String author;

  /// 浠撳簱閲岃繖鏉℃簮澹版槑鐨勭敤閫斿垎绫伙紙绱㈠紩 JSON 鐨?`category` 瀛楁锛?  /// 缂虹渷鎸夐煶棰戞簮澶勭悊锛夈€?  final LumeSourceCategory category;

  factory LumeCatalogEntry.fromJson(Map<String, dynamic> json, Uri base) {
    final rawUrl = json['url']?.toString() ?? '';
    final resolved = rawUrl.isEmpty
        ? rawUrl
        : base.resolve(rawUrl).toString();
    return LumeCatalogEntry(
      id: json['id']?.toString() ?? '',
      name: json['name']?.toString() ?? '鏈懡鍚嶆簮',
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

/// 瑙勫垯鐩綍锛氫粠 GitHub锛堟垨浠讳綍闈欐€佹墭绠★級鎷変竴浠界储寮曪紝鍐嶆妸绱㈠紩閲岀殑瑙勫垯瑁呰繘鏉ャ€?///
/// 绱㈠紩鏍煎紡锛堝彲浠ヨ嚜宸?fork 涓€浠戒涪鍒颁粨搴撴牴鐩綍锛孉pp 閲屾敼闀滃儚鍦板潃鍗冲彲锛夛細
/// ```json
/// {
///   "version": 1,
///   "name": "Lume 婧愯鍒?,
///   "sources": [
///     {"name": "绀轰緥绔?, "url": "rules/example.json", "description": "..."}
///   ]
/// }
/// ```
class LumeSourceCatalog {
  LumeSourceCatalog({Dio? dio})
      : _dio = dio ??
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

  /// 榛樿闀滃儚锛歫sDelivr 鈫?raw.githubusercontent 鈫?gh-proxy锛屾寜椤哄簭璇曘€?  ///
  /// 鎸囧悜鏈簲鐢ㄧ殑瀹樻柟瑙勫垯浠撳簱 XiaoC-pro/lume锛坉ocs/lume-sources/锛夈€?  /// 搴旂敤涓嶅唴缃换浣曡鍒欙紱杩欓噷鏄€岀敤鎴疯嚜宸变粠浠撳簱鎷夊彇銆嶇殑榛樿涓嬭浇鍦板潃锛?  /// 涔熷彲浠ュ湪 App 閲屽～鑷畾涔夐暅鍍忥紝涓嶇敤鏀逛唬鐮併€?  static const List<String> defaultMirrors = <String>[
    'https://cdn.jsdelivr.net/gh/XiaoC-pro/lume@main/docs/lume-sources/lume-sources.json',
    'https://raw.githubusercontent.com/XiaoC-pro/lume/main/docs/lume-sources/lume-sources.json',
    'https://gh-proxy.com/https://raw.githubusercontent.com/XiaoC-pro/lume/main/docs/lume-sources/lume-sources.json',
  ];

  Future<String> _get(String url) async {
    final response = await _dio.get<String>(url);
    final data = response.data;
    if (response.statusCode != null && response.statusCode! >= 400) {
      throw Exception('HTTP ${response.statusCode}');
    }
    return data ?? '';
  }

  /// 渚濇灏濊瘯闀滃儚锛岃繑鍥炵涓€涓垚鍔熺殑銆?  Future<({String mirror, List<LumeCatalogEntry> entries})> fetchIndex({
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
        if (decoded is! Map) throw const FormatException('绱㈠紩涓嶆槸瀵硅薄');
        final base = Uri.parse(mirror);
        final list = decoded['sources'];
        final entries = <LumeCatalogEntry>[];
        if (list is List) {
          for (final item in list) {
            if (item is Map) {
              entries.add(
                LumeCatalogEntry.fromJson(Map<String, dynamic>.from(item), base),
              );
            }
          }
        }
        return (mirror: mirror, entries: entries);
      } catch (error) {
        lastError = error;
      }
    }
    throw Exception('鎵€鏈夐暅鍍忛兘澶辫触锛?lastError');
  }

  /// 鎶婄储寮曢噷鐨勮鍒欓€愪釜鎷変笅鏉ワ紝鍧忔帀鐨勫崟鏉¤烦杩囷紝涓嶅奖鍝嶅叾瀹冦€?  Future<List<LumeSourceRule>> fetchRules(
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

  /// 鐢ㄦ埛鐩存帴璐翠竴鏉?GitHub 閾炬帴涔熻兘瑁呫€?  Future<LumeSourceRule?> fetchRuleFromUrl(String url) async {
    final raw = await _get(normalizeUrl(url));
    return LumeSourceRule.tryParse(raw);
  }

  /// 鎶?GitHub 鐨勭綉椤甸摼鎺ワ紙blob锛夎浆鎴?raw锛実ist 涔熼『鎵嬪鐞嗐€?  static String normalizeUrl(String url) {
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
