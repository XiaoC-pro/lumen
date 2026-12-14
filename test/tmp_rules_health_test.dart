import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:mintmusic/features/lume_sources/data/lume_source_engine.dart';
import 'package:mintmusic/features/lume_sources/domain/lume_source_rule.dart';

void main() {
  test('health check every bundled rule', () async {
    final dir = Directory('assets/lume_sources');
    if (!dir.existsSync()) {
      stdout.writeln('no assets dir at ${dir.absolute.path}');
      return;
    }
    final engine = LumeSourceEngine();
    final files = dir
        .listSync()
        .whereType<File>()
        .where((f) => f.path.endsWith('.json'))
        .toList()
      ..sort((a, b) => a.path.compareTo(b.path));
    for (final file in files) {
      final raw = file.readAsStringSync();
      final rule = LumeSourceRule.tryParse(raw);
      if (rule == null) {
        stdout.writeln('[skip] ${file.path.split(Platform.pathSeparator).last}');
        continue;
      }
      final sw = Stopwatch()..start();
      String searchInfo;
      LumeTrack? first;
      try {
        final tracks = await engine.search(rule, '告白气球');
        first = tracks.isEmpty ? null : tracks.first;
        searchInfo = 'hits=${tracks.length}';
      } catch (e) {
        searchInfo = 'search-error=${e.runtimeType}';
      }
      var playInfo = '-';
      if (!rule.metadataOnly && first != null) {
        try {
          final url = await engine.resolvePlayUrl(rule, first);
          playInfo = url == null ? 'play=null' : 'play=ok(${url.length})';
        } catch (e) {
          playInfo = 'play-error=${e.runtimeType}';
        }
      }
      stdout.writeln(
        '${rule.id.padRight(20)} meta=${rule.metadataOnly ? 1 : 0} '
        '$searchInfo $playInfo ${sw.elapsedMilliseconds}ms '
        'first=${first?.title ?? '-'}/${first?.artist ?? '-'}',
      );
    }
  }, timeout: const Timeout(Duration(minutes: 6)));

  test('json decodes', () {
    expect(jsonDecode('{}'), isA<Map>());
  });
}
