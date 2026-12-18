// 源规则联网冒烟（纯 Dart）：
//   dart run tool/lume_rules_smoke.dart
//
// 验证两条内置「免费公开 API」规则真的能搜到歌、真的能拿到可播放直链：
//  * Radio Browser —— 全球公开电台，直播流直链；
//  * iTunes 试听 —— 苹果官方 30 秒试听片段。
import 'dart:io';

import 'package:mintmusic/features/lume_sources/data/lume_source_engine.dart';
import 'package:mintmusic/features/lume_sources/domain/lume_source_rule.dart';

int _pass = 0;
int _fail = 0;

void check(String label, bool ok, [Object? detail]) {
  if (ok) {
    _pass++;
    stdout.writeln('  ✓ $label');
  } else {
    _fail++;
    stdout.writeln('  ✗ $label${detail == null ? '' : ' → $detail'}');
  }
}

LumeSourceRule? load(String name) {
  for (final path in [
    'assets/lume_sources/$name',
    'docs/lume-sources/rules/$name',
  ]) {
    final file = File(path);
    if (file.existsSync()) return LumeSourceRule.tryParse(file.readAsStringSync());
  }
  return null;
}

Future<void> main() async {
  stdout.writeln('Lume 源规则 · 联网冒烟');
  final engine = LumeSourceEngine();

  final radio = load('radio-browser.json');
  check('radio-browser.json 解析', radio != null);
  if (radio != null) {
    final tracks = await engine.search(radio, 'jazz', limit: 5);
    check('电台搜到结果', tracks.isNotEmpty, '${tracks.length} 条');
    if (tracks.isNotEmpty) {
      check('电台有标题', tracks.first.title.trim().isNotEmpty);
      final url = await engine.resolvePlayUrl(radio, tracks.first);
      check('电台直链可解析', url != null && url.startsWith('http'), url);
      stdout.writeln('      ${tracks.first.title} → $url');
    }
  }

  final itunes = load('itunes-preview.json');
  check('itunes-preview.json 解析', itunes != null);
  if (itunes != null) {
    final tracks = await engine.search(itunes, 'jay chou', limit: 5);
    check('试听搜到结果', tracks.isNotEmpty, '${tracks.length} 条');
    if (tracks.isNotEmpty) {
      check('试听有时长（秒）', tracks.first.durationSeconds > 10, tracks.first.durationSeconds);
      final url = await engine.resolvePlayUrl(itunes, tracks.first);
      check('试听直链可解析', url != null && url.startsWith('http'), url);
      stdout.writeln(
        '      ${tracks.first.title} - ${tracks.first.artist} '
        '(${tracks.first.durationSeconds}s) → $url',
      );
    }
  }

  // 目录索引本身也要能被 app 的 LumeSourceCatalog 解析：这里只做结构自检。
  final index = File('docs/lume-sources/lume-sources.json');
  if (index.existsSync()) {
    final raw = index.readAsStringSync();
    check('索引含 sources 字段', raw.contains('"sources"'));
    check(
      '索引里的相对路径规则都在',
      load('radio-browser.json') != null && load('itunes-preview.json') != null,
    );
  }

  stdout.writeln('\n结果：$_pass 通过，$_fail 失败');
  exitCode = _fail == 0 ? 0 : 1;
  exit(exitCode);
}
