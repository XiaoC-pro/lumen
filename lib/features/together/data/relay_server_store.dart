import 'dart:convert';

import 'package:shared_preferences/shared_preferences.dart';

import '../domain/together_address.dart';

/// 用户保存过的一个中继服务器条目。
class RelayServerEntry {
  const RelayServerEntry({required this.name, required this.url});

  final String name;
  final String url;

  Map<String, dynamic> toJson() => {'name': name, 'url': url};

  static RelayServerEntry? fromJson(Object? raw) {
    if (raw is! Map) return null;
    final name = raw['name']?.toString().trim() ?? '';
    final url = raw['url']?.toString().trim() ?? '';
    if (url.isEmpty) return null;
    return RelayServerEntry(name: name.isEmpty ? url : name, url: url);
  }
}

/// 「跨网络（中继）」服务器列表的本地持久化。
///
/// 用户可以添加多个中继地址（自建服务器 / 朋友共享的服务器），在页面上
/// 直接下拉选择，不必每次都手敲地址；最后选中的地址也会记住。
class RelayServerStore {
  RelayServerStore._();

  static const String listKey = 'lume.together.relayServers.v1';
  static const String selectedKey = 'lume.together.relaySelectedUrl.v1';

  /// 内置公共一起听服务器：公共 MQTT broker，免费、无需注册、跨网络可用。
  static const List<RelayServerEntry> builtinPublicServers = [
    RelayServerEntry(
      name: 'EMQX 公共服务器（免费 · 跨网）',
      url: 'mqtts://broker.emqx.io:8084/mqtt',
    ),
    RelayServerEntry(
      name: 'Mosquitto 公共服务器（免费 · 跨网）',
      url: 'mqtts://test.mosquitto.org:8081/mqtt',
    ),
  ];

  /// 把内置公共服务器和用户保存的服务器合并去重（按规范化地址比较）。
  static List<RelayServerEntry> withBuiltins(List<RelayServerEntry> saved) {
    final seen = <String>{};
    final result = <RelayServerEntry>[];
    for (final entry in [...builtinPublicServers, ...saved]) {
      String canonical;
      try {
        canonical = TogetherAddress.displayRelay(entry.url);
      } catch (_) {
        continue;
      }
      if (!seen.add(canonical)) continue;
      result.add(RelayServerEntry(name: entry.name, url: canonical));
    }
    return result;
  }

  static Future<List<RelayServerEntry>> load() async {
    final prefs = await SharedPreferences.getInstance();
    final raw = prefs.getString(listKey);
    if (raw == null || raw.isEmpty) return const [];
    try {
      final decoded = jsonDecode(raw);
      if (decoded is! List) return const [];
      return decoded
          .map(RelayServerEntry.fromJson)
          .whereType<RelayServerEntry>()
          .toList(growable: false);
    } catch (_) {
      return const [];
    }
  }

  static Future<List<RelayServerEntry>> add({
    required String name,
    required String url,
  }) async {
    final trimmed = url.trim();
    final list = (await load()).toList();
    if (trimmed.isNotEmpty) {
      list.removeWhere((entry) => entry.url == trimmed);
      list.add(
        RelayServerEntry(
          name: name.trim().isEmpty ? trimmed : name.trim(),
          url: trimmed,
        ),
      );
    }
    await _saveList(list);
    return list;
  }

  static Future<List<RelayServerEntry>> removeByUrl(String url) async {
    final list = (await load()).toList()
      ..removeWhere((entry) => entry.url == url.trim());
    await _saveList(list);
    return list;
  }

  static Future<void> _saveList(List<RelayServerEntry> list) async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString(
      listKey,
      jsonEncode(list.map((entry) => entry.toJson()).toList(growable: false)),
    );
  }

  static Future<String> loadSelected() async {
    final prefs = await SharedPreferences.getInstance();
    return prefs.getString(selectedKey)?.trim() ?? '';
  }

  static Future<void> saveSelected(String url) async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString(selectedKey, url.trim());
  }
}
