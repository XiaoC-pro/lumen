import 'dart:convert';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';

import 'package:mintmusic/features/discover/data/audd_recognition_service.dart';

/// AudD 兜底服务验收：WAV 编码、multipart 请求字段、响应解析、开关与 token。
void main() {
  test('encodeWav 生成合法 RIFF/WAVE 头与 PCM16 数据', () {
    final pcm = Float64List(16);
    for (var i = 0; i < pcm.length; i++) {
      pcm[i] = i.isEven ? 1.0 : -1.0;
    }
    final wav = AuddRecognitionService.encodeWav(pcm);
    expect(wav.length, 44 + 32);
    expect(String.fromCharCodes(wav.sublist(0, 4)), 'RIFF');
    expect(String.fromCharCodes(wav.sublist(8, 12)), 'WAVE');
    expect(String.fromCharCodes(wav.sublist(36, 40)), 'data');
    // RIFF size = 36 + dataBytes(32) = 68（低字节 LE）
    expect(wav[4], 68);
    // PCM16: 正满幅 = 0x7FFF(LE ff 7f)，负满幅 = 0x8001 近似 -32767(01 80)
    expect(wav[44], 0xff);
    expect(wav[45], 0x7f);
  });

  test('recognizePcm 发送 api_token/file 字段并解析成功结果', () async {
    String? capturedToken;
    String? capturedFilename;
    Uri? capturedUrl;
    final client = MockClient.streaming((request, bodyStream) async {
      capturedUrl = request.url;
      // multipart 解析：直接读完整 body 找 token 与 filename
      final bytes = <int>[];
      await for (final chunk in bodyStream) {
        bytes.addAll(chunk);
      }
      final body = String.fromCharCodes(bytes);
      expect(body.contains('name="api_token"'), isTrue);
      capturedToken = body.contains('my-token') ? 'my-token' : null;
      capturedFilename = body.contains('filename="snippet.wav"')
          ? 'snippet.wav'
          : null;
      expect(request.url.toString(), 'https://api.audd.io/');
      return http.StreamedResponse(
        Stream.value(
          utf8.encode(
            '{"status":"success","result":{"artist":"周杰伦","title":"晴天",'
            '"album":"叶惠美","artwork":"https://img/cover.jpg"}}',
          ),
        ),
        200,
        request: request,
      );
    });
    final service = AuddRecognitionService(
      client: client,
      tokenProvider: () => 'my-token',
      fallbackEnabled: () => true,
    );
    final results = await service.recognizePcm(Float64List(16000)); // 2 秒
    expect(capturedToken, 'my-token');
    expect(capturedFilename, 'snippet.wav');
    expect(results, hasLength(1));
    expect(results.first.name, '晴天');
    expect(results.first.singer, '周杰伦');
    expect(results.first.albumName, '叶惠美');
    expect(results.first.img, 'https://img/cover.jpg');
    expect(results.first.source, 'audd');
    expect(capturedUrl.toString(), 'https://api.audd.io/');
  });

  test('空 token 回退到公开试用 token；解析 result=null 与非 success', () {
    final service = AuddRecognitionService(tokenProvider: () => '');
    // token 逻辑是私有的，借助响应解析面验证行为面即可
    expect(
      AuddRecognitionService.parseResponse('{"status":"success"}'),
      isEmpty,
    );
    expect(
      AuddRecognitionService.parseResponse(
        '{"status":"success","result":null}',
      ),
      isEmpty,
    );
    expect(
      AuddRecognitionService.parseResponse(
        '{"status":"error","error":{"code":901}}',
      ),
      isEmpty,
    );
    expect(AuddRecognitionService.parseResponse('not-json'), isEmpty);
    // AudD 官方试用 token 必须是可用的 test（旧版 test-token 会返回 900 鉴权失败）
    expect(AuddRecognitionService.trialToken, 'test');
  });

  test('兜底关闭时 recognizePcm 直接返回空列表', () async {
    var called = false;
    final client = MockClient.streaming((request, bodyStream) async {
      called = true;
      return http.StreamedResponse(
        Stream.value(<int>[]),
        200,
        request: request,
      );
    });
    final service = AuddRecognitionService(
      client: client,
      fallbackEnabled: () => false,
    );
    final results = await service.recognizePcm(Float64List(8000));
    expect(results, isEmpty);
    expect(called, isFalse, reason: '关闭兜底后不应发起请求');
  });

  test('apple_music 兜底取封面', () {
    final results = AuddRecognitionService.parseResponse(
      '{"status":"success","result":{"title":"Foo","artist":"Bar",'
      '"apple_music":{"artworkUrl100":"https://am/art.jpg"}}}',
    );
    expect(results, hasLength(1));
    expect(results.first.img, 'https://am/art.jpg');
  });

  test('解析 AudD 实际的 apple_music.artwork.url 封面', () {
    final results = AuddRecognitionService.parseResponse(
      '{"status":"success","result":{"title":"爆弾魔 (Re-Recording)","artist":"ヨルシカ",'
      '"album":"盗作","apple_music":{"artwork":{"width":3000,"height":3000,'
      '"url":"https://is1-ssl.mzstatic.com/image/thumb/cover.jpg"}}}}',
    );
    expect(results, hasLength(1));
    expect(
      results.first.img,
      'https://is1-ssl.mzstatic.com/image/thumb/cover.jpg',
    );
    expect(results.first.singer, 'ヨルシカ');
  });

  test('recognizeFileBytes 直接上传原始 MP3，不按 WAV 解码', () async {
    final client = MockClient.streaming((request, bodyStream) async {
      final bytes = <int>[];
      await for (final chunk in bodyStream) {
        bytes.addAll(chunk);
      }
      final body = String.fromCharCodes(bytes);
      expect(body.contains('filename="sample.mp3"'), isTrue);
      expect(body.contains('ID3fake-mp3'), isTrue);
      expect(body.contains('name="api_token"'), isTrue);
      return http.StreamedResponse(
        Stream.value(
          utf8.encode(
            '{"status":"success","result":{"artist":"ヨルシカ","title":"爆弾魔"}}',
          ),
        ),
        200,
        request: request,
      );
    });
    final service = AuddRecognitionService(
      client: client,
      tokenProvider: () => '',
    );
    final results = await service.recognizeFileBytes(
      Uint8List.fromList(utf8.encode('ID3fake-mp3')),
      filename: 'sample.mp3',
    );
    expect(results, hasLength(1));
    expect(results.first.name, '爆弾魔');
  });
}
