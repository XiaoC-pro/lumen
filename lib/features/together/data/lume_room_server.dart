import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math';

import '../domain/room_models.dart';
import '../domain/room_protocol.dart';

/// 房间端点：把「和房间服务器说话」这件事抽象成同一套接口。
///
/// 两种实现：
///  * [WebSocketRoomEndpoint] —— 房客，连别人的服务器（局域网房主或公网中继）；
///  * [LocalRoomEndpoint]    —— 房主，直接在本进程里和内嵌服务器对话，不绕网卡。
///
/// 房主模式之所以不自己连自己的 WebSocket，是因为 iOS 后台会冻结 socket，
/// 自带服务器的本地回环连接经常先于播放器死掉，导致「房主被自己踢出房间」。
abstract class RoomEndpoint {
  String get clientId;

  String get clientName;

  /// 服务器下发的消息（已解码）。
  Stream<RoomEnvelope> get events;

  bool get connected;

  void send(String type, {Map<String, dynamic>? data, int seq = 0});

  Future<void> close();
}

/// 房客端点：一条 WebSocket 连接 + 心跳 + 自动重连。
class WebSocketRoomEndpoint implements RoomEndpoint {
  WebSocketRoomEndpoint._(this._uri, this.clientId);

  final Uri _uri;

  /// 进房时随 join_room 一起带过去的附加字段，例如中继房主的 `{'host': true}`。
  Map<String, dynamic> _joinData = const {};

  @override
  final String clientId;

  String _clientName = '';

  @override
  String get clientName => _clientName;

  final StreamController<RoomEnvelope> _events =
      StreamController<RoomEnvelope>.broadcast();
  final StreamController<bool> _status = StreamController<bool>.broadcast();

  WebSocket? _socket;
  Timer? _retryTimer;
  int _retry = 0;
  bool _closed = false;

  /// 连接状态流：true = 在线，false = 断开（正在重连）。
  Stream<bool> get status => _status.stream;

  @override
  bool get connected => _socket != null && !_closed;

  @override
  Stream<RoomEnvelope> get events => _events.stream;

  /// 建立连接。`uri` 形如 `ws://192.168.1.7:47821/ws`。
  static Future<WebSocketRoomEndpoint> connect({
    required Uri uri,
    required String clientId,
    required String clientName,
    Map<String, dynamic>? joinData,
    Duration timeout = const Duration(seconds: 8),
  }) async {
    final endpoint = WebSocketRoomEndpoint._(uri, clientId)
      .._clientName = clientName
      .._joinData = joinData ?? const {};
    await endpoint._open(timeout);
    return endpoint;
  }

  Future<void> _open(Duration timeout) async {
    final socket = await WebSocket.connect(_uri.toString()).timeout(timeout);
    socket.pingInterval = RoomProtocol.heartbeatInterval;
    _socket = socket;
    _retry = 0;
    _bind(socket);
    _emitStatus(true);
    _sendJoin();
  }

  void _bind(WebSocket socket) {
    socket.listen(
      (Object? raw) {
        final envelope = parseRoomMessage(raw);
        if (envelope != null && !_events.isClosed) _events.add(envelope);
      },
      onDone: _onLost,
      onError: (Object _) => _onLost(),
      cancelOnError: true,
    );
  }

  void _onLost() {
    if (_closed) return;
    _socket = null;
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
      if (!_closed) _scheduleRetry();
    }
  }

  void _emitStatus(bool online) {
    if (!_status.isClosed) _status.add(online);
  }

  void _sendJoin() {
    send(
      RoomMessageType.hello,
      data: {
        'name': _clientName,
        'roomId': _uri.pathSegments.isEmpty ? '' : _uri.pathSegments.last,
        ..._joinData,
      },
    );
  }

  @override
  void send(String type, {Map<String, dynamic>? data, int seq = 0}) {
    final socket = _socket;
    if (socket == null || _closed) return;
    try {
      socket.add(
        RoomProtocol.encode(type: type, seq: seq, from: clientId, data: data),
      );
    } catch (_) {
      // 发送失败交给 onDone/onError 处理，这里吞掉避免把 UI 拖垮。
    }
  }

  @override
  Future<void> close() async {
    if (_closed) return;
    _closed = true;
    _retryTimer?.cancel();
    _retryTimer = null;
    final socket = _socket;
    _socket = null;
    try {
      await socket?.close(WebSocketStatus.normalClosure);
    } catch (_) {}
    if (!_events.isClosed) await _events.close();
    if (!_status.isClosed) await _status.close();
  }
}

/// 房主端点：直接和进程内的 [LumeRoomServer] 对话。
class LocalRoomEndpoint implements RoomEndpoint {
  LocalRoomEndpoint({
    required this.clientId,
    required this.clientName,
    required void Function(String type, Map<String, dynamic>? data, int seq)
    onOutbound,
  }) : _onOutbound = onOutbound;

  @override
  final String clientId;

  @override
  final String clientName;

  final void Function(String type, Map<String, dynamic>? data, int seq)
  _onOutbound;
  final StreamController<RoomEnvelope> _events =
      StreamController<RoomEnvelope>.broadcast();
  bool _closed = false;

  @override
  Stream<RoomEnvelope> get events => _events.stream;

  @override
  bool get connected => !_closed;

  @override
  void send(String type, {Map<String, dynamic>? data, int seq = 0}) {
    if (_closed) return;
    _onOutbound(type, data, seq);
  }

  /// 服务器把消息塞进本地端点（等价于收到一条 WS 帧）。
  void deliver(RoomEnvelope envelope) {
    if (_closed || _events.isClosed) return;
    _events.add(envelope);
  }

  @override
  Future<void> close() async {
    if (_closed) return;
    _closed = true;
    if (!_events.isClosed) await _events.close();
  }
}

/// 把原始 WS 帧（String / bytes / 已解码 Map）解析成房间信封。
RoomEnvelope? parseRoomMessage(Object? raw) {
  var payload = raw;
  if (payload is List<int>) {
    payload = utf8.decode(payload, allowMalformed: true);
  }
  if (payload is String) {
    if (payload.isEmpty) return null;
    try {
      payload = jsonDecode(payload);
    } catch (_) {
      return null;
    }
  }
  return RoomProtocol.decode(payload);
}

/// 一起听房间服务器。
///
/// 一个进程里同时提供三件事：
///  1. `HTTP :47821`
///     - `GET /ws`    房客的 WebSocket 入口；
///     - `GET /state` 当前锚点快照（调试 / 中继冷启动用）；
///     - `GET /room`  房间元信息；
///  2. `UDP :47823`  局域网信标（2 秒一播），并回应 `LUME_DISCOVER` 主动探测；
///  3. 房间成员表 + 锚点转发。
///
/// 之所以把服务器塞进 App 而不是强迫用户开公网服：UU 加速器联机房、手机热点、
/// 宿舍同一个路由器这三种场景本来就同网段，直连比公网中继快得多（10–30ms 对
/// 80–200ms），同步手感差别非常明显。跨公网再走 `server/lume-relay`。
class LumeRoomServer {
  LumeRoomServer({
    this.httpPort = 47821,
    this.discoveryPort = 47823,
    this.roomName = '一起听',
    this.hostName = '房主',
  });

  final int httpPort;
  final int discoveryPort;
  String roomName;
  String hostName;

  /// 六位房间码，房客手输或扫二维码用。
  String roomId = '';

  String hostId = '';
  String hostDisplayName = '';

  /// 给 UI 展示 / 手输用的 `192.168.1.7:47821`。
  String localAddressHint = '';

  /// 最近一次收到的锚点，供 `/state` 与后进房客读取。
  PlaybackAnchor? anchor;

  /// 最近一次房主设置的“允许房客控制播放”。后进房客也能拿到最新值。
  bool allowGuestControl = true;

  /// 房间事件日志（本机 UI 可展开看，排查同步问题很有用）。
  final List<String> systemLog = <String>[];

  HttpServer? _server;
  RawDatagramSocket? _beaconSocket;
  Timer? _beaconTimer;
  Timer? _pruneTimer;
  LocalRoomEndpoint? _hostEndpoint;

  final Map<String, _Peer> _peers = <String, _Peer>{};
  final Random _random = Random();
  bool _stopped = false;

  /// 当前成员表，房主排在第一位。
  List<RoomMember> get members {
    final list = <RoomMember>[
      for (final peer in _peers.values)
        peer.toMember(isHost: peer is _LocalPeer),
    ];
    list.sort((a, b) {
      if (a.isHost != b.isHost) return a.isHost ? -1 : 1;
      return a.joinedAtMs.compareTo(b.joinedAtMs);
    });
    return list;
  }

  int get memberCount => _peers.length;

  /// 启动服务器。`roomCode` 用于中继模式下让局域网房主复用同一个房间码。
  Future<void> start({String? roomCode, String? hostDisplayName}) async {
    _stopped = false;
    hostDisplayName = hostDisplayName?.trim().isNotEmpty == true
        ? hostDisplayName!.trim()
        : hostName;
    this.hostDisplayName = hostDisplayName;
    hostId = 'host-${_randomId(6)}';
    final code = roomCode?.trim() ?? '';
    roomId = code.isNotEmpty ? code.toUpperCase() : _randomRoomCode();

    try {
      final server = await HttpServer.bind(
        InternetAddress.anyIPv4,
        httpPort,
        shared: false,
      );
      _server = server;
      server.listen(_handleHttpRequest);
    } catch (error) {
      throw Exception('端口 $httpPort 被占用或不可用（$error）');
    }

    final ip = await _detectLocalIpv4();
    localAddressHint = '$ip:$httpPort';

    _log('房间已创建：$roomId（$localAddressHint）');
    _startBeacon();
    _pruneTimer = Timer.periodic(const Duration(seconds: 5), (_) => _prune());

    // 冷启动时先把房间码挂到一个空的 presence 上，房客进房立刻拿到成员表。
    _broadcastPresence();
  }

  /// 房主自己的端点。
  LocalRoomEndpoint connectHost({required String clientId}) {
    final endpoint = LocalRoomEndpoint(
      clientId: clientId,
      clientName: hostDisplayName,
      onOutbound: (type, data, seq) =>
          _handleIncoming(type: type, from: clientId, data: data, seq: seq),
    );
    _hostEndpoint?.close();
    _hostEndpoint = endpoint;
    _peers[clientId] = _LocalPeer(
      clientId: clientId,
      name: hostDisplayName,
      endpoint: endpoint,
    )..state = MemberPlaybackState.ready;
    _broadcastPresence();
    return endpoint;
  }

  Future<void> stop() async {
    if (_stopped) return;
    _stopped = true;
    _beaconTimer?.cancel();
    _beaconTimer = null;
    _pruneTimer?.cancel();
    _pruneTimer = null;
    for (final peer in _peers.values.toList(growable: false)) {
      await peer.close();
    }
    _peers.clear();
    _hostEndpoint = null;
    try {
      _beaconSocket?.close();
    } catch (_) {}
    _beaconSocket = null;
    try {
      await _server?.close(force: true);
    } catch (_) {}
    _server = null;
  }

  // ---------------------------------------------------------------------------
  // HTTP
  // ---------------------------------------------------------------------------

  Future<void> _handleHttpRequest(HttpRequest request) async {
    final path = request.uri.path;
    try {
      if (path == '/ws' && WebSocketTransformer.isUpgradeRequest(request)) {
        final socket = await WebSocketTransformer.upgrade(request);
        _acceptSocket(socket, request);
        return;
      }
      if (path == '/state') {
        _json(request.response, {
          'roomId': roomId,
          'serverMs': RoomProtocol.nowMs(),
          'anchor': anchor?.toJson(),
        });
        return;
      }
      if (path == '/room') {
        _json(request.response, {
          'v': RoomProtocol.version,
          'roomId': roomId,
          'roomName': roomName,
          'host': hostDisplayName,
          'port': httpPort,
          'allowGuestControl': allowGuestControl,
          'members': [for (final member in members) member.toJson()],
          'memberCount': memberCount,
        });
        return;
      }
      request.response.statusCode = HttpStatus.notFound;
      request.response.write('not found');
      await request.response.close();
    } catch (_) {
      try {
        request.response.statusCode = HttpStatus.internalServerError;
        await request.response.close();
      } catch (_) {}
    }
  }

  void _json(HttpResponse response, Map<String, dynamic> body) {
    response.headers.contentType = ContentType.json;
    response.write(jsonEncode(body));
    unawaited(response.close());
  }

  // ---------------------------------------------------------------------------
  // WebSocket 房客
  // ---------------------------------------------------------------------------

  void _acceptSocket(WebSocket socket, HttpRequest request) {
    final peer = _SocketPeer(
      socket: socket,
      remote: request.connectionInfo?.remoteAddress,
    );
    socket.listen(
      (Object? raw) {
        final envelope = parseRoomMessage(raw);
        if (envelope == null) return;
        _touch(peer);
        _handleEnvelope(peer, envelope);
      },
      onDone: () => _dropPeer(peer),
      onError: (Object _) => _dropPeer(peer),
      cancelOnError: true,
    );
    socket.pingInterval = RoomProtocol.heartbeatInterval;
    // 先给个房间简介，客户端不必猜。
    peer.deliver(
      RoomMessageType.roomUpdate,
      data: {
        'roomId': roomId,
        'roomName': roomName,
        'host': hostDisplayName,
        'v': RoomProtocol.version,
        'allowGuestControl': allowGuestControl,
      },
    );
  }

  void _handleEnvelope(_SocketPeer peer, RoomEnvelope envelope) {
    switch (envelope.type) {
      case RoomMessageType.hello:
        _joinPeer(peer, envelope);
      case RoomMessageType.timeSync:
        peer.deliver(
          RoomMessageType.timeSyncReply,
          data: {
            't0': envelope.data['t0'] ?? envelope.ts,
            't1': RoomProtocol.nowMs(),
            'serverMs': RoomProtocol.nowMs(),
          },
          seq: envelope.seq,
        );
      case RoomMessageType.reportState:
        _onMemberState(peer, envelope);
      case RoomMessageType.chatSend:
        _onChat(peer, envelope);
      case RoomMessageType.command:
        _relayToHost(peer, envelope);
      case RoomMessageType.playbackState:
        _onPlaybackState(peer, envelope);
      case RoomMessageType.roomUpdate:
        _relayExcept(peer, envelope);
      case RoomMessageType.ping:
        peer.deliver(RoomMessageType.pong, seq: envelope.seq);
      case RoomMessageType.pong:
        break;
      default:
        _relayExcept(peer, envelope);
    }
  }

  void _joinPeer(_SocketPeer peer, RoomEnvelope envelope) {
    if (envelope.version != RoomProtocol.version) {
      peer.deliver(RoomMessageType.error, data: {'text': '房间协议版本不一致，请升级后再进房'});
      unawaited(peer.close());
      return;
    }
    final id = envelope.from.isNotEmpty
        ? envelope.from
        : (envelope.data['clientId']?.toString() ?? '');
    if (id.isEmpty) {
      peer.deliver(RoomMessageType.error, data: {'text': '缺少客户端标识'});
      unawaited(peer.close());
      return;
    }
    final name = envelope.data['name']?.toString().trim() ?? '';
    // 同一 id 重连：把旧 socket 顶掉，避免成员表里出现幽灵。
    final previous = _peers[id];
    if (previous != null && !identical(previous, peer)) {
      unawaited(previous.close());
    }
    peer.clientId = id;
    peer.name = name.isEmpty ? '成员${_peers.length + 1}' : name;
    peer.state = MemberPlaybackState.buffering;
    peer.joinedAtMs = RoomProtocol.nowMs();
    _peers[id] = peer;
    _log('${peer.name} 加入房间');
    peer.deliver(
      RoomMessageType.roomUpdate,
      data: {
        'roomId': roomId,
        'roomName': roomName,
        'host': hostDisplayName,
        'v': RoomProtocol.version,
        'allowGuestControl': allowGuestControl,
      },
    );
    final current = anchor;
    if (current != null && current.hasTrack) {
      peer.deliver(
        RoomMessageType.playbackState,
        data: {'anchor': current.toJson()},
      );
    }
    _broadcastPresence();
    _broadcastSystem('${peer.name} 加入了一起听');
  }

  void _onMemberState(_SocketPeer peer, RoomEnvelope envelope) {
    final raw = envelope.data['member'];
    if (raw is Map) {
      final member = RoomMember.fromJson(Map<String, dynamic>.from(raw));
      peer.state = member.state;
      peer.latencyMs = member.latencyMs;
      peer.trackKey = member.trackKey.isNotEmpty
          ? member.trackKey
          : (envelope.data['localTrackKey']?.toString() ?? '');
      if (member.name.isNotEmpty) peer.name = member.name;
    }
    final member = peer.toMember(isHost: false);
    _broadcast(
      RoomMessageType.reportState,
      data: {
        'member': member.toJson(),
        'localTrackKey': envelope.data['localTrackKey'] ?? '',
      },
      except: peer,
    );
    _broadcastPresence();
  }

  void _onChat(_SocketPeer peer, RoomEnvelope envelope) {
    final text = envelope.data['text']?.toString().trim() ?? '';
    if (text.isEmpty) return;
    final name = envelope.data['name']?.toString().trim() ?? '';
    final sender = name.isEmpty ? peer.name : name;
    _broadcast(
      RoomMessageType.chatMessage,
      data: {
        'name': sender,
        'text': text,
        'id': '${envelope.ts}-${peer.clientId}',
      },
      from: peer.clientId,
      ts: envelope.ts,
    );
  }

  void _relayToHost(_SocketPeer peer, RoomEnvelope envelope) {
    final host = _hostEndpoint;
    if (host == null) return;
    host.deliver(
      RoomEnvelope(
        version: envelope.version,
        type: envelope.type,
        seq: envelope.seq,
        ts: envelope.ts,
        from: peer.clientId,
        data: envelope.data,
      ),
    );
  }

  void _onPlaybackState(_SocketPeer peer, RoomEnvelope envelope) {
    final parsed = envelope.anchor;
    if (parsed != null) anchor = parsed;
    _relayExcept(peer, envelope);
  }

  // ---------------------------------------------------------------------------
  // 本地房主端点 → 服务器
  // ---------------------------------------------------------------------------

  void _handleIncoming({
    required String type,
    required String from,
    Map<String, dynamic>? data,
    int seq = 0,
  }) {
    final envelope = RoomEnvelope(
      version: RoomProtocol.version,
      type: type,
      seq: seq,
      ts: RoomProtocol.nowMs(),
      from: from,
      data: data ?? const <String, dynamic>{},
    );
    switch (type) {
      case RoomMessageType.playbackState:
        final parsed = envelope.anchor;
        if (parsed != null) anchor = parsed;
        _broadcast(
          RoomMessageType.playbackState,
          data: envelope.data,
          exceptId: from,
          seq: seq,
          from: from,
        );
      case RoomMessageType.chatSend:
        final text = envelope.data['text']?.toString().trim() ?? '';
        if (text.isEmpty) return;
        _broadcast(
          RoomMessageType.chatMessage,
          data: {
            'name': hostDisplayName,
            'text': text,
            'id': '${envelope.ts}-$from',
          },
          from: from,
          ts: envelope.ts,
        );
      case RoomMessageType.roomUpdate:
        final allow = envelope.data['allowGuestControl'];
        if (allow is bool) allowGuestControl = allow;
        _broadcast(RoomMessageType.roomUpdate, data: envelope.data);
      case RoomMessageType.reportState:
        final member = _peers[from];
        if (member != null) {
          final raw = envelope.data['member'];
          if (raw is Map) {
            final parsed = RoomMember.fromJson(Map<String, dynamic>.from(raw));
            member.state = parsed.state;
            member.latencyMs = parsed.latencyMs;
            if (parsed.trackKey.isNotEmpty) member.trackKey = parsed.trackKey;
            if (parsed.name.isNotEmpty) member.name = parsed.name;
          }
        }
        _broadcastPresence();
      case RoomMessageType.command:
      case RoomMessageType.timeSync:
        break;
      default:
        _broadcast(type, data: envelope.data, exceptId: from, from: from);
    }
  }

  // ---------------------------------------------------------------------------
  // 广播
  // ---------------------------------------------------------------------------

  void _broadcast(
    String type, {
    Map<String, dynamic>? data,
    _Peer? except,
    String? exceptId,
    int seq = 0,
    String from = '',
    int? ts,
  }) {
    for (final peer in _peers.values.toList(growable: false)) {
      if (identical(peer, except)) continue;
      if (exceptId != null && peer.clientId == exceptId) continue;
      peer.deliver(type, data: data, seq: seq, from: from, ts: ts);
    }
  }

  void _relayExcept(_Peer sender, RoomEnvelope envelope) {
    _broadcast(
      envelope.type,
      data: envelope.data,
      except: sender,
      seq: envelope.seq,
      from: sender.clientId,
      ts: envelope.ts,
    );
  }

  void _broadcastPresence() {
    final payload = {
      'roomId': roomId,
      'roomName': roomName,
      'host': hostDisplayName,
      'allowGuestControl': allowGuestControl,
      'members': [for (final m in members) m.toJson()],
    };
    _broadcast(RoomMessageType.presence, data: payload);
  }

  void _broadcastSystem(String text) {
    _broadcast(
      RoomMessageType.system,
      data: {
        'text': text,
        'name': '系统',
        'id': '${RoomProtocol.nowMs()}-system',
      },
    );
  }

  // ---------------------------------------------------------------------------
  // 成员维护
  // ---------------------------------------------------------------------------

  void _touch(_Peer peer) {
    peer.lastSeenMs = RoomProtocol.nowMs();
  }

  void _dropPeer(_Peer peer) {
    final id = peer.clientId;
    unawaited(peer.close());
    if (id.isEmpty) return;
    if (!identical(_peers[id], peer)) return;
    _peers.remove(id);
    _log('${peer.name} 离开房间');
    _broadcastPresence();
    _broadcastSystem('${peer.name} 离开了一起听');
  }

  void _prune() {
    final now = RoomProtocol.nowMs();
    final timeout = RoomProtocol.heartbeatTimeout.inMilliseconds;
    final gone = <_Peer>[];
    for (final peer in _peers.values) {
      if (peer is _LocalPeer) continue;
      if (now - peer.lastSeenMs > timeout) gone.add(peer);
    }
    for (final peer in gone) {
      _dropPeer(peer);
    }
  }

  // ---------------------------------------------------------------------------
  // 局域网信标
  // ---------------------------------------------------------------------------

  void _startBeacon() {
    RawDatagramSocket.bind(
          InternetAddress.anyIPv4,
          discoveryPort,
          reuseAddress: true,
        )
        .then((socket) {
          if (_stopped) {
            socket.close();
            return;
          }
          socket.broadcastEnabled = true;
          _beaconSocket = socket;
          socket.listen((event) {
            if (event != RawSocketEvent.read) return;
            final datagram = socket.receive();
            if (datagram == null) return;
            final text = utf8.decode(datagram.data, allowMalformed: true);
            if (text.contains('LUME_DISCOVER')) {
              // 主动探测：单播回一条信标，绕过路由器丢广播的问题。
              _sendBeacon(socket, datagram.address);
            }
          });
          _sendBeacon(socket, InternetAddress('255.255.255.255'));
          _beaconTimer = Timer.periodic(const Duration(seconds: 2), (_) {
            _sendBeacon(socket, InternetAddress('255.255.255.255'));
          });
        })
        .catchError((Object error) {
          _log('局域网信标启动失败（$error），仅支持手输地址进房');
        });
  }

  void _sendBeacon(RawDatagramSocket socket, InternetAddress target) {
    final payload = jsonEncode({
      'app': 'lume',
      'roomId': roomId,
      'roomName': roomName,
      'host': hostDisplayName,
      'port': httpPort,
      'serverMs': RoomProtocol.nowMs(),
    });
    try {
      socket.send(utf8.encode(payload), target, discoveryPort);
    } catch (_) {}
  }

  // ---------------------------------------------------------------------------
  // 工具
  // ---------------------------------------------------------------------------

  void _log(String line) {
    final stamp = DateTime.now().toIso8601String().substring(11, 19);
    systemLog.add('[$stamp] $line');
    if (systemLog.length > 200) systemLog.removeAt(0);
  }

  String _randomRoomCode() => newRoomCode();

  /// 生成一个房间码（6 位，去掉了 0/O/1/I 这类容易看错的字符）。
  /// 中继模式下房主也用它自己生成房间码，再把这个码告诉房客。
  static String newRoomCode() {
    const alphabet = 'ACDEFGHJKLMNPQRSTUVWXY34679';
    final random = Random();
    return List<String>.generate(
      6,
      (_) => alphabet[random.nextInt(alphabet.length)],
    ).join();
  }

  String _randomId(int length) {
    const alphabet = 'abcdefghijklmnopqrstuvwxyz0123456789';
    return List<String>.generate(
      length,
      (_) => alphabet[_random.nextInt(alphabet.length)],
    ).join();
  }

  Future<String> _detectLocalIpv4() async {
    try {
      final interfaces = await NetworkInterface.list(
        type: InternetAddressType.IPv4,
        includeLoopback: false,
      );
      String? fallback;
      for (final interface in interfaces) {
        for (final address in interface.addresses) {
          final ip = address.address;
          if (ip.startsWith('192.168.') ||
              ip.startsWith('10.') ||
              RegExp(r'^172\.(1[6-9]|2\d|3[01])\.').hasMatch(ip)) {
            return ip;
          }
          fallback ??= ip;
        }
      }
      if (fallback != null) return fallback;
    } catch (_) {}
    return '127.0.0.1';
  }
}

// -----------------------------------------------------------------------------
// 内部 peer 实现
// -----------------------------------------------------------------------------

/// 房间里的一个连接（房客 socket 或房主本地端点）。
class _Peer {
  _Peer({required this.clientId, required this.name});

  String clientId;
  String name;
  MemberPlaybackState state = MemberPlaybackState.buffering;
  int latencyMs = 0;
  int joinedAtMs = RoomProtocol.nowMs();
  int lastSeenMs = RoomProtocol.nowMs();
  String trackKey = '';

  void deliver(
    String type, {
    Map<String, dynamic>? data,
    int seq = 0,
    String from = '',
    int? ts,
  }) {}

  Future<void> close() async {}

  RoomMember toMember({required bool isHost}) => RoomMember(
    id: clientId,
    name: name,
    isHost: isHost,
    state: state,
    latencyMs: latencyMs,
    joinedAtMs: joinedAtMs,
    lastSeenMs: lastSeenMs,
    trackKey: trackKey,
  );
}

class _SocketPeer extends _Peer {
  _SocketPeer({required this.socket, this.remote})
    : super(clientId: '', name: '');

  final WebSocket socket;
  final InternetAddress? remote;

  @override
  void deliver(
    String type, {
    Map<String, dynamic>? data,
    int seq = 0,
    String from = '',
    int? ts,
  }) {
    try {
      socket.add(
        RoomProtocol.encode(
          type: type,
          seq: seq,
          from: from,
          data: data,
          ts: ts,
        ),
      );
    } catch (_) {}
  }

  @override
  Future<void> close() async {
    try {
      await socket.close(WebSocketStatus.normalClosure, 'bye');
    } catch (_) {}
  }
}

class _LocalPeer extends _Peer {
  _LocalPeer({
    required super.clientId,
    required super.name,
    required this.endpoint,
  });

  final LocalRoomEndpoint endpoint;

  @override
  void deliver(
    String type, {
    Map<String, dynamic>? data,
    int seq = 0,
    String from = '',
    int? ts,
  }) {
    endpoint.deliver(
      RoomEnvelope(
        version: RoomProtocol.version,
        type: type,
        seq: seq,
        ts: ts ?? RoomProtocol.nowMs(),
        from: from,
        data: data ?? const <String, dynamic>{},
      ),
    );
  }

  @override
  Future<void> close() async {
    await endpoint.close();
  }
}
