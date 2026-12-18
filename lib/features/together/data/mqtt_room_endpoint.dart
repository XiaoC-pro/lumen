import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math';

import '../domain/room_protocol.dart';
import 'lume_room_server.dart';

/// 通过公共 MQTT 服务器（MQTT 3.1.1 over WebSocket）传输一起听房间消息。
///
/// 跨网络一起听原本需要自建 `server/lume-relay`；但用户手头没有公网服务器时
/// 就完全用不了。公共 MQTT broker（broker.emqx.io、test.mosquitto.org）免费
/// 且无需注册，任意两个设备订阅同一个 topic 就能互通。这里用纯 Dart 的
/// WebSocket 实现一个最小 MQTT 客户端，不引入任何新依赖。
///
/// 消息仍然复用 [RoomProtocol] 的信封格式；broker 只负责转发，不做房间逻辑。
/// 房主/房客的角色由 `joinData['host'] == true` 决定。
class MqttRoomEndpoint implements RoomEndpoint {
  MqttRoomEndpoint._(this._uri, this._roomId, this.clientId, this._isHost);

  final Uri _uri;
  final String _roomId;
  final bool _isHost;

  @override
  final String clientId;

  String _clientName = '';
  Map<String, dynamic> _joinData = const {};

  @override
  String get clientName => _clientName;

  final StreamController<RoomEnvelope> _events =
      StreamController<RoomEnvelope>.broadcast();
  final StreamController<bool> _status = StreamController<bool>.broadcast();

  WebSocket? _socket;
  Timer? _retryTimer;
  Timer? _pingTimer;
  Timer? _presenceTimer;
  Completer<void>? _connackCompleter;
  int _retry = 0;
  bool _closed = false;
  bool _connackOk = false;
  int _packetId = 0;
  final List<int> _rx = [];
  final Map<String, _MemberCache> _memberCache = {};

  /// 连接状态流：true = 在线，false = 断开（正在重连）。
  Stream<bool> get status => _status.stream;

  @override
  bool get connected => _socket != null && _connackOk && !_closed;

  @override
  Stream<RoomEnvelope> get events => _events.stream;

  String get _topic => 'lume/v1/room/$_roomId';

  /// 建立连接。`uri` 形如 `mqtts://broker.emqx.io:8084/mqtt`
  /// （mqtt 走 ws，mqtts 走 wss）。
  static Future<MqttRoomEndpoint> connect({
    required Uri uri,
    required String roomId,
    required String clientId,
    required String clientName,
    Map<String, dynamic>? joinData,
    Duration timeout = const Duration(seconds: 8),
  }) async {
    final endpoint = MqttRoomEndpoint._(
      uri,
      roomId,
      clientId,
      joinData?['host'] == true,
    )
      .._clientName = clientName
      .._joinData = joinData ?? const {};
    await endpoint._open(timeout);
    return endpoint;
  }

  Future<void> _open(Duration timeout) async {
    final socket = await WebSocket.connect(
      _wsUri(_uri).toString(),
      protocols: const ['mqtt'],
    ).timeout(timeout);
    socket.pingInterval = const Duration(seconds: 20);
    _socket = socket;
    _retry = 0;
    _connackOk = false;
    _rx.clear();
    _bind(socket);
    final connack = Completer<void>();
    _connackCompleter = connack;
    _sendConnect();
    await connack.future.timeout(
      timeout,
      onTimeout: () => throw TimeoutException('MQTT 服务器无应答'),
    );
    _sendSubscribe();
    _startTimers();
    _emitStatus(true);
    // 给调用方一点时间把事件流监听绑定好，再发 hello：
    // 房主收到 hello 会立刻回 anchor，太早发可能在监听挂上之前就被丢掉。
    Timer(const Duration(milliseconds: 80), () {
      if (_closed || !_connackOk) return;
      _sendJoin();
      if (!_isHost) _sendTimeSyncProbe();
    });
  }

  Uri _wsUri(Uri uri) {
    final scheme = uri.scheme.toLowerCase();
    final bool secure = scheme == 'mqtts' || scheme == 'wss';
    final int port = uri.hasPort ? uri.port : (secure ? 8084 : 8083);
    var path = uri.path;
    if (path.isEmpty || path == '/') path = '/mqtt';
    return Uri(
      scheme: secure ? 'wss' : 'ws',
      host: uri.host,
      port: port,
      path: path,
    );
  }

  void _bind(WebSocket socket) {
    socket.listen(
      (Object? raw) {
        if (raw is List<int>) {
          _rx.addAll(raw);
        } else if (raw is String) {
          _rx.addAll(utf8.encode(raw));
        } else {
          return;
        }
        _drainRx();
      },
      onDone: () {
        if (identical(_socket, socket)) _onLost();
      },
      onError: (Object _) {
        if (identical(_socket, socket)) _onLost();
      },
      cancelOnError: true,
    );
  }

  void _drainRx() {
    while (true) {
      if (_rx.length < 2) return;
      var multiplier = 1;
      var remaining = 0;
      var idx = 1;
      var complete = false;
      while (idx < _rx.length && idx <= 4) {
        final digit = _rx[idx];
        remaining += (digit & 0x7f) * multiplier;
        multiplier *= 128;
        idx += 1;
        if ((digit & 0x80) == 0) {
          complete = true;
          break;
        }
      }
      if (!complete) return;
      if (_rx.length < idx + remaining) return;
      final header = _rx[0];
      final body = _rx.sublist(idx, idx + remaining);
      _rx.removeRange(0, idx + remaining);
      try {
        _handlePacket(header, body);
      } catch (_) {}
    }
  }

  void _handlePacket(int header, List<int> body) {
    final type = header >> 4;
    if (type == 2) {
      // CONNACK
      if (body.length < 2) return;
      if (body[1] == 0) {
        _connackOk = true;
        if (_connackCompleter != null && !_connackCompleter!.isCompleted) {
          _connackCompleter!.complete();
        }
      } else {
        if (_connackCompleter != null && !_connackCompleter!.isCompleted) {
          _connackCompleter!.completeError(
            StateError('MQTT 服务器拒绝连接（${body[1]}）'),
          );
        }
        _onLost();
      }
      return;
    }
    if (type == 3) {
      _handlePublish(header, body);
    }
  }

  void _handlePublish(int header, List<int> body) {
    if (body.length < 2) return;
    final topicLen = (body[0] << 8) | body[1];
    final topicEnd = 2 + topicLen;
    if (body.length < topicEnd) return;
    final topic = utf8.decode(
      body.sublist(2, topicEnd),
      allowMalformed: true,
    );
    if (topic != _topic) return;
    var offset = topicEnd;
    final qos = (header >> 1) & 0x3;
    if (qos > 0) offset += 2;
    if (body.length < offset) return;
    final text = utf8.decode(body.sublist(offset), allowMalformed: true);
    final envelope = parseRoomMessage(text);
    if (envelope == null) return;
    final fromSelf = envelope.from.isNotEmpty && envelope.from == clientId;

    switch (envelope.type) {
      case RoomMessageType.hello:
        if (!fromSelf) _emit(envelope);
        return;
      case RoomMessageType.timeSync:
        if (_isHost && !fromSelf) {
          final t0 = envelope.data['t0'] ?? envelope.ts;
          final now = RoomProtocol.nowMs();
          _publish(
            RoomMessageType.timeSyncReply,
            data: {'t0': t0, 't1': now, 'serverMs': now},
          );
        }
        return;
      case RoomMessageType.timeSyncReply:
        if (!_isHost && !fromSelf) _emit(envelope);
        return;
      case RoomMessageType.chatSend:
        _emit(
          RoomEnvelope(
            version: RoomProtocol.version,
            type: RoomMessageType.chatMessage,
            seq: envelope.seq,
            ts: envelope.ts,
            from: envelope.from,
            data: {
              'text': envelope.data['text']?.toString() ?? '',
              'name': envelope.data['name']?.toString() ?? '成员',
              'senderId': envelope.from,
              'senderName': envelope.data['name']?.toString() ?? '成员',
            },
          ),
        );
        return;
      case RoomMessageType.reportState:
        _cacheMember(envelope);
        _emit(envelope);
        _emitPresence();
        return;
    }
    if (fromSelf) return;
    _emit(envelope);
  }

  void _cacheMember(RoomEnvelope envelope) {
    final raw = envelope.data['member'];
    if (raw is! Map) return;
    final member = Map<String, dynamic>.from(raw);
    final id = member['id']?.toString() ?? envelope.from;
    if (id.isEmpty) return;
    _memberCache[id] = _MemberCache(member, RoomProtocol.nowMs());
  }

  void _emitPresence() {
    if (_closed || _events.isClosed) return;
    final now = RoomProtocol.nowMs();
    _memberCache.removeWhere((_, entry) => now - entry.lastSeenMs > 30000);
    final entries = _memberCache.values.toList()
      ..sort(
        (a, b) => _intOf(a.member['joinedAtMs'])
            .compareTo(_intOf(b.member['joinedAtMs'])),
      );
    _emit(
      RoomEnvelope(
        version: RoomProtocol.version,
        type: RoomMessageType.presence,
        seq: 0,
        ts: now,
        from: 'server',
        data: {
          'members': entries.map((e) => e.member).toList(growable: false),
          'roomId': _roomId,
        },
      ),
    );
  }

  static int _intOf(Object? value) {
    if (value is int) return value;
    if (value is num) return value.round();
    return int.tryParse(value?.toString() ?? '') ?? 0;
  }

  void _emit(RoomEnvelope envelope) {
    if (_closed || _events.isClosed) return;
    _events.add(envelope);
  }

  void _emitStatus(bool online) {
    if (!_status.isClosed) _status.add(online);
  }

  void _sendJoin() {
    _publish(
      RoomMessageType.hello,
      data: {
        'name': _clientName,
        'roomId': _roomId,
        ..._joinData,
      },
    );
  }

  void _sendTimeSyncProbe() {
    _publish(
      RoomMessageType.timeSync,
      data: {'t0': RoomProtocol.nowMs()},
    );
  }

  @override
  void send(String type, {Map<String, dynamic>? data, int seq = 0}) {
    if (type == RoomMessageType.reportState) {
      final member = data?['member'];
      if (member is Map) {
        final m = Map<String, dynamic>.from(member);
        final id = m['id']?.toString() ?? clientId;
        if (id.isNotEmpty) {
          _memberCache[id] = _MemberCache(m, RoomProtocol.nowMs());
        }
      }
    }
    _publish(type, data: data, seq: seq);
  }

  void _publish(String type, {Map<String, dynamic>? data, int seq = 0}) {
    if (_closed) return;
    final text = RoomProtocol.encode(
      type: type,
      seq: seq,
      from: clientId,
      data: data,
    );
    _sendPacket(0x30, [..._mqttString(_topic), ...utf8.encode(text)]);
  }

  void _sendConnect() {
    final body = <int>[
      ..._mqttString('MQTT'),
      0x04, // protocol level 3.1.1
      0x02, // clean session
      0x00, 0x1e, // keepalive 30s
      ..._mqttString(clientId),
    ];
    _sendPacket(0x10, body);
  }

  void _sendSubscribe() {
    _packetId = (_packetId % 65535) + 1;
    final body = <int>[
      (_packetId >> 8) & 0xff,
      _packetId & 0xff,
      ..._mqttString(_topic),
      0x00,
    ];
    _sendPacket(0x82, body);
  }

  void _sendPacket(int header, List<int> body) {
    final socket = _socket;
    if (socket == null || _closed) return;
    try {
      socket.add(<int>[
        header,
        ..._encodeRemainingLength(body.length),
        ...body,
      ]);
    } catch (_) {}
  }

  List<int> _encodeRemainingLength(int length) {
    final out = <int>[];
    var x = length;
    do {
      var digit = x % 128;
      x ~/= 128;
      if (x > 0) digit |= 0x80;
      out.add(digit);
    } while (x > 0);
    return out;
  }

  List<int> _mqttString(String value) {
    final bytes = utf8.encode(value);
    return [(bytes.length >> 8) & 0xff, bytes.length & 0xff, ...bytes];
  }

  void _startTimers() {
    _pingTimer?.cancel();
    _pingTimer = Timer.periodic(
      const Duration(seconds: 20),
      (_) => _sendPacket(0xc0, const []),
    );
    _presenceTimer?.cancel();
    _presenceTimer = Timer.periodic(
      const Duration(seconds: 5),
      (_) => _emitPresence(),
    );
  }

  void _onLost() {
    if (_closed) return;
    final socket = _socket;
    _socket = null;
    _connackOk = false;
    _pingTimer?.cancel();
    _pingTimer = null;
    _presenceTimer?.cancel();
    _presenceTimer = null;
    final completer = _connackCompleter;
    if (completer != null && !completer.isCompleted) {
      completer.completeError(StateError('MQTT 连接已断开'));
    }
    try {
      socket?.close();
    } catch (_) {}
    _emitStatus(false);
    _scheduleRetry();
  }

  void _scheduleRetry() {
    _retryTimer?.cancel();
    final delayMs = min(8000, 700 * (1 << min(_retry, 4)));
    _retryTimer = Timer(Duration(milliseconds: delayMs), () {
      _retryTimer = null;
      if (_closed) return;
      _retry += 1;
      unawaited(_reconnect());
    });
  }

  Future<void> _reconnect() async {
    try {
      await _open(const Duration(seconds: 8));
    } catch (_) {
      if (!_closed) {
        try {
          await _socket?.close();
        } catch (_) {}
        _scheduleRetry();
      }
    }
  }

  @override
  Future<void> close() async {
    if (_closed) return;
    _closed = true;
    _retryTimer?.cancel();
    _pingTimer?.cancel();
    _presenceTimer?.cancel();
    _retryTimer = null;
    _pingTimer = null;
    _presenceTimer = null;
    final socket = _socket;
    _socket = null;
    _connackOk = false;
    try {
      socket?.add(<int>[0xe0, 0x00]);
    } catch (_) {}
    try {
      await socket?.close(WebSocketStatus.normalClosure);
    } catch (_) {}
    if (!_events.isClosed) await _events.close();
    if (!_status.isClosed) await _status.close();
  }
}

class _MemberCache {
  const _MemberCache(this.member, this.lastSeenMs);

  final Map<String, dynamic> member;
  final int lastSeenMs;
}
