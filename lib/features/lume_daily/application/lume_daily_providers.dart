import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../player/domain/models/song.dart';
import '../data/lume_account_store.dart';
import '../data/lume_daily_api.dart';

/// 两个音乐平台的登录态。仅用于「Lumen 推荐」。
class LumeAccountsNotifier extends StateNotifier<LumeAccountState> {
  LumeAccountsNotifier() : super(const LumeAccountState()) {
    _initialize();
  }

  Future<void> _initialize() async {
    final loaded = await LumeAccountStore.load();
    if (!mounted) return;
    state = loaded;
  }

  Future<void> saveSession(
    LumeMusicProvider provider,
    Map<String, String> cookies,
  ) async {
    if (!LumeAccountStore.isUsable(provider, cookies)) return;
    final session = LumeAccountStore.buildSession(provider, cookies);
    state = provider == LumeMusicProvider.qq
        ? state.copyWith(qq: session, loaded: true)
        : state.copyWith(netease: session, loaded: true);
    await LumeAccountStore.save(state);
  }

  /// 退出登录：同时清掉应用内 WebView 会话与持久化记录。
  Future<void> logout(LumeMusicProvider provider) async {
    await LumeAccountStore.clearProviderCookies(provider);
    _removeSession(provider);
    await LumeAccountStore.save(state);
  }

  /// 检测到会话失效后移除记录，避免继续展示过期的「Lumen 推荐」。
  Future<void> expire(LumeMusicProvider provider) async {
    if (state.of(provider) == null) return;
    _removeSession(provider);
    await LumeAccountStore.save(state);
    await LumeAccountStore.clearProviderCookies(provider);
  }

  void _removeSession(LumeMusicProvider provider) {
    state = provider == LumeMusicProvider.qq
        ? state.copyWith(clearQq: true, loaded: true)
        : state.copyWith(clearNetease: true, loaded: true);
  }
}

final lumeAccountsProvider =
    StateNotifierProvider<LumeAccountsNotifier, LumeAccountState>(
  (ref) => LumeAccountsNotifier(),
);

/// 「发现」页只观察登录态，不主动请求每日推荐。
final lumeHasAccountsProvider = Provider<bool>((ref) {
  return ref.watch(lumeAccountsProvider).hasAny;
});

class LumeDailyStatus {
  const LumeDailyStatus({
    required this.provider,
    required this.ok,
    required this.count,
    this.message,
  });

  final LumeMusicProvider provider;
  final bool ok;
  final int count;
  final String? message;
}

class LumeDailyResult {
  const LumeDailyResult({
    required this.songs,
    required this.statuses,
    required this.fetchedAt,
  });

  final List<Song> songs;
  final List<LumeDailyStatus> statuses;
  final DateTime fetchedAt;

  static final empty = LumeDailyResult(
    songs: const [],
    statuses: const [],
    fetchedAt: DateTime.fromMillisecondsSinceEpoch(0),
  );

  List<LumeMusicProvider> platformsFor(Song song) =>
      lumeDailyPlatformsOf(song);
}

/// 拉取当前已登录平台的个人每日推荐并合并去重。
final lumeDailyProvider = FutureProvider.autoDispose<LumeDailyResult>((ref) async {
  final accounts = ref.watch(lumeAccountsProvider);
  final providers = accounts.activeProviders;
  if (providers.isEmpty) return LumeDailyResult.empty;
  final accountsNotifier = ref.read(lumeAccountsProvider.notifier);
  final api = LumeDailyApi();

  final results = await Future.wait([
    for (final provider in providers)
      () async {
        final session = accounts.of(provider);
        if (session == null) {
          return (
            provider: provider,
            tracks: const <LumeDailyTrack>[],
            error: '未登录',
            expired: true,
          );
        }
        try {
          final tracks = await api.fetch(provider, session.cookies);
          return (
            provider: provider,
            tracks: tracks,
            error: null as String?,
            expired: false,
          );
        } catch (error) {
          return (
            provider: provider,
            tracks: const <LumeDailyTrack>[],
            error: error is LumeDailyApiException
                ? error.message
                : '获取今日推荐失败',
            expired: error is LumeDailyApiException && error.authExpired,
          );
        }
      }(),
  ]);

  final allTracks = <LumeDailyTrack>[];
  final statuses = <LumeDailyStatus>[];
  for (final item in results) {
    allTracks.addAll(item.tracks);
    statuses.add(
      LumeDailyStatus(
        provider: item.provider,
        ok: item.error == null,
        count: item.tracks.length,
        message: item.error,
      ),
    );
    if (item.expired) {
      Future.microtask(() => accountsNotifier.expire(item.provider));
    }
  }

  return LumeDailyResult(
    songs: mergeLumeDailyTracks(allTracks),
    statuses: statuses,
    fetchedAt: DateTime.now(),
  );
});

/// 平台标识列表（保持 QQ 音乐在前）。
List<LumeMusicProvider> lumeDailyPlatformsOf(Song song) {
  final raw = song.lx?['lumeDailyPlatforms'];
  if (raw is! List) return const [];
  final result = <LumeMusicProvider>[];
  for (final value in raw) {
    final provider = LumeMusicProviderX.fromKey(value?.toString());
    if (provider != null && !result.contains(provider)) {
      result.add(provider);
    }
  }
  return result;
}

/// 跨平台合并：先按 ISRC（若平台提供），再按规范化歌名 + 歌手匹配。
List<Song> mergeLumeDailyTracks(List<LumeDailyTrack> tracks) {
  final entries = <_MergedDailyEntry>[];
  final byIsrc = <String, _MergedDailyEntry>{};

  for (final track in tracks) {
    final normalizedTitle = _normalizeText(track.title);
    final normalizedArtists = _normalizeArtists(track.artists);
    final isrc = _normalizeIsrc(track.isrc);
    _MergedDailyEntry? match;
    if (isrc != null && isrc.isNotEmpty) {
      match = byIsrc[isrc];
    }
    if (match == null && normalizedTitle.isNotEmpty) {
      for (final entry in entries) {
        if (entry.normalizedTitle != normalizedTitle) continue;
        if (_artistsMatch(entry.normalizedArtists, normalizedArtists)) {
          match = entry;
          break;
        }
      }
    }

    if (match == null) {
      match = _MergedDailyEntry(
        normalizedTitle: normalizedTitle,
        normalizedArtists: normalizedArtists,
        isrc: isrc == null || isrc.isEmpty ? null : isrc,
      )..tracks.add(track);
      entries.add(match);
    } else {
      match.tracks.add(track);
      if ((match.isrc == null || match.isrc!.isEmpty) &&
          isrc != null &&
          isrc.isNotEmpty) {
        match.isrc = isrc;
      }
    }
    if (isrc != null && isrc.isNotEmpty) {
      byIsrc[isrc] = match;
    }
  }

  final songs = <Song>[];
  for (final entry in entries) {
    final platforms = <LumeMusicProvider>[];
    final ids = <String, String>{};
    for (final track in entry.tracks) {
      if (!platforms.contains(track.provider)) platforms.add(track.provider);
      ids.putIfAbsent(track.provider.key, () => track.platformId);
    }
    if (platforms.isEmpty) continue;
    // QQ 音乐优先作为主记录，其次网易云音乐。
    platforms.sort((a, b) => a.index.compareTo(b.index));
    final primary = entry.tracks.firstWhere(
      (track) => track.provider == platforms.first,
    );
    final duration = entry.tracks.firstWhere(
      (track) => track.duration > 0,
      orElse: () => primary,
    ).duration;
    final cover = entry.tracks.firstWhere(
      (track) => track.coverUrl != null && track.coverUrl!.isNotEmpty,
      orElse: () => primary,
    ).coverUrl;
    final album = entry.tracks.firstWhere(
      (track) => track.album.isNotEmpty,
      orElse: () => primary,
    ).album;

    songs.add(
      Song(
        id: 'lume_daily_${platforms.first.key}_${ids[platforms.first.key]}',
        title: primary.title,
        artist: primary.artist,
        album: album,
        duration: duration,
        coverUrl: cover,
        source: 'lume:agg',
        lx: {
          'lumeDaily': true,
          'lumeDailyPlatforms': platforms.map((p) => p.key).toList(),
          'lumeDailyIds': ids,
          if (entry.isrc != null) 'lumeDailyIsrc': entry.isrc,
        },
      ),
    );
  }
  return songs;
}

class _MergedDailyEntry {
  _MergedDailyEntry({
    required this.normalizedTitle,
    required this.normalizedArtists,
    required this.isrc,
  });

  final String normalizedTitle;
  final Set<String> normalizedArtists;
  String? isrc;
  final List<LumeDailyTrack> tracks = [];
}

bool _artistsMatch(Set<String> a, Set<String> b) {
  if (a.isEmpty || b.isEmpty) return true;
  for (final name in a) {
    if (b.contains(name)) return true;
    // 同一歌手的名字在其中一个平台带组合后缀时，也允许匹配。
    for (final other in b) {
      if (name.length >= 2 &&
          other.length >= 2 &&
          (name.contains(other) || other.contains(name))) {
        return true;
      }
    }
  }
  return false;
}

String? _normalizeIsrc(String? raw) {
  if (raw == null) return null;
  final normalized = raw.toUpperCase().replaceAll(RegExp(r'[^A-Z0-9]'), '');
  return normalized.isEmpty ? null : normalized;
}

Set<String> _normalizeArtists(List<String> artists) {
  final result = <String>{};
  final splitter = RegExp(
    r'\s*(?:/|、|&|,|，|;|；|\bfeat\.?\s*|\bft\.?\s*)\s*',
    caseSensitive: false,
  );
  for (final artist in artists) {
    for (final part in artist.split(splitter)) {
      final normalized = _normalizeText(part);
      if (normalized.isNotEmpty) result.add(normalized);
    }
  }
  return result;
}

String _normalizeText(String input) {
  final buffer = StringBuffer();
  for (final rune in input.runes) {
    if (rune >= 0xFF01 && rune <= 0xFF5E) {
      // 全角 ASCII → 半角。
      buffer.writeCharCode(rune - 0xFEE0);
    } else if (rune == 0x3000) {
      buffer.write(' ');
    } else {
      buffer.writeCharCode(rune);
    }
  }
  return buffer
      .toString()
      .toLowerCase()
      .replaceAll(
        RegExp(
          r'[\s\-_·•.,，。!！?？:：;；\x27\x22“”‘’()（）\[\]【】《》<>/\\|~～]',
        ),
        '',
      );
}
