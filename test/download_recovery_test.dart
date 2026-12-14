import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:mintmusic/features/download/data/download_repository.dart';
import 'package:mintmusic/features/download/domain/models/download_task.dart';
import 'package:mintmusic/features/player/domain/models/song.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test('上次进程死在下载中：重启加载后变为暂停并写回磁盘，不自动重下', () async {
    final dir = await Directory.systemTemp.createTemp('lume_dl_recovery_');
    addTearDown(() async {
      if (await dir.exists()) await dir.delete(recursive: true);
    });

    final task = DownloadTask(
      id: 'crashed-task',
      song: Song.fromJson(const {
        'id': 't1',
        'title': '三人游',
        'artist': '方大同',
        'source': 'lume:agg',
      }),
      url: 'https://example.com/a.mp3',
      quality: '128k',
      filePath: '${dir.path}/a.mp3',
      status: DownloadStatus.downloading,
      createdAt: 1,
    );
    SharedPreferences.setMockInitialValues({
      'download_tasks': jsonEncode([task.toJson()]),
    });

    final repo = DownloadRepository();
    await repo.init(downloadDir: dir.path, wifiOnly: false);

    expect(repo.tasks.length, 1);
    expect(repo.tasks.single.status, DownloadStatus.paused);

    final prefs = await SharedPreferences.getInstance();
    final saved = jsonDecode(prefs.getString('download_tasks')!) as List;
    expect(saved.single['status'], 'paused');
  });
}
