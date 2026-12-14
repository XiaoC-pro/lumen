import 'dart:convert';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:mintmusic/features/lume_sources/application/lume_source_providers.dart';
import 'package:mintmusic/features/lume_sources/data/lume_artist_catalog.dart';
import 'package:mintmusic/features/lume_sources/presentation/lume_artist_page.dart';

http.Client _neteaseLikeClient() {
  return MockClient((request) async {
    final path = request.url.path;
    if (path.contains('/api/search/get')) {
      return http.Response(
        jsonEncode({
          'code': 200,
          'result': {
            'artists': [
              {
                'id': 6452,
                'name': '周杰伦',
                'picUrl': 'https://p1.music.126.net/x.jpg',
                'albumSize': 46,
                'musicSize': 591,
              },
            ],
          },
        }),
        200,
        headers: {'content-type': 'application/json; charset=utf-8'},
      );
    }
    if (path.contains('/api/artist/top/song')) {
      return http.Response(
        jsonEncode({
          'code': 200,
          'songs': [
            for (var i = 0; i < 12; i++)
              {
                'id': 1000 + i,
                'name': '歌名$i',
                'ar': [
                  {'name': '周杰伦'},
                ],
                'al': {'name': '专辑', 'picUrl': 'https://p2.music.126.net/y.jpg'},
                'dt': 200000,
                'pop': 100,
              },
          ],
        }),
        200,
        headers: {'content-type': 'application/json; charset=utf-8'},
      );
    }
    return http.Response('{}', 404);
  });
}

Future<String> _render(WidgetTester tester) async {
  final errors = <String>[];
  final prev = FlutterError.onError;
  FlutterError.onError = (details) {
    errors.add(details.exceptionAsString());
    prev?.call(details);
  };
  try {
    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          lumeArtistCatalogProvider.overrideWithValue(
            LumeArtistCatalog(client: _neteaseLikeClient()),
          ),
        ],
        child: const MaterialApp(home: LumeArtistPage(artist: '周杰伦')),
      ),
    );
    for (var i = 0; i < 6; i++) {
      await tester.pump(const Duration(milliseconds: 300));
    }
    final texts = tester
        .widgetList<Text>(find.byType(Text))
        .map((t) => t.data ?? '')
        .where((t) => t.isNotEmpty)
        .toList();
    final spinners = find.byType(CircularProgressIndicator).evaluate().length;
    final tiles = find.byType(InkWell).evaluate().length;
    return 'texts=${texts.take(8).toList()} spinners=$spinners inkwells=$tiles errors=$errors';
  } finally {
    FlutterError.onError = prev;
  }
}

void main() {
  testWidgets('artist page renders netease data', (tester) async {
    tester.view.physicalSize = const Size(1080, 2200);
    tester.view.devicePixelRatio = 2.6;
    addTearDown(tester.view.reset);
    stdout.writeln(await _render(tester));
  });
}
