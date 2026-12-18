import 'dart:convert';

import 'package:dio/dio.dart';

import '../models/lyric_line.dart';

/// 免费翻译兜底：优先使用必应 Edge 公共翻译接口补中文译文，
/// 失败时回退到 MyMemory。
///
/// 只补 `translatedLyric` 为空的行，保留原有译文；重复的副歌行会先去重再翻译，
/// 减少请求量和行对齐出错的机会。
class LyricTranslationService {
  LyricTranslationService({Dio? dio})
    : _dio =
          dio ??
          Dio(
            BaseOptions(
              connectTimeout: const Duration(seconds: 4),
              receiveTimeout: const Duration(seconds: 8),
              sendTimeout: const Duration(seconds: 4),
              headers: const {
                'User-Agent':
                    'Mozilla/5.0 (Windows NT 10.0; Win64; x64) AppleWebKit/537.36 '
                    '(KHTML, like Gecko) Chrome/124.0 Safari/537.36',
              },
            ),
          );

  final Dio _dio;

  static const _targetLanguage = 'zh-CN';
  static const _maxChunkChars = 800;
  static const _maxChunkLines = 20;

  /// 返回 `行下标 -> 译文`；检测到歌词本身就是中文、或接口失败时返回空 map。
  Future<Map<int, String>> translateMissing(
    List<LyricLine> lines, {
    String targetLanguage = _targetLanguage,
  }) async {
    final missing = <int, String>{};
    for (var i = 0; i < lines.length; i++) {
      final line = lines[i];
      final existing = line.translatedLyric?.trim() ?? '';
      if (existing.isNotEmpty) continue;
      final text = _cleanText(line.plainText);
      if (text.isEmpty) continue;
      missing[i] = text;
    }
    if (missing.isEmpty) return const <int, String>{};
    if (_looksChinese(missing.values)) return const <int, String>{};

    final unique = <String>[];
    final indexesByText = <String, List<int>>{};
    for (final entry in missing.entries) {
      final bucket = indexesByText.putIfAbsent(entry.value, () => <int>[]);
      if (bucket.isEmpty) unique.add(entry.value);
      bucket.add(entry.key);
    }

    final translatedByText = <String, String>{};
    for (final chunk in _chunk(unique)) {
      try {
        final result = await _translateChunk(
          chunk,
          targetLanguage: targetLanguage,
        );
        if (result == null) continue;
        if (result.language.toLowerCase().startsWith('zh')) {
          // 自检测试确认是中文歌词，整首跳过，避免逐块继续请求。
          return const <int, String>{};
        }
        for (var i = 0; i < chunk.length && i < result.lines.length; i++) {
          final translated = result.lines[i].trim();
          if (translated.isNotEmpty) translatedByText[chunk[i]] = translated;
        }
      } catch (_) {
        // 翻译只是增强项，接口失败时保持原文展示。
      }
    }

    final out = <int, String>{};
    for (final entry in indexesByText.entries) {
      final translated = translatedByText[entry.key];
      if (translated == null || translated.isEmpty) continue;
      for (final index in entry.value) {
        out[index] = translated;
      }
    }
    return out;
  }

  Iterable<List<String>> _chunk(List<String> texts) sync* {
    var current = <String>[];
    var chars = 0;
    for (final text in texts) {
      if (current.isNotEmpty &&
          (current.length >= _maxChunkLines ||
              chars + text.length + 1 > _maxChunkChars)) {
        yield current;
        current = <String>[];
        chars = 0;
      }
      current.add(text);
      chars += text.length + 1;
    }
    if (current.isNotEmpty) yield current;
  }

  Future<({List<String> lines, String language})?> _translateChunk(
    List<String> lines, {
    required String targetLanguage,
  }) async {
    final edge = await _translateWithEdge(
      lines,
      targetLanguage: targetLanguage,
    );
    if (edge != null) return edge;
    return _translateWithMyMemory(lines, targetLanguage: targetLanguage);
  }

  Future<({List<String> lines, String language})?> _translateWithEdge(
    List<String> lines, {
    required String targetLanguage,
  }) async {
    try {
      final response = await _dio.post<dynamic>(
        'https://edge.microsoft.com/translate/translatetext',
        queryParameters: {
          'from': '',
          'to': _edgeTarget(targetLanguage),
          'isEnterpriseClient': 'false',
        },
        data: lines,
        options: Options(contentType: Headers.jsonContentType),
      );
      return _parseEdge(response.data, lines.length);
    } catch (_) {
      return null;
    }
  }

  Future<({List<String> lines, String language})?> _translateWithMyMemory(
    List<String> lines, {
    required String targetLanguage,
  }) async {
    try {
      final original = lines.join('\n');
      final response = await _dio.get<dynamic>(
        'https://api.mymemory.translated.net/get',
        queryParameters: {
          'q': original,
          'langpair': 'Autodetect|$targetLanguage',
        },
      );
      return _parseMyMemory(response.data, original, lines.length);
    } catch (_) {
      return null;
    }
  }

  static String _edgeTarget(String targetLanguage) {
    final lower = targetLanguage.toLowerCase();
    if (lower == 'zh-cn' || lower == 'zh-hans') return 'zh-Hans';
    if (lower == 'zh-tw' || lower == 'zh-hant') return 'zh-Hant';
    return targetLanguage;
  }

  dynamic _decodeJson(dynamic data) {
    if (data is String) {
      try {
        return jsonDecode(data);
      } catch (_) {
        return null;
      }
    }
    return data;
  }

  ({List<String> lines, String language})? _parseEdge(
    dynamic data,
    int expectedLines,
  ) {
    final decoded = _decodeJson(data);
    if (decoded is! List || decoded.length != expectedLines) return null;
    final out = <String>[];
    var language = '';
    for (final item in decoded) {
      if (item is! Map) return null;
      final translations = item['translations'];
      if (translations is! List || translations.isEmpty) return null;
      final first = translations.first;
      if (first is! Map) return null;
      final text = (first['text'] ?? '')
          .toString()
          .replaceAll(RegExp(r'[\r\n]+'), ' ')
          .trim();
      if (text.isEmpty) return null;
      out.add(text);
      if (language.isEmpty) {
        final detected = item['detectedLanguage'];
        if (detected is Map) {
          language = (detected['language'] ?? '').toString();
        }
      }
    }
    return (lines: out, language: language);
  }

  ({List<String> lines, String language})? _parseMyMemory(
    dynamic data,
    String original,
    int expectedLines,
  ) {
    final decoded = _decodeJson(data);
    if (decoded is! Map) return null;
    if (decoded['quotaFinished'] == true) return null;
    final status =
        int.tryParse(decoded['responseStatus']?.toString() ?? '') ?? 0;
    if (status != 200) return null;
    final responseData = decoded['responseData'];
    if (responseData is! Map) return null;
    final translated = (responseData['translatedText'] ?? '').toString();
    if (translated.isEmpty || translated == original) return null;
    final lines = _splitAligned(translated, original, expectedLines);
    if (lines == null) return null;
    final language = (responseData['detectedLanguage'] ?? '').toString();
    return (lines: lines, language: language);
  }

  List<String>? _splitAligned(
    String translated,
    String original,
    int expectedLines,
  ) {
    var lines = translated.split('\n');
    if (lines.length == expectedLines) return lines;
    // 接口偶尔在文末多一个换行。
    while (lines.length > expectedLines && lines.last.trim().isEmpty) {
      lines = lines.sublist(0, lines.length - 1);
    }
    if (lines.length == expectedLines) return lines;
    if (expectedLines == 1) return <String>[translated];
    // 行数对不上时按原文换行数做一次最大努力对齐，避免整块丢弃。
    if (original.split('\n').length == lines.length) return lines;
    return null;
  }

  static String _cleanText(String raw) => raw
      .replaceAll(RegExp(r'[\r\n\t]+'), ' ')
      .replaceAll(RegExp(r'\s+'), ' ')
      .trim();

  static bool _looksChinese(Iterable<String> texts) {
    var han = 0;
    var kanaOrHangul = 0;
    var latin = 0;
    for (final text in texts) {
      for (final rune in text.runes) {
        if ((rune >= 0x3040 && rune <= 0x30FF) ||
            (rune >= 0xAC00 && rune <= 0xD7AF)) {
          kanaOrHangul++;
        } else if (rune >= 0x4E00 && rune <= 0x9FFF) {
          han++;
        } else if ((rune >= 0x41 && rune <= 0x5A) ||
            (rune >= 0x61 && rune <= 0x7A)) {
          latin++;
        }
      }
    }
    if (han == 0) return false;
    if (kanaOrHangul > 0) return false;
    return han / (han + latin + 1) >= 0.7;
  }
}
