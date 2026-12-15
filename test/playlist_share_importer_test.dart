import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:mintmusic/features/library/utils/playlist_share_importer.dart';

http.Response _json(Object body, {int status = 200}) {
  return http.Response.bytes(
    utf8.encode(jsonEncode(body)),
    status,
    headers: {'content-type': 'application/json; charset=utf-8'},
  );
}

void main() {
  group('PlaylistShareImporter.parseShareLink', () {
    test('解析网易云常见歌单链接', () {
      final links = [
        'https://music.163.com/playlist?id=24381616',
        'https://music.163.com/#/playlist?id=24381616',
        'https://y.music.163.com/m/playlist?id=24381616&userid=1',
      ];
      for (final link in links) {
        final parsed = PlaylistShareImporter.parseShareLink(link);
        expect(parsed.platform, SharedPlaylistPlatform.netease);
        expect(parsed.playlistId, '24381616');
      }
    });

    test('解析 QQ 音乐歌单链接（网页版/分享版/带文案）', () {
      final links = [
        'https://y.qq.com/n/ryqq/playlist/7927599544',
        'https://i.y.qq.com/n2/m/share/details/taoge.html?id=7927599544',
        '分享歌单「blog」 https://y.qq.com/n/ryqq/playlist/7927599544 快来听',
      ];
      for (final link in links) {
        final parsed = PlaylistShareImporter.parseShareLink(link);
        expect(parsed.platform, SharedPlaylistPlatform.qq);
        expect(parsed.playlistId, '7927599544');
      }
    });

    test('不支持的链接抛出清晰异常', () {
      expect(
        () => PlaylistShareImporter.parseShareLink('https://example.com/playlist?id=1'),
        throwsA(isA<PlaylistShareImportException>()),
      );
      expect(
        () => PlaylistShareImporter.parseShareLink('随便写点没有链接的字'),
        throwsA(isA<PlaylistShareImportException>()),
      );
    });
  });

  group('PlaylistShareImporter NetEase', () {
    test('补全 trackIds 详情并转成可播放的 lume:agg 歌曲', () async {
      final requests = <String>[];
      final client = MockClient((request) async {
        requests.add(request.url.toString());
        if (request.url.path.endsWith('/playlist/detail')) {
          return _json({
            'code': 200,
            'playlist': {
              'name': '我的测试歌单',
              'description': '测试描述',
              'coverImgUrl': 'http://p1.music.126.net/cover.jpg',
              'trackCount': 2,
              'trackIds': [
                {'id': 1001},
                {'id': 1002},
              ],
              'tracks': [
                {
                  'id': 1001,
                  'name': '第一首',
                  'ar': [
                    {'name': '歌手甲'},
                    {'name': '歌手乙'},
                  ],
                  'al': {
                    'name': '专辑一',
                    'picUrl': 'http://p1.music.126.net/one.jpg',
                  },
                  'dt': 215400,
                },
              ],
            },
          });
        }
        if (request.url.path.endsWith('/song/detail')) {
          expect(request.url.queryParameters['c'], contains('1002'));
          return _json({
            'songs': [
              {
                'id': 1002,
                'name': '第二首',
                'ar': [
                  {'name': '歌手丙'},
                ],
                'al': {
                  'name': '专辑二',
                  'picUrl': 'https://p1.music.126.net/two.jpg',
                },
                'dt': 180000,
              },
            ],
          });
        }
        return _json({'code': 404}, status: 404);
      });

      final playlist = await PlaylistShareImporter.fetchNetEasePlaylist(
        '24381616',
        client: client,
      );
      expect(playlist.name, '我的测试歌单');
      expect(playlist.coverUrl, 'https://p1.music.126.net/cover.jpg');
      expect(playlist.songs.length, 2);
      expect(playlist.songs[0].title, '第一首');
      expect(playlist.songs[0].artist, '歌手甲 / 歌手乙');
      expect(playlist.songs[0].durationSeconds, 215);
      expect(playlist.songs[0].coverUrl, 'https://p1.music.126.net/one.jpg');
      expect(playlist.songs[1].title, '第二首');
      expect(playlist.songs[1].durationSeconds, 180);
      final maps = playlist.toSongMaps();
      expect(maps[0]['source'], 'lume:agg');
      expect(maps[0]['id'], 'share_netease_1001');
      expect(maps[1]['coverUrl'], 'https://p1.music.126.net/two.jpg');
    });

    test('短链跟随重定向到歌单链接', () async {
      final client = MockClient((request) async {
        if (request.url.host == '163cn.tv') {
          return http.Response(
            '',
            302,
            headers: {
              'location': 'https://music.163.com/playlist?id=24381616',
            },
          );
        }
        if (request.url.path.endsWith('/playlist/detail')) {
          return _json({
            'code': 200,
            'playlist': {
              'name': '短链歌单',
              'trackIds': [
                {'id': 2001},
              ],
              'tracks': [
                {
                  'id': 2001,
                  'name': '短链歌曲',
                  'ar': [
                    {'name': '歌手'},
                  ],
                  'al': {'name': '专辑', 'picUrl': 'https://example.com/a.jpg'},
                  'dt': 200000,
                },
              ],
            },
          });
        }
        return _json({'code': 404}, status: 404);
      });

      final playlist = await PlaylistShareImporter.importFromShareText(
        'https://163cn.tv/abcdef',
        client: client,
      );
      expect(playlist.name, '短链歌单');
      expect(playlist.songs.single.title, '短链歌曲');
      expect(playlist.platform, SharedPlaylistPlatform.netease);
    });
  });

  group('PlaylistShareImporter QQ', () {
    test('解析 QQ 歌单响应并转换歌曲字段', () async {
      final client = MockClient((request) async {
        expect(request.url.queryParameters['disstid'], '7927599544');
        return _json({
          'code': 0,
          'subcode': 0,
          'cdlist': [
            {
              'dissname': 'QQ 测试歌单',
              'logo': 'http://qpic.y.qq.com/logo/300?n=1',
              'desc': 'QQ 描述',
              'songlist': [
                {
                  'songmid': '000XeLXA3X8CTH',
                  'songname': '后来',
                  'singer': [
                    {'name': '刘若英'},
                  ],
                  'albumname': '我等你',
                  'albummid': '0017zqT34WuQwa',
                  'interval': 341,
                },
                {
                  'songmid': '002ABC',
                  'songname': '第二首',
                  'singer': [
                    {'name': '歌手一'},
                    {'name': '歌手二'},
                  ],
                  'albumname': '专辑二',
                  'interval': 200,
                },
              ],
            },
          ],
        });
      });

      final playlist = await PlaylistShareImporter.fetchQQPlaylist(
        '7927599544',
        client: client,
      );
      expect(playlist.name, 'QQ 测试歌单');
      expect(playlist.description, 'QQ 描述');
      expect(playlist.coverUrl, 'https://qpic.y.qq.com/logo/300?n=1');
      expect(playlist.songs.length, 2);
      expect(playlist.songs[0].title, '后来');
      expect(playlist.songs[0].artist, '刘若英');
      expect(playlist.songs[0].durationSeconds, 341);
      expect(
        playlist.songs[0].coverUrl,
        'https://y.qq.com/music/photo_new/T002R300x300M000'
        '0017zqT34WuQwa.jpg?max_age=2592000',
      );
      expect(playlist.songs[1].artist, '歌手一 / 歌手二');
      final maps = playlist.toSongMaps();
      expect(maps[0]['source'], 'lume:agg');
      expect(maps[0]['id'], 'share_qq_000XeLXA3X8CTH');
      expect(maps[0]['title'], '后来');
      expect(maps[0]['duration'], 341);
    });

    test('私密歌单返回清晰错误', () async {
      final client = MockClient((request) async {
        return _json({
          'code': 0,
          'subcode': 4000,
          'msg': 'check privacy error!',
        });
      });
      expect(
        () => PlaylistShareImporter.fetchQQPlaylist('1', client: client),
        throwsA(isA<PlaylistShareImportException>()),
      );
    });
  });
}
