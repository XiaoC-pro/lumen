import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:mintmusic/features/together/data/lume_room_server.dart';
import 'package:mintmusic/features/together/domain/room_models.dart';
import 'package:mintmusic/features/together/domain/room_protocol.dart';

/// 局域网「一起听」端到端测试：房主起 HTTP+WS 服务器，房客用真 WebSocket
/// 连本机回环地址加入房间。这覆盖的正是「用 UU 联机房把两台设备放进同一个
/// 虚拟局域网」之后走的那条链路 —— 不依赖任何公网服务器。
void main() {
  test('房主 + 房客：加入、锚点同步、时间同步、聊天、成员列表', () async {
    final server = LumeRoomServer(httpPort: 47899, discoveryPort: 47898);
    await server.start(hostDisplayName: '阿岚');
    addTearDown(server.stop);

    expect(server.roomId.length, 6);

    final host = server.connectHost(clientId: server.hostId);

    final guest = await WebSocketRoomEndpoint.connect(
      uri: Uri.parse('ws://127.0.0.1:47899/ws'),
      clientId: 'guest-1',
      clientName: '小星',
    );
    addTearDown(guest.close);

    // 1) 自动 join_room → 服务器回 room_update
    final update = await guest.events
        .firstWhere((e) => e.type == RoomMessageType.roomUpdate)
        .timeout(const Duration(seconds: 10));
    expect(update.data['roomId'], server.roomId);
    // 首条 room_update 是连上 socket 时发的房间简介，可能早于 join_room
    // 完成；等服务器真正把房客写进成员表后再继续后续断言。
    final memberDeadline = DateTime.now().add(const Duration(seconds: 5));
    while (server.memberCount < 2 && DateTime.now().isBefore(memberDeadline)) {
      await Future<void>.delayed(const Duration(milliseconds: 10));
    }
    expect(server.memberCount, 2);

    // 2) 房主广播播放锚点 → 房客收到同一首歌、同一进度
    final track = RoomTrack.fromFields(
      title: '晴天',
      artist: '周杰伦',
      album: '叶惠美',
      durationMs: 269000,
    );
    final anchor = PlaybackAnchor(
      epoch: 1,
      seq: 1,
      track: track,
      positionMs: 42000,
      playing: true,
      anchorAtServerMs: RoomProtocol.nowMs(),
      queue: [track],
      queueIndex: 0,
      updatedBy: server.hostId,
      updatedByName: '阿岚',
    );
    final guestAnchorFuture = guest.events
        .firstWhere((e) => e.type == RoomMessageType.playbackState)
        .timeout(const Duration(seconds: 10));

    host.send(RoomMessageType.playbackState, data: anchor.toJson());

    final broadcast = await guestAnchorFuture;
    final received = broadcast.anchor;
    expect(received, isNotNull);
    expect(received!.track.title, '晴天');
    expect(received.playing, isTrue);
    expect(received.positionMs, 42000);
    expect(server.anchor?.positionMs, 42000);

    // 3) 房客时间同步：t0 原样回传，服务器给出 t1 / serverMs
    final t0 = RoomProtocol.nowMs();
    final replyFuture = guest.events
        .firstWhere((e) => e.type == RoomMessageType.timeSyncReply)
        .timeout(const Duration(seconds: 10));
    guest.send(RoomMessageType.timeSync, data: {'t0': t0});
    final reply = await replyFuture;
    expect(reply.data['t0'], t0);
    expect(reply.data['t1'], isA<int>());
    expect(reply.data['serverMs'], isA<int>());

    // 4) 聊天：房客发，房主收到
    final hostChatFuture = host.events
        .firstWhere((e) => e.type == RoomMessageType.chatMessage)
        .timeout(const Duration(seconds: 10));
    guest.send(RoomMessageType.chatSend, data: {'text': '这歌我循环一年了'});
    final chat = await hostChatFuture;
    expect(chat.chat?.text, '这歌我循环一年了');
    expect(chat.data['name'], '小星');

    // 5) HTTP /state：给「只想知道房间在放什么」的客户端用
    final client = HttpClient();
    addTearDown(client.close);
    final request = await client.getUrl(
      Uri.parse('http://127.0.0.1:47899/state'),
    );
    final response = await request.close();
    final body = await response.transform(utf8.decoder).join();
    expect(response.statusCode, 200);
    final state = jsonDecode(body) as Map<String, dynamic>;
    expect(state['roomId'], server.roomId);
    expect((state['anchor'] as Map)['positionMs'], 42000);

    // 6) /room 元信息
    final roomReq = await client.getUrl(
      Uri.parse('http://127.0.0.1:47899/room'),
    );
    final roomRes = await roomReq.close();
    final roomBody = await roomRes.transform(utf8.decoder).join();
    final room = jsonDecode(roomBody) as Map<String, dynamic>;
    expect(room['roomId'], server.roomId);
    expect((room['members'] as List).length, 2);
  }, timeout: const Timeout(Duration(seconds: 60)));

  test('协议信封往返 + 锚点推算位置', () {
    final encoded = RoomProtocol.encode(
      type: RoomMessageType.playbackState,
      seq: 7,
      from: 'host-1',
      data: const {'positionMs': 1000},
    );
    final decoded = RoomProtocol.decode(jsonDecode(encoded));
    expect(decoded, isNotNull);
    expect(decoded!.type, RoomMessageType.playbackState);
    expect(decoded.version, RoomProtocol.version);
    expect(decoded.seq, 7);
    expect(decoded.from, 'host-1');
    expect(decoded.anchor?.positionMs, 1000);
  });

  test('房间控制同步：允许房客控制、房客命令转发、加载状态与倍速锚点', () async {
    final server = LumeRoomServer(httpPort: 47897, discoveryPort: 47896);
    await server.start(hostDisplayName: '阿岚');
    addTearDown(server.stop);
    final host = server.connectHost(clientId: server.hostId);
    final guest = await WebSocketRoomEndpoint.connect(
      uri: Uri.parse('ws://127.0.0.1:47897/ws'),
      clientId: 'guest-control',
      clientName: '小星',
    );
    addTearDown(guest.close);
    final initialUpdate = await guest.events
        .firstWhere((e) => e.type == RoomMessageType.roomUpdate)
        .timeout(const Duration(seconds: 10));
    expect(initialUpdate.data['allowGuestControl'], isTrue);

    final updateFuture = guest.events
        .firstWhere(
          (e) =>
              e.type == RoomMessageType.roomUpdate &&
              e.data['allowGuestControl'] == false,
        )
        .timeout(const Duration(seconds: 10));
    host.send(RoomMessageType.roomUpdate, data: {'allowGuestControl': false});
    await updateFuture;
    expect(server.allowGuestControl, isFalse);

    final track = RoomTrack.fromFields(
      title: 'レプリカント',
      artist: 'ヨルシカ',
      durationMs: 217000,
    );
    expect(track.key, isNotEmpty);
    final commandFuture = host.events
        .firstWhere((e) => e.type == RoomMessageType.command)
        .timeout(const Duration(seconds: 10));
    guest.send(
      RoomMessageType.command,
      data: {
        'command': RoomCommand.selectTrack,
        'track': track.toJson(),
        'queueIndex': 0,
      },
    );
    final command = await commandFuture;
    expect(command.from, 'guest-control');
    expect(command.data['command'], RoomCommand.selectTrack);
    expect((command.data['track'] as Map<String, dynamic>)['title'], 'レプリカント');

    final stateFuture = host.events
        .firstWhere(
          (e) =>
              e.type == RoomMessageType.reportState &&
              (e.data['member'] as Map)['id'] == 'guest-control',
        )
        .timeout(const Duration(seconds: 10));
    guest.send(
      RoomMessageType.reportState,
      data: {
        'member': RoomMember(
          id: 'guest-control',
          name: '小星',
          isHost: false,
          state: MemberPlaybackState.ready,
          trackKey: track.key,
        ).toJson(),
        'localTrackKey': track.key,
      },
    );
    final memberState = await stateFuture;
    expect(
      (memberState.data['member'] as Map<String, dynamic>)['trackKey'],
      track.key,
    );
    expect(server.members.any((m) => m.trackKey == track.key), isTrue);

    final anchor = PlaybackAnchor(
      epoch: 2,
      seq: 3,
      syncSeq: 7,
      track: track,
      positionMs: 0,
      playing: false,
      anchorAtServerMs: RoomProtocol.nowMs(),
      preparing: true,
      allowGuestControl: false,
      rate: 1.25,
    );
    final anchorFuture = guest.events
        .firstWhere((e) => e.type == RoomMessageType.playbackState)
        .timeout(const Duration(seconds: 10));
    host.send(RoomMessageType.playbackState, data: anchor.toJson());
    final received = await anchorFuture;
    expect(received.anchor!.preparing, isTrue);
    expect(received.anchor!.allowGuestControl, isFalse);
    expect(received.anchor!.rate, 1.25);
    expect(received.anchor!.syncSeq, 7);

    final lateGuest = await WebSocketRoomEndpoint.connect(
      uri: Uri.parse('ws://127.0.0.1:47897/ws'),
      clientId: 'guest-late',
      clientName: '晚到',
    );
    addTearDown(lateGuest.close);
    final lateUpdate = await lateGuest.events
        .firstWhere((e) => e.type == RoomMessageType.roomUpdate)
        .timeout(const Duration(seconds: 10));
    expect(lateUpdate.data['allowGuestControl'], isFalse);
  }, timeout: const Timeout(Duration(seconds: 60)));
}
