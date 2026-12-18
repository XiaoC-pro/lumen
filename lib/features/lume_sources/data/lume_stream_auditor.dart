import 'dart:async';

import 'package:http/http.dart' as http;

/// 直链体检结论。
enum LumeStreamVerdict {
  /// 能放，而且看起来是全曲。
  ok,

  /// 连不上 / 4xx / 5xx。
  unreachable,

  /// 返回的其实是网页（网易云外链对下架歌就吐一个 404 页面）。
  notAudio,

  /// 能放，但只有一段 —— 30 秒试听、或者被截断的片段。
  snippet,
}

class LumeStreamAudit {
  const LumeStreamAudit({
    required this.verdict,
    this.bytes = 0,
    this.contentType = '',
    this.detail = '',
  });

  final LumeStreamVerdict verdict;

  /// 服务器报的字节数（拿不到就是 0，电台直播流常见）。
  final int bytes;
  final String contentType;
  final String detail;

  bool get isPlayable => verdict == LumeStreamVerdict.ok;

  /// 试听/截断 —— 画面里要提示一句「这是试听」。
  bool get isPartial => verdict == LumeStreamVerdict.snippet;

  static const LumeStreamAudit pass = LumeStreamAudit(
    verdict: LumeStreamVerdict.ok,
  );
}

/// 直链体检：拿 HEAD 看状态码、类型和体积，按码率反推是不是只有几十秒。
///
/// 为什么要它：一批公开接口（vkeys 的 VIP 曲、网易云外链、iTunes 预览）会
/// 正常返回 200，但内容只有 30 秒或者干脆是一张 404 网页。直接丢给播放器
/// 就是「放到一半没声」，所以在聚合层先体检，不合格就换下一个源。
class LumeStreamAuditor {
  LumeStreamAuditor({
    http.Client? client,
    this.timeout = const Duration(seconds: 6),
    this.cacheTtl = const Duration(minutes: 30),
    this.minBytesPerSecond = 6000,
    this.minFullBytes = 450000,
  }) : _client = client ?? http.Client();

  final http.Client _client;
  final Duration timeout;
  final Duration cacheTtl;

  /// 低于这个「字节/秒」就当试听。25kbps 试听 ≈ 3125，128kbps 正片 ≈ 16000。
  final int minBytesPerSecond;

  /// 拿不到时长时的兜底：小于这个体积基本不可能是整首。
  final int minFullBytes;

  final Map<String, _CachedAudit> _cache = {};

  /// 体检一条直链。[durationSeconds] 是歌曲时长，能拿到就用来算码率。
  Future<LumeStreamAudit> audit(
    String url, {
    int durationSeconds = 0,
    Map<String, String> headers = const {},
  }) async {
    if (url.isEmpty) {
      return const LumeStreamAudit(
        verdict: LumeStreamVerdict.unreachable,
        detail: 'empty url',
      );
    }
    final cacheKey = '$url#$durationSeconds';
    final cached = _cache[cacheKey];
    if (cached != null && DateTime.now().difference(cached.at) < cacheTtl) {
      return cached.audit;
    }
    final result = await _probe(url, durationSeconds, headers);
    _cache[cacheKey] = _CachedAudit(result, DateTime.now());
    return result;
  }

  Future<LumeStreamAudit> _probe(
    String url,
    int durationSeconds,
    Map<String, String> headers,
  ) async {
    final uri = Uri.tryParse(url);
    if (uri == null) {
      return const LumeStreamAudit(
        verdict: LumeStreamVerdict.unreachable,
        detail: 'bad uri',
      );
    }
    final requestHeaders = <String, String>{
      'User-Agent':
          'Mozilla/5.0 (Linux; Android 14) AppleWebKit/537.36 (KHTML, like Gecko) '
          'Chrome/124.0 Mobile Safari/537.36',
      ...headers,
    };

    http.Response? headResponse;
    try {
      headResponse = await _client
          .head(uri, headers: requestHeaders)
          .timeout(timeout);
    } catch (_) {
      headResponse = null;
    }

    var status = headResponse?.statusCode ?? 0;
    var contentType =
        headResponse?.headers['content-type']?.toLowerCase() ?? '';
    var bytes = _readLength(headResponse?.headers) ?? 0;

    // 有些 CDN 不认 HEAD（405/501），或者 HEAD 不给 content-length。
    // 用流式 Range 请求只读开头的一小段：既能从 content-range 读总长度，
    // 也能嗅出接口伪装成音频的 HTML / JSON。即使服务端忽略 Range，也只读
    // 前 4KB 就取消，绝不会为了体检把整首无损文件下载下来。
    var prefix = <int>[];
    if (headResponse == null || status >= 400 || bytes == 0) {
      try {
        final request = http.Request('GET', uri)
          ..headers.addAll({...requestHeaders, 'Range': 'bytes=0-4095'});
        final ranged = await _client.send(request).timeout(timeout);
        final rangedStatus = ranged.statusCode;
        if (status < 400 || rangedStatus < 400) {
          status = rangedStatus;
          contentType =
              ranged.headers['content-type']?.toLowerCase() ?? contentType;
          final rangeTotal = _totalFromContentRange(
            ranged.headers['content-range'],
          );
          if (rangeTotal != null && rangeTotal > 0) {
            bytes = rangeTotal;
          } else {
            bytes = _readLength(ranged.headers) ?? bytes;
          }
          await for (final chunk in ranged.stream.timeout(timeout)) {
            final room = 4096 - prefix.length;
            if (room > 0) prefix.addAll(chunk.take(room));
            if (prefix.length >= 4096) break;
          }
        }
      } catch (_) {
        // 小范围请求失败：保留 HEAD 的结论；HEAD 也没有才算不可达。
      }
      if (status == 0) {
        return const LumeStreamAudit(
          verdict: LumeStreamVerdict.unreachable,
          detail: 'request failed',
        );
      }
    }

    if (status >= 400) {
      return LumeStreamAudit(
        verdict: LumeStreamVerdict.unreachable,
        bytes: bytes,
        contentType: contentType,
        detail: 'status $status',
      );
    }
    if (contentType.contains('text/html') || contentType.contains('json')) {
      return LumeStreamAudit(
        verdict: LumeStreamVerdict.notAudio,
        bytes: bytes,
        contentType: contentType,
        detail: 'content-type $contentType',
      );
    }
    // 有些接口把错误页 / JSON 错标成 audio/mpeg，只看响应头会被骗过去。
    if (_looksLikeMarkup(prefix)) {
      return LumeStreamAudit(
        verdict: LumeStreamVerdict.notAudio,
        bytes: bytes,
        contentType: contentType,
        detail: 'response body is text, not audio',
      );
    }

    // 直播流是 chunked，没有 content-length，这种别误杀。
    if (bytes <= 0) return LumeStreamAudit.pass;

    if (durationSeconds > 0) {
      final perSecond = bytes / durationSeconds;
      if (perSecond < minBytesPerSecond) {
        return LumeStreamAudit(
          verdict: LumeStreamVerdict.snippet,
          bytes: bytes,
          contentType: contentType,
          detail: '${perSecond.toStringAsFixed(0)} B/s for ${durationSeconds}s',
        );
      }
      return LumeStreamAudit(
        verdict: LumeStreamVerdict.ok,
        bytes: bytes,
        contentType: contentType,
        detail: '${perSecond.toStringAsFixed(0)} B/s for ${durationSeconds}s',
      );
    }
    if (bytes < minFullBytes) {
      return LumeStreamAudit(
        verdict: LumeStreamVerdict.snippet,
        bytes: bytes,
        contentType: contentType,
        detail: 'small body $bytes',
      );
    }
    return LumeStreamAudit(
      verdict: LumeStreamVerdict.ok,
      bytes: bytes,
      contentType: contentType,
      detail: 'bytes $bytes',
    );
  }

  int? _readLength(Map<String, String>? headers) {
    final raw = headers?['content-length'];
    if (raw == null) return null;
    return int.tryParse(raw.trim());
  }

  int? _totalFromContentRange(String? header) {
    if (header == null) return null;
    // bytes 0-1/3368088
    final match = RegExp(r'/(\d+)\s*$').firstMatch(header.trim());
    if (match == null) return null;
    return int.tryParse(match.group(1) ?? '');
  }

  bool _looksLikeMarkup(List<int> bytes) {
    var i = 0;
    // 跳过 UTF-8 BOM 和 ASCII 空白。
    if (bytes.length >= 3 &&
        bytes[0] == 0xef &&
        bytes[1] == 0xbb &&
        bytes[2] == 0xbf) {
      i = 3;
    }
    while (i < bytes.length &&
        (bytes[i] == 0x20 ||
            bytes[i] == 0x09 ||
            bytes[i] == 0x0a ||
            bytes[i] == 0x0d)) {
      i++;
    }
    if (i >= bytes.length) return false;
    final first = bytes[i];
    // HTML / XML、JSON 对象或数组不可能是任何音频容器。
    return first == 0x3c || first == 0x7b || first == 0x5b;
  }

  void clearCache() => _cache.clear();
}

class _CachedAudit {
  const _CachedAudit(this.audit, this.at);

  final LumeStreamAudit audit;
  final DateTime at;
}
