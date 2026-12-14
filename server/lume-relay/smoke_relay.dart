// 中继烟测：真的起一个中继进程，用两条 WebSocket 当房主和房客跑一遍。
//   dart run smoke_relay.dart
import 'dart:async';
import 'dart:convert';
import 'dart:io';

String _exe() => Platform.resolvedExecutable;
final int port = 47839;

int _pass = 0;
int _fail = 0;

void check(String name, bool ok, [String detail = '']) {
  if (ok) {
    _pass++;
    stdout.writeln('  OK   $name');
  } else {
    _fail++;
    stdout.writeln('  FAIL $name ${detail.isEmpty ? '' : '→ $detail'}');
  }
}

Future<Map<String, dynamic>> getJson(String path) async {
  final client = HttpClient();
  try {
    final req = await client.getUrl(Uri.parse('http://127.0.0.1:$port$path'));
    final res = await req.close();
    final body = await res.transform(utf8.decoder).join();
    return {
      'status': res.statusCode,
      'body': body.isEmpty ? <String, dynamic>{} : jsonDecode(body),
    };
  } finally {
    client.close(force: true);
  }
}

/// 一个开着监听的连接，消息按到达顺序缓存。
class Client {
  Client(this.socket) {
    socket.listen((raw) {
      final map = jsonDecode(raw as String) as Map<String, dynamic>;
      messages.add(map);
    });
  }

  final WebSocket socket;
  final List<Map<String, dynamic>> messages = <Map<String, dynamic>>[];

  static Future<Client> connect(String room, {String? from}) async {
    final socket = await WebSocket.connect('ws://127.0.0.1:$port/room/$room');
    final client = Client(socket);
    client.id = from;
    return client;
  }

  String? id;

  void join({required String name, required bool asHost}) {
    socket.add(jsonEncode({
      'v': 1,
      't': 'join_room',
      'seq': 0,
      'ts': DateTime.now().millisecondsSinceEpoch,
      'from': id,
      'd': {'name': name, if (asHost) 'host': true},
    }));
  }

  void send(String type, Map<String, dynamic> data, {int seq = 0, String? from}) {
    socket.add(jsonEncode({
      'v': 1,
      't': type,
      'seq': seq,
      'ts': DateTime.now().millisecondsSinceEpoch,
      if ((from ?? id) != null) 'from': from ?? id,
      'd': data,
    }));
  }

  Map<String, dynamic>? first(String type) {
    for (final m in messages) {
      if (m['t'] == type) return m;
    }
    return null;
  }

  List<Map<String, dynamic>> all(String type) =>
      messages.where((m) => m['t'] == type).toList();

  Future<void> close() => socket.close();
}

Future<void> main() async {
  stdout.writeln('== 启动中继 ==');
  final process = await Process.start(
    _exe(),
    ['run', 'lume_relay.dart', '--port', '$port'],
    workingDirectory: File(Platform.script.toFilePath()).parent.path,
  );
  process.stdout.listen((d) => stdout.write('  [relay] ${utf8.decode(d)}'));
  process.stderr.listen((d) => stdout.write('  [relay:err] ${utf8.decode(d)}'));

  var ready = false;
  for (var i = 0; i < 60 && !ready; i++) {
    await Future<void>.delayed(const Duration(milliseconds: 250));
    try {
      final health = await getJson('/healthz');
      ready = health['status'] == 200 && (health['body'] as Map)['ok'] == true;
    } catch (_) {}
  }
  check('中继在 ${port} 端口起来', ready);
  if (!ready) {
    process.kill();
    exit(1);
  }

  const room = 'AB12CD';
  final host = await Client.connect(room, from: 'host-001');
  final guest = await Client.connect(room, from: 'guest-002');
  await Future<void>.delayed(const Duration(milliseconds: 100));

  host.join(name: '房主小王', asHost: true);
  await Future<void>.delayed(const Duration(milliseconds: 300));
  guest.join(name: '房客小李', asHost: false);
  await Future<void>.delayed(const Duration(milliseconds: 400));

  stdout.writeln('== 入房 ==');
  final hostRoom = host.first('room_update');
  check('房主收到 room_update', hostRoom != null);
  check('服务端认房主为 host', (hostRoom?['d'] as Map?)?['selfIsHost'] == true,
      '${hostRoom?['d']}');
  final guestRoom = guest.first('room_update');
  check('房客收到 room_update', guestRoom != null);
  check('房客不是房主', (guestRoom?['d'] as Map?)?['selfIsHost'] == false);
  check(
    '房主收到房客入房后的 presence（2 人）',
    host.all('presence_update').any((m) => ((m['d'] as Map)['members'] as List).length == 2),
  );

  stdout.writeln('== 锚点同步 ==');
  final anchor = {
    'epoch': 'e1',
    'seq': 3,
    'track': {'title': '晴天', 'artist': '周杰伦', 'durationMs': 269000},
    'positionMs': 42000,
    'playing': true,
    'anchorAtMs': DateTime.now().millisecondsSinceEpoch,
    'rate': 1.0,
    'queueIndex': 0,
    'queue': [
      {'title': '晴天', 'artist': '周杰伦', 'durationMs': 269000},
    ],
    'by': 'host-001',
    'byName': '房主小王',
  };
  host.send('playback_state', {'anchor': anchor}, seq: 3);
  await Future<void>.delayed(const Duration(milliseconds: 400));
  final guestAnchorMsg = guest.first('playback_state');
  final guestAnchor = guestAnchorMsg?['d']?['anchor'] as Map?;
  check('房客收到锚点', guestAnchor != null);
  check('歌名一致', guestAnchor?['track']?['title'] == '晴天', '${guestAnchor?['track']}');
  check('进度一致', guestAnchor?['positionMs'] == 42000, '${guestAnchor?['positionMs']}');

  stdout.writeln('== 房客不能篡改房间锚点 ==');
  final before = (await getJson('/room/$room/state'))['body'] as Map;
  guest.send('playback_state', {
    'anchor': {...anchor, 'positionMs': 999000},
  });
  await Future<void>.delayed(const Duration(milliseconds: 300));
  final after = (await getJson('/room/$room/state'))['body'] as Map;
  check('房客的锚点被忽略',
      (after['anchor'] as Map?)?['positionMs'] == (before['anchor'] as Map?)?['positionMs'],
      '${after['anchor']?['positionMs']}');

  stdout.writeln('== 控制命令转发 ==');
  guest.send('room_command', {'kind': 'toggle', 'atMs': 1});
  await Future<void>.delayed(const Duration(milliseconds: 300));
  final cmd = host.first('room_command');
  check('房主收到房客的控制命令', cmd != null, '${cmd?['d']}');

  stdout.writeln('== 聊天 ==');
  guest.send('chat_send', {'text': '这首歌好听'});
  await Future<void>.delayed(const Duration(milliseconds: 300));
  final chat = host.first('chat_message');
  check('房主收到聊天', chat != null);
  check('聊天带昵称', chat?['d']?['senderName'] == '房客小李', '${chat?['d']}');

  stdout.writeln('== HTTP 接口 ==');
  final roomInfo = await getJson('/room/$room');
  check('GET /room 200', roomInfo['status'] == 200);
  check('成员数 2', (roomInfo['body'] as Map)['members'] is List &&
      ((roomInfo['body'] as Map)['members'] as List).length == 2);
  final rooms = await getJson('/rooms');
  check('GET /rooms 含本房', (rooms['body'] as Map)['rooms'] is List &&
      ((rooms['body'] as Map)['rooms'] as List).any((r) => r['roomId'] == room));

  stdout.writeln('== 时间同步 ==');
  final t0 = DateTime.now().millisecondsSinceEpoch;
  host.send('time_sync', {'t0': t0});
  await Future<void>.delayed(const Duration(milliseconds: 300));
  final sync = host.first('time_sync_reply');
  check('收到 time_sync_reply', sync != null);
  check('回显 t0', sync?['d']?['t0'] == t0, '${sync?['d']}');
  check('带 serverMs', (sync?['d']?['serverMs'] as int?) != null);

  stdout.writeln('== 房主离开自动移交 ==');
  await host.close();
  await Future<void>.delayed(const Duration(milliseconds: 800));
  final promote = guest.all('system_message').map((m) => m['d']['text']).join(' | ');
  check('系统提示房主移交', promote.contains('新房主'), promote);
  final afterLeave = (await getJson('/room/$room'))['body'] as Map;
  check('房主变成房客', afterLeave['host'] == '房客小李', '${afterLeave['host']}');

  await guest.close();
  await Future<void>.delayed(const Duration(milliseconds: 300));
  process.kill();

  stdout.writeln('\n结果：$_pass 通过，$_fail 失败');
  exit(_fail == 0 ? 0 : 1);
}
