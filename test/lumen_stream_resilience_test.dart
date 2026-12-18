import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:mintmusic/features/lume_sources/data/lume_stream_auditor.dart';

void main() {
  test('HEAD 不可用时用流式 Range 读取总长度，不下载整首', () async {
    final requests = <http.BaseRequest>[];
    final client = MockClient((request) async {
      requests.add(request);
      if (request.method == 'HEAD') return http.Response('', 405);
      return http.Response.bytes(
        <int>[0x66, 0x4c, 0x61, 0x43, 0, 0, 0, 34],
        206,
        headers: {
          'content-type': 'audio/mpeg',
          'content-range': 'bytes 0-4095/85701905',
          'content-length': '4096',
        },
      );
    });
    final auditor = LumeStreamAuditor(client: client);
    final audit = await auditor.audit(
      'https://example.com/real-lossless',
      durationSeconds: 216,
    );
    expect(audit.verdict, LumeStreamVerdict.ok, reason: audit.detail);
    expect(audit.bytes, 85701905);
    expect(requests.map((r) => r.method), <String>['HEAD', 'GET']);
    expect(requests.last.headers['Range'], 'bytes=0-4095');
  });

  test('把错误网页伪装成 audio/mpeg 时体检不通过', () async {
    final client = MockClient((request) async {
      if (request.method == 'HEAD') return http.Response('', 405);
      return http.Response(
        '<!DOCTYPE html><html><body>not audio</body></html>',
        206,
        headers: {
          'content-type': 'audio/mpeg',
          'content-range': 'bytes 0-4095/85701905',
        },
      );
    });
    final audit = await LumeStreamAuditor(
      client: client,
    ).audit('https://example.com/disguised-error', durationSeconds: 216);
    expect(audit.verdict, LumeStreamVerdict.notAudio, reason: audit.detail);
  });

  test('体检失败后不会追加一次无 Range 的整文件 GET', () async {
    final requests = <http.BaseRequest>[];
    final client = MockClient((request) async {
      requests.add(request);
      return http.Response('', request.method == 'HEAD' ? 405 : 503);
    });
    final audit = await LumeStreamAuditor(
      client: client,
    ).audit('https://example.com/unavailable', durationSeconds: 216);
    expect(audit.verdict, LumeStreamVerdict.unreachable);
    expect(requests.length, 2);
    expect(
      requests.where((r) => r.method == 'GET').single.headers['Range'],
      'bytes=0-4095',
    );
  });
}
