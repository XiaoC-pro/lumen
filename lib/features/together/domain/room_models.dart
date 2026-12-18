import 'track_key.dart';

/// 房间成员可播放性状态。
///
/// 这三个状态是一起听能否稳定的关键：房客如果拿不到歌（本地没有、源解析失败、
/// 只有 30 秒试听片段），必须明确上报，否则房主会看到「成员在房间但没声音」，
/// 而房客端会被同步逻辑反复 seek / 重播。
enum MemberPlaybackState {
  /// 已解析到可播放资源，正在跟随房间进度。
  ready,

  /// 正在解析/缓冲（切歌瞬间、弱网）。房主应暂停推进，等成员追上。
  buffering,

  /// 拿不到这首歌（源里没有、只找到片段、被版权限制）。
  unavailable,
}

extension MemberPlaybackStateLabel on MemberPlaybackState {
  String get label => switch (this) {
    MemberPlaybackState.ready => '已就绪',
    MemberPlaybackState.buffering => '缓冲中',
    MemberPlaybackState.unavailable => '无此歌',
  };

  String get wireName => switch (this) {
    MemberPlaybackState.ready => 'ready',
    MemberPlaybackState.buffering => 'buffering',
    MemberPlaybackState.unavailable => 'unavailable',
  };

  static MemberPlaybackState fromWire(String? value) {
    return switch (value) {
      'ready' => MemberPlaybackState.ready,
      'buffering' => MemberPlaybackState.buffering,
      'unavailable' => MemberPlaybackState.unavailable,
      _ => MemberPlaybackState.buffering,
    };
  }
}

/// 房间里传输的曲目信息：不含任何插件内部 id，只保留可展示字段 + [TrackKey]。
class RoomTrack {
  const RoomTrack({
    required this.key,
    required this.title,
    required this.artist,
    this.album = '',
    this.durationMs = 0,
    this.coverUrl,
  });

  final String key;
  final String title;
  final String artist;
  final String album;
  final int durationMs;
  final String? coverUrl;

  bool get isValid => key.isNotEmpty && title.isNotEmpty;

  static const RoomTrack empty = RoomTrack(key: '', title: '', artist: '');

  factory RoomTrack.fromFields({
    required String title,
    required String artist,
    String album = '',
    int durationMs = 0,
    String? coverUrl,
  }) {
    return RoomTrack(
      key: TrackKey.build(title: title, artist: artist),
      title: title,
      artist: artist,
      album: album,
      durationMs: durationMs,
      coverUrl: coverUrl,
    );
  }

  Map<String, dynamic> toJson() => {
    'key': key,
    'title': title,
    'artist': artist,
    if (album.isNotEmpty) 'album': album,
    if (durationMs > 0) 'durationMs': durationMs,
    if (coverUrl != null && coverUrl!.isNotEmpty) 'coverUrl': coverUrl,
  };

  factory RoomTrack.fromJson(Map<String, dynamic> json) {
    final title = json['title']?.toString() ?? '';
    final artist = json['artist']?.toString() ?? '';
    final rawKey = json['key']?.toString() ?? '';
    return RoomTrack(
      key: rawKey.isNotEmpty
          ? rawKey
          : TrackKey.build(title: title, artist: artist),
      title: title,
      artist: artist,
      album: json['album']?.toString() ?? '',
      durationMs: _asInt(json['durationMs']),
      coverUrl: json['coverUrl']?.toString(),
    );
  }

  @override
  String toString() => '$title - $artist';
}

/// 播放锚点。
///
/// 房间同步的唯一权威数据：房主在 [anchorAtServerMs] 这一刻，曲子位于
/// [positionMs]，并且 [playing] 为真。房客用「服务器时钟」推算此刻应该在哪儿，
/// 而不是用「收到消息的时刻」——后者含网络抖动，是 Kazumi 公共服同步首版
/// 一直对不齐的根本原因。
class PlaybackAnchor {
  const PlaybackAnchor({
    required this.epoch,
    required this.seq,
    this.syncSeq = 0,
    required this.track,
    required this.positionMs,
    required this.playing,
    required this.anchorAtServerMs,
    this.rate = 1.0,
    this.queue = const [],
    this.queueIndex = -1,
    this.updatedBy = '',
    this.updatedByName = '',
    this.preparing = false,
    this.allowGuestControl = true,
  });

  /// 世代号：每次「换歌 / 队列重排 / 房主重新接管」都会 +1。
  /// 房客只接受 epoch >= 本地的消息，避免旧歌的残留进度覆盖新歌。
  final int epoch;

  /// 单调序号：同一 epoch 内严格递增，用来丢弃乱序到达的旧包。
  final int seq;

  /// 同步事件序号：只在选歌/起播、暂停、播放、拖动、倍速变化等需要
  /// 两端真正对齐一次的事件上递增。周期性心跳锚点不递增它，房客看到
  /// 相同 [syncSeq] 时只更新最新位置用于手动同步/漂移显示，不自动seek。
  final int syncSeq;

  final RoomTrack track;
  final int positionMs;
  final bool playing;
  final int anchorAtServerMs;
  final double rate;
  final List<RoomTrack> queue;
  final int queueIndex;
  final String updatedBy;
  final String updatedByName;

  /// 房主正在准备新曲（已发给房客加载，但还没正式起播）。
  final bool preparing;

  /// 随锚点附带房间设置，保证晚进房/中继场景也能拿到最新开关。
  final bool allowGuestControl;

  bool get hasTrack => track.isValid;

  Map<String, dynamic> toJson() => {
    'epoch': epoch,
    'seq': seq,
    'syncSeq': syncSeq,
    'track': track.toJson(),
    'positionMs': positionMs,
    'playing': playing,
    'anchorAtMs': anchorAtServerMs,
    'rate': rate,
    'queueIndex': queueIndex,
    if (queue.isNotEmpty)
      'queue': queue.map((t) => t.toJson()).toList(growable: false),
    if (updatedBy.isNotEmpty) 'by': updatedBy,
    if (updatedByName.isNotEmpty) 'byName': updatedByName,
    if (preparing) 'preparing': true,
    if (!allowGuestControl) 'allowGuestControl': false,
  };

  factory PlaybackAnchor.fromJson(Map<String, dynamic> json) {
    final rawQueue = json['queue'];
    final queue = <RoomTrack>[];
    if (rawQueue is List) {
      for (final item in rawQueue) {
        if (item is Map) {
          queue.add(RoomTrack.fromJson(Map<String, dynamic>.from(item)));
        }
      }
    }
    final rawTrack = json['track'];
    return PlaybackAnchor(
      epoch: _asInt(json['epoch']),
      seq: _asInt(json['seq']),
      syncSeq: _asInt(json['syncSeq']),
      track: rawTrack is Map
          ? RoomTrack.fromJson(Map<String, dynamic>.from(rawTrack))
          : RoomTrack.empty,
      positionMs: _asInt(json['positionMs']),
      playing: json['playing'] == true,
      anchorAtServerMs: _asInt(json['anchorAtMs']),
      rate: _asDouble(json['rate'], 1.0),
      queue: queue,
      queueIndex: _asInt(json['queueIndex'], -1),
      updatedBy: json['by']?.toString() ?? '',
      updatedByName: json['byName']?.toString() ?? '',
      preparing: json['preparing'] == true,
      allowGuestControl: json['allowGuestControl'] != false,
    );
  }
}

/// 房间成员。
class RoomMember {
  const RoomMember({
    required this.id,
    required this.name,
    required this.isHost,
    this.state = MemberPlaybackState.buffering,
    this.latencyMs = 0,
    this.joinedAtMs = 0,
    this.lastSeenMs = 0,
    this.trackKey = '',
  });

  final String id;
  final String name;
  final bool isHost;
  final MemberPlaybackState state;
  final int latencyMs;
  final int joinedAtMs;
  final int lastSeenMs;
  final String trackKey;

  RoomMember copyWith({
    String? name,
    bool? isHost,
    MemberPlaybackState? state,
    int? latencyMs,
    int? lastSeenMs,
    String? trackKey,
  }) {
    return RoomMember(
      id: id,
      name: name ?? this.name,
      isHost: isHost ?? this.isHost,
      state: state ?? this.state,
      latencyMs: latencyMs ?? this.latencyMs,
      joinedAtMs: joinedAtMs,
      lastSeenMs: lastSeenMs ?? this.lastSeenMs,
      trackKey: trackKey ?? this.trackKey,
    );
  }

  Map<String, dynamic> toJson() => {
    'id': id,
    'name': name,
    'isHost': isHost,
    'state': state.wireName,
    'latencyMs': latencyMs,
    if (joinedAtMs > 0) 'joinedAtMs': joinedAtMs,
    if (trackKey.isNotEmpty) 'trackKey': trackKey,
  };

  factory RoomMember.fromJson(Map<String, dynamic> json) {
    return RoomMember(
      id: json['id']?.toString() ?? '',
      name: json['name']?.toString() ?? '',
      isHost: json['isHost'] == true,
      state: MemberPlaybackStateLabel.fromWire(json['state']?.toString()),
      latencyMs: _asInt(json['latencyMs']),
      joinedAtMs: _asInt(json['joinedAtMs']),
      lastSeenMs: _asInt(json['lastSeenMs']),
      trackKey: json['trackKey']?.toString() ?? '',
    );
  }
}

/// 房间连接方式。决定 UI 文案与是否需要启动本地服务器。
enum TogetherMode {
  /// 未连接。
  idle,

  /// 房主：本机内置服务器，房客在同一个局域网（含 UU 加速器联机房）直连。
  lanHost,

  /// 房客：连局域网里的房主。
  lanGuest,

  /// 公共服务器（relay）房间的房客，可跨公网。
  relay,

  /// 公共服务器（relay）房间的房主：自己不监听端口，把锚点推给中继。
  relayHost,
}

extension TogetherModeLabel on TogetherMode {
  String get label => switch (this) {
    TogetherMode.idle => '未连接',
    TogetherMode.lanHost => '本机房间（局域网/UU）',
    TogetherMode.lanGuest => '局域网房间',
    TogetherMode.relay => '公共服务器房间',
    TogetherMode.relayHost => '公共服务器房间（我是房主）',
  };

  bool get isConnected => this != TogetherMode.idle;

  /// 房主职责：算锚点、定时广播、转发房客的操作。
  bool get isHost =>
      this == TogetherMode.lanHost || this == TogetherMode.relayHost;

  /// 走公网中继（需要 server/lume-relay）。
  bool get viaRelay =>
      this == TogetherMode.relay || this == TogetherMode.relayHost;
}

/// 连接阶段，用于 UI 状态机与重连提示。
enum TogetherStatus { idle, connecting, connected, reconnecting, closed, error }

/// 房间整体状态（不可变，控制器 push 新对象）。
class TogetherState {
  const TogetherState({
    this.mode = TogetherMode.idle,
    this.status = TogetherStatus.idle,
    this.roomId = '',
    this.roomName = '',
    this.selfId = '',
    this.selfName = '',
    this.members = const [],
    this.anchor,
    this.serverHint = '',
    this.latencyMs = 0,
    this.clockOffsetMs = 0,
    this.localTrackKey = '',
    this.localState = MemberPlaybackState.buffering,
    this.lastError,
    this.chat = const [],
    this.driftMs = 0,
    this.allowGuestControl = true,
    this.joinedAtMs = 0,
  });

  final TogetherMode mode;
  final TogetherStatus status;
  final String roomId;
  final String roomName;
  final String selfId;
  final String selfName;
  final List<RoomMember> members;
  final PlaybackAnchor? anchor;

  /// 房主模式下展示给房客的连接提示，例如 `192.168.1.7:47821` 或六位房间码。
  final String serverHint;
  final int latencyMs;
  final int clockOffsetMs;

  /// 本机当前解析到的曲目 key，用来判断房主的歌自己有没有。
  final String localTrackKey;
  final MemberPlaybackState localState;
  final String? lastError;
  final List<TogetherChatMessage> chat;

  /// 最近一次纠偏的漂移量（毫秒，带符号），>0 表示本机超前。
  final int driftMs;
  final bool allowGuestControl;
  final int joinedAtMs;

  bool get isHost => mode.isHost;
  bool get isConnected => status == TogetherStatus.connected;
  bool get hasRoom => mode.isConnected && roomId.isNotEmpty;

  RoomMember? get self {
    for (final m in members) {
      if (m.id == selfId) return m;
    }
    return null;
  }

  /// 房客侧：房主的歌本机拿不到时需要显式提示，不要静默。
  bool get trackMissing =>
      !isHost &&
      anchor != null &&
      anchor!.hasTrack &&
      localState == MemberPlaybackState.unavailable;

  TogetherState copyWith({
    TogetherMode? mode,
    TogetherStatus? status,
    String? roomId,
    String? roomName,
    String? selfId,
    String? selfName,
    List<RoomMember>? members,
    PlaybackAnchor? anchor,
    bool clearAnchor = false,
    String? serverHint,
    int? latencyMs,
    int? clockOffsetMs,
    String? localTrackKey,
    MemberPlaybackState? localState,
    String? lastError,
    bool clearError = false,
    List<TogetherChatMessage>? chat,
    int? driftMs,
    bool? allowGuestControl,
    int? joinedAtMs,
  }) {
    return TogetherState(
      mode: mode ?? this.mode,
      status: status ?? this.status,
      roomId: roomId ?? this.roomId,
      roomName: roomName ?? this.roomName,
      selfId: selfId ?? this.selfId,
      selfName: selfName ?? this.selfName,
      members: members ?? this.members,
      anchor: clearAnchor ? null : (anchor ?? this.anchor),
      serverHint: serverHint ?? this.serverHint,
      latencyMs: latencyMs ?? this.latencyMs,
      clockOffsetMs: clockOffsetMs ?? this.clockOffsetMs,
      localTrackKey: localTrackKey ?? this.localTrackKey,
      localState: localState ?? this.localState,
      lastError: clearError ? null : (lastError ?? this.lastError),
      chat: chat ?? this.chat,
      driftMs: driftMs ?? this.driftMs,
      allowGuestControl: allowGuestControl ?? this.allowGuestControl,
      joinedAtMs: joinedAtMs ?? this.joinedAtMs,
    );
  }
}

/// 房间内文字消息（一起听时的闲聊，最多保留 [TogetherChatMessage.maxKeep] 条）。
class TogetherChatMessage {
  const TogetherChatMessage({
    required this.id,
    required this.senderId,
    required this.senderName,
    required this.text,
    required this.atServerMs,
    this.system = false,
  });

  static const int maxKeep = 100;

  final String id;
  final String senderId;
  final String senderName;
  final String text;
  final int atServerMs;
  final bool system;

  Map<String, dynamic> toJson() => {
    'id': id,
    'senderId': senderId,
    'senderName': senderName,
    'text': text,
    'atMs': atServerMs,
    if (system) 'system': true,
  };

  factory TogetherChatMessage.fromJson(Map<String, dynamic> json) {
    return TogetherChatMessage(
      id: json['id']?.toString() ?? '',
      senderId: json['senderId']?.toString() ?? '',
      senderName: json['senderName']?.toString() ?? '',
      text: json['text']?.toString() ?? '',
      atServerMs: _asInt(json['atMs']),
      system: json['system'] == true,
    );
  }
}

int _asInt(Object? value, [int fallback = 0]) {
  if (value is int) return value;
  if (value is num) return value.round();
  if (value is String) return int.tryParse(value) ?? fallback;
  return fallback;
}

double _asDouble(Object? value, double fallback) {
  if (value is double) return value;
  if (value is num) return value.toDouble();
  if (value is String) return double.tryParse(value) ?? fallback;
  return fallback;
}
