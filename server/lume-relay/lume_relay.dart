// Lume 一起听 · 公网中继（零依赖，单文件 Dart）
//
//   dart run lume_relay.dart --port 47830 --public-url http://relay.example.com:47830
//
// 它做的事只有一件：把「一起听」的房间消息在多个客户端之间转发，并保证
// 同一时刻只有一个房主在发锚点（playback_state）。音频永远不经过这里 ——
// 每台设备自己去源站取流、自己解码，所以带宽几乎为零，一台 1 核小鸡能扛
// 上百个房间。
//
// 协议与 App 内 `lib/features/together/domain/room_protocol.dart` 完全一致：
//   {"v":1,"t":"playback_state","seq":12,"ts":1734180000123,"from":"<clientId>","d":{...}}
//
// HTTP 接口（方便排错 / 做监控）：
//   GET /healthz              存活 + 房间数
//   GET /rooms                房间列表
//   GET /room/<id>            房间详情（成员、房主、当前锚点）
//   GET /room/<id>/state      只取当前播放锚点
// WebSocket：
//   ws(s)://host:port/room/<id>   App 走这个路径（与 joinRelay 拼出来的一致）

import 'dart:async';
import 'dart:convert';
import 'dart:io';

const int protocolVersion = 1;
const Duration heartbeatInterval = Duration(seconds: 15);
const Duration peerTimeout = Duration(seconds: 45);
const Duration emptyRoomTtl = Duration(minutes: 30);
const int chatRingSize = 50;

// ---------------------------------------------------------------------------
// 消息类型（与 App 侧 RoomMessageType 对齐）
// ---------------------------------------------------------------------------
class T {
  static const hello = 'join_room';
  static const presence = 'presence_update';
  static const timeSync = 'time_sync';
  static const chatSend = 'chat_send';
  static const command = 'room_command';
  static const reportState = 'member_state';

  static const roomUpdate = 'room_update';
  static const playbackState = 'playback_state';
  static const queueSnapshot = 'queue_snapshot';
  static const chatMessage = 'chat_message';
  static const timeSyncReply = 'time_sync_reply';
  static const system = 'system_message';
  static const kicked = 'kicked';
  static const error = 'error';
  static const ping = 'ping';
  static const pong = 'pong';
}

int nowMs() => DateTime.now().millisecondsSinceEpoch;

/// 一封信封。
class Envelope {
  Envelope({
    required this.type,
    this.seq = 0,
    this.ts = 0,
    this.from = '',
    Map<String, dynamic>? data,
  }) : data = data ?? const <String, dynamic>{};

  final String type;
  final int seq;
  final int ts;
  final String from;
  final Map<String, dynamic> data;

  static Envelope? decode(Object? raw) {
    try {
      final text = raw is String ? raw : utf8.decode((raw as List<int>));
      final map = jsonDecode(text);
      if (map is! Map) return null;
      final type = map['t']?.toString();
      if (type == null || type.isEmpty) return null;
      final data = map['d'];
      return Envelope(
        type: type,
        seq: _int(map['seq']),
        ts: _int(map['ts']),
        from: map['from']?.toString() ?? '',
        data: data is Map ? Map<String, dynamic>.from(data) : const {},
      );
    } catch (_) {
      return null;
    }
  }

  String encode({int? seq, String? from}) => jsonEncode({
        'v': protocolVersion,
        't': type,
        'seq': seq ?? this.seq,
        'ts': nowMs(),
        if ((from ?? this.from).isNotEmpty) 'from': from ?? this.from,
        if (data.isNotEmpty) 'd': data,
      });

  int get version => protocolVersion;

  static int _int(Object? v) {
    if (v is int) return v;
    if (v is num) return v.round();
    return int.tryParse(v?.toString() ?? '') ?? 0;
  }
}

/// 一个连着中继的客户端。
class Peer {
  Peer(this.socket, this.remote);

  final WebSocket socket;
  final String remote;
  String id = '';
  String name = '';
  String state = 'buffering';
  int latencyMs = 0;
  int joinedAtMs = nowMs();
  int lastSeenMs = nowMs();
  bool get identified => id.isNotEmpty;

  void send(String type, {Map<String, dynamic>? data, int seq = 0, String from = 'relay'}) {
    try {
      socket.add(Envelope(type: type, seq: seq, from: from, data: data).encode());
    } catch (_) {
      // 发送失败交给 close 处理
    }
  }

  Map<String, dynamic> toMember({required bool isHost}) => {
        'id': id,
        'name': name,
        'isHost': isHost,
        'state': state,
        'latencyMs': latencyMs,
        'joinedAtMs': joinedAtMs,
        'lastSeenMs': lastSeenMs,
      };
}

/// 一个房间：一组客户端 + 权威锚点。
class Room {
  Room(this.id);

  final String id;
  final Map<String, Peer> peers = <String, Peer>{};
  final List<Map<String, dynamic>> chat = <Map<String, dynamic>>[];
  Map<String, dynamic>? anchor;
  String hostId = '';
  int seq = 0;
  int createdAtMs = nowMs();
  int touchedAtMs = nowMs();

  bool get isEmpty => peers.isEmpty;

  Peer? get host => hostId.isEmpty ? null : peers[hostId];

  int nextSeq() => ++seq;

  void touch() => touchedAtMs = nowMs();

  List<Map<String, dynamic>> membersJson() => [
        for (final peer in peers.values)
          peer.toMember(isHost: peer.id == hostId),
      ];

  /// 房主走了就顺位把房主交给最早进来的那个人，避免房间变哑巴。
  Peer? promoteHost() {
    final candidates = peers.values.toList()
      ..sort((a, b) => a.joinedAtMs.compareTo(b.joinedAtMs));
    final next = candidates.isEmpty ? null : candidates.first;
    if (next == null) {
      hostId = '';
    } else {
      hostId = next.id;
    }
    return next;
  }
}

// ---------------------------------------------------------------------------
// 中继主体
// ---------------------------------------------------------------------------
class Relay {
  Relay({this.port = 47830, this.bindAddress = '0.0.0.0', this.maxRooms = 500});

  final int port;
  final String bindAddress;
  final int maxRooms;

  final Map<String, Room> _rooms = <String, Room>{};
  HttpServer? _server;
  Timer? _ticker;
  final int _startedAtMs = nowMs();
  int _totalJoins = 0;

  Future<void> start() async {
    final server = await HttpServer.bind(bindAddress, port, shared: false);
    _server = server;
    _log('中继已启动：ws://$bindAddress:$port/room/<房号>');
    _ticker = Timer.periodic(heartbeatInterval, (_) => _heartbeat());
    await for (final request in server) {
      unawaited(_handle(request));
    }
  }

  Future<void> stop() async {
    _ticker?.cancel();
    for (final room in _rooms.values.toList()) {
      for (final peer in room.peers.values.toList()) {
        try {
          await peer.socket.close(WebSocketStatus.goingAway);
        } catch (_) {}
      }
    }
    _rooms.clear();
    await _server?.close(force: true);
  }

  // -------------------------------------------------------------------------
  // HTTP / WS 入口
  // -------------------------------------------------------------------------
  Future<void> _handle(HttpRequest request) async {
    final path = request.uri.path;
    try {
      if (path == '/healthz') {
        return _json(request, {
          'ok': true,
          'rooms': _rooms.length,
          'peers': _rooms.values.fold<int>(0, (sum, r) => sum + r.peers.length),
          'uptimeMs': nowMs() - _startedAtMs,
          'totalJoins': _totalJoins,
        });
      }
      if (path == '/rooms') {
        return _json(request, {
          'rooms': [
            for (final room in _rooms.values)
              {
                'roomId': room.id,
                'members': room.peers.length,
                'host': room.host?.name ?? '',
                'hasAnchor': room.anchor != null,
                'touchedAtMs': room.touchedAtMs,
              }
          ],
        });
      }
      if (path.startsWith('/room/')) {
        final segments = request.uri.pathSegments; // room/<id>[/state]
        final id = segments.length >= 2 ? segments[1].toUpperCase() : '';
        final room = _rooms[id];
        if (request.uri.path.endsWith('/state')) {
          if (room == null) return _json(request, {'error': 'room_not_found'}, 404);
          return _json(request, {
            'roomId': room.id,
            'serverMs': nowMs(),
            'anchor': room.anchor,
          });
        }
        if (WebSocketTransformer.isUpgradeRequest(request)) {
          await _upgrade(request, id);
          return;
        }
        if (room == null) return _json(request, {'error': 'room_not_found'}, 404);
        return _json(request, {
          'roomId': room.id,
          'host': room.host?.name ?? '',
          'members': room.membersJson(),
          'anchor': room.anchor,
          'serverMs': nowMs(),
        });
      }
      // 也接受 /ws?room=XXXX 这种老写法
      if (path == '/ws' && WebSocketTransformer.isUpgradeRequest(request)) {
        final id = (request.uri.queryParameters['room'] ?? '').toUpperCase();
        if (id.isEmpty) {
          return _json(request, {'error': 'missing_room'}, 400);
        }
        await _upgrade(request, id);
        return;
      }
      _json(request, {'error': 'not_found', 'path': path}, 404);
    } catch (error) {
      _log('请求失败 $path：$error');
      try {
        _json(request, {'error': '$error'}, 500);
      } catch (_) {}
    }
  }

  void _json(HttpRequest request, Map<String, dynamic> body, [int status = 200]) {
    request.response
      ..statusCode = status
      ..headers.contentType = ContentType.json
      ..headers.set('access-control-allow-origin', '*')
      ..write(jsonEncode(body))
      ..close();
  }

  Future<void> _upgrade(HttpRequest request, String roomId) async {
    if (roomId.isEmpty) {
      return _json(request, {'error': 'missing_room'}, 400);
    }
    if (!_rooms.containsKey(roomId) && _rooms.length >= maxRooms) {
      return _json(request, {'error': 'too_many_rooms'}, 503);
    }
    final socket = await WebSocketTransformer.upgrade(request);
    socket.pingInterval = heartbeatInterval;
    final remote = request.connectionInfo?.remoteAddress.address ?? '?';
    final peer = Peer(socket, remote);
    socket.listen(
      (Object? raw) => _onMessage(roomId, peer, raw),
      onDone: () => _drop(roomId, peer, '连接关闭'),
      onError: (Object error) => _drop(roomId, peer, '连接异常：$error'),
      cancelOnError: true,
    );
  }

  // -------------------------------------------------------------------------
  // 消息处理
  // -------------------------------------------------------------------------
  void _onMessage(String roomId, Peer peer, Object? raw) {
    final envelope = Envelope.decode(raw);
    if (envelope == null) return;
    peer.lastSeenMs = nowMs();
    final room = _rooms.putIfAbsent(roomId, () {
      _log('房间 $roomId 创建');
      return Room(roomId);
    });
    room.touch();

    switch (envelope.type) {
      case T.hello:
        _join(room, peer, envelope);
      case T.timeSync:
        peer.send(T.timeSyncReply, data: {
          't0': envelope.data['t0'] ?? envelope.ts,
          't1': nowMs(),
          'serverMs': nowMs(),
        });
      case T.reportState:
        _onMemberState(room, peer, envelope);
      case T.chatSend:
        _onChat(room, peer, envelope);
      case T.playbackState:
        _onPlayback(room, peer, envelope);
      case T.command:
        _onCommand(room, peer, envelope);
      case T.ping:
        peer.send(T.pong, seq: envelope.seq);
      case T.pong:
        break;
      default:
        _relayExcept(room, peer, envelope);
    }
  }

  void _join(Room room, Peer peer, Envelope envelope) {
    if (peer.identified) {
      // 同一条连接重复 join：忽略
      return;
    }
    if (envelope.from.isEmpty) {
      peer.send(T.error, data: {'text': '缺少客户端标识'});
      unawaited(peer.socket.close(WebSocketStatus.policyViolation));
      return;
    }
    final name = (envelope.data['name']?.toString() ?? '').trim();
    final wantsHost = envelope.data['host'] == true;

    // 同 id 重连：顶掉旧连接，别在成员表里留幽灵
    final previous = room.peers[envelope.from];
    if (previous != null) {
      unawaited(previous.socket.close(WebSocketStatus.goingAway));
    }

    peer
      ..id = envelope.from
      ..name = name.isEmpty ? '成员${room.peers.length + 1}' : name
      ..joinedAtMs = nowMs();
    room.peers[peer.id] = peer;
    _totalJoins++;

    if (wantsHost) {
      room.hostId = peer.id;
    } else if (room.hostId.isEmpty || !room.peers.containsKey(room.hostId)) {
      room.hostId = peer.id;
    }

    peer.send(T.roomUpdate, seq: room.nextSeq(), data: {
      'roomId': room.id,
      'roomName': '一起听',
      'host': room.host?.name ?? '',
      'v': protocolVersion,
      'selfIsHost': room.hostId == peer.id,
      'members': room.membersJson(),
    });
    final anchor = room.anchor;
    if (anchor != null) {
      peer.send(T.playbackState, seq: room.nextSeq(), data: {'anchor': anchor});
    }
    for (final message in room.chat) {
      peer.send(T.chatMessage, data: message);
    }
    _broadcast(room, T.system, data: {'text': '${peer.name} 加入了一起听'});
    _broadcastPresence(room);
    _log('${room.id}: ${peer.name}（${peer.remote}）进房，共 ${room.peers.length} 人');
  }

  void _onPlayback(Room room, Peer peer, Envelope envelope) {
    final raw = envelope.data['anchor'] ?? envelope.data;
    if (raw is! Map) return;
    // 只有房主的锚点算数：房客的播放状态通过 room_command 请求，不直接改房间状态
    if (peer.id != room.hostId) return;
    room.anchor = Map<String, dynamic>.from(raw);
    _relayExcept(room, peer, Envelope(
      type: T.playbackState,
      seq: room.nextSeq(),
      from: peer.id,
      data: {'anchor': room.anchor},
    ));
  }

  void _onCommand(Room room, Peer peer, Envelope envelope) {
    final host = room.host;
    if (host == null) return;
    if (peer.id == room.hostId) {
      // 房主自己发起的控制（比如「全部暂停」）广播给房客
      _relayExcept(room, peer, envelope);
      return;
    }
    host.send(T.command, seq: room.nextSeq(), from: peer.id, data: envelope.data);
  }

  void _onChat(Room room, Peer peer, Envelope envelope) {
    final text = (envelope.data['text']?.toString() ?? '').trim();
    if (text.isEmpty) return;
    if (text.length > 500) return;
    final message = {
      'id': '${nowMs()}-${peer.id.hashCode}',
      'senderId': peer.id,
      'senderName': peer.name,
      'name': peer.name,
      'text': text,
      'atServerMs': nowMs(),
    };
    room.chat.add(message);
    if (room.chat.length > chatRingSize) room.chat.removeAt(0);
    _broadcast(room, T.chatMessage, data: message);
  }

  void _onMemberState(Room room, Peer peer, Envelope envelope) {
    final raw = envelope.data['member'];
    if (raw is Map) {
      peer.state = raw['state']?.toString() ?? peer.state;
      final latency = raw['latencyMs'];
      if (latency is int) peer.latencyMs = latency;
      if (latency is num) peer.latencyMs = latency.round();
    }
    _relayExcept(room, peer, Envelope(
      type: T.reportState,
      seq: room.nextSeq(),
      from: peer.id,
      data: envelope.data,
    ));
    _broadcastPresence(room);
  }

  void _relayExcept(Room room, Peer sender, Envelope envelope) {
    for (final peer in room.peers.values) {
      if (identical(peer, sender)) continue;
      peer.send(envelope.type, seq: room.nextSeq(), from: envelope.from, data: envelope.data);
    }
  }

  void _broadcast(Room room, String type, {Map<String, dynamic>? data, String from = 'relay'}) {
    for (final peer in room.peers.values) {
      peer.send(type, seq: room.nextSeq(), from: from, data: data);
    }
  }

  void _broadcastPresence(Room room) {
    final members = room.membersJson();
    for (final peer in room.peers.values) {
      peer.send(T.presence, seq: room.nextSeq(), data: {
        'roomId': room.id,
        'host': room.host?.name ?? '',
        'selfIsHost': room.hostId == peer.id,
        'members': members,
      });
    }
  }

  void _drop(String roomId, Peer peer, String reason) {
    final room = _rooms[roomId];
    if (room == null) return;
    if (!identical(room.peers[peer.id], peer)) return;
    room.peers.remove(peer.id);
    room.touch();
    _log('${room.id}: ${peer.name.isEmpty ? peer.remote : peer.name} 离开（$reason），剩 ${room.peers.length} 人');
    if (room.peers.isEmpty) return;
    if (room.hostId == peer.id) {
      final next = room.promoteHost();
      if (next != null) {
        _broadcast(room, T.system, data: {'text': '房主离开了，${next.name} 成为新房主'});
      }
    } else {
      _broadcast(room, T.system, data: {'text': '${peer.name} 离开了一起听'});
    }
    _broadcastPresence(room);
  }

  /// 心跳：踢掉超时的连接，回收空房间。
  void _heartbeat() {
    final now = nowMs();
    for (final room in _rooms.values.toList()) {
      for (final peer in room.peers.values.toList()) {
        if (now - peer.lastSeenMs > peerTimeout.inMilliseconds) {
          _drop(room.id, peer, '心跳超时');
          unawaited(peer.socket.close(WebSocketStatus.goingAway));
        } else {
          peer.send(T.ping);
        }
      }
      if (room.isEmpty && now - room.touchedAtMs > emptyRoomTtl.inMilliseconds) {
        _rooms.remove(room.id);
        _log('房间 ${room.id} 空置回收');
      }
    }
  }

  void _log(String line) {
    final stamp = DateTime.now().toIso8601String().substring(11, 19);
    stdout.writeln('[$stamp] $line');
  }
}

String _argValue(List<String> args, String name, String fallback) {
  final index = args.indexOf('--$name');
  if (index >= 0 && index + 1 < args.length) return args[index + 1];
  final inline = args.firstWhere(
    (a) => a.startsWith('--$name='),
    orElse: () => '',
  );
  if (inline.isNotEmpty) return inline.split('=').skip(1).join('=');
  return fallback;
}

Future<void> main(List<String> args) async {
  final port = int.tryParse(_argValue(args, 'port', '47830')) ?? 47830;
  final bind = _argValue(args, 'bind', '0.0.0.0');
  final maxRooms = int.tryParse(_argValue(args, 'max-rooms', '500')) ?? 500;
  final relay = Relay(port: port, bindAddress: bind, maxRooms: maxRooms);

  ProcessSignal.sigint.watch().listen((_) async {
    stdout.writeln('\n收到退出信号，正在关闭…');
    await relay.stop();
    exit(0);
  });

  await relay.start();
}
