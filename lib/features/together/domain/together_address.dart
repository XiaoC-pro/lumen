/// 「一起听」地址输入解析。
///
/// 用户在房主 IP / 中继地址输入框里粘贴的内容形态很杂：
///  * `172.19.163.2`（只有 IP，端口走默认值）
///  * `172.19.163.2:47821`（IP:端口，UU 联机房界面显示的就是这种）
///  * `ws://172.19.163.2:47821/ws` / `http://1.2.3.4:47830`
///  * `[fe80::1]:47821`（IPv6 带方括号）
///  * `example.com` / `https://example.com/lume/`
///
/// 旧实现直接把输入拼在 `ws://$host:$port/ws` 里，粘贴带端口的 IP 就会得到
/// `ws://172.19.163.2:47821:47821/ws`，Dart 的 Uri 解析抛
/// `FormatException: Invalid port`。这里统一兜住，返回干净的 host/port。
class TogetherAddress {
  TogetherAddress._();

  /// 局域网默认 HTTP/WS 端口（LumeRoomServer.httpPort）。
  static const int defaultLanPort = 47821;

  /// 自建中继默认端口（server/lume-relay 的 --port）。
  static const int defaultRelayPort = 47830;

  /// 解析用户输入的「房主 IP」。
  ///
  /// 返回 host（不含方括号）和 port。输入非法时抛 [FormatException]。
  static ({String host, int port}) parseLanHost(
    String raw, {
    int defaultPort = defaultLanPort,
  }) {
    var text = raw.trim();
    if (text.isEmpty) {
      throw const FormatException('请输入房主 IP');
    }
    // 去掉协议、路径、查询串；协议本身对局域网意义不大。
    text = text.replaceFirst(RegExp(r'^[a-zA-Z][a-zA-Z0-9+.\-]*://'), '');
    final slash = text.indexOf('/');
    if (slash >= 0) text = text.substring(0, slash);
    final question = text.indexOf('?');
    if (question >= 0) text = text.substring(0, question);
    text = text.trim();
    if (text.isEmpty) {
      throw const FormatException('请输入房主 IP');
    }

    String host;
    int port = defaultPort;

    if (text.startsWith('[')) {
      // IPv6：[fe80::1] 或 [fe80::1]:47821
      final end = text.indexOf(']');
      if (end < 0) {
        throw FormatException('IPv6 地址缺少右括号：$raw');
      }
      host = text.substring(1, end);
      final rest = text.substring(end + 1);
      if (rest.startsWith(':')) {
        port = _parsePort(rest.substring(1), defaultPort);
      } else if (rest.isNotEmpty) {
        throw FormatException('地址格式不对：$raw');
      }
    } else {
      final colons = ':'.allMatches(text).length;
      if (colons == 1) {
        final idx = text.indexOf(':');
        host = text.substring(0, idx);
        port = _parsePort(text.substring(idx + 1), defaultPort);
      } else {
        // 0 个冒号：纯主机；多个冒号：裸 IPv6，不当作 host:port。
        host = text;
      }
    }

    host = host.trim();
    if (host.isEmpty) {
      throw const FormatException('请输入房主 IP');
    }
    return (host: host, port: port);
  }

  /// 把用户输入的中继地址规范化为 `ws(s)://host[:port]/path` 形式的 base。
  ///
  /// 没有协议时补 `http://`（没写端口时补默认 47830）。
  /// 返回的 URI 末尾不带 `/`，path 不以 `/` 结尾（空 path 为 ''）。
  static Uri parseRelayBase(String raw) {
    var text = raw.trim();
    if (text.isEmpty) {
      throw const FormatException('请先填写或选择中继服务器地址');
    }

    String scheme;
    String rest;
    final schemeMatch =
        RegExp(r'^([a-zA-Z][a-zA-Z0-9+.\-]*)://').firstMatch(text);
    if (schemeMatch != null) {
      scheme = schemeMatch.group(1)!.toLowerCase();
      rest = text.substring(schemeMatch.end);
      if (scheme == 'http') scheme = 'ws';
      if (scheme == 'https') scheme = 'wss';
      if (scheme != 'ws' &&
          scheme != 'wss' &&
          scheme != 'mqtt' &&
          scheme != 'mqtts') {
        throw FormatException('中继地址只支持 http/https/ws/wss/mqtt/mqtts：$raw');
      }
    } else {
      scheme = 'ws';
      rest = text;
    }

    final parsed = Uri.tryParse('$scheme://$rest');
    if (parsed == null || parsed.host.isEmpty) {
      throw FormatException('中继地址格式不对：$raw');
    }
    int port;
    if (parsed.hasPort) {
      port = parsed.port;
    } else if (schemeMatch == null) {
      // 用户只写了主机名：用自建中继默认端口。
      port = defaultRelayPort;
    } else if (scheme == 'wss') {
      port = 443;
    } else if (scheme == 'mqtts') {
      port = 8084;
    } else if (scheme == 'mqtt') {
      port = 8083;
    } else {
      port = 80;
    }
    if (port <= 0 || port > 65535) {
      throw FormatException('端口超出范围（1-65535）：$raw');
    }

    var path = parsed.path;
    while (path.endsWith('/')) {
      path = path.substring(0, path.length - 1);
    }
    if (path.isNotEmpty && !path.startsWith('/')) path = '/$path';

    return Uri(
      scheme: scheme,
      host: parsed.host,
      port: port,
      userInfo: parsed.userInfo,
      path: path,
    );
  }

  /// 拼出中继房间的 WebSocket URI（`[base]/room/{roomId}`）。
  ///
  /// MQTT 公共服务器（`mqtt://` / `mqtts://`）的 roomId 写在 topic 里，
  /// 不需要拼 `/room/` 路径，直接返回 broker base。
  static Uri relayRoomUri(String relayUrl, String roomId) {
    final base = parseRelayBase(relayUrl);
    if (base.scheme == 'mqtt' || base.scheme == 'mqtts') {
      return base;
    }
    final prefix = base.path.isEmpty ? '' : base.path;
    return base.replace(path: '$prefix/room/$roomId');
  }

  /// 用于界面展示的规范化中继地址（http/https 或 mqtt/mqtts 形式）。
  static String displayRelay(String raw) {
    final uri = parseRelayBase(raw);
    final scheme = uri.scheme == 'wss'
        ? 'https'
        : uri.scheme == 'ws'
            ? 'http'
            : uri.scheme;
    final defaultPort = switch (scheme) {
      'https' => 443,
      'http' => 80,
      // mqtt/mqtts 的端口是 WebSocket 端口，不同公共服务器各不相同，始终保留。
      _ => -1,
    };
    final portPart = uri.port == defaultPort ? '' : ':${uri.port}';
    final pathPart = uri.path.isEmpty ? '' : uri.path;
    return '$scheme://${uri.host}$portPart$pathPart';
  }

  static int _parsePort(String raw, int fallback) {
    final text = raw.trim();
    if (text.isEmpty) return fallback;
    final port = int.tryParse(text);
    if (port == null || port <= 0 || port > 65535) {
      throw FormatException('端口格式不对：$raw');
    }
    return port;
  }
}
