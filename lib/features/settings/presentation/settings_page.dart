import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:file_picker/file_picker.dart';
import 'package:go_router/go_router.dart';
import 'package:path_provider/path_provider.dart';
import 'package:share_plus/share_plus.dart';
import 'package:url_launcher/url_launcher.dart';
import '../../../core/constants/app_constants.dart';
import '../../../core/constants/app_routes.dart';
import '../../../core/l10n/app_locale.dart';
import '../../../core/l10n/l10n.dart';
import '../../../core/platform/directory_opener.dart';
import '../../../core/services/audio_service_init.dart';
import '../../../core/theme/app_spacing.dart';
import '../../../core/theme/theme_provider.dart';
import '../../../core/utils/responsive_layout.dart';
import '../application/settings_providers.dart';
import '../application/plugin_providers.dart';
import '../application/update_providers.dart';
import '../../download/data/download_directory.dart';
import '../data/settings_service.dart';
import '../data/update_service.dart';
import 'update_dialog.dart';
import '../../player/application/dynamic_island_lyric_controller.dart';
import '../../player/application/dynamic_island_lyric_sync.dart';
import '../../player/domain/models/dynamic_island_lyric_settings.dart';
import '../../player/presentation/widgets/amll_lyric_player.dart';
import '../../library/application/backup_providers.dart';
import '../../library/application/playlist_providers.dart';
import '../../library/application/recently_played_providers.dart';
import '../../lume_daily/presentation/lume_account_login_page.dart';
import '../../../shared/widgets/coda_glass.dart';

void _persistBool(
  BuildContext context,
  StateProvider<bool> provider,
  bool value,
  Future<void> Function(SettingsService svc) saveFn,
) {
  final container = ProviderScope.containerOf(context);
  container.read(provider.notifier).state = value;
  unawaited(_doPersist(container, saveFn));
}

/// 闊虫晥瀛愬紑鍏筹紙鍧囪　鍣?浣庨煶澧炲己/鐜粫/骞宠　锛変笓鐢細
/// 鍘熺敓渚ф瘡涓晥鏋滈兘瑕佹眰 `master && enabled`锛圡ainActivity.kt applyEffects锛夛紝
/// 鑰屾€诲紑鍏?闊虫晥澧炲己"榛樿鍏抽棴涓旇棌鍦ㄥ彟涓€缁勮缃噷锛屽巻鍙蹭笂鐢ㄦ埛鍙紑瀛愬紑鍏?
/// 浼氬鑷存晥鏋滈潤榛樻棤鏁堛€傝繖閲屽湪瀛愬紑鍏虫墦寮€鏃惰嚜鍔ㄨ仈鍔ㄦ墦寮€鎬诲紑鍏炽€?
void _persistEffectBool(
  BuildContext context,
  StateProvider<bool> provider,
  bool value,
  Future<void> Function(SettingsService svc) saveFn,
) {
  _persistBool(context, provider, value, saveFn);
  if (value) {
    final container = ProviderScope.containerOf(context);
    if (!container.read(audioEffectEnabledProvider)) {
      container.read(audioEffectEnabledProvider.notifier).state = true;
      unawaited(
        _doPersist(container, (s) => s.setAudioEffectEnabled(true)),
      );
    }
  }
}

void _persistString(
  BuildContext context,
  StateProvider<String> provider,
  String value,
  Future<void> Function(SettingsService svc) saveFn,
) {
  final container = ProviderScope.containerOf(context);
  container.read(provider.notifier).state = value;
  unawaited(_doPersist(container, saveFn));
}

void _persistDouble(
  BuildContext context,
  StateProvider<double> provider,
  double value,
  Future<void> Function(SettingsService svc) saveFn,
) {
  final container = ProviderScope.containerOf(context);
  container.read(provider.notifier).state = value;
  unawaited(_doPersist(container, saveFn));
}

void _persistInt(
  BuildContext context,
  StateProvider<int> provider,
  int value,
  Future<void> Function(SettingsService svc) saveFn,
) {
  final container = ProviderScope.containerOf(context);
  container.read(provider.notifier).state = value;
  unawaited(_doPersist(container, saveFn));
}

Future<void> _doPersist(
  ProviderContainer container,
  Future<void> Function(SettingsService svc) saveFn,
) async {
  try {
    final svc = await container.read(settingsServiceProvider.future);
    await saveFn(svc);
  } catch (_) {}
}

/// AudD 璇嗗埆鍏滃簳閰嶇疆寮圭獥锛氬惎鐢ㄥ紑鍏?+ API token锛堢┖ = 鍏紑璇曠敤 token锛夈€?
Future<void> _showAuddTokenDialog(BuildContext context) async {
  final container = ProviderScope.containerOf(context);
  final tokenCtrl = TextEditingController(
    text: container.read(auddTokenProvider),
  );
  var enabled = container.read(auddFallbackProvider);
  await showCodaGlassDialog<void>(
    context: context,
    builder: (ctx) => StatefulBuilder(
      builder: (ctx, setDialogState) => AlertDialog(
        backgroundColor: Colors.transparent,
        elevation: 0,
        title: const Text('AudD 璇嗗埆鍏滃簳'),
        content: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            SwitchListTile(
              contentPadding: EdgeInsets.zero,
              title: const Text('鍚敤 AudD 鍏滃簳'),
              subtitle: const Text('鎻掍欢璇嗗埆澶辫触鎴栨寚绾规ā鍧椾笉鍙敤鏃讹紝鎶婂綍闊崇墖娈典笂浼?AudD 璇嗗埆'),
              value: enabled,
              onChanged: (v) => setDialogState(() => enabled = v),
            ),
            const SizedBox(height: 8),
            TextField(
              controller: tokenCtrl,
              obscureText: true,
              decoration: const InputDecoration(
                labelText: 'API Token',
                hintText: '鐣欑┖浣跨敤鍏紑璇曠敤 token',
                border: OutlineInputBorder(),
              ),
            ),
          ],
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(ctx).pop(),
            child: const Text('鍙栨秷'),
          ),
          FilledButton(
            onPressed: () {
              final token = tokenCtrl.text.trim();
              _persistString(
                context,
                auddTokenProvider,
                token,
                (s) => s.setRecognizeAuddToken(token),
              );
              _persistBool(
                context,
                auddFallbackProvider,
                enabled,
                (s) => s.setRecognizeAuddFallback(enabled),
              );
              Navigator.of(ctx).pop();
            },
            child: const Text('淇濆瓨'),
          ),
        ],
      ),
    ),
  );
  tokenCtrl.dispose();
}

enum SettingsCategory {
  appearance,
  playback,
  musicSource,
  accountLogin,
  storage,
  about,
}

class SettingsPage extends ConsumerStatefulWidget {
  const SettingsPage({super.key});

  @override
  ConsumerState<SettingsPage> createState() => _SettingsPageState();
}

class _SettingsPageState extends ConsumerState<SettingsPage> {
  SettingsCategory _activeCategory = SettingsCategory.appearance;

  /// 姘村钩婊氬姩鎺у埗鍣細鐢ㄤ簬鐐瑰嚮鏍囩鏃跺皢閫変腑椤硅嚜鍔ㄥ眳涓?
  final ScrollController _tabScrollController = ScrollController();

  /// 姣忎釜鏍囩鎸夐挳鐨?GlobalKey锛岀敤浜庢祴閲忎綅缃?
  final List<GlobalKey> _tabKeys = List.generate(
    SettingsCategory.values.length,
    (_) => GlobalKey(),
  );

  static const _categoryConfig = {
    SettingsCategory.appearance: (icon: Icons.palette, label: '澶栬璁剧疆'),
    SettingsCategory.playback: (icon: Icons.play_circle, label: '鎾斁璁剧疆'),
    SettingsCategory.musicSource: (icon: Icons.music_note, label: '闊充箰婧?),
    SettingsCategory.accountLogin: (
      icon: Icons.account_circle_rounded,
      label: '璐﹀彿鐧诲綍',
    ),
    SettingsCategory.storage: (icon: Icons.storage, label: '瀛樺偍绠＄悊'),
    SettingsCategory.about: (icon: Icons.info, label: '鍏充簬'),
  };

  @override
  void dispose() {
    _tabScrollController.dispose();
    super.dispose();
  }

  /// 鐐瑰嚮鏍囩鍚庯紝灏嗛€変腑椤瑰钩婊戞粴鍔ㄥ埌鍙鍖哄煙涓ぎ
  void _scrollToActiveTab() {
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!_tabScrollController.hasClients) return;

      final index = SettingsCategory.values.indexOf(_activeCategory);
      if (index < 0 || index >= _tabKeys.length) return;

      final key = _tabKeys[index];
      final context = key.currentContext;
      if (context == null) return;

      // 鑾峰彇鏍囩鎸夐挳鐨勪綅缃俊鎭?
      final box = context.findRenderObject() as RenderBox?;
      if (box == null) return;

      final buttonCenter = box.localToGlobal(Offset(box.size.width / 2, 0)).dx;
      final viewportWidth = _tabScrollController.position.viewportDimension;
      final currentScroll = _tabScrollController.offset;

      // 璁＄畻闇€瑕佹粴鍔ㄧ殑璺濈锛屼娇鎸夐挳灞呬腑
      final targetOffset = currentScroll + buttonCenter - viewportWidth / 2;
      final clampedOffset = targetOffset.clamp(
        _tabScrollController.position.minScrollExtent,
        _tabScrollController.position.maxScrollExtent,
      );

      _tabScrollController.animateTo(
        clampedOffset,
        duration: const Duration(milliseconds: 300),
        curve: Curves.easeInOut,
      );
    });
  }

  @override
  Widget build(BuildContext context) {
    final colors = ref.watch(themeColorsProvider);
    return Scaffold(
      backgroundColor: colors.background,
      body: SafeArea(
        bottom: false,
        child: Column(
          children: [
            _buildHeader(colors),
            _buildCategoryTabs(colors),
            Expanded(child: _buildContent(colors)),
          ],
        ),
      ),
    );
  }

  Widget _buildHeader(ThemeColors colors) {
    final isTablet = ResponsiveLayout.isTablet(context);
    return Padding(
      padding: EdgeInsets.symmetric(
        horizontal: ResponsiveLayout.horizontalPadding(context),
        vertical: AppSpacing.md,
      ),
      child: Row(
        children: [
          Text(
            context.tr('璁剧疆'),
            style: TextStyle(
              fontSize: isTablet ? 26 : 22,
              fontWeight: FontWeight.bold,
              color: colors.textPrimary,
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildCategoryTabs(ThemeColors colors) {
    return SizedBox(
      height: 48,
      child: Stack(
        children: [
          // 鏍囩鍒楄〃锛堝彲妯悜婊氬姩锛?
          ListView(
            controller: _tabScrollController,
            scrollDirection: Axis.horizontal,
            padding: const EdgeInsets.symmetric(horizontal: AppSpacing.lg),
            children: SettingsCategory.values.asMap().entries.map((entry) {
              final index = entry.key;
              final cat = entry.value;
              final config = _categoryConfig[cat]!;
              final isActive = _activeCategory == cat;
              return Padding(
                key: _tabKeys[index],
                padding: const EdgeInsets.only(right: AppSpacing.sm),
                child: Material(
                  color: isActive ? colors.primary : Colors.transparent,
                  borderRadius: BorderRadius.circular(20),
                  child: InkWell(
                    borderRadius: BorderRadius.circular(20),
                    onTap: () {
                      setState(() {
                        _activeCategory = cat;
                      });
                      _scrollToActiveTab();
                    },
                    child: Container(
                      padding: const EdgeInsets.symmetric(
                        horizontal: 16,
                        vertical: 8,
                      ),
                      decoration: BoxDecoration(
                        borderRadius: BorderRadius.circular(20),
                        border: Border.all(
                          color: isActive ? colors.primary : colors.divider,
                        ),
                      ),
                      child: Row(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          Icon(
                            config.icon,
                            size: 16,
                            color: isActive
                                ? Colors.white
                                : colors.textSecondary,
                          ),
                          const SizedBox(width: 6),
                          Text(
                            context.tr(config.label),
                            style: TextStyle(
                              fontSize: 13,
                              fontWeight: isActive
                                  ? FontWeight.w600
                                  : FontWeight.normal,
                              color: isActive
                                  ? Colors.white
                                  : colors.textSecondary,
                            ),
                          ),
                        ],
                      ),
                    ),
                  ),
                ),
              );
            }).toList(),
          ),
        ],
      ),
    );
  }

  Widget _buildContent(ThemeColors colors) {
    // Only build the active category to avoid constructing all 6 categories
    // (and their heavy providers like plugins, directory scanning, etc.) on
    // first render, which causes a noticeable delay when navigating here.
    final child = _buildContentForCategory(_activeCategory);
    return SingleChildScrollView(
      padding: EdgeInsets.fromLTRB(
        ResponsiveLayout.horizontalPadding(context),
        AppSpacing.md,
        ResponsiveLayout.horizontalPadding(context),
        AppSpacing.xxxl,
      ),
      child: child,
    );
  }

  Widget _buildContentForCategory(SettingsCategory cat) {
    switch (cat) {
      case SettingsCategory.appearance:
        return const _AppearanceContent();
      case SettingsCategory.playback:
        return const _PlaybackContent();
      case SettingsCategory.musicSource:
        return const _MusicSourceContent();
      case SettingsCategory.accountLogin:
        return const LumeAccountLoginContent();
      case SettingsCategory.storage:
        return const _StorageContent();
      case SettingsCategory.about:
        return const _AboutContent();
    }
  }
}

class _SettingGroup extends StatelessWidget {
  final String title;
  final String? subtitle;
  final ThemeColors colors;
  final List<Widget> children;
  const _SettingGroup({
    required this.title,
    this.subtitle,
    required this.colors,
    required this.children,
  });
  @override
  Widget build(BuildContext context) {
    return Container(
      margin: const EdgeInsets.only(bottom: AppSpacing.lg),
      padding: const EdgeInsets.all(AppSpacing.lg),
      decoration: BoxDecoration(
        color: colors.surface,
        borderRadius: BorderRadius.circular(12),
        border: Border.all(color: colors.divider.withValues(alpha: 0.5)),
        boxShadow: [
          BoxShadow(
            color: Colors.black.withValues(alpha: 0.04),
            blurRadius: 8,
            offset: const Offset(0, 2),
          ),
        ],
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            context.tr(title),
            style: TextStyle(
              fontSize: 16,
              fontWeight: FontWeight.w600,
              color: colors.textPrimary,
            ),
          ),
          if (subtitle != null) ...[
            const SizedBox(height: 4),
            Text(
              context.tr(subtitle!),
              style: TextStyle(fontSize: 12, color: colors.textHint),
            ),
          ],
          const SizedBox(height: AppSpacing.md),
          ...children,
        ],
      ),
    );
  }
}

class _SettingRow extends StatelessWidget {
  final IconData icon;
  final String title;
  final String? subtitle;
  final Widget trailing;
  final ThemeColors colors;
  final VoidCallback? onTap;
  const _SettingRow({
    required this.icon,
    required this.title,
    this.subtitle,
    required this.trailing,
    required this.colors,
    this.onTap,
  });
  @override
  Widget build(BuildContext context) {
    return InkWell(
      borderRadius: BorderRadius.circular(8),
      onTap: onTap,
      child: Padding(
        padding: const EdgeInsets.symmetric(vertical: 10, horizontal: 4),
        child: Row(
          children: [
            Icon(icon, size: 20, color: colors.textSecondary),
            const SizedBox(width: 12),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    context.tr(title),
                    style: TextStyle(fontSize: 14, color: colors.textPrimary),
                  ),
                  if (subtitle != null)
                    Text(
                      context.tr(subtitle!),
                      style: TextStyle(fontSize: 12, color: colors.textHint),
                    ),
                ],
              ),
            ),
            trailing,
          ],
        ),
      ),
    );
  }
}

class _SettingDivider extends StatelessWidget {
  final ThemeColors colors;
  const _SettingDivider({required this.colors});
  @override
  Widget build(BuildContext context) => Divider(
    height: 1,
    indent: 32,
    color: colors.divider.withValues(alpha: 0.5),
  );
}

void _showBottomPicker(
  BuildContext context,
  ThemeColors colors,
  String title,
  List<String> options,
  String current,
  ValueChanged<String> onSelected, {
  String? emptyMessage,
}) {
  showCodaGlassSheet(
    context: context,
    isScrollControlled: true,
    shape: const RoundedRectangleBorder(
      borderRadius: BorderRadius.vertical(top: Radius.circular(16)),
    ),
    builder: (context) {
      final maxHeight = MediaQuery.of(context).size.height * 0.6;
      final emptyText = context.tr(emptyMessage ?? '鏆傛棤鍙€夐」');
      return SafeArea(
        child: ConstrainedBox(
          constraints: BoxConstraints(maxHeight: maxHeight),
          child: SingleChildScrollView(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                const SizedBox(height: AppSpacing.md),
                Container(
                  width: 40,
                  height: 4,
                  decoration: BoxDecoration(
                    color: colors.divider,
                    borderRadius: BorderRadius.circular(2),
                  ),
                ),
                const SizedBox(height: AppSpacing.md),
                Text(
                  context.tr(title),
                  style: TextStyle(
                    fontSize: 16,
                    fontWeight: FontWeight.w600,
                    color: colors.textPrimary,
                  ),
                ),
                const SizedBox(height: AppSpacing.sm),
                if (options.isEmpty)
                  Padding(
                    padding: const EdgeInsets.fromLTRB(
                      AppSpacing.lg,
                      AppSpacing.sm,
                      AppSpacing.lg,
                      AppSpacing.lg,
                    ),
                    child: Text(
                      emptyText,
                      style: TextStyle(fontSize: 14, color: colors.textHint),
                      textAlign: TextAlign.center,
                    ),
                  )
                else
                  ...options.map(
                    (o) => ListTile(
                      title: Text(
                        context.tr(o),
                        style: TextStyle(
                          fontSize: 15,
                          color: o == current
                              ? colors.primary
                              : colors.textPrimary,
                          fontWeight: o == current
                              ? FontWeight.w500
                              : FontWeight.normal,
                        ),
                      ),
                      trailing: o == current
                          ? Icon(Icons.check, size: 20, color: colors.primary)
                          : null,
                      onTap: () {
                        onSelected(o);
                        Navigator.pop(context);
                      },
                    ),
                  ),
                const SizedBox(height: AppSpacing.lg),
              ],
            ),
          ),
        ),
      );
    },
  );
}

Color _parseHexColor(String hex) {
  try {
    final code = hex.replaceFirst('#', '');
    return Color(int.parse('FF$code', radix: 16));
  } catch (_) {
    return const Color(0xFF73BCFC);
  }
}

/// 涓婚妯″紡瀵瑰簲鐨勬樉绀哄悕锛堥€夋嫨涓婚寮圭獥鐨勯€夐」鏂囨锛夈€?
String _themeModeLabel(ThemeMode mode) => switch (mode) {
  ThemeMode.dark => '娣辫壊涓婚',
  ThemeMode.system => '璺熼殢绯荤粺',
  ThemeMode.light => '娴呰壊涓婚',
};

/// 閫夋嫨涓婚寮圭獥鐨勯€夐」鏂囨瀵瑰簲鐨勪富棰樻ā寮忋€?
ThemeMode _themeModeFromLabel(String label) => switch (label) {
  '娣辫壊涓婚' => ThemeMode.dark,
  '璺熼殢绯荤粺' => ThemeMode.system,
  _ => ThemeMode.light,
};

/// 姝岃瘝璇█妯″紡鍊?follow / zh-CN / zh-TW)瀵瑰簲鐨勬樉绀哄悕銆?
String _lyricLocaleModeLabel(String mode) {
  switch (mode) {
    case 'zh-CN':
      return '绠€浣撲腑鏂?;
    case 'zh-TW':
      return '绻侀珨涓枃';
    default:
      return '璺熼殢鐣岄潰';
  }
}

// ==================== Appearance ====================

class _AppearanceContent extends ConsumerWidget {
  const _AppearanceContent();
  @override
  Widget build(BuildContext context, WidgetRef ref) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        // 棣栧睆鍒嗙粍鍚屾鏋勫缓锛屽叾浣欏垎缁勫欢鍚庝竴甯э細澶栬椤典粎銆岀伒鍔ㄥ矝姝岃瘝銆嶄竴缁勫氨鏈?
        // 澶氶」寮€鍏充笌婊戝潡锛屽叏閮ㄥ拰椤甸潰鍒囨崲鎸ゅ湪鍚屼竴甯т細鏄庢樉鎺夊抚銆?
        _SettingsSection(builder: _AppearanceSections.theme, deferred: false),
        _SettingsSection(builder: _AppearanceSections.dynamicIslandLyric),
        _SettingsSection(builder: _AppearanceSections.backgroundMode),
        _SettingsSection(builder: _AppearanceSections.performance),
      ],
    );
  }
}

typedef _SettingsSectionBuilder =
    Widget Function(BuildContext context, WidgetRef ref, ThemeColors colors);

/// 璁剧疆椤甸噷鐨勪竴涓垎缁勬Ы浣嶃€?
///
/// 姣忎釜鍒嗙粍鍗曠嫭鏋勫缓锛堢嫭绔?[Consumer]锛夛細淇敼鏌愪釜寮€鍏冲彧閲嶅缓璇ュ垎缁勶紝
/// 鑰屼笉鏄暣椤碉紙澶栬椤甸噷銆屽熀纭€澶栬銆嶆湁 4 琛屽紑鍏炽€併€岀伒鍔ㄥ矝姝岃瘝銆嶆湁澶氫釜婊戝潡锛夈€?
/// [deferred] 鐨勫垎缁勪細鍦ㄤ笅涓€甯ф墠鏋勫缓锛屾妸闀块〉闈㈢殑棣栧抚鏋勫缓鎷嗘垚涓ゅ抚锛?
/// 閬垮厤杩涘叆璁剧疆椤电殑閭ｄ竴甯ц秴鏃舵帀甯с€?
class _SettingsSection extends StatefulWidget {
  const _SettingsSection({required this.builder, this.deferred = true});

  final _SettingsSectionBuilder builder;

  /// true锛氶甯у厛鍗犱綅锛屼笅涓€甯у啀鏋勫缓鐪熷疄鍐呭锛堢敤浜庨灞忎箣澶栫殑鍒嗙粍锛夈€?
  final bool deferred;

  @override
  State<_SettingsSection> createState() => _SettingsSectionState();
}

class _SettingsSectionState extends State<_SettingsSection> {
  late bool _ready = !widget.deferred;

  @override
  void initState() {
    super.initState();
    if (_ready) return;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) setState(() => _ready = true);
    });
  }

  @override
  Widget build(BuildContext context) {
    if (!_ready) return const SizedBox.shrink();
    return RepaintBoundary(
      child: Consumer(
        builder: (context, ref, _) =>
            widget.builder(context, ref, ref.watch(themeColorsProvider)),
      ),
    );
  }
}

/// 澶栬璁剧疆鐨勫悇涓垎缁勶紙闈欐€佹柟娉曪細鐢?[_SettingsSection] 鍗曠嫭璋冨害鏋勫缓锛夈€?
abstract final class _AppearanceSections {
  static Widget theme(BuildContext context, WidgetRef ref, ThemeColors colors) {
    final themeMode = ref.watch(themeModeProvider);
    final platformBrightness = ref.watch(platformBrightnessProvider);
    final themeName = _themeModeLabel(themeMode);
    // 璺熼殢绯荤粺鏃舵妸瀹為檯鐢熸晥鐨勪寒/鏆楁樉绀哄嚭鏉ワ紙CeruMusic 閲屽彧閫氳繃寮€鍏崇姸鎬侀棿鎺ヤ綋鐜帮級
    final themeSubtitle = themeMode == ThemeMode.system
        ? '璺熼殢绯荤粺锛屽綋鍓嶄负${isThemeModeLight(themeMode, platformBrightness) ? '娴呰壊' : '娣辫壊'}'
        : '閫夋嫨搴旂敤鐨勪富棰橀鑹?;
    final appLocale = ref.watch(appLocaleProvider);
    final lyricLocaleMode = ref.watch(lyricLocaleModeProvider);
    final primaryHex = ref.watch(themePrimaryColorProvider);
    final presetColors = [
      ('#EC4949', 'Coda 绾?),
      ('#1DB954', 'Spotify 缁?),
      ('#6366F1', '闈涜摑'),
      ('#3B82F6', '澶╄摑'),
      ('#EC4899', '绮夌孩'),
      ('#F59E0B', '鐞ョ弨'),
      ('#EF4444', '绾㈣壊'),
      ('#8B5CF6', '绱壊'),
      ('#14B8A6', '闈掔豢'),
      ('#F97316', '姗欒壊'),
      ('#06B6D4', '钃濈豢'),
    ];
    return _SettingGroup(
      title: '鍩虹澶栬',
      subtitle: '涓婚鍜屽瑙傞厤缃?,
      colors: colors,
      children: [
        _SettingRow(
          icon: Icons.palette,
          title: '搴旂敤涓婚',
          subtitle: themeSubtitle,
          trailing: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              Text(
                context.tr(themeName),
                style: TextStyle(fontSize: 13, color: colors.textHint),
              ),
              const SizedBox(width: 4),
              Icon(Icons.chevron_right, size: 18, color: colors.textHint),
            ],
          ),
          colors: colors,
          onTap: () => _showBottomPicker(
            context,
            colors,
            '閫夋嫨涓婚',
            const ['娴呰壊涓婚', '娣辫壊涓婚', '璺熼殢绯荤粺'],
            themeName,
            (v) {
              final container = ProviderScope.containerOf(context);
              final mode = _themeModeFromLabel(v);
              container.read(themeModeProvider.notifier).state = mode;
              unawaited(
                _doPersist(
                  container,
                  (s) => s.setThemeMode(themeModeToPref(mode)),
                ),
              );
            },
          ),
        ),
        _SettingDivider(colors: colors),
        _SettingRow(
          icon: Icons.color_lens,
          title: '涓婚鑹?,
          subtitle:
              '褰撳墠: ${presetColors.firstWhere((c) => c.$1 == primaryHex, orElse: () => (primaryHex, '鑷畾涔?)).$2}',
          trailing: Container(
            width: 24,
            height: 24,
            decoration: BoxDecoration(
              shape: BoxShape.circle,
              color: _parseHexColor(primaryHex),
              border: Border.all(color: colors.divider, width: 1.5),
            ),
          ),
          colors: colors,
          onTap: () =>
              _showThemeColorPicker(context, colors, presetColors, primaryHex),
        ),
        _SettingDivider(colors: colors),
        _SettingRow(
          icon: Icons.language,
          title: '鐣岄潰璇█',
          subtitle: '閫夋嫨鐣岄潰鏄剧ず璇█',
          trailing: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              Text(
                context.tr(appLocale.label),
                style: TextStyle(fontSize: 13, color: colors.textHint),
              ),
              const SizedBox(width: 4),
              Icon(Icons.chevron_right, size: 18, color: colors.textHint),
            ],
          ),
          colors: colors,
          onTap: () => _showBottomPicker(
            context,
            colors,
            '鐣岄潰璇█',
            AppLocale.values.map((e) => e.label).toList(),
            appLocale.label,
            (v) {
              final container = ProviderScope.containerOf(context);
              final locale = AppLocale.values.firstWhere(
                (e) => e.label == v,
                orElse: () => AppLocale.zhCn,
              );
              container.read(appLocaleProvider.notifier).state = locale;
              unawaited(
                _doPersist(container, (s) => s.setAppLocale(locale.code)),
              );
            },
          ),
        ),
        _SettingDivider(colors: colors),
        _SettingRow(
          icon: Icons.lyrics,
          title: '姝岃瘝璇█妯″紡',
          subtitle: '涓枃姝岃瘝鐨勬樉绀鸿瑷€',
          trailing: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              Text(
                context.tr(_lyricLocaleModeLabel(lyricLocaleMode)),
                style: TextStyle(fontSize: 13, color: colors.textHint),
              ),
              const SizedBox(width: 4),
              Icon(Icons.chevron_right, size: 18, color: colors.textHint),
            ],
          ),
          colors: colors,
          onTap: () => _showBottomPicker(
            context,
            colors,
            '姝岃瘝璇█妯″紡',
            ['璺熼殢鐣岄潰', '绠€浣撲腑鏂?, '绻侀珨涓枃'],
            _lyricLocaleModeLabel(lyricLocaleMode),
            (v) {
              final mode = v == '璺熼殢鐣岄潰'
                  ? 'follow'
                  : (v == '绠€浣撲腑鏂? ? 'zh-CN' : 'zh-TW');
              _persistString(
                context,
                lyricLocaleModeProvider,
                mode,
                (s) => s.setLyricLocaleMode(mode),
              );
            },
          ),
        ),
      ],
    );
  }

  static void _showThemeColorPicker(
    BuildContext context,
    ThemeColors colors,
    List<(String, String)> presetColors,
    String currentHex,
  ) {
    showCodaGlassSheet(
      context: context,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(16)),
      ),
      builder: (context) => SafeArea(
        child: Padding(
          padding: const EdgeInsets.all(AppSpacing.lg),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Center(
                child: Container(
                  width: 40,
                  height: 4,
                  decoration: BoxDecoration(
                    color: colors.divider,
                    borderRadius: BorderRadius.circular(2),
                  ),
                ),
              ),
              const SizedBox(height: AppSpacing.md),
              Text(
                context.tr('閫夋嫨涓婚鑹?),
                style: TextStyle(
                  fontSize: 16,
                  fontWeight: FontWeight.w600,
                  color: colors.textPrimary,
                ),
              ),
              const SizedBox(height: AppSpacing.md),
              Wrap(
                spacing: 12,
                runSpacing: 12,
                children: presetColors.map((item) {
                  final isSelected = item.$1 == currentHex;
                  return GestureDetector(
                    onTap: () {
                      final container = ProviderScope.containerOf(context);
                      container.read(themePrimaryColorProvider.notifier).state =
                          item.$1;
                      unawaited(
                        _doPersist(
                          container,
                          (s) => s.setThemePrimaryColor(item.$1),
                        ),
                      );
                      Navigator.pop(context);
                    },
                    child: Container(
                      width: 56,
                      height: 56,
                      decoration: BoxDecoration(
                        shape: BoxShape.circle,
                        color: _parseHexColor(item.$1),
                        border: isSelected
                            ? Border.all(color: colors.textPrimary, width: 3)
                            : null,
                        boxShadow: isSelected
                            ? [
                                BoxShadow(
                                  color: _parseHexColor(
                                    item.$1,
                                  ).withValues(alpha: 0.4),
                                  blurRadius: 8,
                                ),
                              ]
                            : null,
                      ),
                      child: isSelected
                          ? const Icon(
                              Icons.check,
                              color: Colors.white,
                              size: 24,
                            )
                          : null,
                    ),
                  );
                }).toList(),
              ),
              const SizedBox(height: AppSpacing.lg),
            ],
          ),
        ),
      ),
    );
  }

  static Widget backgroundMode(
    BuildContext context,
    WidgetRef ref,
    ThemeColors colors,
  ) {
    final bgMode = ref.watch(fullScreenBackgroundModeProvider);
    final modeLabels = {
      FullScreenBackgroundMode.theme: '璺熼殢涓婚',
      FullScreenBackgroundMode.cover: '灏侀潰妯＄硦',
      FullScreenBackgroundMode.dark: '绾粦鑳屾櫙',
    };
    final currentLabel = modeLabels[bgMode] ?? '璺熼殢涓婚';
    return _SettingGroup(
      title: '鍏ㄥ睆鎾斁鑳屾櫙',
      subtitle: '鍏ㄥ睆鎾斁椤甸潰鐨勮儗鏅ā寮?,
      colors: colors,
      children: [
        _SettingRow(
          icon: Icons.wallpaper,
          title: '鑳屾櫙妯″紡',
          subtitle: '褰撳墠: $currentLabel',
          trailing: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              Text(
                context.tr(currentLabel),
                style: TextStyle(fontSize: 13, color: colors.textHint),
              ),
              const SizedBox(width: 4),
              Icon(Icons.chevron_right, size: 18, color: colors.textHint),
            ],
          ),
          colors: colors,
          onTap: () => _showBottomPicker(
            context,
            colors,
            '鑳屾櫙妯″紡',
            ['璺熼殢涓婚', '灏侀潰妯＄硦', '绾粦鑳屾櫙'],
            currentLabel,
            (v) {
              final map = {
                '璺熼殢涓婚': FullScreenBackgroundMode.theme,
                '灏侀潰妯＄硦': FullScreenBackgroundMode.cover,
                '绾粦鑳屾櫙': FullScreenBackgroundMode.dark,
              };
              final container = ProviderScope.containerOf(context);
              container.read(fullScreenBackgroundModeProvider.notifier).state =
                  map[v] ?? FullScreenBackgroundMode.theme;
              unawaited(
                _doPersist(
                  container,
                  (s) => s.setFullScreenBgMode(
                    v == '绾粦鑳屾櫙' ? 'dark' : (v == '璺熼殢涓婚' ? 'theme' : 'cover'),
                  ),
                ),
              );
            },
          ),
        ),
      ],
    );
  }

  static Widget performance(
    BuildContext context,
    WidgetRef ref,
    ThemeColors colors,
  ) {
    final jumpLyric = ref.watch(appearanceJumpLyricProvider);
    final bgAnimation = ref.watch(appearanceBgAnimationProvider);
    final routePreload = ref.watch(routePreloadEnabledProvider);
    return _SettingGroup(
      title: '鍏ㄥ睆鎾斁-鎬ц兘浼樺寲',
      subtitle: '鎺у埗鍏ㄥ睆鎾斁鍣ㄧ殑瑙嗚鏁堟灉鍜屾€ц兘',
      colors: colors,
      children: [
        _SettingRow(
          icon: Icons.animation,
          title: '璺冲姩姝岃瘝',
          subtitle: '浣跨敤寮圭哀寮曟搸鏁堟灉璺冲姩姝岃瘝銆佸崰鐢ㄦ洿楂樼殑鎬ц兘',
          trailing: Switch(
            value: jumpLyric,
            onChanged: (v) => _persistBool(
              context,
              appearanceJumpLyricProvider,
              v,
              (s) => s.setAppearanceJumpLyric(v),
            ),
            activeTrackColor: colors.primary.withValues(alpha: 0.3),
            activeThumbColor: colors.primary,
          ),
          colors: colors,
        ),
        _SettingDivider(colors: colors),
        _SettingRow(
          icon: Icons.motion_photos_on,
          title: '鑳屾櫙鍔ㄧ敾',
          subtitle: '鍚敤甯冩湕杩愬姩鑳屾櫙鍔ㄧ敾銆佸崰鐢ㄦ洿楂樼殑鎬ц兘',
          trailing: Switch(
            value: bgAnimation,
            onChanged: (v) => _persistBool(
              context,
              appearanceBgAnimationProvider,
              v,
              (s) => s.setAppearanceBgAnimation(v),
            ),
            activeTrackColor: colors.primary.withValues(alpha: 0.3),
            activeThumbColor: colors.primary,
          ),
          colors: colors,
        ),
        _SettingDivider(colors: colors),
        _SettingRow(
          icon: Icons.route,
          title: '璺敱棰勫姞杞?,
          subtitle: '绌洪棽鏃堕鍔犺浇椤甸潰缁勪欢锛屾彁鍗囬〉闈㈠垏鎹㈤€熷害',
          trailing: Switch(
            value: routePreload,
            onChanged: (v) {
              _persistBool(
                context,
                routePreloadEnabledProvider,
                v,
                (s) => s.setRoutePreloadEnabled(v),
              );
              if (v) unawaited(AmllLyricPlayerState.prewarm());
            },
            activeTrackColor: colors.primary.withValues(alpha: 0.3),
            activeThumbColor: colors.primary,
          ),
          colors: colors,
        ),
      ],
    );
  }

  static Widget dynamicIslandLyric(
    BuildContext context,
    WidgetRef ref,
    ThemeColors colors,
  ) {
    final s = ref.watch(dynamicIslandLyricSettingsProvider);
    final status = ref.watch(dynamicIslandLyricSyncProvider);
    final needPermission = status.supported && !status.permissionGranted;

    void update(
      DynamicIslandLyricSettings Function(DynamicIslandLyricSettings) fn,
    ) => updateDynamicIslandLyricSettings(ref.read, fn);

    final isIOS = Platform.isIOS;
    final unavailable = isIOS && !status.supported;
    final permissionHint = needPermission
        ? (isIOS ? '褰撳墠璁惧鏆備笉鏀寔鐢讳腑鐢绘瓕璇? : '闇€瑕併€屽湪鍏朵粬搴旂敤涓婂眰鏄剧ず銆嶆潈闄愶紝寮€鍚椂浼氳烦杞埌鎺堟潈椤?)
        : (isIOS
              ? (unavailable
                    ? '褰撳墠璁惧涓嶆敮鎸佺敾涓敾姝岃瘝锛堥渶瑕?iOS 16 鍙婁互涓婏級'
                    : '寮€鍚悗鍦ㄧ郴缁熺敾涓敾绐楀彛涓疄鏃舵樉绀烘瓕璇嶏紝鍙竟浣跨敤鍏朵粬搴旂敤杈规煡鐪?)
              : '寮€鍚悗鍦ㄧ伒鍔ㄥ矝鎴栭《閮ㄨ兌鍥婁腑瀹炴椂鏄剧ず姝岃瘝');

    return _SettingGroup(
      title: isIOS ? '鐢讳腑鐢绘瓕璇? : '鐏靛姩宀涙瓕璇?,
      subtitle: isIOS
          ? '绂诲紑 Lume 鍚庝篃鑳藉湪绯荤粺鐢讳腑鐢荤獥鍙ｄ腑鏌ョ湅鍚屾姝岃瘝锛涘瓧鍙峰浐瀹氾紝鐢绘瀹藉害鍙殢鍙琛屾暟鍙樺寲锛岃秴闀垮崟琛岃嚜鍔ㄦí鍚戞粴鍔?
          : '鍦ㄥ睆骞曢《閮ㄥ眳涓殑鐏靛姩鑳跺泭涓樉绀烘瓕璇嶏紝鐐瑰嚮鍙睍寮€鏌ョ湅澶氳',
      colors: colors,
      children: [
        _SettingRow(
          icon: Icons.music_note,
          title: isIOS ? '鍚敤鐢讳腑鐢绘瓕璇? : '鍚敤鐏靛姩宀涙瓕璇?,
          subtitle: permissionHint,
          trailing: Switch(
            value: unavailable ? false : s.enable,
            onChanged: unavailable
                ? null
                : (v) {
                    final sync = ref.read(
                      dynamicIslandLyricSyncProvider.notifier,
                    );
                    if (v) {
                      unawaited(sync.enableDynamicIslandLyric());
                    } else {
                      unawaited(sync.disableDynamicIslandLyric());
                    }
                  },
            activeTrackColor: colors.primary.withValues(alpha: 0.3),
            activeThumbColor: colors.primary,
          ),
          colors: colors,
        ),
        _SettingDivider(colors: colors),
        _SettingRow(
          icon: Icons.translate,
          title: '鏄剧ず缈昏瘧',
          subtitle: isIOS ? '鍦ㄥ綋鍓嶆瓕璇嶄笅鏂规樉绀虹炕璇戯紙姣忔潯璇戞枃鍙﹀崰涓€琛岋紝骞惰鍏ョ敾妗嗗搴︼級' : '鍦ㄥ綋鍓嶆瓕璇嶄笅鏂规樉绀虹炕璇?,
          trailing: Switch(
            value: s.showTranslation,
            onChanged: (v) => update((cur) => cur.copyWith(showTranslation: v)),
            activeTrackColor: colors.primary.withValues(alpha: 0.3),
            activeThumbColor: colors.primary,
          ),
          colors: colors,
        ),
        _SettingDivider(colors: colors),
        _SettingSlider(
          icon: Icons.format_list_numbered,
          title: isIOS ? '鐢讳腑鐢绘樉绀鸿鏁? : '灞曞紑鏄剧ず琛屾暟',
          subtitle: isIOS
              ? '鐢讳腑鐢绘渶澶氭樉绀虹殑涓绘瓕璇嶈鏁帮紙1-3锛夛紱寮€鍚炕璇戞椂姣忔潯璇戞枃鍙﹀崰涓€琛岋紝琛屾暟瓒婂鐢绘瓒婂锛屽瓧鍙峰浐瀹?
              : '鐐瑰嚮鐏靛姩宀?鑳跺泭灞曞紑鍚庢渶澶氭樉绀虹殑琛屾暟',
          value: s.maxLineNum.toDouble(),
          min: 1,
          max: 3,
          divisions: 2,
          valueLabel: '${s.maxLineNum} 琛?,
          colors: colors,
          onChanged: (v) =>
              update((cur) => cur.copyWith(maxLineNum: v.round())),
        ),
        if (!isIOS) ...[
          _SettingDivider(colors: colors),
          _SettingSlider(
            icon: Icons.format_size,
            title: '瀛椾綋澶у皬',
            subtitle: '鐏靛姩鑳跺泭鍐呮瓕璇嶅瓧鍙?,
            value: s.fontSize,
            min: 12,
            max: 22,
            divisions: 10,
            valueLabel: '${s.fontSize.round()}',
            colors: colors,
            onChanged: (v) => update((cur) => cur.copyWith(fontSize: v)),
          ),
        ],
        _SettingDivider(colors: colors),
        _SettingSlider(
          icon: Icons.opacity,
          title: '鑳屾櫙涓嶉€忔槑搴?,
          subtitle: isIOS
              ? '浠庣函榛戯紙100%锛夊埌瀹屽叏閫忔槑锛?%锛夛紝鎸?1% 璋冭妭锛涘疄闄呮偓娴晥鏋滅敱绯荤粺鐢讳腑鐢诲憟鐜?
              : '鐏靛姩鑳跺泭榛戣壊鑳屾櫙鐨勪笉閫忔槑搴?,
          value: s.opacityPercent.toDouble(),
          min: 0,
          max: 100,
          divisions: 100,
          valueLabel: '${s.opacityPercent}%',
          colors: colors,
          onChanged: (v) =>
              update((cur) => cur.copyWith(opacityPercent: v.round())),
        ),
        _SettingDivider(colors: colors),
        _SettingRow(
          icon: Icons.colorize,
          title: '宸叉挱鏀鹃鑹?,
          subtitle: '褰撳墠姝岃瘝琛岀殑棰滆壊',
          trailing: _colorSwatch(s.playedColor, colors),
          colors: colors,
          onTap: () => _showDynamicIslandColorPicker(
            context,
            colors,
            '宸叉挱鏀鹃鑹?,
            _lyricColorPresets,
            s.playedColor,
            (v) => update((cur) => cur.copyWith(playedColor: v)),
          ),
        ),
        _SettingDivider(colors: colors),
        _SettingRow(
          icon: Icons.text_fields,
          title: '鏈挱鏀鹃鑹?,
          subtitle: '闈炲綋鍓嶆瓕璇嶈鐨勯鑹?,
          trailing: _colorSwatch(s.unplayColor, colors),
          colors: colors,
          onTap: () => _showDynamicIslandColorPicker(
            context,
            colors,
            '鏈挱鏀鹃鑹?,
            _lyricColorPresets,
            s.unplayColor,
            (v) => update((cur) => cur.copyWith(unplayColor: v)),
          ),
        ),
      ],
    );
  }
}

/// 甯︽爣棰樸€佹暟鍊间笌婊戝潡鐨勮缃锛堟粦鍧楃嫭鍗犱竴琛岋紝閬垮厤涓庡彸渚ф枃瀛楁尋鍦ㄤ竴璧凤級銆?
class _SettingSlider extends StatelessWidget {
  final IconData icon;
  final String title;
  final String? subtitle;
  final double value;
  final double min;
  final double max;
  final int? divisions;
  final String valueLabel;
  final ValueChanged<double> onChanged;
  final ThemeColors colors;

  const _SettingSlider({
    required this.icon,
    required this.title,
    this.subtitle,
    required this.value,
    required this.min,
    required this.max,
    this.divisions,
    required this.valueLabel,
    required this.onChanged,
    required this.colors,
  });

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 6, horizontal: 4),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Icon(icon, size: 20, color: colors.textSecondary),
              const SizedBox(width: 12),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      context.tr(title),
                      style: TextStyle(fontSize: 14, color: colors.textPrimary),
                    ),
                    if (subtitle != null)
                      Text(
                        context.tr(subtitle!),
                        style: TextStyle(fontSize: 12, color: colors.textHint),
                      ),
                  ],
                ),
              ),
              Text(
                valueLabel,
                style: TextStyle(
                  fontSize: 13,
                  fontWeight: FontWeight.w600,
                  color: colors.primary,
                ),
              ),
            ],
          ),
          Slider(
            value: value.clamp(min, max),
            min: min,
            max: max,
            divisions: divisions,
            onChanged: onChanged,
            activeColor: colors.primary,
            inactiveColor: colors.divider,
          ),
        ],
      ),
    );
  }
}

/// 鐏靛姩宀涙瓕璇嶅彲鐢ㄧ殑棰滆壊棰勮銆?
const _lyricColorPresets = <(String, int)>[
  ('缁忓吀缁?, 0xFF07C556),
  ('钖勮嵎缁?, 0xFF1DB954),
  ('澶╄摑', 0xFF3B82F6),
  ('闈涜摑', 0xFF6366F1),
  ('绮夌孩', 0xFFEC4899),
  ('绾㈣壊', 0xFFEF4444),
  ('鐞ョ弨', 0xFFF59E0B),
  ('绱壊', 0xFF8B5CF6),
  ('鐧借壊', 0xFFFFFFFF),
  ('娴呯伆', 0xFFBDBDBD),
];

/// 闃村奖棰滆壊棰勮锛堜繚鐣欑粰鍏跺畠璁剧疆鐣岄潰澶嶇敤锛夈€?
const _shadowColorPresets = <(String, int)>[
  ('鏃犻槾褰?, 0x00000000),
  ('娣￠槾褰?, 0x66000000),
  ('鏍囧噯闃村奖', 0x99000000),
  ('娴撻槾褰?, 0xCC000000),
  ('鐧借壊鎻忚竟', 0x99FFFFFF),
  ('涓婚钃?, 0x993B82F6),
];

Widget _colorSwatch(int argb, ThemeColors colors) {
  final color = Color(argb);
  final isInvisible = (argb & 0xFF000000) == 0;
  return Container(
    width: 24,
    height: 24,
    decoration: BoxDecoration(
      shape: BoxShape.circle,
      color: isInvisible ? colors.surfaceVariant : color,
      border: Border.all(color: colors.divider, width: 1.5),
    ),
    child: isInvisible
        ? Icon(Icons.block, size: 14, color: colors.textHint)
        : null,
  );
}

void _showDynamicIslandColorPicker(
  BuildContext context,
  ThemeColors colors,
  String title,
  List<(String, int)> presets,
  int currentArgb,
  ValueChanged<int> onSelected,
) {
  showCodaGlassSheet(
    context: context,
    shape: const RoundedRectangleBorder(
      borderRadius: BorderRadius.vertical(top: Radius.circular(16)),
    ),
    builder: (context) => SafeArea(
      child: Padding(
        padding: const EdgeInsets.all(AppSpacing.lg),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Center(
              child: Container(
                width: 40,
                height: 4,
                decoration: BoxDecoration(
                  color: colors.divider,
                  borderRadius: BorderRadius.circular(2),
                ),
              ),
            ),
            const SizedBox(height: AppSpacing.md),
            Text(
              context.tr(title),
              style: TextStyle(
                fontSize: 16,
                fontWeight: FontWeight.w600,
                color: colors.textPrimary,
              ),
            ),
            const SizedBox(height: AppSpacing.md),
            Wrap(
              spacing: 16,
              runSpacing: 16,
              children: presets.map((item) {
                final isSelected = item.$2 == currentArgb;
                final color = Color(item.$2);
                return GestureDetector(
                  onTap: () {
                    onSelected(item.$2);
                    Navigator.pop(context);
                  },
                  child: SizedBox(
                    width: 64,
                    child: Column(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Container(
                          width: 48,
                          height: 48,
                          decoration: BoxDecoration(
                            shape: BoxShape.circle,
                            color: color,
                            border: isSelected
                                ? Border.all(
                                    color: colors.textPrimary,
                                    width: 3,
                                  )
                                : Border.all(color: colors.divider, width: 1.5),
                          ),
                          child: isSelected
                              ? Icon(
                                  Icons.check,
                                  color: color.computeLuminance() > 0.5
                                      ? Colors.black
                                      : Colors.white,
                                  size: 22,
                                )
                              : null,
                        ),
                        const SizedBox(height: 6),
                        Text(
                          context.tr(item.$1),
                          style: TextStyle(
                            fontSize: 11,
                            color: isSelected
                                ? colors.primary
                                : colors.textHint,
                          ),
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                        ),
                      ],
                    ),
                  ),
                );
              }).toList(),
            ),
            const SizedBox(height: AppSpacing.lg),
          ],
        ),
      ),
    ),
  );
}

// ==================== Playback ====================

class _PlaybackContent extends ConsumerWidget {
  const _PlaybackContent();
  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final colors = ref.watch(themeColorsProvider);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        _buildPlaybackGroup(context, ref, colors),
        _buildEqualizerGroup(context, ref, colors),
        _buildAudioEffectGroup(context, ref, colors),
      ],
    );
  }

  Widget _buildPlaybackGroup(
    BuildContext context,
    WidgetRef ref,
    ThemeColors colors,
  ) {
    final autoQualityDowngrade = ref.watch(autoQualityDowngradeProvider);
    final autoPlay = ref.watch(autoPlayProvider);
    final rememberProgress = ref.watch(rememberProgressProvider);
    final multiAppPlayback = ref.watch(multiAppPlaybackProvider);
    final notificationEnabled = ref.watch(notificationEnabledProvider);
    return _SettingGroup(
      title: '鎾斁璁剧疆',
      subtitle: '鎾斁琛屼负鍜岄煶棰戣緭鍑洪厤缃?,
      colors: colors,
      children: [
        _SettingRow(
          icon: Icons.trending_down,
          title: '闊宠川鑷姩闄嶇骇',
          subtitle: '褰撳墠闊宠川澶辫触鏃朵緷娆″皾璇曟洿浣庨煶璐紝鍐嶈嚜鍔ㄦ崲婧?,
          trailing: Switch(
            value: autoQualityDowngrade,
            onChanged: (v) => _persistBool(
              context,
              autoQualityDowngradeProvider,
              v,
              (s) => s.setAutoQualityDowngrade(v),
            ),
            activeTrackColor: colors.primary.withValues(alpha: 0.3),
            activeThumbColor: colors.primary,
          ),
          colors: colors,
        ),
        _SettingDivider(colors: colors),
        _SettingRow(
          icon: Icons.autorenew,
          title: '鑷姩鎾斁',
          subtitle: '鍚姩鏃惰嚜鍔ㄧ户缁挱鏀句笂娆℃瓕鏇?,
          trailing: Switch(
            value: autoPlay,
            onChanged: (v) {
              final container = ProviderScope.containerOf(context);
              container.read(autoPlayProvider.notifier).state = v;
              unawaited(_doPersist(container, (s) => s.setAutoPlay(v)));
            },
            activeTrackColor: colors.primary.withValues(alpha: 0.3),
            activeThumbColor: colors.primary,
          ),
          colors: colors,
        ),
        _SettingDivider(colors: colors),
        _SettingRow(
          icon: Icons.restore,
          title: '璁颁綇鎾斁杩涘害',
          subtitle: '閫€鍑哄悗鍐嶆鎵撳紑鏃剁户缁笂娆¤繘搴?,
          trailing: Switch(
            value: rememberProgress,
            onChanged: (v) {
              final container = ProviderScope.containerOf(context);
              container.read(rememberProgressProvider.notifier).state = v;
              unawaited(_doPersist(container, (s) => s.setRememberProgress(v)));
            },
            activeTrackColor: colors.primary.withValues(alpha: 0.3),
            activeThumbColor: colors.primary,
          ),
          colors: colors,
        ),
        _SettingDivider(colors: colors),
        _SettingRow(
          icon: Icons.multitrack_audio,
          title: '鍏佽澶氬簲鐢ㄥ悓鏃舵挱鏀?,
          subtitle: '寮€鍚悗鍙笌鍏朵粬搴旂敤鍚屾椂鎾斁澹伴煶锛屽鐪嬭棰戞垨鎵撴父鎴忔椂缁х画鍚瓕',
          trailing: Switch(
            value: multiAppPlayback,
            onChanged: (v) {
              final container = ProviderScope.containerOf(context);
              container.read(multiAppPlaybackProvider.notifier).state = v;
              unawaited(_doPersist(container, (s) => s.setMultiAppPlayback(v)));
              if (isAudioServiceReady) {
                audioHandler.setMultiAppPlayback(v).catchError((Object e) {
                  debugPrint('鍒囨崲澶氬簲鐢ㄥ悓鎾け璐? $e');
                });
              }
            },
            activeTrackColor: colors.primary.withValues(alpha: 0.3),
            activeThumbColor: colors.primary,
          ),
          colors: colors,
        ),
        _SettingDivider(colors: colors),
        _SettingRow(
          icon: Icons.notifications,
          title: '鎾斁閫氱煡',
          subtitle: '鏄剧ず鎾斁鐘舵€侀€氱煡',
          trailing: Switch(
            value: notificationEnabled,
            onChanged: (v) {
              final container = ProviderScope.containerOf(context);
              container.read(notificationEnabledProvider.notifier).state = v;
              unawaited(
                _doPersist(container, (s) => s.setNotificationEnabled(v)),
              );
            },
            activeTrackColor: colors.primary.withValues(alpha: 0.3),
            activeThumbColor: colors.primary,
          ),
          colors: colors,
        ),
      ],
    );
  }

  Widget _buildEqualizerGroup(
    BuildContext context,
    WidgetRef ref,
    ThemeColors colors,
  ) {
    final equalizerEnabled = ref.watch(equalizerEnabledProvider);
    final eqPreset = ref.watch(equalizerPresetProvider);
    final eqBands = ref.watch(equalizerBandsProvider);
    final customPresets = ref.watch(equalizerCustomPresetsProvider);
    final allPresetNames = <String>[
      ...kBuiltInPresets.map((p) => p.name),
      ...customPresets.map((p) => p['name'] as String),
    ];
    final isCustom = customPresets.any((p) => p['name'] == eqPreset);
    return _SettingGroup(
      title: '闊抽鍧囪　鍣?,
      subtitle: '璋冭妭闊抽棰戞澧炵泭 (Professional EQ)',
      colors: colors,
      children: [
        _SettingRow(
          icon: Icons.tune,
          title: '鍧囪　鍣?,
          subtitle: equalizerEnabled ? '寮€鍚? : '鍏抽棴',
          trailing: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              Switch(
                value: equalizerEnabled,
                onChanged: (v) => _persistEffectBool(
                  context,
                  equalizerEnabledProvider,
                  v,
                  (s) => s.setEqualizerEnabled(v),
                ),
                activeTrackColor: colors.primary.withValues(alpha: 0.3),
                activeThumbColor: colors.primary,
              ),
              TextButton(
                onPressed: () => _resetEqualizer(context),
                child: Text(
                  context.tr('閲嶇疆'),
                  style: TextStyle(fontSize: 12, color: colors.textSecondary),
                ),
              ),
            ],
          ),
          colors: colors,
        ),
        _SettingDivider(colors: colors),
        _SettingRow(
          icon: Icons.graphic_eq,
          title: '鍧囪　鍣ㄩ璁?,
          subtitle: '閫夋嫨棰勮鍧囪　鍣ㄦ柟妗?,
          trailing: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              Text(
                context.tr(eqPreset),
                style: TextStyle(fontSize: 13, color: colors.textHint),
              ),
              const SizedBox(width: 4),
              Icon(Icons.chevron_right, size: 18, color: colors.textHint),
            ],
          ),
          colors: colors,
          onTap: () => _showBottomPicker(
            context,
            colors,
            '鍧囪　鍣ㄩ璁?,
            allPresetNames,
            eqPreset,
            (v) => _applyEqPreset(context, v),
          ),
        ),
        _SettingDivider(colors: colors),
        ...List.generate(10, (i) {
          final freq = kEqFrequencies[i];
          final freqLabel = freq >= 1000 ? '${freq ~/ 1000}k' : '$freq';
          return Column(
            children: [
              _SettingRow(
                icon: Icons.equalizer,
                title: '$freqLabel Hz',
                subtitle: '${eqBands[i].toStringAsFixed(1)}dB',
                trailing: SizedBox(
                  width: 120,
                  child: Slider(
                    value: eqBands[i],
                    min: -12,
                    max: 12,
                    divisions: 240,
                    activeColor: colors.primary,
                    onChanged: equalizerEnabled
                        ? (v) {
                            final container = ProviderScope.containerOf(
                              context,
                            );
                            final nb = List<double>.from(eqBands);
                            nb[i] = v;
                            container
                                    .read(equalizerBandsProvider.notifier)
                                    .state =
                                nb;
                            unawaited(
                              _doPersist(
                                container,
                                (s) => s.setEqualizerBands(jsonEncode(nb)),
                              ),
                            );
                          }
                        : null,
                  ),
                ),
                colors: colors,
              ),
              if (i < 9) _SettingDivider(colors: colors),
            ],
          );
        }),
        const SizedBox(height: AppSpacing.sm),
        Row(
          children: [
            Expanded(
              child: OutlinedButton(
                onPressed: () => _showSavePresetDialog(context, colors),
                style: OutlinedButton.styleFrom(
                  foregroundColor: colors.primary,
                  side: BorderSide(color: colors.primary),
                  padding: const EdgeInsets.symmetric(horizontal: 6),
                ),
                child: Text(
                  context.tr('淇濆瓨棰勮'),
                  maxLines: 1,
                  softWrap: false,
                  overflow: TextOverflow.ellipsis,
                  style: const TextStyle(fontSize: 13),
                ),
              ),
            ),
            const SizedBox(width: 8),
            Expanded(
              child: OutlinedButton(
                onPressed: () => _exportEqConfig(context, colors),
                style: OutlinedButton.styleFrom(
                  foregroundColor: colors.textSecondary,
                  side: BorderSide(color: colors.divider),
                  padding: const EdgeInsets.symmetric(horizontal: 6),
                ),
                child: Text(
                  context.tr('瀵煎嚭閰嶇疆'),
                  maxLines: 1,
                  softWrap: false,
                  overflow: TextOverflow.ellipsis,
                  style: const TextStyle(fontSize: 13),
                ),
              ),
            ),
            const SizedBox(width: 8),
            Expanded(
              child: OutlinedButton(
                onPressed: () => _importEqConfig(context, colors),
                style: OutlinedButton.styleFrom(
                  foregroundColor: colors.textSecondary,
                  side: BorderSide(color: colors.divider),
                  padding: const EdgeInsets.symmetric(horizontal: 6),
                ),
                child: Text(
                  context.tr('瀵煎叆閰嶇疆'),
                  maxLines: 1,
                  softWrap: false,
                  overflow: TextOverflow.ellipsis,
                  style: const TextStyle(fontSize: 13),
                ),
              ),
            ),
          ],
        ),
        if (isCustom) ...[
          const SizedBox(height: 8),
          Row(
            children: [
              Expanded(
                child: OutlinedButton(
                  onPressed: () =>
                      _saveCurrentToPreset(context, eqPreset, eqBands),
                  style: OutlinedButton.styleFrom(
                    foregroundColor: colors.primary,
                    side: BorderSide(color: colors.primary),
                    padding: const EdgeInsets.symmetric(horizontal: 6),
                  ),
                  child: Text(
                    context.tr('淇濆瓨鍒板綋鍓嶉璁?),
                    maxLines: 1,
                    softWrap: false,
                    overflow: TextOverflow.ellipsis,
                    style: const TextStyle(fontSize: 13),
                  ),
                ),
              ),
              const SizedBox(width: 8),
              Expanded(
                child: OutlinedButton(
                  onPressed: () =>
                      _deletePreset(context, eqPreset, customPresets),
                  style: OutlinedButton.styleFrom(
                    foregroundColor: Colors.red,
                    side: const BorderSide(color: Colors.red),
                    padding: const EdgeInsets.symmetric(horizontal: 6),
                  ),
                  child: Text(
                    context.tr('鍒犻櫎棰勮'),
                    maxLines: 1,
                    softWrap: false,
                    overflow: TextOverflow.ellipsis,
                    style: const TextStyle(fontSize: 13),
                  ),
                ),
              ),
            ],
          ),
        ],
      ],
    );
  }

  void _applyEqPreset(BuildContext context, String presetName) {
    final container = ProviderScope.containerOf(context);
    for (final p in kBuiltInPresets) {
      if (p.name == presetName) {
        container.read(equalizerBandsProvider.notifier).state =
            List<double>.from(p.gains);
        container.read(equalizerPresetProvider.notifier).state = presetName;
        unawaited(
          _doPersist(container, (s) async {
            await s.setEqualizerPreset(presetName);
            await s.setEqualizerBands(jsonEncode(p.gains));
          }),
        );
        return;
      }
    }
    final customPresets = container.read(equalizerCustomPresetsProvider);
    for (final p in customPresets) {
      if (p['name'] == presetName) {
        final gains = (p['gains'] as List)
            .map((value) => (value as num).toDouble())
            .toList();
        container.read(equalizerBandsProvider.notifier).state =
            List<double>.from(gains);
        container.read(equalizerPresetProvider.notifier).state = presetName;
        unawaited(
          _doPersist(container, (s) async {
            await s.setEqualizerPreset(presetName);
            await s.setEqualizerBands(jsonEncode(gains));
          }),
        );
        return;
      }
    }
  }

  void _resetEqualizer(BuildContext context) {
    final container = ProviderScope.containerOf(context);
    final presetName = container.read(equalizerPresetProvider);
    for (final p in kBuiltInPresets) {
      if (p.name == presetName) {
        container.read(equalizerBandsProvider.notifier).state =
            List<double>.from(p.gains);
        unawaited(
          _doPersist(
            container,
            (s) => s.setEqualizerBands(jsonEncode(p.gains)),
          ),
        );
        return;
      }
    }
    final customPresets = container.read(equalizerCustomPresetsProvider);
    for (final p in customPresets) {
      if (p['name'] == presetName && p['originalGains'] != null) {
        final original = (p['originalGains'] as List)
            .map((value) => (value as num).toDouble())
            .toList();
        container.read(equalizerBandsProvider.notifier).state =
            List<double>.from(original);
        unawaited(
          _doPersist(
            container,
            (s) => s.setEqualizerBands(jsonEncode(original)),
          ),
        );
        return;
      }
    }
    container.read(equalizerBandsProvider.notifier).state = List.filled(
      10,
      0.0,
    );
    unawaited(
      _doPersist(
        container,
        (s) => s.setEqualizerBands(jsonEncode(List.filled(10, 0.0))),
      ),
    );
  }

  void _showSavePresetDialog(BuildContext context, ThemeColors colors) {
    final controller = TextEditingController();
    showCodaGlassDialog(
      context: context,
      builder: (ctx) => AlertDialog(
        backgroundColor: Colors.transparent,
        elevation: 0,
        title: Text(
          context.tr('淇濆瓨涓烘柊棰勮'),
          style: TextStyle(color: colors.textPrimary),
        ),
        content: TextField(
          controller: controller,
          decoration: InputDecoration(
            hintText: context.tr('杈撳叆棰勮鍚嶇О'),
            hintStyle: TextStyle(color: colors.textHint),
            enabledBorder: UnderlineInputBorder(
              borderSide: BorderSide(color: colors.divider),
            ),
            focusedBorder: UnderlineInputBorder(
              borderSide: BorderSide(color: colors.primary),
            ),
          ),
          style: TextStyle(color: colors.textPrimary),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx),
            child: Text(
              context.tr('鍙栨秷'),
              style: TextStyle(color: colors.textHint),
            ),
          ),
          TextButton(
            onPressed: () {
              final name = controller.text.trim();
              if (name.isEmpty) return;
              Navigator.pop(ctx);
              _saveNewPreset(context, name);
            },
            child: Text(
              context.tr('淇濆瓨'),
              style: TextStyle(color: colors.primary),
            ),
          ),
        ],
      ),
    );
  }

  void _saveNewPreset(BuildContext context, String name) {
    final container = ProviderScope.containerOf(context);
    if (kBuiltInPresets.any((p) => p.name == name)) {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(context.tr('"$name" 鏄唴缃璁惧悕绉?)),
          backgroundColor: Colors.orange,
        ),
      );
      return;
    }
    final customPresets = List<Map<String, dynamic>>.from(
      container.read(equalizerCustomPresetsProvider),
    );
    if (customPresets.any((p) => p['name'] == name)) {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(context.tr('棰勮 "$name" 宸插瓨鍦?)),
          backgroundColor: Colors.orange,
        ),
      );
      return;
    }
    final currentGains = List<double>.from(
      container.read(equalizerBandsProvider),
    );
    customPresets.add({
      'name': name,
      'gains': currentGains,
      'originalGains': List<double>.from(currentGains),
    });
    container.read(equalizerCustomPresetsProvider.notifier).state =
        customPresets;
    container.read(equalizerPresetProvider.notifier).state = name;
    unawaited(
      _doPersist(container, (s) async {
        await s.setEqualizerCustomPresets(jsonEncode(customPresets));
        await s.setEqualizerPreset(name);
      }),
    );
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        content: Text(context.tr('棰勮淇濆瓨鎴愬姛')),
        backgroundColor: Colors.green,
      ),
    );
  }

  void _saveCurrentToPreset(
    BuildContext context,
    String presetName,
    List<double> currentBands,
  ) {
    final container = ProviderScope.containerOf(context);
    final customPresets = List<Map<String, dynamic>>.from(
      container.read(equalizerCustomPresetsProvider),
    );
    for (int i = 0; i < customPresets.length; i++) {
      if (customPresets[i]['name'] == presetName) {
        customPresets[i]['gains'] = List<double>.from(currentBands);
        break;
      }
    }
    container.read(equalizerCustomPresetsProvider.notifier).state =
        customPresets;
    unawaited(
      _doPersist(
        container,
        (s) => s.setEqualizerCustomPresets(jsonEncode(customPresets)),
      ),
    );
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        content: Text(context.tr('宸蹭繚瀛樺綋鍓嶅€煎埌棰勮 "$presetName"')),
        backgroundColor: Colors.green,
      ),
    );
  }

  void _deletePreset(
    BuildContext context,
    String presetName,
    List<Map<String, dynamic>> customPresets,
  ) {
    showCodaGlassDialog(
      context: context,
      builder: (ctx) => AlertDialog(
        backgroundColor: Colors.transparent,
        elevation: 0,
        title: Text(context.tr('鍒犻櫎棰勮')),
        content: Text(context.tr('纭畾瑕佸垹闄ら璁?"$presetName" 鍚楋紵')),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx),
            child: Text(context.tr('鍙栨秷')),
          ),
          TextButton(
            onPressed: () {
              Navigator.pop(ctx);
              final container = ProviderScope.containerOf(context);
              final updated = List<Map<String, dynamic>>.from(customPresets)
                ..removeWhere((p) => p['name'] == presetName);
              container.read(equalizerCustomPresetsProvider.notifier).state =
                  updated;
              container.read(equalizerPresetProvider.notifier).state =
                  'Flat(鍘熷０)';
              container.read(equalizerBandsProvider.notifier).state =
                  List.filled(10, 0.0);
              unawaited(
                _doPersist(container, (s) async {
                  await s.setEqualizerCustomPresets(jsonEncode(updated));
                  await s.setEqualizerPreset('Flat(鍘熷０)');
                  await s.setEqualizerBands(jsonEncode(List.filled(10, 0.0)));
                }),
              );
              ScaffoldMessenger.of(context).showSnackBar(
                SnackBar(
                  content: Text(context.tr('棰勮 "$presetName" 宸插垹闄?)),
                  backgroundColor: Colors.green,
                ),
              );
            },
            child: Text(
              context.tr('鍒犻櫎'),
              style: const TextStyle(color: Colors.red),
            ),
          ),
        ],
      ),
    );
  }

  Future<void> _exportEqConfig(BuildContext context, ThemeColors colors) async {
    try {
      final container = ProviderScope.containerOf(context);
      final data = jsonEncode({
        'presets': kBuiltInPresets.map((p) => p.toJson()).toList(),
        'customPresets': container.read(equalizerCustomPresetsProvider),
        'currentPreset': container.read(equalizerPresetProvider),
        'gains': container.read(equalizerBandsProvider),
        'enabled': container.read(equalizerEnabledProvider),
      });
      final dir = await getApplicationDocumentsDirectory();
      await File('${dir.path}/mintmusic_eq_config.json').writeAsString(data);
      if (context.mounted)
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text(context.tr('鍧囪　鍣ㄩ厤缃凡瀵煎嚭')),
            backgroundColor: colors.primary,
          ),
        );
    } catch (e) {
      if (context.mounted)
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text(context.tr('瀵煎嚭澶辫触: $e')),
            backgroundColor: Colors.red,
          ),
        );
    }
  }

  Future<void> _importEqConfig(BuildContext context, ThemeColors colors) async {
    try {
      final result = await FilePicker.platform.pickFiles(
        type: FileType.custom,
        allowedExtensions: ['json'],
      );
      if (result == null || result.files.isEmpty) return;
      final data =
          jsonDecode(await File(result.files.single.path!).readAsString())
              as Map<String, dynamic>;
      if (!context.mounted) return;
      final container = ProviderScope.containerOf(context);
      if (data['customPresets'] != null) {
        final custom = (data['customPresets'] as List)
            .cast<Map<String, dynamic>>();
        container.read(equalizerCustomPresetsProvider.notifier).state = custom;
        unawaited(
          _doPersist(
            container,
            (s) => s.setEqualizerCustomPresets(jsonEncode(custom)),
          ),
        );
      }
      if (data['enabled'] != null) {
        container.read(equalizerEnabledProvider.notifier).state =
            data['enabled'] as bool;
        unawaited(
          _doPersist(
            container,
            (s) => s.setEqualizerEnabled(data['enabled'] as bool),
          ),
        );
      }
      if (data['gains'] != null) {
        final gains = (data['gains'] as List)
            .map((value) => (value as num).toDouble())
            .toList();
        container.read(equalizerBandsProvider.notifier).state = gains;
        unawaited(
          _doPersist(container, (s) => s.setEqualizerBands(jsonEncode(gains))),
        );
      }
      if (data['currentPreset'] != null) {
        container.read(equalizerPresetProvider.notifier).state =
            data['currentPreset'] as String;
        unawaited(
          _doPersist(
            container,
            (s) => s.setEqualizerPreset(data['currentPreset'] as String),
          ),
        );
      }
      if (context.mounted)
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text(context.tr('鍧囪　鍣ㄩ厤缃鍏ユ垚鍔?)),
            backgroundColor: colors.primary,
          ),
        );
    } catch (e) {
      if (context.mounted)
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text(context.tr('瀵煎叆澶辫触: $e')),
            backgroundColor: Colors.red,
          ),
        );
    }
  }

  Widget _buildAudioEffectGroup(
    BuildContext context,
    WidgetRef ref,
    ThemeColors colors,
  ) {
    final audioEffect = ref.watch(audioEffectEnabledProvider);
    final bassBoostEnabled = ref.watch(bassBoostEnabledProvider);
    final bassBoostGain = ref.watch(bassBoostGainProvider);
    final bassBoostPreset = ref.watch(bassBoostPresetProvider);
    final surroundEnabled = ref.watch(surroundEnabledProvider);
    final surroundMode = ref.watch(surroundModeProvider);
    final balanceEnabled = ref.watch(balanceEnabledProvider);
    final balanceValue = ref.watch(balanceValueProvider);
    final surroundLabels = {'small': '灏忔埧闂?, 'medium': '涓巺鍫?, 'large': '澶ф暀鍫?};
    final bassPresetLabels = {'light': '杞诲害', 'medium': '涓害', 'heavy': '閲嶅害'};
    return _SettingGroup(
      title: '楂樼骇闊虫晥澶勭悊',
      subtitle: '浣庨煶澧炲己銆佺幆缁曢煶鏁堛€佸０閬撳钩琛?,
      colors: colors,
      children: [
        _SettingRow(
          icon: Icons.graphic_eq,
          title: '闊虫晥澧炲己',
          subtitle: '鍚敤楂樼骇闊虫晥澶勭悊',
          trailing: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              Switch(
                value: audioEffect,
                onChanged: (v) => _persistBool(
                  context,
                  audioEffectEnabledProvider,
                  v,
                  (s) => s.setAudioEffectEnabled(v),
                ),
                activeTrackColor: colors.primary.withValues(alpha: 0.3),
                activeThumbColor: colors.primary,
              ),
              TextButton(
                onPressed: () => _resetAudioEffects(context),
                child: Text(
                  context.tr('閲嶇疆鍏ㄩ儴'),
                  style: TextStyle(fontSize: 12, color: colors.textSecondary),
                ),
              ),
            ],
          ),
          colors: colors,
        ),
        _SettingDivider(colors: colors),
        _SettingRow(
          icon: Icons.speaker,
          title: '浣庨煶澧炲己 (Bass Boost)',
          subtitle: bassBoostEnabled
              ? '澧炵泭 ${bassBoostGain.toInt()}dB 路 ${bassPresetLabels[bassBoostPreset] ?? bassBoostPreset}'
              : '鍏抽棴',
          trailing: Switch(
            value: bassBoostEnabled,
            onChanged: (v) => _persistEffectBool(
              context,
              bassBoostEnabledProvider,
              v,
              (s) => s.setBassBoostEnabled(v),
            ),
            activeTrackColor: colors.primary.withValues(alpha: 0.3),
            activeThumbColor: colors.primary,
          ),
          colors: colors,
        ),
        if (bassBoostEnabled) ...[
          _SettingDivider(colors: colors),
          _SettingRow(
            icon: Icons.speaker,
            title: '浣庨澧炵泭',
            subtitle: '${bassBoostGain.toInt()}dB',
            trailing: SizedBox(
              width: 120,
            child: Slider(
              value: bassBoostGain,
              min: 0,
                max: 12,
                divisions: 48,
                activeColor: colors.primary,
                onChanged: (v) => _persistDouble(
                  context,
                  bassBoostGainProvider,
                  v,
                  (s) => s.setBassBoostGain(v),
                ),
              ),
            ),
            colors: colors,
          ),
          _SettingDivider(colors: colors),
          _SettingRow(
            icon: Icons.tune,
            title: '浣庨煶棰勮',
            subtitle: '閫夋嫨浣庨煶澧炲己棰勮',
            trailing: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                Text(
                  context.tr(
                    bassPresetLabels[bassBoostPreset] ?? bassBoostPreset,
                  ),
                  style: TextStyle(fontSize: 13, color: colors.textHint),
                ),
                const SizedBox(width: 4),
                Icon(Icons.chevron_right, size: 18, color: colors.textHint),
              ],
            ),
            colors: colors,
            onTap: () => _showBottomPicker(
              context,
              colors,
              '浣庨煶棰勮',
              ['杞诲害', '涓害', '閲嶅害'],
              bassPresetLabels[bassBoostPreset] ?? '涓害',
              (v) {
                final map = {'杞诲害': 'light', '涓害': 'medium', '閲嶅害': 'heavy'};
                final gainMap = {'light': 3.0, 'medium': 6.0, 'heavy': 9.0};
                _persistString(
                  context,
                  bassBoostPresetProvider,
                  map[v] ?? 'medium',
                  (s) => s.setBassBoostPreset(map[v] ?? 'medium'),
                );
                _persistDouble(
                  context,
                  bassBoostGainProvider,
                  gainMap[map[v]] ?? 6.0,
                  (s) => s.setBassBoostGain(gainMap[map[v]] ?? 6.0),
                );
              },
            ),
          ),
        ],
        _SettingDivider(colors: colors),
        _SettingRow(
          icon: Icons.surround_sound,
          title: '鐜粫闊虫晥 (Surround)',
          subtitle: surroundEnabled
              ? surroundLabels[surroundMode] ?? surroundMode
              : '鍏抽棴',
          trailing: Switch(
            value: surroundEnabled,
            onChanged: (v) => _persistEffectBool(
              context,
              surroundEnabledProvider,
              v,
              (s) => s.setSurroundEnabled(v),
            ),
            activeTrackColor: colors.primary.withValues(alpha: 0.3),
            activeThumbColor: colors.primary,
          ),
          colors: colors,
        ),
        if (surroundEnabled) ...[
          _SettingDivider(colors: colors),
          _SettingRow(
            icon: Icons.surround_sound,
            title: '鐜妯℃嫙',
            subtitle: '妯℃嫙 5.1/7.1 铏氭嫙澹板満涓庣幆澧冩贩鍝?,
            trailing: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                Text(
                  context.tr(surroundLabels[surroundMode] ?? surroundMode),
                  style: TextStyle(fontSize: 13, color: colors.textHint),
                ),
                const SizedBox(width: 4),
                Icon(Icons.chevron_right, size: 18, color: colors.textHint),
              ],
            ),
            colors: colors,
            onTap: () => _showBottomPicker(
              context,
              colors,
              '鐜粫妯″紡',
              ['灏忔埧闂?, '涓巺鍫?, '澶ф暀鍫?],
              surroundLabels[surroundMode] ?? '灏忔埧闂?,
              (v) {
                final modeMap = {
                  '灏忔埧闂?: 'small',
                  '涓巺鍫?: 'medium',
                  '澶ф暀鍫?: 'large',
                };
                _persistString(
                  context,
                  surroundModeProvider,
                  modeMap[v] ?? 'small',
                  (s) => s.setSurroundMode(modeMap[v] ?? 'small'),
                );
              },
            ),
          ),
        ],
        _SettingDivider(colors: colors),
        _SettingRow(
          icon: Icons.balance,
          title: '澹伴亾骞宠　 (Balance)',
          subtitle: balanceEnabled
              ? (balanceValue == 0
                    ? '灞呬腑'
                    : balanceValue < 0
                    ? '宸?${((-balanceValue) * 100).toInt()}%'
                    : '鍙?${(balanceValue * 100).toInt()}%')
              : '鍏抽棴',
          trailing: Switch(
            value: balanceEnabled,
            onChanged: (v) => _persistEffectBool(
              context,
              balanceEnabledProvider,
              v,
              (s) => s.setBalanceEnabled(v),
            ),
            activeTrackColor: colors.primary.withValues(alpha: 0.3),
            activeThumbColor: colors.primary,
          ),
          colors: colors,
        ),
        if (balanceEnabled) ...[
          _SettingDivider(colors: colors),
          _SettingRow(
            icon: Icons.balance,
            title: '骞宠　璋冭妭',
            subtitle: balanceValue == 0
                ? '灞呬腑'
                : balanceValue < 0
                ? '宸?${((-balanceValue) * 100).toInt()}%'
                : '鍙?${(balanceValue * 100).toInt()}%',
            trailing: SizedBox(
              width: 120,
              child: Slider(
                value: balanceValue,
                min: -1,
                max: 1,
                divisions: 40,
                activeColor: colors.primary,
                onChanged: (v) => _persistDouble(
                  context,
                  balanceValueProvider,
                  v,
                  (s) => s.setBalanceValue(v),
                ),
              ),
            ),
            colors: colors,
          ),
          Padding(
            padding: const EdgeInsets.symmetric(vertical: 4),
            child: Row(
              mainAxisAlignment: MainAxisAlignment.center,
              children: [
                Icon(
                  Icons.volume_up,
                  size: 20,
                  color: colors.textSecondary.withValues(
                    alpha: 1 - balanceValue.clamp(0, 1),
                  ),
                ),
                const SizedBox(width: 24),
                Text(
                  '馃槓',
                  style: TextStyle(fontSize: 20, color: colors.textPrimary),
                ),
                const SizedBox(width: 24),
                Icon(
                  Icons.volume_up,
                  size: 20,
                  color: colors.textSecondary.withValues(
                    alpha: 1 + balanceValue.clamp(-1, 0),
                  ),
                ),
              ],
            ),
          ),
          Center(
            child: TextButton(
              onPressed: () => _persistDouble(
                context,
                balanceValueProvider,
                0.0,
                (s) => s.setBalanceValue(0.0),
              ),
              child: Text(
                context.tr('灞呬腑鏍″噯'),
                style: TextStyle(fontSize: 12, color: colors.primary),
              ),
            ),
          ),
        ],
      ],
    );
  }

  void _resetAudioEffects(BuildContext context) {
    final container = ProviderScope.containerOf(context);
    container.read(bassBoostEnabledProvider.notifier).state = false;
    container.read(bassBoostGainProvider.notifier).state = 6.0;
    container.read(bassBoostPresetProvider.notifier).state = 'medium';
    container.read(surroundEnabledProvider.notifier).state = false;
    container.read(surroundModeProvider.notifier).state = 'small';
    container.read(balanceEnabledProvider.notifier).state = false;
    container.read(balanceValueProvider.notifier).state = 0.0;
    unawaited(
      _doPersist(container, (s) async {
        await s.setBassBoostEnabled(false);
        await s.setBassBoostGain(6.0);
        await s.setBassBoostPreset('medium');
        await s.setSurroundEnabled(false);
        await s.setSurroundMode('small');
        await s.setBalanceEnabled(false);
        await s.setBalanceValue(0.0);
      }),
    );
  }
}

// ==================== Music Source ====================

class _MusicSourceContent extends ConsumerWidget {
  const _MusicSourceContent();
  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final colors = ref.watch(themeColorsProvider);
    final storedMusicSource = ref.watch(musicSourceProvider);
    final sourceQuality = ref.watch(sourceQualityProvider);
    final globalQuality = ref.watch(globalQualityProvider);
    // 涓庡叏灞忔挱鏀鹃〉淇濇寔涓€鑷达細闊宠川鍒楄〃鍙彇鎻掍欢澹版槑锛屾彃浠舵湭澹版槑鏃朵笉鏄剧ず闊宠川閫夐」
    final musicSourceManager = ref.watch(musicSourceManagerProvider);
    final pluginSources = ref.watch(pluginSupportedSourcesProvider);
    final pluginInit = ref.watch(pluginInitializedProvider);
    final v2PluginInit = ref.watch(v2PluginInitializedProvider);
    ref.watch(v2RoutingRevisionProvider);
    // 鎻掍欢灏氭湭鍒濆鍖栧畬鎴愭椂鍒楄〃鍙兘鏆傛椂涓虹┖锛屾鏃朵笉鑳芥妸宸蹭繚瀛樼殑閫夋嫨璇垽涓哄け鏁堛€?
    final pluginsReady = pluginInit.hasValue && v2PluginInit.hasValue;
    final pluginService = ref.read(pluginServiceProvider);
    final v2 = pluginService.v2;
    final v3Service = pluginService.v3;
    String sourceIdForName(String name) {
      if (name.isEmpty) return '';
      for (final source in pluginSources) {
        final displayName = kSourceIdToName[source.id] ?? source.name;
        if (displayName == name || source.name == name) return source.id;
      }
      return kSourceNameToId[name] ?? name;
    }

    // v2 鐨勯潤鎬?manifest 浼氫繚鐣欏凡鍋滅敤鎻掍欢鐨勫钩鍙板０鏄庯紝鎵€浠ヨ繖閲屾寜鈥滆繕鏈夋病鏈?
    // 杩愯涓殑瀹炵幇鈥濆垽鏂紝閬垮厤鎻掍欢鍏抽棴鍚庝粛淇濈暀澶辨晥鐨勯粯璁ら煶婧愩€?
    bool hasActiveImplementation(String sourceId) {
      if (sourceId.isEmpty) return false;
      // Lume 瑙勫垯婧愭湰韬氨鏄疄鐜帮紝涓嶉渶瑕佹彃浠跺涓汇€?
      if (sourceId.startsWith('lume:')) return true;
      if (v2.providerImplementations(sourceId).isNotEmpty) return true;
      if (v3Service.hostsFor(sourceId).isNotEmpty) return true;
      for (final plugin in pluginService.enabledPlugins) {
        for (final source in plugin.sources) {
          if (sourceIdForName(source.name) == sourceId) return true;
        }
      }
      return false;
    }

    // 闊虫簮鍒楄〃瀹屽叏鐢卞凡瀹夎/鍚敤鐨勬彃浠舵彁渚涳紱鏃犳彃浠舵椂涓虹┖锛堝榻?CeruMusic锛夈€?
    final allSources = <String>[];
    for (final source in pluginSources) {
      final name = kSourceIdToName[source.id] ?? source.name;
      if (name.isNotEmpty && !allSources.contains(name)) allSources.add(name);
    }
    // 鎻掍欢鍏抽棴/鍗歌浇鍚庯紝淇濆瓨鐨勯煶婧愪笉鍐嶅彲鐢ㄦ椂娓呯┖閫夋嫨锛堝榻?CeruMusic 鐨?
    // selectSources 瀵硅处锛氭病鏈夊彲鍥為€€鐨勬湰鍦伴煶婧愭椂缃┖锛夈€?
    final musicSource =
        pluginsReady &&
            storedMusicSource.isNotEmpty &&
            (!allSources.contains(storedMusicSource) ||
                !hasActiveImplementation(sourceIdForName(storedMusicSource)))
        ? ''
        : storedMusicSource;
    if (musicSource != storedMusicSource) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (!context.mounted) return;
        final container = ProviderScope.containerOf(context);
        if (container.read(musicSourceProvider) != storedMusicSource) return;
        container.read(musicSourceProvider.notifier).state = musicSource;
        unawaited(_doPersist(container, (s) => s.setMusicSource(musicSource)));
      });
    }
    final currentSourceId = sourceIdForName(musicSource);
    final supportedQualities = musicSourceManager
        .getSupportedQualitiesForSourceId(currentSourceId);
    final savedQuality = sourceQuality[musicSource] ?? '320k';
    final currentQuality = supportedQualities.contains(savedQuality)
        ? savedQuality
        : supportedQualities.isNotEmpty
        ? supportedQualities.last
        : savedQuality;
    final qualityDisplayNames = supportedQualities
        .map((q) => getQualityDisplayName(q))
        .toList();
    // 娌℃湁鍙厤缃煶璐ㄦ椂涓嶅啀浼鎴?320k锛屽拰 CeruMusic 鐨勭┖闊宠川闈㈡澘淇濇寔涓€鑷淬€?
    final currentQualityDisplay = supportedQualities.isEmpty
        ? '鈥?
        : getQualityDisplayName(currentQuality);
    final globalQualityDisplay = getQualityDisplayName(globalQuality);
    final musicSourceLabel = musicSource.isEmpty
        ? context.tr('鏈€夋嫨')
        : musicSource;
    final v2Implementations = v2.providerImplementations(currentSourceId);
    final v3Implementations = v3Service.hostsFor(currentSourceId);
    // 銆屽钩鍙板疄鐜般€嶉渶瑕佸悓鏃跺垪鍑?v2 涓?v3 鎻掍欢锛屽悓涓€鎻掍欢鍙嚭鐜颁竴娆°€?
    final implementationNames = <String, String>{
      for (final h in v2Implementations) h.pluginId: h.manifest.name,
      for (final h in v3Implementations) h.pluginId: h.manifest.name,
    };
    final implementationOwnerId =
        v2.providerOwner(currentSourceId) ??
        v3Service.providerOwner(currentSourceId);
    String implementationName(String id) =>
        implementationNames[id] ?? context.tr('鑷姩');
    final implementationDisplay = implementationName(
      implementationOwnerId ??
          (implementationNames.isNotEmpty
              ? implementationNames.keys.first
              : ''),
    );
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        _SettingGroup(
          title: '鎵╁睍',
          subtitle: '鑷畾涔夐煶涔愭簮瑙勫垯銆佸拰鏈嬪弸涓€璧峰惉',
          colors: colors,
          children: [
            _SettingRow(
              icon: Icons.rule,
              title: '闊充箰婧愯鍒?,
              subtitle: '闊抽 / 鎼滅储 / 姝岃瘝 / 姒滃崟 / 姝屾墜椤典簲绫绘簮锛氶摼鎺ユ垨 JSON 瑁咃紝闀滃儚鏁翠唤鍚屾',
              trailing: Icon(
                Icons.chevron_right,
                size: 18,
                color: colors.textHint,
              ),
              colors: colors,
              onTap: () => context.push(AppRoutes.lumeSources),
            ),
            _SettingDivider(colors: colors),
            _SettingRow(
              icon: Icons.music_note_outlined,
              title: '鍚瓕璇嗘洸',
              subtitle: '褰曢煶鎴栭€夋枃浠惰瘑鏇诧紝璇嗗埆澶辫触鑷姩璧?AudD 鍏滃簳',
              trailing: Icon(
                Icons.chevron_right,
                size: 18,
                color: colors.textHint,
              ),
              colors: colors,
              onTap: () => context.push(AppRoutes.recognize),
            ),
            _SettingDivider(colors: colors),
            _SettingRow(
              icon: Icons.key_outlined,
              title: 'AudD 鍏滃簳 Token',
              subtitle: ref.watch(auddFallbackProvider)
                  ? (ref.watch(auddTokenProvider).isEmpty
                      ? '宸插惎鐢ㄥ厹搴曪紱鏈厤缃?token锛屼娇鐢ㄥ叕寮€璇曠敤 token'
                      : '宸插惎鐢ㄥ厹搴曪紱浣跨敤涓撳睘 token')
                  : '宸插叧闂?AudD 鍏滃簳',
              trailing: Icon(
                Icons.chevron_right,
                size: 18,
                color: colors.textHint,
              ),
              colors: colors,
              onTap: () => _showAuddTokenDialog(context),
            ),
            _SettingDivider(colors: colors),
            _SettingRow(
              icon: Icons.group,
              title: '涓€璧峰惉',
              subtitle: '灞€鍩熺綉 / UU 鑱旀満鎴?/ 鍏綉涓户鍚屾鎾斁',
              trailing: Icon(
                Icons.chevron_right,
                size: 18,
                color: colors.textHint,
              ),
              colors: colors,
              onTap: () => context.push(AppRoutes.together),
            ),
          ],
        ),
        _SettingGroup(
          title: '鍏ㄥ眬闊宠川',
          subtitle: '涓€閿缃墍鏈夐煶婧愮殑闊宠川绛夌骇',
          colors: colors,
          children: [
            _SettingRow(
              icon: Icons.tune,
              title: '鍏ㄥ眬闊宠川',
              subtitle: '搴旂敤鍒版墍鏈夐煶婧愮殑榛樿闊宠川',
              trailing: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Text(
                    context.tr(globalQualityDisplay),
                    style: TextStyle(fontSize: 13, color: colors.textHint),
                  ),
                  const SizedBox(width: 4),
                  Icon(Icons.chevron_right, size: 18, color: colors.textHint),
                ],
              ),
              colors: colors,
              onTap: () {
                final allQualityIds = <String>{};
                for (final src in allSources) {
                  allQualityIds.addAll(
                    musicSourceManager.getSupportedQualitiesForSourceId(
                      sourceIdForName(src),
                    ),
                  );
                }
                final sortedIds = allQualityIds.toList();
                final sortedNames = sortedIds
                    .map((q) => getQualityDisplayName(q))
                    .toList();
                _showBottomPicker(
                  context,
                  colors,
                  '鍏ㄥ眬闊宠川',
                  sortedNames,
                  globalQualityDisplay,
                  (v) {
                    final idx = sortedNames.indexOf(v);
                    if (idx < 0) return;
                    final qualityId = sortedIds[idx];
                    final container = ProviderScope.containerOf(context);
                    container.read(globalQualityProvider.notifier).state =
                        qualityId;
                    unawaited(
                      _doPersist(
                        container,
                        (s) => s.setGlobalQuality(qualityId),
                      ),
                    );
                  },
                  emptyMessage: '鏆傛棤鍙厤缃殑闊宠川',
                );
              },
            ),
            _SettingDivider(colors: colors),
            _SettingRow(
              icon: Icons.done_all,
              title: '搴旂敤鍒版墍鏈夐煶婧?,
              subtitle: '灏嗗叏灞€闊宠川 "$globalQualityDisplay" 搴旂敤鍒版墍鏈夐煶婧?,
              trailing: OutlinedButton(
                onPressed: () {
                  final container = ProviderScope.containerOf(context);
                  final updated = <String, String>{};
                  for (final src in allSources) {
                    final supported = musicSourceManager
                        .getSupportedQualitiesForSourceId(sourceIdForName(src));
                    if (supported.contains(globalQuality)) {
                      updated[src] = globalQuality;
                    } else {
                      updated[src] = supported.isNotEmpty
                          ? supported.last
                          : '320k';
                    }
                  }
                  container.read(sourceQualityProvider.notifier).state =
                      updated;
                  unawaited(
                    _doPersist(container, (s) => s.setSourceQuality(updated)),
                  );
                  ScaffoldMessenger.of(context).showSnackBar(
                    SnackBar(
                      content: Text(
                        context.tr('宸插皢鎵€鏈夐煶婧愰煶璐ㄨ缃负 $globalQualityDisplay'),
                      ),
                      backgroundColor: colors.primary,
                    ),
                  );
                },
                style: OutlinedButton.styleFrom(
                  foregroundColor: colors.primary,
                  side: BorderSide(color: colors.primary),
                  padding: const EdgeInsets.symmetric(
                    horizontal: 12,
                    vertical: 4,
                  ),
                ),
                child: Text(context.tr('搴旂敤')),
              ),
              colors: colors,
            ),
          ],
        ),
      ],
    );
  }
}

// ==================== Storage ====================

class _StorageContent extends ConsumerWidget {
  const _StorageContent();
  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final colors = ref.watch(themeColorsProvider);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        _buildBackupGroup(context, ref, colors),
        _buildDirectoryGroup(context, ref, colors),
        _buildCacheGroup(context, ref, colors),
        _buildFilenameGroup(context, ref, colors),
        _buildTagWriteGroup(context, ref, colors),
      ],
    );
  }

  Widget _buildBackupGroup(
    BuildContext context,
    WidgetRef ref,
    ThemeColors colors,
  ) {
    final backupDir = ref.watch(backupDirProvider);
    return _SettingGroup(
      title: '澶囦唤涓庢仮澶?,
      subtitle: '澶囦唤鎴戠殑姝屽崟锛堝惈鎴戠殑鏀惰棌锛変笌鎾斁鍘嗗彶',
      colors: colors,
      children: [
        Text(
          context.tr('澶囦唤鏂囦欢鍖呭惈鎵€鏈夋湰鍦版瓕鍗曪紙鍚垜鐨勬敹钘忥級鍜屾挱鏀惧巻鍙诧紱鎻掍欢璐﹀彿姝屽崟闇€鍦ㄦ彃浠朵腑閲嶆柊鐧诲綍鍚屾銆?),
          style: TextStyle(fontSize: 12, color: colors.textHint),
        ),
        const SizedBox(height: AppSpacing.md),
        Text(
          context.tr('澶囦唤鐩綍'),
          style: TextStyle(
            fontSize: 14,
            fontWeight: FontWeight.w600,
            color: colors.textPrimary,
          ),
        ),
        const SizedBox(height: 4),
        Text(
          context.tr('澶囦唤鏂囦欢灏嗕繚瀛樺埌姝ょ洰褰曪紝鍙嚜琛屾洿鏀?),
          style: TextStyle(fontSize: 12, color: colors.textHint),
        ),
        const SizedBox(height: 8),
        Container(
          width: double.infinity,
          padding: const EdgeInsets.all(12),
          decoration: BoxDecoration(
            color: colors.background,
            borderRadius: BorderRadius.circular(8),
            border: Border.all(color: colors.divider.withValues(alpha: 0.3)),
          ),
          child: Text(
            backupDir.isEmpty ? context.tr('鏈缃?) : backupDir,
            style: TextStyle(fontSize: 13, color: colors.textPrimary),
            overflow: TextOverflow.ellipsis,
          ),
        ),
        const SizedBox(height: 8),
        Row(
          children: [
            Expanded(
              child: OutlinedButton(
                onPressed: () async {
                  try {
                    final result = await FilePicker.platform.getDirectoryPath();
                    if (result != null && context.mounted) {
                      final container = ProviderScope.containerOf(context);
                      container.read(backupDirProvider.notifier).state = result;
                      unawaited(
                        _doPersist(container, (s) => s.setBackupDir(result)),
                      );
                    }
                  } catch (_) {}
                },
                style: OutlinedButton.styleFrom(
                  foregroundColor: colors.primary,
                  side: BorderSide(color: colors.primary),
                ),
                child: Text(context.tr('閫夋嫨鐩綍')),
              ),
            ),
            const SizedBox(width: 8),
            Expanded(
              child: OutlinedButton(
                onPressed: () => unawaited(_openDirectory(context, backupDir)),
                style: OutlinedButton.styleFrom(
                  foregroundColor: colors.textSecondary,
                  side: BorderSide(color: colors.divider),
                ),
                child: Text(context.tr('鎵撳紑鐩綍')),
              ),
            ),
          ],
        ),
        const SizedBox(height: AppSpacing.md),
        Row(
          children: [
            Expanded(
              child: OutlinedButton.icon(
                onPressed: () => _backupData(context, ref, colors),
                icon: const Icon(Icons.backup, size: 18),
                label: Text(context.tr('澶囦唤')),
                style: OutlinedButton.styleFrom(
                  foregroundColor: colors.primary,
                  side: BorderSide(color: colors.primary),
                ),
              ),
            ),
            const SizedBox(width: 8),
            Expanded(
              child: OutlinedButton.icon(
                onPressed: () => _restoreData(context, ref, colors),
                icon: const Icon(Icons.restore, size: 18),
                label: Text(context.tr('鎭㈠')),
                style: OutlinedButton.styleFrom(
                  foregroundColor: colors.textSecondary,
                  side: BorderSide(color: colors.divider),
                ),
              ),
            ),
          ],
        ),
      ],
    );
  }

  Future<void> _backupData(
    BuildContext context,
    WidgetRef ref,
    ThemeColors colors,
  ) async {
    try {
      final file = await ref
          .read(backupServiceProvider)
          .exportToFile(directory: ref.read(backupDirProvider));
      if (!context.mounted) return;
      final shareText = context.tr('钖勮嵎闊充箰澶囦唤鏂囦欢');
      await _showBackupSuccessDialog(context, colors, file, shareText);
    } catch (e) {
      if (!context.mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(context.tr('澶囦唤澶辫触锛?e')),
          backgroundColor: Colors.red,
        ),
      );
    }
  }

  Future<void> _showBackupSuccessDialog(
    BuildContext context,
    ThemeColors colors,
    File file,
    String shareText,
  ) async {
    await showCodaGlassDialog<void>(
      context: context,
      // 鐐瑰嚮寮圭獥澶栫┖鐧藉尯鍩熸垨鎸夎繑鍥為敭鍧囧彲鍏抽棴锛屽垎浜彧鏄彲閫夋搷浣溿€?
      barrierDismissible: true,
      builder: (ctx) => AlertDialog(
        backgroundColor: Colors.transparent,
        elevation: 0,
        title: Row(
          children: [
            const Icon(Icons.check_circle, color: Colors.green, size: 22),
            const SizedBox(width: 8),
            Text(ctx.tr('澶囦唤鎴愬姛'), style: TextStyle(color: colors.textPrimary)),
          ],
        ),
        content: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              ctx.tr('澶囦唤鏂囦欢宸蹭繚瀛樺埌锛?),
              style: TextStyle(fontSize: 13, color: colors.textSecondary),
            ),
            const SizedBox(height: 6),
            Text(
              file.path,
              style: TextStyle(fontSize: 12, color: colors.primary),
            ),
            const SizedBox(height: 10),
            Text(
              ctx.tr('鐐瑰嚮绌虹櫧澶勬垨鎸夎繑鍥為敭鍙叧闂彁绀猴紱濡傞渶鍙﹀瓨锛屽彲鐐瑰嚮鍒嗕韩銆?),
              style: TextStyle(fontSize: 12, color: colors.textHint),
            ),
          ],
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx),
            child: Text(
              ctx.tr('鍏抽棴'),
              style: TextStyle(color: colors.textSecondary),
            ),
          ),
          TextButton(
            onPressed: () {
              Navigator.pop(ctx);
              unawaited(Share.shareXFiles([XFile(file.path)], text: shareText));
            },
            child: Text(ctx.tr('鍒嗕韩')),
          ),
        ],
      ),
    );
  }

  Future<void> _restoreData(
    BuildContext context,
    WidgetRef ref,
    ThemeColors colors,
  ) async {
    try {
      final result = await FilePicker.platform.pickFiles(
        type: FileType.custom,
        allowedExtensions: ['json'],
      );
      if (result == null || result.files.isEmpty) return;
      final path = result.files.single.path;
      if (path == null) return;

      final backup = await ref.read(backupServiceProvider).readFile(path);
      if (!context.mounted) return;

      final overwrite = await _showRestoreModeDialog(
        context,
        colors,
        backup.playlists.length,
        backup.history.length,
      );
      if (overwrite == null || !context.mounted) return;

      final summary = await ref
          .read(backupServiceProvider)
          .restore(backup, overwrite: overwrite);

      if (!context.mounted) return;
      final container = ProviderScope.containerOf(context);
      container.invalidate(playlistsProvider);
      container.invalidate(recentlyPlayedProvider);

      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(
            context.tr(
              '鎭㈠瀹屾垚锛?{overwrite ? '瑕嗙洊' : '鍚堝苟'}锛夛細${summary.playlistCount} 涓瓕鍗曪紝'
              '${summary.historyCount} 鏉℃挱鏀惧巻鍙?,
            ),
          ),
          backgroundColor: colors.primary,
        ),
      );
    } catch (e) {
      if (!context.mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(context.tr('鎭㈠澶辫触锛?e')),
          backgroundColor: Colors.red,
        ),
      );
    }
  }

  Future<bool?> _showRestoreModeDialog(
    BuildContext context,
    ThemeColors colors,
    int playlistCount,
    int historyCount,
  ) {
    return showCodaGlassDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        backgroundColor: Colors.transparent,
        elevation: 0,
        title: Text(
          ctx.tr('閫夋嫨鎭㈠鏂瑰紡'),
          style: TextStyle(color: colors.textPrimary),
        ),
        content: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              ctx.tr('澶囦唤鍖呭惈 $playlistCount 涓瓕鍗曘€?historyCount 鏉℃挱鏀惧巻鍙层€?),
              style: TextStyle(fontSize: 13, color: colors.textSecondary),
            ),
            const SizedBox(height: 12),
            Text(
              ctx.tr('鍚堝苟锛堟帹鑽愶級锛氫繚鐣欑幇鏈夋暟鎹紝琛ュ厖澶囦唤涓己灏戠殑姝屽崟銆佹瓕鏇插拰鍘嗗彶璁板綍銆?),
              style: TextStyle(fontSize: 13, color: colors.textSecondary),
            ),
            const SizedBox(height: 8),
            Text(
              ctx.tr('瑕嗙洊锛氱敤澶囦唤鍐呭鏇挎崲褰撳墠鎵€鏈夋瓕鍗曞拰鎾斁鍘嗗彶锛屽綋鍓嶆暟鎹皢涓㈠け銆?),
              style: TextStyle(fontSize: 13, color: colors.textSecondary),
            ),
          ],
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx),
            child: Text(ctx.tr('鍙栨秷'), style: TextStyle(color: colors.textHint)),
          ),
          TextButton(
            onPressed: () => Navigator.pop(ctx, true),
            child: Text(
              ctx.tr('瑕嗙洊'),
              style: const TextStyle(color: Colors.red),
            ),
          ),
          ElevatedButton(
            onPressed: () => Navigator.pop(ctx, false),
            style: ElevatedButton.styleFrom(
              backgroundColor: colors.primary,
              foregroundColor: colors.textOnPrimary,
            ),
            child: Text(ctx.tr('鍚堝苟锛堟帹鑽愶級')),
          ),
        ],
      ),
    );
  }

  Widget _buildDirectoryGroup(
    BuildContext context,
    WidgetRef ref,
    ThemeColors colors,
  ) {
    final downloadDir = ref.watch(downloadDirProvider);
    final cacheDir = ref.watch(cacheDirProvider);
    final wifiOnly = ref.watch(wifiOnlyDownloadProvider);
    final downloadDirSize = ref.watch(downloadDirSizeProvider);
    final cacheDirSize = ref.watch(cacheDirSizeProvider);
    return _SettingGroup(
      title: '瀛樺偍鐩綍閰嶇疆',
      subtitle: '缂撳瓨鍜屼笅杞界洰褰曡缃?,
      colors: colors,
      children: [
        Text(
          context.tr('缂撳瓨鐩綍'),
          style: TextStyle(
            fontSize: 14,
            fontWeight: FontWeight.w600,
            color: colors.textPrimary,
          ),
        ),
        const SizedBox(height: 4),
        Text(
          context.tr('鐢ㄤ簬瀛樺偍姝屾洸缂撳瓨鏂囦欢锛屾彁楂樻挱鏀鹃€熷害'),
          style: TextStyle(fontSize: 12, color: colors.textHint),
        ),
        const SizedBox(height: 8),
        Container(
          width: double.infinity,
          padding: const EdgeInsets.all(12),
          decoration: BoxDecoration(
            color: colors.background,
            borderRadius: BorderRadius.circular(8),
            border: Border.all(color: colors.divider.withValues(alpha: 0.3)),
          ),
          child: Row(
            children: [
              Expanded(
                child: Text(
                  cacheDir.isEmpty ? context.tr('鏈缃?) : cacheDir,
                  style: TextStyle(fontSize: 13, color: colors.textPrimary),
                  overflow: TextOverflow.ellipsis,
                ),
              ),
              const SizedBox(width: 8),
              Container(
                padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 2),
                decoration: BoxDecoration(
                  color: colors.primary.withValues(alpha: 0.1),
                  borderRadius: BorderRadius.circular(10),
                  border: Border.all(
                    color: colors.primary.withValues(alpha: 0.3),
                  ),
                ),
                child: cacheDirSize.when(
                  data: (s) => Text(
                    s,
                    style: TextStyle(fontSize: 11, color: colors.primary),
                  ),
                  loading: () => Text(
                    '...',
                    style: TextStyle(fontSize: 11, color: colors.textHint),
                  ),
                  error: (e, st) => Text(
                    '0 B',
                    style: TextStyle(fontSize: 11, color: colors.textHint),
                  ),
                ),
              ),
            ],
          ),
        ),
        const SizedBox(height: 8),
        Row(
          children: [
            Expanded(
              child: OutlinedButton(
                onPressed: () async {
                  try {
                    final result = await FilePicker.platform.getDirectoryPath();
                    if (result != null && context.mounted) {
                      final container = ProviderScope.containerOf(context);
                      container.read(cacheDirProvider.notifier).state = result;
                      unawaited(
                        _doPersist(container, (s) => s.setCacheDir(result)),
                      );
                    }
                  } catch (_) {}
                },
                style: OutlinedButton.styleFrom(
                  foregroundColor: colors.primary,
                  side: BorderSide(color: colors.primary),
                ),
                child: Text(context.tr('閫夋嫨鐩綍')),
              ),
            ),
            const SizedBox(width: 8),
            Expanded(
              child: OutlinedButton(
                onPressed: () => unawaited(_openDirectory(context, cacheDir)),
                style: OutlinedButton.styleFrom(
                  foregroundColor: colors.textSecondary,
                  side: BorderSide(color: colors.divider),
                ),
                child: Text(context.tr('鎵撳紑鐩綍')),
              ),
            ),
          ],
        ),
        const SizedBox(height: AppSpacing.md),
        Text(
          context.tr('涓嬭浇鐩綍'),
          style: TextStyle(
            fontSize: 14,
            fontWeight: FontWeight.w600,
            color: colors.textPrimary,
          ),
        ),
        const SizedBox(height: 4),
        Text(
          context.tr('鐢ㄤ簬瀛樺偍涓嬭浇鐨勯煶涔愭枃浠?),
          style: TextStyle(fontSize: 12, color: colors.textHint),
        ),
        const SizedBox(height: 8),
        Container(
          width: double.infinity,
          padding: const EdgeInsets.all(12),
          decoration: BoxDecoration(
            color: colors.background,
            borderRadius: BorderRadius.circular(8),
            border: Border.all(color: colors.divider.withValues(alpha: 0.3)),
          ),
          child: Row(
            children: [
              Expanded(
                child: Text(
                  downloadDir,
                  style: TextStyle(fontSize: 13, color: colors.textPrimary),
                  overflow: TextOverflow.ellipsis,
                ),
              ),
              const SizedBox(width: 8),
              Container(
                padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 2),
                decoration: BoxDecoration(
                  color: Colors.green.withValues(alpha: 0.1),
                  borderRadius: BorderRadius.circular(10),
                  border: Border.all(
                    color: Colors.green.withValues(alpha: 0.3),
                  ),
                ),
                child: downloadDirSize.when(
                  data: (s) => Text(
                    s,
                    style: TextStyle(fontSize: 11, color: Colors.green),
                  ),
                  loading: () => Text(
                    '...',
                    style: TextStyle(fontSize: 11, color: colors.textHint),
                  ),
                  error: (e, st) => Text(
                    '0 B',
                    style: TextStyle(fontSize: 11, color: colors.textHint),
                  ),
                ),
              ),
            ],
          ),
        ),
        const SizedBox(height: 8),
        Row(
          children: [
            Expanded(
              child: OutlinedButton(
                onPressed: () async {
                  try {
                    final result = await FilePicker.platform.getDirectoryPath();
                    if (result != null && context.mounted) {
                      final container = ProviderScope.containerOf(context);
                      container.read(downloadDirProvider.notifier).state =
                          result;
                      unawaited(
                        _doPersist(container, (s) => s.setDownloadDir(result)),
                      );
                    }
                  } catch (_) {}
                },
                style: OutlinedButton.styleFrom(
                  foregroundColor: colors.primary,
                  side: BorderSide(color: colors.primary),
                ),
                child: Text(context.tr('閫夋嫨鐩綍')),
              ),
            ),
            const SizedBox(width: 8),
            Expanded(
              child: OutlinedButton(
                onPressed: () =>
                    unawaited(_openDirectory(context, downloadDir)),
                style: OutlinedButton.styleFrom(
                  foregroundColor: colors.textSecondary,
                  side: BorderSide(color: colors.divider),
                ),
                child: Text(context.tr('鎵撳紑鐩綍')),
              ),
            ),
          ],
        ),
        const SizedBox(height: AppSpacing.md),
        Row(
          children: [
            Expanded(
              child: OutlinedButton(
                onPressed: () => _resetDirectories(context),
                style: OutlinedButton.styleFrom(
                  foregroundColor: colors.textSecondary,
                  side: BorderSide(color: colors.divider),
                ),
                child: Text(context.tr('閲嶇疆涓洪粯璁?)),
              ),
            ),
          ],
        ),
        _SettingDivider(colors: colors),
        _SettingRow(
          icon: Icons.wifi,
          title: '浠匴iFi涓嬭浇',
          subtitle: '浠呭湪WiFi缃戠粶涓嬩笅杞?,
          trailing: Switch(
            value: wifiOnly,
            onChanged: (v) {
              final container = ProviderScope.containerOf(context);
              container.read(wifiOnlyDownloadProvider.notifier).state = v;
              unawaited(_doPersist(container, (s) => s.setWifiOnlyDownload(v)));
            },
            activeTrackColor: colors.primary.withValues(alpha: 0.3),
            activeThumbColor: colors.primary,
          ),
          colors: colors,
        ),
      ],
    );
  }

  Future<void> _openDirectory(BuildContext context, String path) async {
    if (path.isEmpty) return;
    final opened = await DirectoryOpener.open(path);
    if (opened || !context.mounted) return;
    // 鍘熺敓/绯荤粺鏃犳硶鍞よ捣鏃惰嚦灏戠粰鍑烘槑纭弽棣堬紝骞舵妸璺緞澶嶅埗鍑哄幓銆?
    await Clipboard.setData(ClipboardData(text: path));
    if (!context.mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        content: Text(context.tr('鏃犳硶鎵撳紑鐩綍锛岃矾寰勫凡澶嶅埗锛?path')),
        backgroundColor: Colors.orange,
      ),
    );
  }

  void _resetDirectories(BuildContext context) {
    showCodaGlassDialog(
      context: context,
      builder: (ctx) => AlertDialog(
        backgroundColor: Colors.transparent,
        elevation: 0,
        title: Text(
          context.tr('閲嶇疆鐩綍璁剧疆'),
          style: TextStyle(color: text_primary(context)),
        ),
        content: Text(
          context.tr('纭畾瑕侀噸缃负榛樿鐩綍鍚楋紵杩欏皢娓呴櫎褰撳墠鐨勮嚜瀹氫箟鐩綍璁剧疆銆?),
          style: TextStyle(color: text_secondary(context)),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx),
            child: Text(
              context.tr('鍙栨秷'),
              style: TextStyle(color: text_hint(context)),
            ),
          ),
          TextButton(
            onPressed: () async {
              Navigator.pop(ctx);
              final container = ProviderScope.containerOf(context);
              final svc = await container.read(settingsServiceProvider.future);
              final defaultDownload = await defaultDownloadDir();
              final tempDir = await getTemporaryDirectory();
              container.read(downloadDirProvider.notifier).state =
                  defaultDownload;
              container.read(cacheDirProvider.notifier).state = tempDir.path;
              unawaited(
                _doPersist(container, (s) async {
                  await s.setDownloadDir(defaultDownload);
                  await s.setCacheDir(tempDir.path);
                }),
              );
              if (context.mounted)
                ScaffoldMessenger.of(context).showSnackBar(
                  SnackBar(
                    content: Text(context.tr('宸查噸缃负榛樿鐩綍')),
                    backgroundColor: Theme.of(context).primaryColor,
                  ),
                );
            },
            child: Text(
              context.tr('纭畾閲嶇疆'),
              style: TextStyle(color: Theme.of(context).primaryColor),
            ),
          ),
        ],
      ),
    );
  }

  ThemeColors colors_surface(BuildContext context) => ref_watch_colors(context);
  Color text_primary(BuildContext context) =>
      ref_watch_colors(context).textPrimary;
  Color text_secondary(BuildContext context) =>
      ref_watch_colors(context).textSecondary;
  Color text_hint(BuildContext context) => ref_watch_colors(context).textHint;
  ThemeColors ref_watch_colors(BuildContext context) =>
      ProviderScope.containerOf(context).read(themeColorsProvider);

  Widget _buildCacheGroup(
    BuildContext context,
    WidgetRef ref,
    ThemeColors colors,
  ) {
    final cacheSize = ref.watch(cacheSizeProvider);
    final autoCache = ref.watch(autoCacheMusicProvider);
    return _SettingGroup(
      title: '鏈湴姝屾洸缂撳瓨閰嶇疆',
      subtitle: '缂撳瓨绠＄悊鍜屽瓨鍌ㄨ缃?,
      colors: colors,
      children: [
        Row(
          children: [
            Text(
              context.tr('宸叉湁姝屾洸缂撳瓨澶у皬锛?),
              style: TextStyle(fontSize: 13, color: colors.textSecondary),
            ),
            Text(
              cacheSize,
              style: TextStyle(
                fontSize: 13,
                fontWeight: FontWeight.w600,
                color: colors.primary,
              ),
            ),
          ],
        ),
        const SizedBox(height: AppSpacing.md),
        SizedBox(
          width: double.infinity,
          child: ElevatedButton(
            onPressed: () => _showClearCacheDialog(context, colors),
            style: ElevatedButton.styleFrom(
              backgroundColor: colors.surface,
              foregroundColor: colors.textPrimary,
              side: BorderSide(color: colors.divider),
              padding: const EdgeInsets.symmetric(vertical: 12),
            ),
            child: Text(context.tr('娓呴櫎鏈湴缂撳瓨')),
          ),
        ),
        _SettingDivider(colors: colors),
        _SettingRow(
          icon: Icons.cached,
          title: '鑷姩缂撳瓨闊充箰',
          subtitle: '鎾斁鏃惰嚜鍔ㄨ鍙?鍐欏叆缂撳瓨锛屽姞閫熷悗缁挱鏀?,
          trailing: Switch(
            value: autoCache,
            onChanged: (v) => _persistBool(
              context,
              autoCacheMusicProvider,
              v,
              (s) => s.setAutoCacheMusic(v),
            ),
            activeTrackColor: colors.primary.withValues(alpha: 0.3),
            activeThumbColor: colors.primary,
          ),
          colors: colors,
        ),
      ],
    );
  }

  void _showClearCacheDialog(BuildContext context, ThemeColors colors) {
    showCodaGlassDialog(
      context: context,
      builder: (ctx) => AlertDialog(
        backgroundColor: Colors.transparent,
        elevation: 0,
        title: Text(
          context.tr('娓呴櫎缂撳瓨'),
          style: TextStyle(color: colors.textPrimary),
        ),
        content: Text(
          context.tr('纭畾瑕佹竻闄ゆ墍鏈夌紦瀛樺悧锛熻繖灏嗗垹闄や复鏃舵枃浠跺拰鎾斁鍘嗗彶銆?),
          style: TextStyle(color: colors.textSecondary),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx),
            child: Text(
              context.tr('鍙栨秷'),
              style: TextStyle(color: colors.textHint),
            ),
          ),
          TextButton(
            onPressed: () {
              Navigator.pop(ctx);
              _clearCache(context);
            },
            child: Text(
              context.tr('纭畾'),
              style: TextStyle(color: colors.primary),
            ),
          ),
        ],
      ),
    );
  }

  void _clearCache(BuildContext context) async {
    try {
      final container = ProviderScope.containerOf(context);
      final svc = await container.read(settingsServiceProvider.future);
      await svc.clearCache();
      container.read(cacheSizeProvider.notifier).state = '0 MB';
    } catch (_) {}
  }

  Widget _buildFilenameGroup(
    BuildContext context,
    WidgetRef ref,
    ThemeColors colors,
  ) {
    final filenameTemplate = ref.watch(filenameTemplateProvider);
    final preview = filenameTemplate
        .replaceAll('%t', '鍗婂矝閾佺洅')
        .replaceAll('%s', '鍛ㄦ澃浼?)
        .replaceAll('%a', '鍏害绌洪棿')
        .replaceAll('%u', 'tx')
        .replaceAll('%q', 'master')
        .replaceAll('%d', '2026-01-01');
    return _SettingGroup(
      title: '涓嬭浇鏂囦欢鍚嶆牸寮忚缃?,
      subtitle: '閫夋嫨涓嬭浇姝屾洸鏃惰淇濆瓨鐨勬枃浠跺悕鏍煎紡',
      colors: colors,
      children: [
        Wrap(
          spacing: 12,
          runSpacing: 8,
          children: [
            _buildTemplateTag(colors, '%t', context.tr('姝屾洸鍚嶇О')),
            _buildTemplateTag(colors, '%s', context.tr('姝屾墜')),
            _buildTemplateTag(colors, '%a', context.tr('涓撹緫')),
            _buildTemplateTag(colors, '%u', context.tr('骞冲彴')),
            _buildTemplateTag(colors, '%q', context.tr('闊宠川')),
            _buildTemplateTag(colors, '%d', context.tr('鏃ユ湡')),
          ],
        ),
        const SizedBox(height: AppSpacing.md),
        TextField(
          controller: TextEditingController(text: filenameTemplate),
          onChanged: (v) {
            final container = ProviderScope.containerOf(context);
            container.read(filenameTemplateProvider.notifier).state = v.isEmpty
                ? '%t - %s'
                : v;
            unawaited(
              _doPersist(
                container,
                (s) => s.setFilenameTemplate(v.isEmpty ? '%t - %s' : v),
              ),
            );
          },
          style: TextStyle(fontSize: 14, color: colors.textPrimary),
          decoration: InputDecoration(
            hintText: context.tr('鏂囦欢鍚嶆牸寮?),
            hintStyle: TextStyle(color: colors.textHint),
            filled: true,
            fillColor: colors.background,
            border: OutlineInputBorder(
              borderRadius: BorderRadius.circular(8),
              borderSide: BorderSide(color: colors.divider),
            ),
            enabledBorder: OutlineInputBorder(
              borderRadius: BorderRadius.circular(8),
              borderSide: BorderSide(color: colors.divider),
            ),
            focusedBorder: OutlineInputBorder(
              borderRadius: BorderRadius.circular(8),
              borderSide: BorderSide(color: colors.primary),
            ),
            contentPadding: const EdgeInsets.symmetric(
              horizontal: 12,
              vertical: 10,
            ),
          ),
        ),
        const SizedBox(height: AppSpacing.sm),
        Container(
          width: double.infinity,
          padding: const EdgeInsets.all(12),
          decoration: BoxDecoration(
            color: colors.background,
            borderRadius: BorderRadius.circular(8),
            border: Border.all(color: colors.divider.withValues(alpha: 0.3)),
          ),
          child: Row(
            children: [
              Text(
                context.tr('棰勮锛?),
                style: TextStyle(fontSize: 13, color: colors.textSecondary),
              ),
              Expanded(
                child: Text(
                  preview,
                  style: TextStyle(
                    fontSize: 13,
                    fontWeight: FontWeight.w600,
                    color: colors.textPrimary,
                  ),
                ),
              ),
            ],
          ),
        ),
      ],
    );
  }

  Widget _buildTemplateTag(ThemeColors colors, String tag, String label) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
      decoration: BoxDecoration(
        color: colors.primary.withValues(alpha: 0.1),
        borderRadius: BorderRadius.circular(4),
        border: Border.all(color: colors.primary.withValues(alpha: 0.3)),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Text(
            tag,
            style: TextStyle(
              fontSize: 12,
              fontWeight: FontWeight.w600,
              color: colors.primary,
            ),
          ),
          const SizedBox(width: 4),
          Text(
            label,
            style: TextStyle(fontSize: 11, color: colors.textSecondary),
          ),
        ],
      ),
    );
  }

  Widget _buildTagWriteGroup(
    BuildContext context,
    WidgetRef ref,
    ThemeColors colors,
  ) {
    final basicInfo = ref.watch(tagWriteBasicInfoProvider);
    final cover = ref.watch(tagWriteCoverProvider);
    final lyrics = ref.watch(tagWriteLyricsProvider);
    final downloadLyrics = ref.watch(tagWriteDownloadLyricsProvider);
    final lyricFormat = ref.watch(tagWriteLyricFormatProvider);
    final enabledList = <String>[
      if (basicInfo) '鍩虹淇℃伅',
      if (cover) '灏侀潰',
      if (lyrics) '姝岃瘝',
      if (downloadLyrics) '鍗曠嫭涓嬭浇姝岃瘝',
    ];
    final statusText = enabledList.isNotEmpty
        ? enabledList.join('銆?)
        : '鏈€夋嫨浠讳綍閫夐」';
    return _SettingGroup(
      title: '涓嬭浇鏍囩鍐欏叆璁剧疆',
      subtitle: '閫夋嫨涓嬭浇姝屾洸鏃惰鍐欏叆鐨勬爣绛句俊鎭?,
      colors: colors,
      children: [
        _buildTagCheckbox(
          context,
          ref,
          colors,
          Icons.info_outline,
          '鍩虹淇℃伅',
          '鍖呮嫭姝屾洸鏍囬銆佽壓鏈銆佷笓杈戝悕绉扮瓑鍩烘湰淇℃伅',
          tagWriteBasicInfoProvider,
          (s, v) => s.setTagWriteBasicInfo(v),
        ),
        _SettingDivider(colors: colors),
        _buildTagCheckbox(
          context,
          ref,
          colors,
          Icons.image,
          '灏侀潰',
          '灏嗕笓杈戝皝闈㈠祵鍏ュ埌闊抽鏂囦欢涓?,
          tagWriteCoverProvider,
          (s, v) => s.setTagWriteCover(v),
        ),
        _SettingDivider(colors: colors),
        _buildTagCheckbox(
          context,
          ref,
          colors,
          Icons.lyrics,
          '姝岃瘝淇℃伅',
          '灏嗘瓕璇嶄俊鎭啓鍏ラ煶棰戞枃浠剁殑鍏冧俊鎭腑',
          tagWriteLyricsProvider,
          (s, v) => s.setTagWriteLyrics(v),
        ),
        _SettingDivider(colors: colors),
        _buildTagCheckbox(
          context,
          ref,
          colors,
          Icons.download,
          '鍗曠嫭涓嬭浇姝岃瘝鏂囦欢',
          '鍦ㄤ笅杞芥瓕鏇茬殑鍚屾椂锛屽湪鐩稿悓鐩綍涓嬩繚瀛樹竴涓嫭绔嬬殑LRC姝岃瘝鏂囦欢',
          tagWriteDownloadLyricsProvider,
          (s, v) => s.setTagWriteDownloadLyrics(v),
        ),
        _SettingDivider(colors: colors),
        _SettingRow(
          icon: Icons.format_align_left,
          title: '姝岃瘝鏍煎紡',
          subtitle: '閫夋嫨鍐欏叆鎴栦笅杞界殑姝岃瘝鏍煎紡',
          trailing: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              _buildLyricFormatChip(
                context,
                colors,
                '鏍囧噯LRC',
                'lrc',
                lyricFormat,
              ),
              const SizedBox(width: 8),
              _buildLyricFormatChip(
                context,
                colors,
                '閫愬瓧姝岃瘝',
                'word-by-word',
                lyricFormat,
              ),
            ],
          ),
          colors: colors,
        ),
        const SizedBox(height: AppSpacing.sm),
        Container(
          width: double.infinity,
          padding: const EdgeInsets.all(12),
          decoration: BoxDecoration(
            color: colors.background,
            borderRadius: BorderRadius.circular(8),
            border: Border.all(color: colors.divider.withValues(alpha: 0.3)),
          ),
          child: Row(
            children: [
              Text(
                context.tr('褰撳墠閰嶇疆锛?),
                style: TextStyle(fontSize: 13, color: colors.textSecondary),
              ),
              Expanded(
                child: Text(
                  context.tr(statusText),
                  style: TextStyle(
                    fontSize: 13,
                    fontWeight: FontWeight.w600,
                    color: colors.textPrimary,
                  ),
                ),
              ),
            ],
          ),
        ),
      ],
    );
  }

  Widget _buildTagCheckbox(
    BuildContext context,
    WidgetRef ref,
    ThemeColors colors,
    IconData icon,
    String title,
    String desc,
    StateProvider<bool> provider,
    Future<void> Function(SettingsService, bool) saveFn,
  ) {
    final value = ref.watch(provider);
    return _SettingRow(
      icon: icon,
      title: title,
      subtitle: desc,
      trailing: Checkbox(
        value: value,
        onChanged: (v) {
          final newVal = v ?? false;
          final container = ProviderScope.containerOf(context);
          container.read(provider.notifier).state = newVal;
          unawaited(_doPersist(container, (s) => saveFn(s, newVal)));
        },
        activeColor: colors.primary,
      ),
      colors: colors,
    );
  }

  Widget _buildLyricFormatChip(
    BuildContext context,
    ThemeColors colors,
    String label,
    String value,
    String currentValue,
  ) {
    final isActive = currentValue == value;
    return GestureDetector(
      onTap: () => _persistString(
        context,
        tagWriteLyricFormatProvider,
        value,
        (s) => s.setTagWriteLyricFormat(value),
      ),
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
        decoration: BoxDecoration(
          color: isActive ? colors.primary : colors.background,
          borderRadius: BorderRadius.circular(16),
          border: Border.all(color: isActive ? colors.primary : colors.divider),
        ),
        child: Text(
          label,
          style: TextStyle(
            fontSize: 12,
            fontWeight: FontWeight.w500,
            color: isActive ? Colors.white : colors.textSecondary,
          ),
        ),
      ),
    );
  }
}

// ==================== About ====================

class _AboutContent extends ConsumerStatefulWidget {
  const _AboutContent();

  @override
  ConsumerState<_AboutContent> createState() => _AboutContentState();
}

class _AboutContentState extends ConsumerState<_AboutContent> {
  bool _checkingUpdate = false;

  @override
  Widget build(BuildContext context) {
    final colors = ref.watch(themeColorsProvider);
    final versionAsync = ref.watch(appVersionProvider);
    final autoUpdate = ref.watch(autoUpdateProvider);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        _buildAppHeader(context, ref, colors, versionAsync),
        _buildVersionGroup(context, ref, colors, versionAsync, autoUpdate),
        _buildTechStackGroup(colors),
        _buildLegalGroup(colors),
        _buildContactGroup(context, colors),
      ],
    );
  }

  /// 鎵嬪姩妫€鏌ユ洿鏂帮細鎷夊彇 GitHub 鏈€鏂?release锛屾湁鏂扮増寮圭獥鎻愮ず锛屽惁鍒欐彁绀哄凡鏈€鏂般€?
  Future<void> _checkForUpdate(BuildContext context) async {
    if (_checkingUpdate) return;
    setState(() => _checkingUpdate = true);
    final service = ref.read(updateServiceProvider);
    final info = await service.fetchLatestRelease();
    if (!context.mounted) return;
    setState(() => _checkingUpdate = false);
    final colors = ref.read(themeColorsProvider);

    if (info == null) {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(context.tr('妫€鏌ユ洿鏂板け璐ワ紝璇风◢鍚庨噸璇?)),
          backgroundColor: colors.error,
        ),
      );
      return;
    }
    final currentVersion = await ref.read(appVersionProvider.future);
    if (!context.mounted) return;
    if (!UpdateService.isNewerVersion(info.version, currentVersion)) {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(context.tr('宸叉槸鏈€鏂扮増鏈?)),
          backgroundColor: colors.primary,
        ),
      );
      return;
    }
    await showUpdateDialog(context, info);
  }

  Widget _buildAppHeader(
    BuildContext context,
    WidgetRef ref,
    ThemeColors colors,
    AsyncValue<String> versionAsync,
  ) {
    return _SettingGroup(
      title: '搴旂敤淇℃伅',
      colors: colors,
      children: [
        Row(
          children: [
            ClipRRect(
              borderRadius: BorderRadius.circular(16),
              child: Image.asset(
                'assets/images/LumenLogo.png',
                width: 64,
                height: 64,
                fit: BoxFit.cover,
              ),
            ),
            const SizedBox(width: 16),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Row(
                    children: [
                      Text(
                        'Lumen',
                        style: TextStyle(
                          fontSize: 20,
                          fontWeight: FontWeight.w700,
                          color: colors.textPrimary,
                        ),
                      ),
                      const SizedBox(width: 8),
                      Container(
                        padding: const EdgeInsets.symmetric(
                          horizontal: 8,
                          vertical: 2,
                        ),
                        decoration: BoxDecoration(
                          color: colors.primary.withValues(alpha: 0.1),
                          borderRadius: BorderRadius.circular(10),
                          border: Border.all(
                            color: colors.primary.withValues(alpha: 0.3),
                          ),
                        ),
                        child: versionAsync.when(
                          data: (v) => Text(
                            'v$v',
                            style: TextStyle(
                              fontSize: 11,
                              fontWeight: FontWeight.w600,
                              color: colors.primary,
                            ),
                          ),
                          loading: () => Text(
                            '...',
                            style: TextStyle(
                              fontSize: 11,
                              color: colors.textHint,
                            ),
                          ),
                          error: (e, st) => Text(
                            'v${AppConstants.appVersion}',
                            style: TextStyle(
                              fontSize: 11,
                              color: colors.textHint,
                            ),
                          ),
                        ),
                      ),
                    ],
                  ),
                  const SizedBox(height: 4),
                  Text(
                    context.tr('寮€婧愬厤璐归煶涔愭挱鏀惧櫒'),
                    style: TextStyle(
                      fontSize: 14,
                      fontWeight: FontWeight.w600,
                      color: colors.primary,
                    ),
                  ),
                  const SizedBox(height: 4),
                  Text(
                    context.tr(
                      'Lumen 鏄竴娆鹃煶涔愭挱鏀惧櫒锛屾敮鎸?iOS 涓?Android锛?
                      '鍐呯疆鍙暅鍍忕殑婧愯鍒欍€併€屽惉姝岃瘑鏇层€嶄笌銆屼竴璧峰惉銆嶅眬鍩熺綉鎴块棿銆?,
                    ),
                    style: TextStyle(
                      fontSize: 13,
                      color: colors.textSecondary,
                      height: 1.5,
                    ),
                  ),
                ],
              ),
            ),
          ],
        ),
      ],
    );
  }

  Widget _buildVersionGroup(
    BuildContext context,
    WidgetRef ref,
    ThemeColors colors,
    AsyncValue<String> versionAsync,
    bool autoUpdate,
  ) {
    return _SettingGroup(
      title: '鐗堟湰淇℃伅',
      subtitle: '搴旂敤鐗堟湰鍜屾洿鏂拌缃?,
      colors: colors,
      children: [
        _SettingRow(
          icon: Icons.info_outline,
          title: '搴旂敤鐗堟湰',
          subtitle: '褰撳墠瀹夎鐨勭増鏈?,
          trailing: versionAsync.when(
            data: (v) => Text(
              'v$v',
              style: TextStyle(fontSize: 13, color: colors.textHint),
            ),
            loading: () => const SizedBox(
              width: 16,
              height: 16,
              child: CircularProgressIndicator(strokeWidth: 2),
            ),
            error: (e, st) => Text(
              'v${AppConstants.appVersion}',
              style: TextStyle(fontSize: 13, color: colors.textHint),
            ),
          ),
          colors: colors,
        ),
        _SettingDivider(colors: colors),
        _SettingRow(
          icon: Icons.update,
          title: '鍚姩鏃舵鏌ユ洿鏂?,
          subtitle: '搴旂敤鍚姩鏃惰嚜鍔ㄦ鏌ユ柊鐗堟湰',
          trailing: Switch(
            value: autoUpdate,
            onChanged: (v) => _persistBool(
              context,
              autoUpdateProvider,
              v,
              (s) => s.setAutoUpdate(v),
            ),
            activeTrackColor: colors.primary.withValues(alpha: 0.3),
            activeThumbColor: colors.primary,
          ),
          colors: colors,
        ),
        _SettingDivider(colors: colors),
        _SettingRow(
          icon: Icons.refresh,
          title: '妫€鏌ユ洿鏂?,
          subtitle: '鎵嬪姩妫€鏌ユ槸鍚︽湁鏂扮増鏈?,
          trailing: _checkingUpdate
              ? const SizedBox(
                  width: 16,
                  height: 16,
                  child: CircularProgressIndicator(strokeWidth: 2),
                )
              : Icon(Icons.chevron_right, size: 18, color: colors.textHint),
          colors: colors,
          onTap: _checkingUpdate ? null : () => _checkForUpdate(context),
        ),
      ],
    );
  }

  Widget _buildTechStackGroup(ThemeColors colors) {
    final techItems = [
      ('Flutter', '璺ㄥ钩鍙癠I妗嗘灦'),
      ('Dart', '楂樻晥缂栫▼璇█'),
      ('Riverpod', '鐘舵€佺鐞嗗伐鍏?),
      ('Just Audio', '闊抽鎾斁寮曟搸'),
      ('Isar', '鏈湴鏁版嵁搴?),
      ('Go Router', '璺敱瀵艰埅妗嗘灦'),
    ];
    return _SettingGroup(
      title: '鎶€鏈爤',
      subtitle: 'Lumen 鍩轰簬杩欎簺鎶€鏈瀯寤?,
      colors: colors,
      children: [
        Wrap(
          spacing: 8,
          runSpacing: 8,
          children: techItems.map((item) {
            return Container(
              width: double.infinity,
              padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
              decoration: BoxDecoration(
                color: colors.background,
                borderRadius: BorderRadius.circular(8),
                border: Border.all(
                  color: colors.divider.withValues(alpha: 0.5),
                ),
              ),
              child: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Text(
                    item.$1,
                    style: TextStyle(
                      fontSize: 13,
                      fontWeight: FontWeight.w600,
                      color: colors.textPrimary,
                    ),
                  ),
                  const SizedBox(width: 8),
                  Text(
                    context.tr(item.$2),
                    style: TextStyle(fontSize: 12, color: colors.textSecondary),
                  ),
                ],
              ),
            );
          }).toList(),
        ),
      ],
    );
  }

  Widget _buildLegalGroup(ThemeColors colors) {
    return _SettingGroup(
      title: '鍏充簬 Lumen',
      subtitle: '椤圭洰璇存槑',
      colors: colors,
      children: [
        _buildLegalItem(
          colors,
          '寮€婧愰」鐩?,
          'Lumen 鏄嫭绔嬪紑鍙戠殑闊充箰鎾斁鍣紱鍚屾椂鍙傝€冧簡 Kazumi 鐨勮鍒欓暅鍍忔満鍒朵笌銆屼竴璧峰惉銆嶅疄鐜版€濊矾銆?,
        ),
        const SizedBox(height: 12),
        _buildLegalItem(
          colors,
          '婧愯鍒?,
          '姒滃崟銆佹悳绱笌闊抽鍏冩暟鎹潵鑷€岄煶涔愭簮瑙勫垯銆嶄粨搴撳強绗笁鏂瑰叕寮€鎺ュ彛锛岄煶棰戞簮 / 鎼滅储婧?/ 姝岃瘝婧?/ 鎺ㄨ崘姒滃崟婧?/ 姝屾墜椤垫簮鍙垎鍒坊鍔犮€佹洿鏂颁笌鍒犻櫎锛屽苟鏀寔娣诲姞鑷畾涔夋簮銆?,
        ),
        const SizedBox(height: 12),
        _buildLegalItem(
          colors,
          '鏃犳崯闊虫簮',
          '闊抽婧愯鍒欐敮鎸?flac 鏃犳崯鐩撮摼閲囨牱锛涙挱鏀鹃〉闊宠川鑳跺泭浼氬湪鍙敤妗ｄ綅闂村垏鎹紝鏈懡涓棤鎹熸簮鏃舵寜鍘熼『搴忓洖閫€鍒版爣鍑嗛煶璐ㄣ€?,
        ),
        const SizedBox(height: 12),
        _buildLegalItem(
          colors,
          '涓€璧峰惉',
          '銆屼竴璧峰惉銆嶆敮鎸佹祻瑙堝櫒鎴块棿閾炬帴锛堣嚜寤轰腑缁э級涓庡眬鍩熺綉鐩磋繛锛堝悓涓€ Wi-Fi 鎴?UU 鑱旀満鎴匡級锛岄」鐩湰韬笉鎵樼鎴块棿鏁版嵁銆傘€屽惉姝岃瘑鏇层€嶅皢褰曢煶鐗囨浜ょ粰浣犻厤缃殑璇嗗埆鏈嶅姟澶勭悊銆?,
        ),
      ],
    );
  }

  Widget _buildLegalItem(ThemeColors colors, String title, String content) {
    return Container(
      width: double.infinity,
      padding: const EdgeInsets.all(12),
      decoration: BoxDecoration(
        color: colors.background,
        borderRadius: BorderRadius.circular(8),
        border: Border.all(color: colors.divider.withValues(alpha: 0.3)),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            context.tr(title),
            style: TextStyle(
              fontSize: 13,
              fontWeight: FontWeight.w600,
              color: colors.textPrimary,
            ),
          ),
          const SizedBox(height: 4),
          Text(
            context.tr(content),
            style: TextStyle(
              fontSize: 12,
              color: colors.textSecondary,
              height: 1.5,
            ),
          ),
        ],
      ),
    );
  }

  Future<void> _openUrl(BuildContext context, String url) async {
    final uri = Uri.parse(url);
    final ok = await launchUrl(uri, mode: LaunchMode.externalApplication);
    if (!ok && context.mounted) {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(context.tr('鏃犳硶鎵撳紑閾炬帴: $url')),
          backgroundColor: Colors.red,
        ),
      );
    }
  }

  Widget _buildContactGroup(BuildContext context, ThemeColors colors) {
    return _SettingGroup(
      title: '椤圭洰閾炬帴',
      subtitle: '闂鍙嶉涓庢簮浠ｇ爜',
      colors: colors,
      children: [
        _SettingRow(
          icon: Icons.forum,
          title: '闂鍙嶉',
          subtitle: '鎻愪氦 Bug 鎴栧姛鑳藉缓璁?,
          trailing: Icon(Icons.open_in_new, size: 18, color: colors.textHint),
          colors: colors,
          onTap: () =>
              _openUrl(context, 'https://github.com/XiaoC-pro/lume/issues'),
        ),
        _SettingDivider(colors: colors),
        _SettingRow(
          icon: Icons.language,
          title: '椤圭洰涓婚〉',
          subtitle: 'release 鐗堟湰涓庢洿鏂拌鏄?,
          trailing: Icon(Icons.open_in_new, size: 18, color: colors.textHint),
          colors: colors,
          onTap: () =>
              _openUrl(context, 'https://github.com/XiaoC-pro/lume/releases'),
        ),
        _SettingDivider(colors: colors),
        _SettingRow(
          icon: Icons.code,
          title: '寮€婧愪粨搴?,
          subtitle: '鏌ョ湅婧愪唬鐮?,
          trailing: Icon(Icons.open_in_new, size: 18, color: colors.textHint),
          colors: colors,
          onTap: () => _openUrl(context, 'https://github.com/XiaoC-pro/lume'),
        ),
      ],
    );
  }
}
