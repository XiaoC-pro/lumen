import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:mintmusic/features/lume_sources/data/lume_artist_catalog.dart';

void main() {
  test('probe artist profile/songs for 周杰伦 and Jay Chou', () async {
    final catalog = LumeArtistCatalog();
    for (final name in ['周杰伦', 'Jay Chou']) {
      final sw = Stopwatch()..start();
      try {
        final p = await catalog.profile(name);
        stdout.writeln('$name profile=${p == null ? "null" : "${p.name}/${p.neteaseId}/${p.songCount}/${p.albumCount}/${p.cover}"} (${sw.elapsedMilliseconds}ms)');
        final songs = await catalog.songs(
          name,
          profile: p,
        );
        stdout.writeln('$name songs=${songs.length} first=${songs.isEmpty ? "-" : songs.first.title}/${songs.first.artist}/${songs.first.duration}/${songs.first.coverUrl}');
      } catch (e) {
        stdout.writeln('$name ERROR $e (${sw.elapsedMilliseconds}ms)');
      }
    }
  }, timeout: const Timeout(Duration(seconds: 90)));
}
