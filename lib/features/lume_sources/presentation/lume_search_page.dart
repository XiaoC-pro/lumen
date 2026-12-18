import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../../core/constants/app_routes.dart';
import '../../../core/theme/theme.dart';
import '../../../features/player/domain/models/song.dart';
import '../application/lume_aggregator.dart';
import '../application/lume_source_providers.dart';
import 'widgets/lume_mini_player_bar.dart';
import 'widgets/lume_song_tile.dart';

/// 搜索页：顶部输入框，下面是「歌手」入口 + 单曲列表。
///
/// 单曲列表跨源去重后只显示歌名和歌手，不显示源；播放时自动挑最快的源。
class LumeSearchPage extends ConsumerStatefulWidget {
  const LumeSearchPage({super.key});

  @override
  ConsumerState<LumeSearchPage> createState() => _LumeSearchPageState();
}

class _LumeSearchPageState extends ConsumerState<LumeSearchPage> {
  static const List<String> _hotWords = [
    '周杰伦',
    '林俊杰',
    '邓紫棋',
    '陈奕迅',
    'Taylor Swift',
    '米津玄师',
  ];

  final TextEditingController _controller = TextEditingController();
  final FocusNode _focusNode = FocusNode();
  Timer? _debounce;
  String _query = '';
  bool _loading = false;
  String? _error;
  List<Song> _songs = const [];
  List<LumeArtistHit> _artists = const [];

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      _focusNode.requestFocus();
    });
  }

  @override
  void dispose() {
    _debounce?.cancel();
    _controller.dispose();
    _focusNode.dispose();
    super.dispose();
  }

  void _onChanged(String value) {
    _debounce?.cancel();
    final trimmed = value.trim();
    if (trimmed.isEmpty) {
      setState(() {
        _query = '';
        _songs = const [];
        _artists = const [];
        _loading = false;
        _error = null;
      });
      return;
    }
    _debounce = Timer(const Duration(milliseconds: 420), () {
      _search(trimmed);
    });
  }

  Future<void> _search(String query) async {
    if (query == _query && _songs.isNotEmpty) return;
    setState(() {
      _query = query;
      _loading = true;
      _error = null;
    });
    try {
      final aggregator = await ref.read(lumeAggregatorProvider.future);
      final songs = await aggregator.search(query);
      if (!mounted || _query != query) return;
      setState(() {
        _songs = songs;
        _artists = aggregator.artistsFrom(songs);
        _loading = false;
      });
      // 搜索结果先出来，封面/歌手头像随后补齐（只用于展示，不阻塞播放）。
      unawaited(() async {
        var enriched = songs;
        try {
          enriched = await aggregator.fillCovers(songs);
        } catch (_) {}
        if (mounted && _query == query && !identical(enriched, songs)) {
          setState(() {
            _songs = enriched;
            _artists = aggregator.artistsFrom(enriched);
          });
        }
        final current = _artists;
        if (current.isEmpty) return;
        List<LumeArtistHit> withAvatars = current;
        try {
          withAvatars = await aggregator.fillArtistCovers(current);
        } catch (_) {}
        if (!mounted || _query != query) return;
        setState(() => _artists = withAvatars);
      }());
    } catch (error) {
      if (!mounted) return;
      setState(() {
        _error = '$error';
        _loading = false;
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    final colors = ref.watch(themeColorsProvider);
    return Scaffold(
      backgroundColor: Colors.transparent,
      bottomNavigationBar: const LumeMiniPlayerBar(),
      appBar: AppBar(
        backgroundColor: Colors.transparent,
        surfaceTintColor: Colors.transparent,
        elevation: 0,
        leading: IconButton(
          icon: Icon(Icons.arrow_back_ios_new_rounded,
              size: 18, color: colors.textPrimary),
          onPressed: () => Navigator.of(context).maybePop(),
        ),
        titleSpacing: 0,
        title: Container(
          height: 40,
          padding: const EdgeInsets.symmetric(horizontal: 12),
          decoration: BoxDecoration(
            color: colors.surfaceVariant,
            borderRadius: BorderRadius.circular(AppRadius.full),
          ),
          child: Row(
            children: [
              Icon(Icons.search_rounded, size: 18, color: colors.textHint),
              const SizedBox(width: 8),
              Expanded(
                child: TextField(
                  controller: _controller,
                  focusNode: _focusNode,
                  textInputAction: TextInputAction.search,
                  onChanged: _onChanged,
                  onSubmitted: (value) {
                    final trimmed = value.trim();
                    if (trimmed.isNotEmpty) _search(trimmed);
                  },
                  style: TextStyle(fontSize: 14, color: colors.textPrimary),
                  decoration: InputDecoration(
                    isDense: true,
                    border: InputBorder.none,
                    hintText: '搜索歌曲、歌手',
                    hintStyle:
                        TextStyle(fontSize: 14, color: colors.textHint),
                  ),
                ),
              ),
              if (_controller.text.isNotEmpty)
                GestureDetector(
                  onTap: () {
                    _controller.clear();
                    _onChanged('');
                  },
                  child: Icon(Icons.cancel_rounded,
                      size: 16, color: colors.textHint),
                ),
            ],
          ),
        ),
        actions: [
          TextButton(
            onPressed: () {
              final trimmed = _controller.text.trim();
              if (trimmed.isNotEmpty) _search(trimmed);
            },
            child: Text(
              '搜索',
              style: TextStyle(color: colors.primary, fontSize: 14),
            ),
          ),
        ],
      ),
      body: _buildBody(colors),
    );
  }

  Widget _buildBody(ThemeColors colors) {
    if (_query.isEmpty && !_loading) {
      return _buildHotWords(colors);
    }
    if (_loading && _songs.isEmpty) {
      return const Center(child: CircularProgressIndicator());
    }
    if (_error != null) {
      return Padding(
        padding: const EdgeInsets.all(24),
        child: Text(
          '搜索失败：$_error',
          style: TextStyle(color: colors.textSecondary),
        ),
      );
    }
    if (_songs.isEmpty) {
      return Padding(
        padding: const EdgeInsets.all(24),
        child: Text(
          '没有找到「$_query」相关的歌。\n换个关键词，或稍后重试（有些源会限流）。',
          style: TextStyle(color: colors.textSecondary, height: 1.6),
        ),
      );
    }
    return ListView.builder(
      padding: const EdgeInsets.only(bottom: 120),
      itemCount: _songs.length + (_artists.isEmpty ? 0 : 1),
      itemBuilder: (context, index) {
        if (_artists.isNotEmpty && index == 0) {
          return _buildArtists(colors);
        }
        final songIndex = _artists.isEmpty ? index : index - 1;
        final song = _songs[songIndex];
        return LumeSongTile(
          song: song,
          onTap: () => playLumeList(ref, _songs, startIndex: songIndex),
        );
      },
    );
  }

  Widget _buildHotWords(ThemeColors colors) {
    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 8, 16, 0),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            '大家都在搜',
            style: TextStyle(
              fontSize: 15,
              fontWeight: FontWeight.w600,
              color: colors.textPrimary,
            ),
          ),
          const SizedBox(height: 12),
          Wrap(
            spacing: 10,
            runSpacing: 10,
            children: [
              for (final word in _hotWords)
                GestureDetector(
                  onTap: () {
                    _controller.text = word;
                    _search(word);
                  },
                  child: Container(
                    padding: const EdgeInsets.symmetric(
                        horizontal: 14, vertical: 7),
                    decoration: BoxDecoration(
                      color: colors.surfaceVariant,
                      borderRadius: BorderRadius.circular(AppRadius.full),
                    ),
                    child: Text(
                      word,
                      style:
                          TextStyle(fontSize: 13, color: colors.textSecondary),
                    ),
                  ),
                ),
            ],
          ),
        ],
      ),
    );
  }

  Widget _buildArtists(ThemeColors colors) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(16, 12, 16, 8),
          child: Text(
            '歌手',
            style: TextStyle(
              fontSize: 15,
              fontWeight: FontWeight.w700,
              color: colors.textPrimary,
            ),
          ),
        ),
        SizedBox(
          height: 96,
          child: ListView.separated(
            scrollDirection: Axis.horizontal,
            padding: const EdgeInsets.symmetric(horizontal: 16),
            itemCount: _artists.length,
            separatorBuilder: (_, __) => const SizedBox(width: 16),
            itemBuilder: (context, index) {
              final artist = _artists[index];
              return GestureDetector(
                onTap: () => context.push(
                  '${AppRoutes.lumeArtist}/${Uri.encodeComponent(artist.name)}',
                ),
                child: SizedBox(
                  width: 62,
                  child: Column(
                    children: [
                      ClipOval(
                        child: LumeCover(
                          url: artist.cover,
                          size: 58,
                          radius: 29,
                        ),
                      ),
                      const SizedBox(height: 6),
                      Text(
                        artist.name,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        textAlign: TextAlign.center,
                        style: TextStyle(
                          fontSize: 12,
                          color: colors.textSecondary,
                        ),
                      ),
                    ],
                  ),
                ),
              );
            },
          ),
        ),
        Divider(height: 20, color: colors.divider.withValues(alpha: 0.4)),
        Padding(
          padding: const EdgeInsets.fromLTRB(16, 0, 16, 4),
          child: Text(
            '单曲',
            style: TextStyle(
              fontSize: 15,
              fontWeight: FontWeight.w700,
              color: colors.textPrimary,
            ),
          ),
        ),
      ],
    );
  }
}
