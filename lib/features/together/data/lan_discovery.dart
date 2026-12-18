import 'dart:async';
import 'dart:convert';
import 'dart:io';

import '../domain/room_protocol.dart';

/// 局域网里被广播出来的一个房间。
class DiscoveredRoom {
  const DiscoveredRoom({
    required this.roomId,
    required this.roomName,
    required this.hostName,
    required this.address,
    required this.port,
    required this.seenAtMs,
  });

  final String roomId;
  final String roomName;
  final String hostName;
  final String address;
  final int port;
  final int seenAtMs;

  String get displayName =>
      roomName.isEmpty ? 'Lume 一起听（$roomId）' : '$roomName · $roomId';
}

/// 房客侧的局域网房间发现器。
///
/// 工作原理：房主的 [LumeRoomServer] 每 2 秒往 `255.255.255.255:47823` 发一条
/// JSON 信标；这里被动监听同一端口，并按 `roomId + address` 去重。
///
/// 为什么还需要主动探测：部分路由器会丢弃广播（尤其 UU 加速器的虚拟局域网、
/// 手机热点），所以扫描时会额外广播一次 `LUME_DISCOVER`，房主收到后单播回应。
class LanDiscovery {
  LanDiscovery({this.discoveryPort = 47823});

  final int discoveryPort;

  RawDatagramSocket? _socket;
  Timer? _probeTimer;
  Timer? _expireTimer;
  final Map<String, DiscoveredRoom> _rooms = <String, DiscoveredRoom>{};
  final StreamController<List<DiscoveredRoom>> _controller =
      StreamController<List<DiscoveredRoom>>.broadcast();
  bool _running = false;

  Stream<List<DiscoveredRoom>> get rooms => _controller.stream;

  List<DiscoveredRoom> get current => _rooms.values.toList(growable: false);

  /// 开始扫描，返回当前可见房间的快照流。重复调用是幂等的。
  Future<void> start() async {
    if (_running) return;
    _running = true;
    try {
      final socket = await RawDatagramSocket.bind(
        InternetAddress.anyIPv4,
        discoveryPort,
        reuseAddress: true,
      );
      socket.broadcastEnabled = true;
      _socket = socket;
      socket.listen(_handleEvent);
    } catch (error) {
      _running = false;
      throw Exception('无法监听局域网广播（端口 $discoveryPort）：$error');
    }
    _sendProbe();
    _probeTimer = Timer.periodic(const Duration(seconds: 3), (_) {
      _sendProbe();
    });
    _expireTimer = Timer.periodic(const Duration(seconds: 2), (_) {
      _expire();
    });
  }

  void _handleEvent(RawSocketEvent event) {
    final socket = _socket;
    if (socket == null || event != RawSocketEvent.read) return;
    final datagram = socket.receive();
    if (datagram == null) return;
    final text = utf8.decode(datagram.data, allowMalformed: true);
    if (!text.contains('"app":"lume"') && !text.contains('"app": "lume"')) {
      return;
    }
    try {
      final json = jsonDecode(text);
      if (json is! Map) return;
      final roomId = json['roomId']?.toString() ?? '';
      final port = json['port'] is int
          ? json['port'] as int
          : int.tryParse(json['port']?.toString() ?? '') ?? 0;
      if (roomId.isEmpty || port <= 0) return;
      final address = datagram.address.address;
      final key = '$roomId@$address';
      _rooms[key] = DiscoveredRoom(
        roomId: roomId,
        roomName: json['roomName']?.toString() ?? '',
        hostName: json['host']?.toString() ?? '',
        address: address,
        port: port,
        seenAtMs: RoomProtocol.nowMs(),
      );
      _emit();
    } catch (_) {
      // 其它 App 的广播包，忽略。
    }
  }

  void _sendProbe() {
    final socket = _socket;
    if (socket == null) return;
    try {
      socket.send(
        utf8.encode('LUME_DISCOVER'),
        InternetAddress('255.255.255.255'),
        discoveryPort,
      );
    } catch (_) {}
  }

  void _expire() {
    final now = RoomProtocol.nowMs();
    final before = _rooms.length;
    _rooms.removeWhere((_, room) => now - room.seenAtMs > 9000);
    if (_rooms.length != before) _emit();
  }

  void _emit() {
    if (_controller.isClosed) return;
    final list = current
      ..sort((a, b) => b.seenAtMs.compareTo(a.seenAtMs));
    _controller.add(list);
  }

  Future<void> stop() async {
    _running = false;
    _probeTimer?.cancel();
    _probeTimer = null;
    _expireTimer?.cancel();
    _expireTimer = null;
    _socket?.close();
    _socket = null;
    _rooms.clear();
  }

  Future<void> dispose() async {
    await stop();
    if (!_controller.isClosed) await _controller.close();
  }
}
