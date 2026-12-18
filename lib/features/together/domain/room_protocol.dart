import 'dart:convert';

import 'room_models.dart';

/// 一起听房间协议（Lume Room Protocol v1）。
///
/// 设计来源：openmusic 的房间模型（join_room / room_update / queue_snapshot /
/// playback_state / chat_message / presence_update 这一套事件语义），但把
/// 「谁在什么时刻处于什么进度」这件事收敛成唯一权威字段 [PlaybackAnchor]：
///
///   房主播放 → 广播 anchor（serverMs + positionMs + playing）
///   房客收到 → 用本地算出的「服务器时钟」推算此刻应到的位置 → 超阈值才 seek
///
/// 所有消息共用一个 JSON 信封：
/// ```json
/// {"v":1,"t":"playback_state","seq":12,"ts":1734180000123,"from":"<clientId>","data":{...}}
/// ```
/// - `v` 协议版本，房主与房客版本不一致时房间会拒绝加入并提示升级；
/// - `t` 消息类型，见 [RoomMessageType]；
/// - `seq` 由房主/服务器单调递增，用于丢弃乱序旧包；
/// - `ts` 服务器毫秒时间戳（LAN 房主模式下就是房主本机时钟）。
class RoomProtocol {
  RoomProtocol._();

  static const int version = 1;

  /// 心跳间隔。超过 [heartbeatTimeout] 未收到对端任何消息即判定断线。
  static const Duration heartbeatInterval = Duration(seconds: 5);
  static const Duration heartbeatTimeout = Duration(seconds: 18);

  /// 房主锚点广播间隔。2.5 秒足以让 250ms 纠偏阈值生效，又不至于刷屏。
  static const Duration anchorBroadcastInterval = Duration(milliseconds: 2500);

  /// 纠偏阈值：小于它就不动，避免每 2.5 秒一次微小 seek 造成的爆音。
  static const int driftThresholdMs = 250;

  /// seek 目标额外补偿。解码器起播有 60–150ms 延迟，加一点让实际出声更准。
  static const int seekCompensationMs = 120;

  /// 允许的最大播放速率偏差，超过说明两端版本/倍速状态不一致。
  static const double maxRateDelta = 0.01;

  /// 时钟同步采样次数（取 RTT 最小的那批求中位数）。
  static const int clockSampleCount = 5;

  static int nowMs() => DateTime.now().millisecondsSinceEpoch;

  static String encode({
    required String type,
    int seq = 0,
    String from = '',
    Map<String, dynamic>? data,
    int? ts,
  }) {
    return _jsonEncode({
      'v': version,
      't': type,
      'seq': seq,
      'ts': ts ?? nowMs(),
      if (from.isNotEmpty) 'from': from,
      if (data != null) 'd': data,
    });
  }

  static RoomEnvelope? decode(Object? raw) {
    final map = _asMap(raw);
    if (map == null) return null;
    final type = map['t']?.toString();
    if (type == null || type.isEmpty) return null;
    return RoomEnvelope(
      version: _asInt(map['v'], version),
      type: type,
      seq: _asInt(map['seq']),
      ts: _asInt(map['ts']),
      from: map['from']?.toString() ?? '',
      data: _asMap(map['d']) ?? const <String, dynamic>{},
    );
  }

  /// 极简 JSON 序列化：房间消息结构固定，直接用 jsonEncode 即可，
  /// 这里集中一处，方便将来换成二进制协议。
  static String _jsonEncode(Map<String, dynamic> map) => jsonEncode(map);

  static Map<String, dynamic>? _asMap(Object? value) {
    if (value is Map<String, dynamic>) return value;
    if (value is Map) {
      return value.map((k, v) => MapEntry(k.toString(), v));
    }
    return null;
  }

  static int _asInt(Object? value, [int fallback = 0]) {
    if (value is int) return value;
    if (value is num) return value.round();
    if (value is String) return int.tryParse(value) ?? fallback;
    return fallback;
  }
}

/// 消息类型常量。刻意与 openmusic 的 Socket.IO 事件名对齐，
/// 便于用 openmusic 的调试经验阅读日志，也便于将来接 openmusic 中继。
class RoomMessageType {
  RoomMessageType._();

  // ---- 客户端 → 服务器 ----
  static const String hello = 'join_room';
  static const String presence = 'presence_update';
  static const String timeSync = 'time_sync';
  static const String chatSend = 'chat_send';
  static const String command = 'room_command';
  static const String reportState = 'member_state';

  // ---- 服务器 → 客户端 ----
  static const String roomUpdate = 'room_update';
  static const String playbackState = 'playback_state';
  static const String queueSnapshot = 'queue_snapshot';
  static const String chatMessage = 'chat_message';
  static const String timeSyncReply = 'time_sync_reply';
  static const String system = 'system_message';
  static const String kicked = 'kicked';
  static const String error = 'error';

  // ---- 双向 ----
  static const String ping = 'ping';
  static const String pong = 'pong';
}

/// 房客可向房主发起的操作。
class RoomCommand {
  RoomCommand._();

  static const String play = 'play';
  static const String pause = 'pause';
  static const String next = 'next';
  static const String previous = 'previous';
  static const String seek = 'seek';
  static const String addTrack = 'add_track';
  static const String selectTrack = 'select_track';
  static const String setSpeed = 'set_speed';
  static const String resync = 'resync';
}

class RoomEnvelope {
  const RoomEnvelope({
    required this.version,
    required this.type,
    required this.seq,
    required this.ts,
    required this.from,
    required this.data,
  });

  final int version;
  final String type;
  final int seq;
  final int ts;
  final String from;
  final Map<String, dynamic> data;

  PlaybackAnchor? get anchor {
    if (type != RoomMessageType.playbackState) return null;
    final raw = data['anchor'] ?? data;
    if (raw is! Map) return null;
    return PlaybackAnchor.fromJson(Map<String, dynamic>.from(raw));
  }

  RoomTrack? get track {
    final raw = data['track'];
    if (raw is! Map) return null;
    return RoomTrack.fromJson(Map<String, dynamic>.from(raw));
  }

  TogetherChatMessage? get chat {
    if (type != RoomMessageType.chatMessage) return null;
    return TogetherChatMessage.fromJson(data);
  }

  String get text => data['text']?.toString() ?? '';

  int get code => data['code'] is int
      ? data['code'] as int
      : int.tryParse(data['code']?.toString() ?? '') ?? 0;
}
