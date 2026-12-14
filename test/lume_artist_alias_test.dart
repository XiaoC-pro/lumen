import 'package:flutter_test/flutter_test.dart';
import 'package:mintmusic/features/lume_sources/data/lume_artist_alias.dart';

void main() {
  test('cn/en alias collapses to one name', () {
    expect(LumeArtistAliases.canonical('周杰伦'), '周杰伦');
    expect(LumeArtistAliases.canonical('Jay Chou'), '周杰伦');
    expect(LumeArtistAliases.canonical('jay chou'), '周杰伦');
    expect(LumeArtistAliases.canonical('JAY CHOU'), '周杰伦');
    expect(LumeArtistAliases.canonical('周杰伦 (Jay Chou)'), '周杰伦');
    expect(LumeArtistAliases.sameArtist('周杰伦', 'Jay Chou'), isTrue);
    // 国外歌手保持英文名
    expect(LumeArtistAliases.canonical('Taylor Swift'), 'Taylor Swift');
    expect(LumeArtistAliases.sameArtist('Taylor Swift', '周杰伦'), isFalse);
    final variants = LumeArtistAliases.variants('Jay Chou');
    expect(variants.first, '周杰伦');
    expect(variants, contains('jay chou'));
    // 没有别名的名字原样返回，变体只有自己
    expect(LumeArtistAliases.variants('Taylor Swift'), ['Taylor Swift']);
  });
}
