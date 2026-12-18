import 'dart:io';

import 'package:path_provider/path_provider.dart';

/// 旧版本写死的下载目录：Android 11+ 分区存储下普通应用没有权限直接创建
/// `/storage/emulated/0/Music/MintMusic`，会抛 PathAccessException。
const String legacyDownloadDir = '/storage/emulated/0/Music/MintMusic';

/// 默认下载目录：Android 用应用专属外部目录（免存储权限、可被系统扫描），
/// iOS/桌面用应用文档目录；取不到时退回系统临时目录。
Future<String> defaultDownloadDir() async {
  try {
    if (Platform.isAndroid) {
      final external = await getExternalStorageDirectory();
      if (external != null) {
        return '${external.path}${Platform.pathSeparator}Music';
      }
    }
    final documents = await getApplicationDocumentsDirectory();
    return '${documents.path}${Platform.pathSeparator}Music';
  } catch (_) {
    return '${Directory.systemTemp.path}${Platform.pathSeparator}lume_music';
  }
}
