import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:mintmusic/features/lume_sources/data/lume_lyric_lookup.dart';
import 'package:mintmusic/features/player/domain/models/song.dart';

http.Response _json(Object body) => http.Response.bytes(
  utf8.encode(jsonEncode(body)),
  200,
  headers: {'content-type': 'application/json; charset=utf-8'},
);

void main() {
  test('歌词兜底按音频时长选同一版本，不拿剪辑版/Live 版歌词', () async {
    final requestedLyricIds = <String>[];
    final client = MockClient((request) async {
      final url = request.url.toString();
      if (url.contains('music.163.com/api/search/get')) {
        return _json({
          'result': {
            'songs': [
              {
                'id': 1,
                'name': '三人游',
                'artists': [
                  {'name': '方大同'},
                ],
                'duration': 237000,
              },
            ],
          },
        });
      }
      if (url.contains('app.c.nf.migu.cn')) {
        return _json({
          'songResultData': {'result': []},
        });
      }
      if (url.contains('krcs.kugou.com/search')) {
        return _json({
          'candidates': [
            {
              'id': 'short',
              'accesskey': 'k',
              'song': '三人游',
              'singer': '单依纯',
              'duration': 97567,
            },
            {
              'id': 'match',
              'accesskey': 'k',
              'song': '三人游',
              'singer': '单依纯',
              'duration': 119902,
            },
            {
              'id': 'long',
              'accesskey': 'k',
              'song': '三人游',
              'singer': '单依纯',
              'duration': 267049,
            },
          ],
        });
      }
      if (url.contains('lyrics.kugou.com/download')) {
        final id = request.url.queryParameters['id']!;
        requestedLyricIds.add(id);
        final text = id == 'match'
            ? '[00:00.00]匹配版本\n${'[00:01.00]匹配行\n' * 20}'
            : '[00:00.00]其他版本\n${'[00:01.00]其他行\n' * 60}';
        return _json({'content': base64Encode(utf8.encode(text))});
      }
      return http.Response('', 404);
    });
    final lookup = LumeLyricLookup(
      client: client,
      timeout: const Duration(seconds: 2),
    );
    const song = Song(
      id: 'x',
      title: '三人游',
      artist: '单依纯',
      album: '',
      duration: 119,
    );
    final lrc = await lookup.lrcFor(song);
    expect(lrc, isNotNull);
    expect(lrc, contains('匹配版本'));
    expect(requestedLyricIds, ['match']);
  });

  test('音频时长未知时仍按原逻辑兜底', () async {
    final client = MockClient((request) async {
      final url = request.url.toString();
      if (url.contains('music.163.com/api/search/get')) {
        return _json({
          'result': {'songs': []},
        });
      }
      if (url.contains('app.c.nf.migu.cn')) {
        return _json({
          'songResultData': {'result': []},
        });
      }
      if (url.contains('krcs.kugou.com/search')) {
        return _json({
          'candidates': [
            {
              'id': 'any',
              'accesskey': 'k',
              'song': '测试之歌',
              'singer': '测试歌手',
              'duration': 200000,
            },
          ],
        });
      }
      if (url.contains('lyrics.kugou.com/download')) {
        return _json({
          'content': base64Encode(
            utf8.encode('[00:00.00]测试歌词\n${'[00:01.00]测试行\n' * 30}'),
          ),
        });
      }
      return http.Response('', 404);
    });
    final lookup = LumeLyricLookup(
      client: client,
      timeout: const Duration(seconds: 2),
    );
    const song = Song(
      id: 'y',
      title: '测试之歌',
      artist: '测试歌手',
      album: '',
      duration: 0,
    );
    expect(await lookup.lrcFor(song), contains('测试歌词'));
  });

  test('网易云命中时同时带回 tlyric 翻译', () async {
    final body = List.generate(8, (i) => '[00:0$i.00]Ivory line $i\n').join();
    final transBody = List.generate(8, (i) => '[00:0$i.00]象牙塔翻译 $i\n').join();
    final client = MockClient((request) async {
      final url = request.url.toString();
      if (url.contains('music.163.com/api/search/get')) {
        return _json({
          'result': {
            'songs': [
              {
                'id': 99,
                'name': 'IVORY TOWER',
                'artists': [
                  {'name': 'SennaRin'},
                  {'name': '澤野弘之'},
                ],
                'duration': 213000,
              },
            ],
          },
        });
      }
      if (url.contains('music.163.com/api/song/lyric')) {
        return _json({
          'lrc': {'lyric': body},
          'tlyric': {'lyric': transBody},
        });
      }
      return http.Response('', 404);
    });
    final lookup = LumeLyricLookup(
      client: client,
      timeout: const Duration(seconds: 2),
    );
    const song = Song(
      id: 'z',
      title: 'IVORY TOWER',
      artist: 'SennaRin',
      album: '',
      duration: 213,
    );
    final bundle = await lookup.lyricsFor(song);
    expect(bundle, isNotNull);
    expect(bundle!.lrc, contains('Ivory line'));
    expect(bundle.tlyric, contains('象牙塔翻译'));
  });

  test('网易云/咪咕/酷狗落空时 QQ 歌词兜底并带回翻译', () async {
    final body = List.generate(8, (i) => '[00:0$i.00]QQ line $i\n').join();
    final transBody = List.generate(8, (i) => '[00:0$i.00]QQ 翻译 $i\n').join();
    final client = MockClient((request) async {
      final url = request.url.toString();
      if (url.contains('music.163.com/api/search/get')) {
        return _json({
          'result': {'songs': []},
        });
      }
      if (url.contains('app.c.nf.migu.cn')) {
        return _json({
          'songResultData': {'result': []},
        });
      }
      if (url.contains('krcs.kugou.com/search')) {
        return _json({'candidates': []});
      }
      if (url.contains('c.y.qq.com/soso/fcgi-bin/client_search_cp')) {
        return _json({
          'data': {
            'song': {
              'list': [
                {
                  'songmid': 'ABC123',
                  'songname': 'IVORY TOWER',
                  'singer': [
                    {'name': 'SennaRin'},
                  ],
                  'interval': 213,
                },
              ],
            },
          },
        });
      }
      if (url.contains('c.y.qq.com/lyric/fcgi-bin/fcg_query_lyric_new.fcg')) {
        return _json({'lyric': body, 'trans': transBody});
      }
      if (url.contains('lrclib.net/api/search')) {
        return _json([]);
      }
      return http.Response('', 404);
    });
    final lookup = LumeLyricLookup(
      client: client,
      timeout: const Duration(seconds: 2),
    );
    const song = Song(
      id: 'q',
      title: 'IVORY TOWER',
      artist: 'SennaRin',
      album: '',
      duration: 213,
    );
    final bundle = await lookup.lyricsFor(song);
    expect(bundle, isNotNull);
    expect(bundle!.lrc, contains('QQ line'));
    expect(bundle.tlyric, contains('QQ 翻译'));
  });

  test('聚合源没有 lx 元数据时也会走歌词兜底', () {
    const imported = Song(
      id: 'share_qq_name',
      title: 'NAME',
      artist: '綴',
      album: '',
      duration: 209,
      source: 'lume:agg',
    );
    const discovered = Song(
      id: 'name',
      title: 'NAME',
      artist: '綴',
      album: '',
      duration: 209,
      source: 'lume:netease-discover',
    );
    const plain = Song(
      id: 'wy-1',
      title: 'NAME',
      artist: '綴',
      album: '',
      duration: 209,
      source: 'wy',
    );
    const legacyLume = Song(
      id: 'old',
      title: 'NAME',
      artist: '綴',
      album: '',
      duration: 209,
      source: 'wy',
      lx: {'lumeRuleId': 'netease'},
    );
    expect(LumeLyricLookup.appliesTo(imported), isTrue);
    expect(LumeLyricLookup.appliesTo(discovered), isTrue);
    expect(LumeLyricLookup.appliesTo(plain), isFalse);
    expect(LumeLyricLookup.appliesTo(legacyLume), isTrue);
  });

  test('已解析到网易云曲目 id 时按 id 取词，不混用同名其他版本', () async {
    final requested = <String>[];
    final exactBody =
        '[00:27.38]原谅我这一首\n'
        '[00:30.68]不为谁而作的歌\n'
        '${List.generate(8, (i) => '[00:3$i.00]原版歌词行 $i\n').join()}';
    final exactTrans = List.generate(8, (i) => '[00:3$i.00]原版翻译行 $i\n').join();
    final wrongBody = '[00:00.00]错误版本\n' * 30;
    final client = MockClient((request) async {
      final url = request.url.toString();
      requested.add(url);
      if (url.contains('music.163.com/api/song/lyric')) {
        final id = request.url.queryParameters['id'];
        if (id == '40147552') {
          return _json({
            'lrc': {'lyric': exactBody},
            'tlyric': {'lyric': exactTrans},
          });
        }
        return _json({
          'lrc': {'lyric': wrongBody},
          'tlyric': {'lyric': ''},
        });
      }
      if (url.contains('music.163.com/api/search/get')) {
        return _json({
          'result': {
            'songs': [
              {
                'id': 1468115100,
                'name': '不为谁而作的歌',
                'artists': [
                  {'name': '林俊杰'},
                ],
                'duration': 265800,
              },
            ],
          },
        });
      }
      return http.Response('', 404);
    });
    final lookup = LumeLyricLookup(
      client: client,
      timeout: const Duration(seconds: 2),
    );
    const song = Song(
      id: 'lume-daily-1',
      title: '不为谁而作的歌',
      artist: '林俊杰',
      album: '',
      duration: 265,
      source: 'lume:agg',
      lx: {'lumeRuleId': 'netease-discover', 'lumeTrackId': '40147552'},
    );
    final bundle = await lookup.lyricsFor(song);
    expect(bundle, isNotNull);
    expect(bundle!.lrc, contains('原谅我这一首'));
    expect(bundle.lrc, contains('原版歌词行'));
    expect(bundle.lrc, isNot(contains('错误版本')));
    expect(bundle.tlyric, contains('原版翻译行'));
    expect(
      requested.any(
        (u) => u.contains('music.163.com/api/song/lyric?id=40147552'),
      ),
      isTrue,
    );
  });

  test('已解析到 QQ 歌曲 mid 时按 mid 取词并带回翻译', () async {
    final requested = <String>[];
    final exactBody = List.generate(
      10,
      (i) => '[00:0$i.00]QQ 原版歌词行 $i\n',
    ).join();
    final exactTrans = List.generate(
      10,
      (i) => '[00:0$i.00]QQ 原版翻译行 $i\n',
    ).join();
    final client = MockClient((request) async {
      final url = request.url.toString();
      requested.add(url);
      if (url.contains('fcg_query_lyric_new.fcg')) {
        final mid = request.url.queryParameters['songmid'];
        if (mid == '003Bc5wI1B038f') {
          return _json({'lyric': exactBody, 'trans': exactTrans});
        }
        return _json({'lyric': '[00:00.00]错误版本\n' * 30, 'trans': ''});
      }
      if (url.contains('music.163.com/api/search/get')) {
        return _json({
          'result': {
            'songs': [
              {
                'id': 1468115100,
                'name': '不为谁而作的歌',
                'artists': [
                  {'name': '林俊杰'},
                ],
                'duration': 265800,
              },
            ],
          },
        });
      }
      if (url.contains('music.163.com/api/song/lyric')) {
        return _json({
          'lrc': {'lyric': '[00:00.00]网易错误版本\n' * 30},
          'tlyric': {'lyric': ''},
        });
      }
      if (url.contains('lrclib.net/api/search')) {
        return _json([]);
      }
      return http.Response('', 404);
    });
    final lookup = LumeLyricLookup(
      client: client,
      timeout: const Duration(seconds: 2),
    );
    const song = Song(
      id: 'lume-daily-2',
      title: '不为谁而作的歌',
      artist: '林俊杰',
      album: '',
      duration: 265,
      source: 'lume:agg',
      lx: {'lumeRuleId': 'qq', 'lumeTrackId': '003Bc5wI1B038f'},
    );
    final bundle = await lookup.lyricsFor(song);
    expect(bundle, isNotNull);
    expect(bundle!.lrc, contains('QQ 原版歌词行'));
    expect(bundle.lrc, isNot(contains('错误版本')));
    expect(bundle.tlyric, contains('QQ 原版翻译行'));
    expect(
      requested.any(
        (u) =>
            u.contains('fcg_query_lyric_new.fcg') &&
            u.contains('songmid=003Bc5wI1B038f'),
      ),
      isTrue,
    );
  });
}
