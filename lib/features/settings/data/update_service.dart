import 'dart:io';

import 'package:dio/dio.dart';
import 'package:flutter/services.dart';
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';

import '../../../core/constants/app_constants.dart';
import '../domain/models/update_info.dart';

/// 搴旂敤鍐呮洿鏂板け璐ワ紙涓嬭浇銆侀暅鍍忓洖閫€銆佹枃浠舵牎楠岋級銆?
class UpdateDownloadException implements Exception {
  const UpdateDownloadException(this.message);

  final String message;

  @override
  String toString() => message;
}

/// Android 鏇存柊瀹夎妗ユ帴銆?
///
/// 瀵瑰簲 MainActivity.kt 鐨?`com.mintmusic/update` MethodChannel銆?
class UpdateInstaller {
  UpdateInstaller._();

  static const MethodChannel _channel = MethodChannel('com.mintmusic/update');

  /// 褰撳墠璁惧涓?ABI锛岀敤浜庡湪澶氫釜鍒嗗寘涓€夋嫨姝ｇ‘鐨?APK銆?
  static Future<String> primaryAbi() async {
    if (!Platform.isAndroid) return '';
    try {
      return await _channel.invokeMethod<String>('getPrimaryAbi') ?? '';
    } catch (_) {
      return '';
    }
  }

  /// Android 8+ 鏄惁鍏佽褰撳墠搴旂敤瀹夎鏈煡鏉ユ簮 APK銆?
  static Future<bool> canInstallUnknownApps() async {
    if (!Platform.isAndroid) return false;
    try {
      return await _channel.invokeMethod<bool>('canInstallUnknownApps') ??
          false;
    } catch (_) {
      return false;
    }
  }

  /// 鎵撳紑銆屽畨瑁呮湭鐭ュ簲鐢ㄣ€嶇郴缁熻缃〉銆?
  static Future<bool> openInstallPermissionSettings() async {
    if (!Platform.isAndroid) return false;
    try {
      return await _channel.invokeMethod<bool>(
            'openInstallPermissionSettings',
          ) ??
          false;
    } catch (_) {
      return false;
    }
  }

  /// 鐢?FileProvider + ACTION_VIEW 鎷夎捣绯荤粺瀹夎鍣ㄣ€?
  static Future<bool> installApk(String path) async {
    if (!Platform.isAndroid) return false;
    try {
      return await _channel.invokeMethod<bool>('installApk', {'path': path}) ??
          false;
    } catch (_) {
      return false;
    }
  }
}

/// 妫€鏌ュ簲鐢ㄦ洿鏂帮細閫氳繃 GitHub Releases API 鑾峰彇鏈€鏂扮増鏈紝骞舵敮鎸佸簲鐢ㄥ唴涓嬭浇 APK銆?
class UpdateService {
  UpdateService({Dio? dio}) : _dio = dio ?? _createDio();

  /// 椤圭洰 GitHub 浠撳簱锛坮eleases 椤甸潰鍦板潃涓庣増鏈鏌?API 鍏辩敤锛夈€?
  static const String repo = 'XiaoC-pro/lume';

  static const String releasesPageUrl =
      'https://github.com/XiaoC-pro/lume/releases';

  /// GitHub 鏈€鏂扮増鏈?API锛堟棤闇€閴存潈锛岃繑鍥炴渶鏂版寮?release锛夈€?
  static const String _latestReleasePath = '/repos/$repo/releases/latest';

  /// API 涔熷姞涓€鏉?gh-proxy 鍏滃簳锛岄伩鍏?api.github.com 鍦ㄥ浗鍐呬笉鍙揪銆?
  static const List<String> _apiBases = <String>[
    'https://api.github.com',
    'https://gh-proxy.com/https://api.github.com',
  ];

  /// APK 涓嬭浇闀滃儚銆傛寜椤哄簭灏濊瘯锛屾渶鍚庡洖閫€ GitHub 鐩磋繛銆?
  static const List<String> _apkMirrorPrefixes = <String>[
    'https://v4.gh-proxy.org/',
    'https://gh-proxy.com/',
    'https://ghfast.top/',
  ];

  static const String _updateDirName = 'mintmusic_update';

  final Dio _dio;

  static Dio _createDio() {
    return Dio(
      BaseOptions(
        connectTimeout: AppConstants.connectTimeout,
        receiveTimeout: AppConstants.receiveTimeout,
        // GitHub API 瑕佹眰 User-Agent锛沘pp 鍏ㄥ眬 HttpOverrides 浼氬幓鎺?UA锛?
        // 杩欓噷鏄惧紡甯︿笂銆?
        headers: {
          'User-Agent': 'Lumen/${AppConstants.appVersion}',
          'Accept': 'application/vnd.github+json',
        },
      ),
    );
  }

  /// 澶ф枃浠朵笅杞戒笉鑳芥部鐢ㄦ鏌ユ洿鏂版帴鍙ｇ殑 30 绉掓帴鏀惰秴鏃躲€?
  static Dio _createDownloadDio() {
    return Dio(
      BaseOptions(
        connectTimeout: AppConstants.connectTimeout,
        receiveTimeout: const Duration(minutes: 5),
        headers: {'User-Agent': 'Lumen/${AppConstants.appVersion}'},
        followRedirects: true,
        maxRedirects: 5,
      ),
    );
  }

  /// 鎷夊彇鏈€鏂?release銆傛墍鏈?API 鍦板潃鍧囧け璐ユ垨瑙ｆ瀽澶辫触鏃惰繑鍥?null銆?
  Future<UpdateInfo?> fetchLatestRelease() async {
    Map<dynamic, dynamic>? data;
    for (final base in _apiBases) {
      try {
        final response = await _dio.get<dynamic>('$base$_latestReleasePath');
        if (response.statusCode == 200 && response.data is Map) {
          data = response.data as Map<dynamic, dynamic>;
          break;
        }
      } catch (_) {
        // 闈欓粯灏濊瘯涓嬩竴鏉?API 鍦板潃銆?
      }
    }
    if (data == null) return null;

    final abi = await UpdateInstaller.primaryAbi();
    return _parseRelease(data, abi);
  }

  UpdateInfo? _parseRelease(Map<dynamic, dynamic> data, String abi) {
    final tag = data['tag_name']?.toString();
    final name = data['name']?.toString();
    if (tag == null || tag.isEmpty) return null;

    final htmlUrl = data['html_url']?.toString() ?? releasesPageUrl;

    final isIos = Platform.isIOS;
    final assetExt = isIos ? '.ipa' : '.apk';
    final installAssets = <Map<dynamic, dynamic>>[];
    final assets = data['assets'];
    if (assets is List) {
      for (final asset in assets) {
        if (asset is Map &&
            asset['name']?.toString().toLowerCase().endsWith(assetExt) ==
                true) {
          installAssets.add(asset);
        }
      }
    }

    final chosenAsset = isIos
        ? (installAssets.isEmpty ? null : installAssets.first)
        : _pickApkAsset(installAssets, abi);
    final installUrl = chosenAsset?['browser_download_url']?.toString();

    return UpdateInfo(
      version: tag,
      name: name ?? tag,
      notes: data['body']?.toString(),
      htmlUrl: htmlUrl,
      apkUrl: installUrl,
      apkName: chosenAsset?['name']?.toString(),
      apkSize: _parseSize(chosenAsset?['size']),
    );
  }

  /// 浼樺厛 ABI 鍖归厤鍖咃紝鍏舵 universal 鍖咃紝鏈€鍚庢墠鍙栫涓€涓?APK銆?
  static Map<dynamic, dynamic>? _pickApkAsset(
    List<Map<dynamic, dynamic>> assets,
    String abi,
  ) {
    if (assets.isEmpty) return null;
    final abiLower = abi.toLowerCase();
    Map<dynamic, dynamic>? byAbi;
    Map<dynamic, dynamic>? universal;

    for (final asset in assets) {
      final fileName = asset['name']?.toString().toLowerCase() ?? '';
      if (abiLower.isNotEmpty && fileName.contains(abiLower)) {
        byAbi ??= asset;
      }
      if (fileName.contains('universal')) {
        universal ??= asset;
      }
    }
    return byAbi ?? universal ?? assets.first;
  }

  static int? _parseSize(dynamic value) {
    if (value is num) return value.toInt();
    return int.tryParse(value?.toString() ?? '');
  }

  /// 闀滃儚浼樺厛涓嬭浇 APK锛屽け璐ュ悗渚濇灏濊瘯鍏朵粬闀滃儚鍜?GitHub 鐩磋繛銆?
  ///
  /// 杩斿洖涓嬭浇鍚庣殑鏈湴鏂囦欢璺緞銆傝繘搴﹀洖璋冧腑 total 涓?-1 琛ㄧず鏈嶅姟绔湭缁欏嚭闀垮害銆?
  static Future<String> downloadApk(
    UpdateInfo info, {
    required void Function(int received, int total) onProgress,
    CancelToken? cancelToken,
  }) async {
    final apkUrl = info.apkUrl;
    if (apkUrl == null || apkUrl.isEmpty) {
      throw const UpdateDownloadException('褰撳墠鐗堟湰娌℃湁 APK 闄勪欢锛岃鏀圭敤娴忚鍣ㄤ笅杞姐€?);
    }

    final tempDir = await getTemporaryDirectory();
    final updateDir = Directory(p.join(tempDir.path, _updateDirName));
    await updateDir.create(recursive: true);

    var fileName = info.apkName ?? Uri.parse(apkUrl).pathSegments.last;
    if (fileName.isEmpty) fileName = 'mintmusic-update.apk';
    if (!fileName.toLowerCase().endsWith('.apk')) fileName = '$fileName.apk';
    final savePath = p.join(updateDir.path, _safeFileName(fileName));

    Object? lastError;
    for (final url in _apkDownloadUrls(apkUrl)) {
      try {
        await _downloadOnce(
          url,
          savePath,
          onProgress: onProgress,
          cancelToken: cancelToken,
        );
        await _validateApk(File(savePath), info.apkSize);
        return savePath;
      } on DioException catch (e) {
        if (cancelToken?.isCancelled ?? false) rethrow;
        lastError = e.error ?? e.message;
      } catch (e) {
        if (cancelToken?.isCancelled ?? false) rethrow;
        lastError = e;
      }
      await _deleteIfExists(savePath);
    }

    throw UpdateDownloadException('涓嬭浇 APK 澶辫触锛?lastError');
  }

  static List<String> _apkDownloadUrls(String original) {
    final urls = <String>[];
    final seen = <String>{};
    for (final prefix in _apkMirrorPrefixes) {
      final url = '$prefix$original';
      if (seen.add(url)) urls.add(url);
    }
    if (seen.add(original)) urls.add(original);
    return urls;
  }

  static Future<void> _downloadOnce(
    String url,
    String savePath, {
    required void Function(int received, int total) onProgress,
    CancelToken? cancelToken,
  }) async {
    await _deleteIfExists(savePath);
    await _createDownloadDio().download(
      url,
      savePath,
      cancelToken: cancelToken,
      onReceiveProgress: (received, total) {
        onProgress(received, total > 0 ? total : -1);
      },
    );
  }

  /// 浠ｇ悊鏈夋椂浼氱敤 200 杩斿洖 HTML 閿欒椤碉紝杩欓噷鏍￠獙 APK 鐨?ZIP 澶翠笌鏂囦欢澶у皬銆?
  static Future<void> _validateApk(File file, int? expectedSize) async {
    if (!await file.exists()) {
      throw const UpdateDownloadException('涓嬭浇鏂囦欢涓嶅瓨鍦ㄣ€?);
    }
    final size = await file.length();
    if (size <= 0) {
      throw const UpdateDownloadException('涓嬭浇鏂囦欢涓虹┖銆?);
    }
    if (expectedSize != null &&
        expectedSize > 0 &&
        (size - expectedSize).abs() > expectedSize * 0.02) {
      throw UpdateDownloadException('涓嬭浇鏂囦欢澶у皬寮傚父锛?size / $expectedSize 瀛楄妭锛夈€?);
    }

    final handle = file.openSync();
    try {
      final header = handle.readSync(4);
      if (header.length < 4 || header[0] != 0x50 || header[1] != 0x4b) {
        throw const UpdateDownloadException('涓嬭浇鍐呭涓嶆槸鏈夋晥 APK銆?);
      }
    } finally {
      handle.closeSync();
    }
  }

  static String _safeFileName(String name) {
    final cleaned = name.replaceAll(RegExp(r'[\\/:*?"<>|]'), '_');
    return cleaned.isEmpty ? 'mintmusic-update.apk' : cleaned;
  }

  static Future<void> _deleteIfExists(String path) async {
    final file = File(path);
    if (!await file.exists()) return;
    try {
      await file.delete();
    } catch (_) {
      // 鍒犻櫎澶辫触涓嶅奖鍝嶄笅涓€娆¤鐩栦笅杞姐€?
    }
  }

  /// 鍒ゆ柇杩滅鐗堟湰鏄惁姣斿綋鍓嶇増鏈洿鏂帮紙閫愭鏁板瓧姣旇緝锛屽弬鑰?CeruMusic 瀹炵幇锛夈€?
  static bool isNewerVersion(String remoteVersion, String currentVersion) {
    List<int> parseVersion(String version) {
      return version
          .replaceFirst(RegExp('^v'), '')
          .split('.')
          .map((item) => int.tryParse(item) ?? 0)
          .toList();
    }

    final remote = parseVersion(remoteVersion);
    final current = parseVersion(currentVersion);

    for (
      int i = 0;
      i < (remote.length > current.length ? remote.length : current.length);
      i++
    ) {
      final r = i < remote.length ? remote[i] : 0;
      final c = i < current.length ? current[i] : 0;
      if (r > c) return true;
      if (r < c) return false;
    }
    return false;
  }
}
