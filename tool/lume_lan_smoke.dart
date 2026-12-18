// 一起听局域网冒烟测试（纯 Dart，不需要 flutter_tester）：
//   dart run tool/lume_lan_smoke.dart
//
// 覆盖：房主起房间 → 房客通过真实 WebSocket 加入 → 锚点广播 → 时间同步 →
// 聊天 → HTTP /state 与 /room。这条链路就是「UU 联机房把两台机器放进同一个
// 局域网」之后走的同一条路，不依赖任何公网服务器。
import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:mintmusic/features/together/data/lume_room_server.dart';
import 'package:mintmusic/features/together/domain/room_models.dart';
import 'package:mintmusic/features/together/domain/room_protocol.dart';

int _pass = 0;
int _fail = 0;

void check(String label, bool ok, [Object? detail]) {
  if (ok) {
    _pass++;
    stdout.writeln('  ✓ $label');
  } else {
    _fail++;
    stdout.writeln('  ✗ $label${detail == null ? '' : ' → $detail'}');
  }
}

/// 轮询等待条件成立（服务端处理是异步的，直接断言会撞上时序）。
Future<bool> waitFor(
  bool Function() predicate, {
  Duration timeout = const Duration(seconds: 8),
}) async {
  final deadline = DateTime.now().add(timeout);
  while (DateTime.now().isBefore(deadline)) {
    if (predicate()) return true;
    await Future<void>.delayed(const Duration(milliseconds: 50));
  }
  return predicate();
}

Future<void> main() async {
  stdout.writeln('Lume 一起听 · 局域网端到端冒烟');

  final server = LumeRoomServer(httpPort: 47899, discoveryPort: 47898);
  await server.start(hostDisplayName: '阿岚');
  check('房间号生成', server.roomId.length == 6, server.roomId);

  // 先把事件流接住，避免 broadcast 流在订阅前丢包。
  final hostEvents = <RoomEnvelope>[];
  final guestEvents = <RoomEnvelope>[];

  final host = server.connectHost(clientId: server.hostId);
  host.events.listen(hostEvents.add);

  final guest = await WebSocketRoomEndpoint.connect(
    uri: Uri.parse('ws://127.0.0.1:47899/ws'),
    clientId: 'guest-1',
    clientName: '小星',
  );
  guest.events.listen(guestEvents.add);

  RoomEnvelope? find(List<RoomEnvelope> list, bool Function(RoomEnvelope) test) {
    for (final e in list) {
      if (test(e)) return e;
    }
    return null;
  }

  // 房客连上就会自动发 join_room；服务端在入房前还会先推一条房间简介。
  final joined = await waitFor(() => server.memberCount == 2);
  check('房客加入后成员数 = 2', joined, server.memberCount);

  final update = await waitFor(
    () => find(guestEvents, (e) => e.data['roomId'] == server.roomId) != null,
  );
  check('房客收到 room_update', update);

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
  host.send(RoomMessageType.playbackState, data: anchor.toJson());
  final gotAnchor = await waitFor(
    () => find(guestEvents, (e) => e.type == RoomMessageType.playbackState) != null,
  );
  check('房客收到播放锚点', gotAnchor);
  final received = find(
    guestEvents,
    (e) => e.type == RoomMessageType.playbackState,
  )?.anchor;
  check('歌名一致', received?.track.title == '晴天', received?.track.title);
  check('进度一致', received?.positionMs == 42000, received?.positionMs);
  check('服务器也存了锚点', server.anchor?.positionMs == 42000);

  final t0 = RoomProtocol.nowMs();
  guest.send(RoomMessageType.timeSync, data: {'t0': t0});
  final gotSync = await waitFor(
    () => find(guestEvents, (e) => e.type == RoomMessageType.timeSyncReply) != null,
  );
  final reply = find(guestEvents, (e) => e.type == RoomMessageType.timeSyncReply);
  check('time_sync 有回复', gotSync);
  check('time_sync 回 t0', reply?.data['t0'] == t0, reply?.data['t0']);
  check('time_sync 回 serverMs', reply?.data['serverMs'] is int);

  guest.send(RoomMessageType.chatSend, data: {'text': '这歌我循环一年了'});
  final gotChat = await waitFor(
    () => find(hostEvents, (e) => e.type == RoomMessageType.chatMessage) != null,
  );
  final chat = find(hostEvents, (e) => e.type == RoomMessageType.chatMessage);
  check('聊天到达房主', chat?.chat?.text == '这歌我循环一年了', chat?.text);
  check('聊天带昵称', chat?.data['name'] == '小星', chat?.data['name']);

  final client = HttpClient();
  final stateRes =
      await (await client.getUrl(Uri.parse('http://127.0.0.1:47899/state')))
          .close();
  final state = jsonDecode(
    await stateRes.transform(utf8.decoder).join(),
  ) as Map<String, dynamic>;
  check('GET /state 200', stateRes.statusCode == 200);
  check(
    '/state 带锚点',
    ((state['anchor'] as Map?)?['positionMs']) == 42000,
    state['anchor'],
  );

  final roomRes =
      await (await client.getUrl(Uri.parse('http://127.0.0.1:47899/room')))
          .close();
  final room = jsonDecode(
    await roomRes.transform(utf8.decoder).join(),
  ) as Map<String, dynamic>;
  check('GET /room 成员数 2', room['members'] == 2, room['members']);
  check('GET /room 房间号', room['roomId'] == server.roomId);

  // 断线：房客关掉后成员数应回落
  await guest.close();
  final pruned = await waitFor(() => server.memberCount == 1);
  check('房客断开后成员回落', pruned, server.memberCount);

  client.close();
  await host.close();
  await server.stop();

  stdout.writeln('\n结果：$_pass 通过，$_fail 失败');
  exitCode = _fail == 0 ? 0 : 1;
  exit(exitCode);
}
