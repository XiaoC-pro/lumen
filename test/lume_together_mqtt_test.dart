import 'dart:async';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:mintmusic/features/together/data/mqtt_room_endpoint.dart';
import 'package:mintmusic/features/together/domain/room_models.dart';
import 'package:mintmusic/features/together/domain/room_protocol.dart';
import 'package:mintmusic/features/together/domain/together_address.dart';

/// 最小 MQTT 3.1.1 over WebSocket 假 broker：只处理 CONNECT / SUBSCRIBE /
/// PUBLISH / PINGREQ / DISCONNECT，把 PUBLISH 原样广播给所有客户端。
class _FakeMqttBroker {
  HttpServer? _server;
  final List<WebSocket> _clients = [];

  int get port => _server!.port;

  Future<void> start() async {
    final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    _server = server;
    server.listen((request) async {
      if (!WebSocketTransformer.isUpgradeRequest(request)) {
        request.response.statusCode = 404;
        await request.response.close();
        return;
      }
      final ws = await WebSocketTransformer.upgrade(
        request,
        protocolSelector: (protocols) => protocols.contains('mqtt')
            ? 'mqtt'
            : (protocols.isEmpty ? null : protocols.first),
      );
      _clients.add(ws);
      final rx = <int>[];
      ws.listen(
        (raw) {
          if (raw is List<int>) rx.addAll(raw);
          _drain(ws, rx);
        },
        onDone: () => _clients.remove(ws),
        onError: (Object _) => _clients.remove(ws),
      );
    });
  }

  void _drain(WebSocket ws, List<int> rx) {
    while (true) {
      if (rx.length < 2) return;
      var mult = 1;
      var rem = 0;
      var idx = 1;
      var ok = false;
      while (idx < rx.length && idx <= 4) {
        final d = rx[idx];
        rem += (d & 0x7f) * mult;
        mult *= 128;
        idx++;
        if ((d & 0x80) == 0) {
          ok = true;
          break;
        }
      }
      if (!ok || rx.length < idx + rem) return;
      final header = rx[0];
      final body = List<int>.from(rx.sublist(idx, idx + rem));
      rx.removeRange(0, idx + rem);
      final type = header >> 4;
      if (type == 1) {
        ws.add(<int>[0x20, 0x02, 0x00, 0x00]); // CONNACK ok
      } else if (type == 8) {
        ws.add(<int>[0x90, 0x03, body[0], body[1], 0x00]); // SUBACK
      } else if (type == 3) {
        final packet = <int>[
          header,
          ..._encodeLen(body.length),
          ...body,
        ];
        for (final client in List<WebSocket>.from(_clients)) {
          client.add(packet);
        }
      } else if (type == 12) {
        ws.add(<int>[0xd0, 0x00]); // PINGRESP
      } else if (type == 14) {
        ws.close();
      }
    }
  }

  static List<int> _encodeLen(int length) {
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

  Future<void> stop() async {
    for (final client in List<WebSocket>.from(_clients)) {
      await client.close();
    }
    await _server?.close(force: true);
  }
}

void main() {
  test('TogetherAddress 支持 mqtt/mqtts 公共服务器与旧地址', () {
    final mqtts = TogetherAddress.parseRelayBase('mqtts://broker.emqx.io/mqtt');
    expect(mqtts.scheme, 'mqtts');
    expect(mqtts.host, 'broker.emqx.io');
    expect(mqtts.port, 8084);
    expect(mqtts.path, '/mqtt');

    final mqtt = TogetherAddress.parseRelayBase('mqtt://broker.emqx.io/mqtt');
    expect(mqtt.port, 8083);

    final custom = TogetherAddress.parseRelayBase(
      'mqtts://test.mosquitto.org:8081/mqtt',
    );
    expect(custom.port, 8081);

    // mqtt 地址不需要拼 /room/ 路径
    expect(
      TogetherAddress.relayRoomUri('mqtts://broker.emqx.io:8084/mqtt', 'ABC123')
          .path,
      '/mqtt',
    );
    expect(
      TogetherAddress.displayRelay('mqtts://broker.emqx.io:8084/mqtt'),
      'mqtts://broker.emqx.io:8084/mqtt',
    );

    // 旧的中继/局域网地址行为保持不变
    final ws = TogetherAddress.parseRelayBase('http://1.2.3.4:47830');
    expect(ws.scheme, 'ws');
    expect(ws.port, 47830);
    expect(
      TogetherAddress.relayRoomUri('http://1.2.3.4:47830', 'ABC123').path,
      '/room/ABC123',
    );
    expect(
      TogetherAddress.displayRelay('wss://relay.example.com/room'),
      'https://relay.example.com/room',
    );
  });

  test('MqttRoomEndpoint 通过假 broker 完成时间同步、聊天、锚点与成员', () async {
    final broker = _FakeMqttBroker();
    await broker.start();
    addTearDown(broker.stop);

    const roomId = 'TST123';
    final host = await MqttRoomEndpoint.connect(
      uri: Uri.parse('mqtt://127.0.0.1:${broker.port}/mqtt'),
      roomId: roomId,
      clientId: 'host-1',
      clientName: '房主',
      joinData: const {'host': true},
    );
    addTearDown(host.close);
    final guest = await MqttRoomEndpoint.connect(
      uri: Uri.parse('mqtt://127.0.0.1:${broker.port}/mqtt'),
      roomId: roomId,
      clientId: 'guest-1',
      clientName: '房客',
    );
    addTearDown(guest.close);

    // 1) 房主收到房客的 hello
    final hello = await host.events
        .firstWhere((e) => e.type == RoomMessageType.hello)
        .timeout(const Duration(seconds: 5));
    expect(hello.from, 'guest-1');
    expect(hello.data['name'], '房客');

    // 2) 时间同步：房客发 timeSync，房主端点自动回 timeSyncReply
    final t0 = RoomProtocol.nowMs();
    final replyFuture = guest.events
        .firstWhere(
          (e) =>
              e.type == RoomMessageType.timeSyncReply &&
              e.data['t0'] == t0,
        )
        .timeout(const Duration(seconds: 5));
    guest.send(RoomMessageType.timeSync, data: {'t0': t0});
    final reply = await replyFuture;
    expect(reply.data['t0'], t0);
    expect(reply.data['t1'], isA<int>());
    expect(reply.data['serverMs'], isA<int>());

    // 3) 聊天：chat_send 转成 chat_message，双方都能收到
    final hostChatFuture = host.events
        .firstWhere((e) => e.type == RoomMessageType.chatMessage)
        .timeout(const Duration(seconds: 5));
    guest.send(
      RoomMessageType.chatSend,
      data: {'text': '这歌我循环一年了', 'name': '房客'},
    );
    final hostChat = await hostChatFuture;
    expect(hostChat.chat?.text, '这歌我循环一年了');
    expect(hostChat.data['name'], '房客');

    // 4) 播放锚点：房主发，房客收
    final anchorFuture = guest.events
        .firstWhere((e) => e.type == RoomMessageType.playbackState)
        .timeout(const Duration(seconds: 5));
    host.send(
      RoomMessageType.playbackState,
      data: {
        'anchor': {
          'epoch': 1,
          'seq': 1,
          'positionMs': 42000,
          'playing': true,
          'anchorAtServerMs': RoomProtocol.nowMs(),
        },
      },
    );
    final anchor = await anchorFuture;
    expect(anchor.anchor?.positionMs, 42000);

    // 5) 成员状态 → presence_update 合成
    final presenceFuture = host.events
        .firstWhere(
          (e) =>
              e.type == RoomMessageType.presence &&
              (e.data['members'] as List?)?.any(
                    (m) => m is Map && m['id'] == 'guest-1',
                  ) ==
                  true,
        )
        .timeout(const Duration(seconds: 5));
    guest.send(
      RoomMessageType.reportState,
      data: {
        'member': const RoomMember(
          id: 'guest-1',
          name: '房客',
          isHost: false,
        ).toJson(),
        'localTrackKey': 'k',
      },
    );
    final presence = await presenceFuture;
    expect(presence.data['members'], isA<List>());
  }, timeout: const Timeout(Duration(seconds: 60)));
}
