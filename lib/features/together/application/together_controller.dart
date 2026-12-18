import 'dart:async';
import 'dart:math' as math;

import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../player/application/playback_controller.dart';
import '../../player/domain/models/play_mode.dart';
import '../../player/domain/models/playback_state.dart';
import '../../player/domain/models/song.dart';
import '../domain/room_models.dart';
import '../domain/room_protocol.dart';
import '../domain/together_address.dart';
import '../domain/track_key.dart';
import '../data/lan_discovery.dart';
import '../data/lume_room_server.dart';
import '../data/mqtt_room_endpoint.dart';

/// 把房间里的曲目描述解析成本地可播放的 [Song]，解析不出来返回 null。
typedef RoomTrackResolver = Future<Song?> Function(RoomTrack track);

/// 一起听的总控。
///
/// 房主和房客共用这一个控制器，靠 [TogetherMode] 分支：
///  * 房主：把本地播放状态压成锚点广播出去，并执行房客发来的控制命令；
///  * 房客：按锚点对齐本地播放器，把「解析不到 / 正在缓冲」报给房主；
///  * 中继：协议不变，只是把端点换成公网 relay 的 WebSocket。
///
/// 对齐模型：
///   目标位置 = anchor.positionMs + (serverNow - anchor.anchorAtServerMs) * rate
/// 两端时钟偏差（[TogetherState.clockOffsetMs]）用 time_sync 往返估计。
/// 3.0.5 起同步改为「事件驱动」：只在选歌起播、暂停/播放、拖动进度、
/// 切歌/倍速变化以及手动「立即同步」时对齐一次；2.5 秒心跳只更新最新
/// 锚点用于漂移显示和手动同步，不再周期性 seek 或重载音频。
class TogetherController extends StateNotifier<TogetherState> {
  TogetherController({
    required PlaybackController playback,
    required RoomTrackResolver resolveTrack,
    required String selfId,
    required String selfName,
  }) : _playback = playback,
       _resolveTrack = resolveTrack,
       _selfId = selfId,
       _selfName = selfName,
       super(
         TogetherState(
           selfId: selfId,
           selfName: selfName,
           members: [RoomMember(id: selfId, name: selfName, isHost: false)],
         ),
       ) {
    _playbackSub = _playback.stream.listen(_onLocalPlaybackChanged);
  }

  final PlaybackController _playback;
  final RoomTrackResolver _resolveTrack;
  final String _selfId;
  final String _selfName;

  StreamSubscription<PlaybackState>? _playbackSub;
  StreamSubscription<RoomEnvelope>? _endpointSub;

  RoomEndpoint? _endpoint;
  LumeRoomServer? _server;
  LanDiscovery? _discovery;

  Timer? _anchorTimer;
  Timer? _alignTimer;
  Timer? _memberTimer;

  /// 服务端时钟 - 本机时钟（毫秒）。
  int _clockOffsetMs = 0;
  final List<_ClockSample> _clockSamples = <_ClockSample>[];

  int _epoch = 0;
  int _seq = 0;
  int _syncSeq = 0;
  int _appliedEpoch = -1;
  int _appliedSyncSeq = -1;
  String _localTrackKey = '';
  DateTime? _applyGuardUntil;
  bool _resolving = false;
  PlaybackAnchor? _queuedAnchor;

  // 房主加载屏障：选曲后先暂停加载，等双方都 ready 再一起起播。
  int _hostBarrierToken = 0;
  bool _hostPreparing = false;
  RoomTrack? _hostPreparingTrack;
  List<RoomTrack>? _hostPreparingQueue;
  int _hostPreparingIndex = 0;

  // 用于判断房主本地暂停/拖动（对比上一次广播锚点的预期位置）。
  bool _lastPublishedPlaying = false;
  double _lastPublishedRate = 1.0;
  bool _suppressHostLocalEvents = false;

  String get selfId => _selfId;

  // ---------------------------------------------------------------------------
  // 开房 / 进房 / 离房
  // ---------------------------------------------------------------------------

  Future<void> hostRoom({
    required String roomName,
    int port = 47821,
    int discoveryPort = 47823,
  }) async {
    await leave();
    _setStatus(TogetherStatus.connecting);
    final server = LumeRoomServer(
      httpPort: port,
      discoveryPort: discoveryPort,
      roomName: roomName,
      hostName: _selfName,
    );
    try {
      await server.start(hostDisplayName: _selfName);
      _server = server;
      _endpoint = server.connectHost(clientId: _selfId);
      _bind(_endpoint!);
      _playback.setUserActionInterceptor(_onUserAction);
      _playback.setAutoNextEnabled(true);
      state = state.copyWith(
        mode: TogetherMode.lanHost,
        status: TogetherStatus.connected,
        roomId: server.roomId,
        roomName: roomName,
        serverHint: server.localAddressHint,
        members: server.members,
        joinedAtMs: RoomProtocol.nowMs(),
        clearError: true,
      );
      // 立刻推一次，后进来的房客一进门就对齐。
      _publishAnchor(force: true, newEpoch: true, syncEvent: true);
      _anchorTimer = Timer.periodic(
        const Duration(milliseconds: 2500),
        (_) => _publishAnchor(),
      );
      _memberTimer = Timer.periodic(const Duration(seconds: 5), (_) {
        if (_server != null) {
          state = state.copyWith(members: _server!.members);
        }
      });
    } catch (error) {
      await server.stop();
      _setStatus(TogetherStatus.error, error: '开房失败：$error');
    }
  }

  Future<void> joinLan({
    required String host,
    required int port,
    required String roomId,
  }) {
    // 用户常直接把 UU 联机房显示的「172.19.163.2:47821」整段粘进来，
    // 也可能粘贴 ws://.../ws；统一解析出干净的 host 与端口。
    final parsed = TogetherAddress.parseLanHost(host, defaultPort: port);
    return _connectGuest(
      mode: TogetherMode.lanGuest,
      uri: Uri(scheme: 'ws', host: parsed.host, port: parsed.port, path: '/ws'),
      roomId: roomId,
      serverHint: '${parsed.host}:${parsed.port}',
    );
  }

  /// 公网中继（`server/lume-relay`）进房。
  Future<void> joinRelay({required String relayUrl, required String roomId}) {
    final uri = TogetherAddress.relayRoomUri(relayUrl, roomId);
    return _connectGuest(
      mode: TogetherMode.relay,
      uri: uri,
      roomId: roomId,
      serverHint: TogetherAddress.displayRelay(relayUrl),
    );
  }

  /// 在中继上开房：本机不监听端口，把锚点直接推给中继，房客从任何网络都能连。
  ///
  /// 房间码本地生成，房主把「中继地址 + 房间码」发给房客即可；
  /// 中继只是转发，不解析音频，也不存歌单。
  Future<void> hostRelayRoom({
    required String relayUrl,
    String roomName = '我的房间',
  }) async {
    if (relayUrl.trim().isEmpty) {
      _setStatus(TogetherStatus.error, error: '先填中继地址，例如 http://1.2.3.4:47830');
      return;
    }
    final code = LumeRoomServer.newRoomCode();
    final uri = TogetherAddress.relayRoomUri(relayUrl, code);
    final base = TogetherAddress.displayRelay(relayUrl);
    await _connectGuest(
      mode: TogetherMode.relayHost,
      uri: uri,
      roomId: code,
      serverHint: '$base · 房号 $code',
      roomName: roomName,
      joinData: const {'host': true},
    );
    if (state.mode != TogetherMode.relayHost) return;
    // 房主循环：立刻推一次，让先进来的房客一进门就对齐；之后每 2.5 秒一推。
    _publishAnchor(force: true, newEpoch: true, syncEvent: true);
    _anchorTimer?.cancel();
    _anchorTimer = Timer.periodic(
      const Duration(milliseconds: 2500),
      (_) => _publishAnchor(),
    );
  }

  /// 当前房间号（房主拿去发群里用）；没进房时返回空串。
  String shareRoomCode() {
    if (state.status != TogetherStatus.connected) return '';
    return state.roomId;
  }

  Future<void> _connectGuest({
    required TogetherMode mode,
    required Uri uri,
    required String roomId,
    required String serverHint,
    String? roomName,
    Map<String, dynamic>? joinData,
  }) async {
    await leave();
    _setStatus(TogetherStatus.connecting);
    try {
      final isMqtt = uri.scheme == 'mqtt' || uri.scheme == 'mqtts';
      final RoomEndpoint endpoint;
      if (isMqtt) {
        endpoint = await MqttRoomEndpoint.connect(
          uri: uri,
          roomId: roomId,
          clientId: _selfId,
          clientName: _selfName,
          joinData: joinData,
        );
      } else {
        endpoint = await WebSocketRoomEndpoint.connect(
          uri: uri,
          clientId: _selfId,
          clientName: _selfName,
          joinData: joinData,
        );
      }
      _endpoint = endpoint;
      _bind(endpoint);
      _playback.setUserActionInterceptor(_onUserAction);
      _playback.setAutoNextEnabled(
        mode != TogetherMode.lanGuest && mode != TogetherMode.relay,
      );
      state = state.copyWith(
        mode: mode,
        status: TogetherStatus.connected,
        roomId: roomId,
        roomName: roomName ?? state.roomName,
        serverHint: serverHint,
        joinedAtMs: RoomProtocol.nowMs(),
        clearError: true,
      );
      _sendTimeSync();
      _sendMemberState();
      _alignTimer = Timer.periodic(
        const Duration(milliseconds: 400),
        (_) => _alignTick(),
      );
      _memberTimer = Timer.periodic(
        const Duration(seconds: 5),
        (_) => _sendMemberState(),
      );
    } catch (error) {
      _setStatus(TogetherStatus.error, error: '进房失败：$error');
    }
  }

  Future<void> leave() async {
    _playback.setUserActionInterceptor(null);
    _playback.setAutoNextEnabled(true);
    _hostBarrierToken++;
    _hostPreparing = false;
    _hostPreparingTrack = null;
    _hostPreparingQueue = null;
    _queuedAnchor = null;
    _resolving = false;
    _anchorTimer?.cancel();
    _anchorTimer = null;
    _alignTimer?.cancel();
    _alignTimer = null;
    _memberTimer?.cancel();
    _memberTimer = null;
    await _endpointSub?.cancel();
    _endpointSub = null;
    try {
      await _endpoint?.close();
    } catch (_) {}
    _endpoint = null;
    final server = _server;
    _server = null;
    if (server != null) {
      try {
        await server.stop();
      } catch (_) {}
    }
    _clockSamples.clear();
    _clockOffsetMs = 0;
    _epoch = 0;
    _seq = 0;
    _syncSeq = 0;
    _appliedEpoch = -1;
    _appliedSyncSeq = -1;
    _lastPublishedPlaying = false;
    _lastPublishedRate = 1.0;
    _suppressHostLocalEvents = false;
    _localTrackKey = '';
    if (mounted) {
      state = TogetherState(
        selfId: _selfId,
        selfName: _selfName,
        members: [RoomMember(id: _selfId, name: _selfName, isHost: false)],
      );
    }
  }

  /// 扫描局域网房间（房客用）。
  Stream<List<DiscoveredRoom>> discoverRooms() {
    final discovery = _discovery ??= LanDiscovery();
    unawaited(discovery.start().catchError((Object _) {}));
    return discovery.rooms;
  }

  // ---------------------------------------------------------------------------
  // 房主：把本地播放状态压成锚点
  // ---------------------------------------------------------------------------

  void _onLocalPlaybackChanged(PlaybackState playback) {
    final song = playback.currentSong;
    final key = song == null ? '' : _trackKeyOf(song);
    if (state.mode == TogetherMode.idle) return;
    if (state.mode.isHost) {
      if (_hostPreparing) {
        _localTrackKey = key;
        return;
      }
      if (_suppressHostLocalEvents) return;
      if (key != _localTrackKey) {
        _localTrackKey = key;
        _publishAnchor(
          force: true,
          newEpoch: true,
          syncEvent: true,
          positionOverride: playback.position.inMilliseconds,
          playingOverride: playback.isPlaying,
        );
        return;
      }
      final anchor = state.anchor;
      if (anchor != null && anchor.hasTrack) {
        final expected = _expectedPositionMs(anchor);
        final drift = (playback.position.inMilliseconds - expected).abs();
        final rate = _playbackRate();
        final rateChanged = (rate - _lastPublishedRate).abs() > 0.001;
        if (playback.isPlaying != _lastPublishedPlaying ||
            drift > 800 ||
            rateChanged) {
          _publishAnchor(
            force: true,
            syncEvent: true,
            positionOverride: playback.position.inMilliseconds,
            playingOverride: playback.isPlaying,
          );
        }
      }
      return;
    }
    if (_isApplyingRemote() || _resolving) {
      _localTrackKey = key;
      return;
    }
    if (key != _localTrackKey) {
      _localTrackKey = key;
      state = state.copyWith(localTrackKey: key);
      _sendMemberState();
    }
  }

  void _publishAnchor({
    bool force = false,
    bool newEpoch = false,
    bool syncEvent = false,
    int? positionOverride,
    bool? playingOverride,
  }) {
    final endpoint = _endpoint;
    if (endpoint == null || !state.mode.isHost) return;
    final playback = _playback.state;
    if (_hostPreparing && _hostPreparingTrack != null) {
      if (newEpoch) {
        _epoch += 1;
        _seq = 0;
      }
      if (syncEvent) _syncSeq += 1;
      _seq += 1;
      _localTrackKey = _hostPreparingTrack!.key;
      final anchor = PlaybackAnchor(
        epoch: _epoch,
        seq: _seq,
        syncSeq: _syncSeq,
        track: _hostPreparingTrack!,
        positionMs: 0,
        playing: false,
        anchorAtServerMs: _serverNowMs(),
        queue:
            _hostPreparingQueue ??
            playback.queue.take(200).map(_roomTrackOf).toList(growable: false),
        queueIndex: _hostPreparingIndex,
        updatedBy: _selfId,
        updatedByName: _selfName,
        preparing: true,
        allowGuestControl: state.allowGuestControl,
        rate: _playbackRate(),
      );
      endpoint.send(
        RoomMessageType.playbackState,
        data: {'anchor': anchor.toJson()},
      );
      state = state.copyWith(anchor: anchor);
      _lastPublishedPlaying = false;
      _lastPublishedRate = _playbackRate();
      return;
    }
    final song = playback.currentSong;
    if (song == null) {
      if (force) {
        _localTrackKey = '';
        state = state.copyWith(clearAnchor: true);
      }
      return;
    }
    if (newEpoch) {
      _epoch += 1;
      _seq = 0;
    }
    if (syncEvent) _syncSeq += 1;
    _seq += 1;
    _localTrackKey = _trackKeyOf(song);
    final playing = playingOverride ?? _playback.isPlaying;
    final positionMs =
        positionOverride ?? _playback.currentPosition.inMilliseconds;
    final anchor = PlaybackAnchor(
      epoch: _epoch,
      seq: _seq,
      syncSeq: _syncSeq,
      track: _roomTrackOf(song),
      positionMs: positionMs,
      playing: playing,
      anchorAtServerMs: _serverNowMs(),
      queue: playback.queue.take(200).map(_roomTrackOf).toList(growable: false),
      queueIndex: playback.currentIndex,
      updatedBy: _selfId,
      updatedByName: _selfName,
      preparing: false,
      allowGuestControl: state.allowGuestControl,
      rate: _playbackRate(),
    );
    endpoint.send(
      RoomMessageType.playbackState,
      data: {'anchor': anchor.toJson()},
    );
    state = state.copyWith(anchor: anchor);
    _lastPublishedPlaying = playing;
    _lastPublishedRate = _playbackRate();
  }

  // ---------------------------------------------------------------------------
  // 房客：按锚点对齐
  // ---------------------------------------------------------------------------

  void _alignTick() {
    final anchor = state.anchor;
    if (anchor == null ||
        state.mode.isHost ||
        state.mode == TogetherMode.idle) {
      return;
    }
    final playback = _playback.state;
    final expected = _expectedPositionMs(anchor);
    final drift = expected - playback.position.inMilliseconds;
    if (drift != state.driftMs) {
      state = state.copyWith(driftMs: drift);
    }
    // 周期心跳只刷新 driftMs 供界面显示和手动同步使用。
    // 3.0.5 不再在这里自动 play/pause/seek/换曲，否则每次心跳都会打断听感。
  }

  int _expectedPositionMs(PlaybackAnchor anchor) {
    if (!anchor.playing) return anchor.positionMs;
    final elapsed = _serverNowMs() - anchor.anchorAtServerMs;
    if (elapsed <= 0) return anchor.positionMs;
    return (anchor.positionMs + elapsed * anchor.rate).round();
  }

  bool _isNewSync(PlaybackAnchor anchor) =>
      anchor.epoch > _appliedEpoch ||
      (anchor.epoch == _appliedEpoch && anchor.syncSeq > _appliedSyncSeq);

  Future<void> _applyAnchor(PlaybackAnchor anchor, {bool force = false}) async {
    if (state.mode.isHost || state.mode == TogetherMode.idle) return;
    if (!force && !_isNewSync(anchor)) return;
    if (_resolving) {
      if (force || _isNewSync(anchor)) _queuedAnchor = anchor;
      return;
    }
    _appliedEpoch = anchor.epoch;
    _appliedSyncSeq = anchor.syncSeq;
    if (!anchor.hasTrack) return;

    _resolving = true;
    final key = anchor.track.key;
    final sameTrack =
        state.localTrackKey == key && _playback.state.currentSong != null;
    try {
      if (sameTrack && state.localState == MemberPlaybackState.ready) {
        if (!anchor.preparing) {
          await _guardAsync(() async {
            final speed = _safeRate(anchor.rate);
            if ((_playback.currentSpeed - speed).abs() > 0.001) {
              await _playback.setSpeed(speed);
            }
            final expected = math.max(0, _expectedPositionMs(anchor));
            if ((expected - _playback.currentPosition.inMilliseconds).abs() >
                120) {
              await _playback.seek(Duration(milliseconds: expected));
            }
            if (anchor.playing != _playback.isPlaying) {
              if (anchor.playing) {
                await _playback.play();
              } else {
                await _playback.pause();
              }
            }
          });
        }
        return;
      }

      state = state.copyWith(
        localTrackKey: key,
        localState: MemberPlaybackState.buffering,
      );
      _sendMemberState();
      final song = await _resolveTrack(anchor.track);
      if (song == null) {
        state = state.copyWith(localState: MemberPlaybackState.unavailable);
        _sendMemberState();
        return;
      }
      if (state.anchor != null && state.anchor!.track.key != key) {
        _queuedAnchor = state.anchor;
        return;
      }
      final loaded = await _playback.runAsInternal(() async {
        await _playback.setQueue([song], autoPlay: false);
        return _playback.waitUntilReady(timeout: const Duration(seconds: 10));
      });
      if (state.anchor != null && state.anchor!.track.key != key) {
        _queuedAnchor = state.anchor;
        return;
      }
      if (!loaded) {
        throw StateError('track load timeout');
      }
      final latest = state.anchor ?? anchor;
      await _guardAsync(() async {
        final speed = _safeRate(latest.rate);
        if ((_playback.currentSpeed - speed).abs() > 0.001) {
          await _playback.setSpeed(speed);
        }
        final target = math.max(0, _expectedPositionMs(latest));
        await _playback.seek(Duration(milliseconds: target));
        if (!latest.preparing) {
          if (latest.playing) {
            await _playback.play();
          } else {
            await _playback.pause();
          }
        }
      });
      if (state.anchor != null && state.anchor!.track.key != key) {
        _queuedAnchor = state.anchor;
        return;
      }
      if (latest.epoch > _appliedEpoch ||
          (latest.epoch == _appliedEpoch && latest.syncSeq > _appliedSyncSeq)) {
        _appliedEpoch = latest.epoch;
        _appliedSyncSeq = latest.syncSeq;
      }
      state = state.copyWith(
        localState: MemberPlaybackState.ready,
        localTrackKey: key,
      );
      _sendMemberState();
    } catch (_) {
      if (state.localTrackKey == key) {
        state = state.copyWith(localState: MemberPlaybackState.unavailable);
        _sendMemberState();
      }
    } finally {
      _resolving = false;
      _localTrackKey = key;
      final queued = _queuedAnchor;
      _queuedAnchor = null;
      if (queued != null && state.mode != TogetherMode.idle) {
        unawaited(_applyAnchor(queued));
      }
    }
  }

  bool _isApplyingRemote() {
    final until = _applyGuardUntil;
    return until != null && DateTime.now().isBefore(until);
  }

  Future<void> _guardAsync(Future<void> Function() action) async {
    _applyGuardUntil = DateTime.now().add(const Duration(milliseconds: 700));
    try {
      await _playback.runAsInternal(action);
    } catch (_) {}
  }

  double _safeRate(double raw) => raw.isFinite && raw > 0 ? raw : 1.0;

  double _playbackRate() => _safeRate(_playback.currentSpeed);

  // ---------------------------------------------------------------------------
  // 事件
  // ---------------------------------------------------------------------------

  void _bind(RoomEndpoint endpoint) {
    _endpointSub = endpoint.events.listen(_onEvent);
  }

  void _onEvent(RoomEnvelope envelope) {
    switch (envelope.type) {
      case RoomMessageType.hello:
        // MQTT 公共服务器没有房间服务端；房主收到新人 hello 就立刻推一次锚点，
        // 免得房客等 2.5 秒的定时广播才能对齐。
        if (state.mode.isHost) _publishAnchor(force: true);
      case RoomMessageType.timeSync:
        _sendTimeSync(t0: envelope.ts);
      case RoomMessageType.timeSyncReply:
        _onTimeSyncReply(envelope);
      case RoomMessageType.playbackState:
        _onPlaybackState(envelope);
      case RoomMessageType.presence:
        _onPresence(envelope);
      case RoomMessageType.reportState:
        _onMemberState(envelope);
      case RoomMessageType.chatMessage:
        _onChat(envelope, system: false);
      case RoomMessageType.system:
        _onChat(envelope, system: true);
      case RoomMessageType.command:
        _onRemoteCommand(envelope);
      case RoomMessageType.roomUpdate:
        _onRoomUpdate(envelope);
      case RoomMessageType.kicked:
        final reason = envelope.text;
        unawaited(leave());
        _setStatus(
          TogetherStatus.closed,
          error: reason.isEmpty ? '你已被移出房间' : reason,
        );
      case RoomMessageType.error:
        _setStatus(
          TogetherStatus.error,
          error: envelope.text.isEmpty ? '房间出错' : envelope.text,
        );
    }
  }

  void _onPlaybackState(RoomEnvelope envelope) {
    final anchor = envelope.anchor;
    if (anchor == null) return;
    if (state.mode.isHost || state.mode == TogetherMode.idle) return;
    final current = state.anchor;
    if (current != null) {
      final older =
          anchor.epoch < current.epoch ||
          (anchor.epoch == current.epoch && anchor.seq < current.seq);
      if (older) return;
    }
    state = state.copyWith(
      anchor: anchor,
      allowGuestControl: anchor.allowGuestControl,
    );
    if (!_isNewSync(anchor)) return;
    unawaited(_applyAnchor(anchor));
  }

  /// 中继/服务器广播的房间设置变更（允许房客控制、房名）。
  void _onRoomUpdate(RoomEnvelope envelope) {
    final allow = envelope.data['allowGuestControl'];
    final roomName = envelope.data['roomName']?.toString();
    final text = envelope.data['roomId']?.toString();
    state = state.copyWith(
      allowGuestControl: allow is bool ? allow : state.allowGuestControl,
      roomName: (roomName != null && roomName.isNotEmpty)
          ? roomName
          : state.roomName,
      roomId: (state.roomId.isEmpty && text != null && text.isNotEmpty)
          ? text
          : state.roomId,
    );
  }

  /// 房主侧收到房客的播放控制命令（服务器把房客的 room_command 转发给房主）。
  /// 旧实现没有这个分支，房客点暂停/切歌/拖动进度条全部石沉大海。
  void _onRemoteCommand(RoomEnvelope envelope) {
    if (!state.mode.isHost) return;
    if (envelope.from.isNotEmpty && envelope.from == _selfId) return;
    final command = envelope.data['command']?.toString() ?? '';
    if (command.isEmpty) return;
    if (!state.allowGuestControl && command != RoomCommand.resync) return;
    final rawPos = envelope.data['positionMs'];
    final positionMs = rawPos is int
        ? rawPos
        : int.tryParse(rawPos?.toString() ?? '');
    final rawSpeed = envelope.data['speed'];
    final speed = rawSpeed is num
        ? rawSpeed.toDouble()
        : double.tryParse(rawSpeed?.toString() ?? '');
    RoomTrack? track;
    final rawTrack = envelope.data['track'];
    if (rawTrack is Map) {
      final parsed = RoomTrack.fromJson(Map<String, dynamic>.from(rawTrack));
      if (parsed.isValid) track = parsed;
    }
    final queue = <RoomTrack>[];
    final rawQueue = envelope.data['queue'];
    if (rawQueue is List) {
      for (final item in rawQueue) {
        if (item is Map) {
          final parsed = RoomTrack.fromJson(Map<String, dynamic>.from(item));
          if (parsed.isValid) queue.add(parsed);
        }
      }
    }
    final rawIndex = envelope.data['queueIndex'];
    final queueIndex = rawIndex is int
        ? rawIndex
        : int.tryParse(rawIndex?.toString() ?? '');
    unawaited(
      _handleCommand(
        command,
        positionMs: positionMs,
        speed: speed,
        track: track,
        queue: queue,
        queueIndex: queueIndex,
      ),
    );
  }

  void _onPresence(RoomEnvelope envelope) {
    final raw = envelope.data['members'];
    if (raw is! List) return;
    final members = <RoomMember>[];
    for (final item in raw) {
      if (item is Map) {
        members.add(RoomMember.fromJson(Map<String, dynamic>.from(item)));
      }
    }
    state = state.copyWith(
      members: members,
      roomName: envelope.data['roomName']?.toString() ?? state.roomName,
      allowGuestControl: envelope.data['allowGuestControl'] is bool
          ? envelope.data['allowGuestControl'] as bool
          : state.allowGuestControl,
    );
  }

  void _onMemberState(RoomEnvelope envelope) {
    final raw = envelope.data['member'];
    if (raw is! Map) return;
    final incoming = RoomMember.fromJson(Map<String, dynamic>.from(raw));
    final members = state.members
        .map((member) => member.id == incoming.id ? incoming : member)
        .toList(growable: false);
    if (members.length == state.members.length) {
      state = state.copyWith(members: members);
    } else {
      state = state.copyWith(members: [...state.members, incoming]);
    }
  }

  void _onChat(RoomEnvelope envelope, {required bool system}) {
    final message = TogetherChatMessage(
      id: '${envelope.ts}-${envelope.from}',
      senderId: envelope.from,
      senderName: envelope.data['name']?.toString() ?? '成员',
      text: envelope.text,
      atServerMs: envelope.ts,
      system: system || envelope.from.isEmpty,
    );
    if (message.text.isEmpty) return;
    final chat = [...state.chat, message];
    state = state.copyWith(
      chat: chat.length > TogetherChatMessage.maxKeep
          ? chat.sublist(chat.length - TogetherChatMessage.maxKeep)
          : chat,
    );
  }

  // ---------------------------------------------------------------------------
  // 时钟
  // ---------------------------------------------------------------------------

  void _sendTimeSync({int? t0}) {
    _endpoint?.send(
      RoomMessageType.timeSync,
      data: {'t0': t0 ?? RoomProtocol.nowMs()},
    );
  }

  void _onTimeSyncReply(RoomEnvelope envelope) {
    final now = RoomProtocol.nowMs();
    final t0 = envelope.data['t0'];
    final t1 = envelope.data['t1'];
    if (t0 is! int || t1 is! int) return;
    final rtt = now - t0;
    if (rtt < 0 || rtt > 5000) return;
    _clockSamples.add(_ClockSample(offset: t1 + rtt ~/ 2 - now, rtt: rtt));
    if (_clockSamples.length > RoomProtocol.clockSampleCount) {
      _clockSamples.removeAt(0);
    }
    // 取 RTT 最小的那次采样：网络越稳，偏差算得越准。
    final best = _clockSamples.reduce((a, b) => a.rtt <= b.rtt ? a : b);
    _clockOffsetMs = best.offset;
    state = state.copyWith(clockOffsetMs: _clockOffsetMs, latencyMs: best.rtt);
  }

  int _serverNowMs() => RoomProtocol.nowMs() + _clockOffsetMs;

  // ---------------------------------------------------------------------------
  // 命令 / 聊天 / 上报
  // ---------------------------------------------------------------------------

  bool get canControl =>
      state.mode.isHost ||
      (state.mode != TogetherMode.idle && state.allowGuestControl);

  void sendCommand(
    String command, {
    int? positionMs,
    double? speed,
    RoomTrack? track,
    List<RoomTrack>? queue,
    int? queueIndex,
  }) {
    if (!canControl) return;
    if (state.mode.isHost) {
      unawaited(
        _handleCommand(
          command,
          positionMs: positionMs,
          speed: speed,
          track: track,
          queue: queue,
          queueIndex: queueIndex,
        ),
      );
      return;
    }
    _endpoint?.send(
      RoomMessageType.command,
      data: {
        'command': command,
        if (positionMs != null) 'positionMs': positionMs,
        if (speed != null) 'speed': speed,
        if (track != null) 'track': track.toJson(),
        if (queue != null && queue.isNotEmpty)
          'queue': queue.map((t) => t.toJson()).toList(growable: false),
        if (queueIndex != null) 'queueIndex': queueIndex,
      },
    );
  }

  Future<void> _handleCommand(
    String command, {
    int? positionMs,
    double? speed,
    RoomTrack? track,
    List<RoomTrack>? queue,
    int? queueIndex,
  }) async {
    if (!state.mode.isHost) return;
    switch (command) {
      case RoomCommand.resync:
        _publishAnchor(force: true, syncEvent: true);
      case RoomCommand.play:
        await _hostApplyPlayPause(true);
      case RoomCommand.pause:
        await _hostApplyPlayPause(false);
      case RoomCommand.next:
        await _hostStep(forward: true);
      case RoomCommand.previous:
        await _hostStep(forward: false);
      case RoomCommand.seek:
        if (positionMs == null || positionMs < 0) return;
        await _hostApplySeek(positionMs);
      case RoomCommand.setSpeed:
        if (speed == null || !speed.isFinite || speed <= 0) return;
        await _hostApplySpeed(speed);
      case RoomCommand.selectTrack:
        var target = track;
        if (target == null &&
            queue != null &&
            queue.isNotEmpty &&
            queueIndex != null &&
            queueIndex >= 0 &&
            queueIndex < queue.length) {
          target = queue[queueIndex];
        }
        if (target == null) return;
        await _hostSelectTrack(target);
    }
  }

  Future<void> _hostApplyPlayPause(bool playing) async {
    if (_hostPreparing) return;
    _suppressHostLocalEvents = true;
    try {
      await _playback.runAsInternal(() async {
        if (playing) {
          await _playback.play();
        } else {
          await _playback.pause();
        }
      });
      _publishAnchor(
        force: true,
        syncEvent: true,
        playingOverride: playing,
        positionOverride: _playback.currentPosition.inMilliseconds,
      );
    } finally {
      _suppressHostLocalEvents = false;
    }
  }

  Future<void> _hostApplySeek(int positionMs) async {
    if (_hostPreparing) return;
    _suppressHostLocalEvents = true;
    try {
      await _playback.runAsInternal(
        () => _playback.seek(Duration(milliseconds: positionMs)),
      );
      _publishAnchor(
        force: true,
        syncEvent: true,
        positionOverride: positionMs,
        playingOverride: _playback.isPlaying,
      );
    } finally {
      _suppressHostLocalEvents = false;
    }
  }

  Future<void> _hostApplySpeed(double speed) async {
    _suppressHostLocalEvents = true;
    try {
      await _playback.runAsInternal(() => _playback.setSpeed(speed));
      _publishAnchor(
        force: true,
        syncEvent: true,
        positionOverride: _playback.currentPosition.inMilliseconds,
        playingOverride: _playback.isPlaying,
      );
    } finally {
      _suppressHostLocalEvents = false;
    }
  }

  Future<bool> _onUserAction(PlaybackUserAction action) async {
    if (state.mode == TogetherMode.idle) return false;
    if (state.mode.isHost) {
      await _onHostUserAction(action);
      return true;
    }
    return _onGuestUserAction(action);
  }

  Future<void> _onHostUserAction(PlaybackUserAction action) async {
    switch (action.kind) {
      case PlaybackUserActionKind.play:
        await _hostApplyPlayPause(true);
      case PlaybackUserActionKind.pause:
        await _hostApplyPlayPause(false);
      case PlaybackUserActionKind.next:
        await _hostStep(forward: true);
      case PlaybackUserActionKind.previous:
        await _hostStep(forward: false);
      case PlaybackUserActionKind.seek:
        final pos = action.position;
        if (pos == null) return;
        await _hostApplySeek(pos.inMilliseconds);
      case PlaybackUserActionKind.playQueue:
        final songs = action.queue;
        if (songs == null || songs.isEmpty) return;
        await _hostPrepareSongs(songs, startIndex: action.index ?? 0);
      case PlaybackUserActionKind.playAt:
        final songs = action.queue ?? _playback.state.queue;
        final index = action.index ?? _playback.state.currentIndex;
        if (index < 0 || index >= songs.length) return;
        await _hostPrepareSongs(songs, startIndex: index);
      case PlaybackUserActionKind.setSpeed:
        final sp = action.speed;
        if (sp == null || !sp.isFinite || sp <= 0) return;
        await _hostApplySpeed(sp);
    }
  }

  bool _onGuestUserAction(PlaybackUserAction action) {
    if (!canControl) {
      _playback.onMessage?.call('房主已关闭房客控制播放');
      return true;
    }
    switch (action.kind) {
      case PlaybackUserActionKind.play:
        sendCommand(RoomCommand.play);
      case PlaybackUserActionKind.pause:
        sendCommand(RoomCommand.pause);
      case PlaybackUserActionKind.next:
        sendCommand(RoomCommand.next);
      case PlaybackUserActionKind.previous:
        sendCommand(RoomCommand.previous);
      case PlaybackUserActionKind.seek:
        final pos = action.position;
        if (pos != null) {
          sendCommand(RoomCommand.seek, positionMs: pos.inMilliseconds);
        }
      case PlaybackUserActionKind.setSpeed:
        final speed = action.speed;
        if (speed != null && speed.isFinite && speed > 0) {
          sendCommand(RoomCommand.setSpeed, speed: speed);
        }
      case PlaybackUserActionKind.playQueue:
        final songs = action.queue;
        final index = action.index ?? 0;
        if (songs == null ||
            songs.isEmpty ||
            index < 0 ||
            index >= songs.length) {
          return true;
        }
        final tracks = songs
            .take(200)
            .map(_roomTrackOf)
            .toList(growable: false);
        sendCommand(
          RoomCommand.selectTrack,
          track: tracks[index],
          queue: tracks,
          queueIndex: index,
        );
      case PlaybackUserActionKind.playAt:
        final songs = action.queue;
        final index = action.index;
        if (songs == null ||
            index == null ||
            index < 0 ||
            index >= songs.length) {
          _playback.onMessage?.call('房客端暂时无法定位这首歌');
          return true;
        }
        sendCommand(
          RoomCommand.selectTrack,
          track: _roomTrackOf(songs[index]),
          queue: songs.map(_roomTrackOf).toList(growable: false),
          queueIndex: index,
        );
    }
    return true;
  }

  Future<void> _hostStep({required bool forward}) async {
    final st = _playback.state;
    final songs = st.queue;
    if (songs.isEmpty) return;
    if (songs.length == 1) {
      if (st.playMode == PlayMode.singleLoop) {
        await _hostPrepareSongs(songs, startIndex: 0);
      } else {
        _suppressHostLocalEvents = true;
        try {
          await _playback.runAsInternal(() async {
            await _playback.seek(Duration.zero);
            await _playback.pause();
          });
          _publishAnchor(
            force: true,
            newEpoch: true,
            syncEvent: true,
            positionOverride: 0,
            playingOverride: false,
          );
        } finally {
          _suppressHostLocalEvents = false;
        }
      }
      return;
    }
    int index;
    if (st.playMode == PlayMode.shuffle) {
      final rng = math.Random();
      do {
        index = rng.nextInt(songs.length);
      } while (index == st.currentIndex);
    } else {
      index = (st.currentIndex + (forward ? 1 : -1)) % songs.length;
      if (index < 0) index += songs.length;
    }
    await _hostPrepareSongs(songs, startIndex: index);
  }

  Future<void> _hostSelectTrack(RoomTrack track) async {
    final hostQueue = _playback.state.queue;
    final existing = hostQueue.indexWhere((s) => _trackKeyOf(s) == track.key);
    if (existing >= 0) {
      await _hostPrepareSongs(hostQueue, startIndex: existing);
      return;
    }
    final song = await _resolveTrack(track);
    if (song == null) {
      _playback.onMessage?.call('无法播放房客点播的歌曲：${track.title}');
      return;
    }
    await _hostPrepareSongs([song], startIndex: 0);
  }

  Future<void> _hostPrepareSongs(List<Song> songs, {int startIndex = 0}) async {
    if (!state.mode.isHost || songs.isEmpty) return;
    final index = startIndex.clamp(0, songs.length - 1);
    final token = ++_hostBarrierToken;
    final roomQueue = songs.take(200).map(_roomTrackOf).toList(growable: false);
    final target = roomQueue[index];
    _hostPreparing = true;
    _hostPreparingTrack = target;
    _hostPreparingQueue = roomQueue;
    _hostPreparingIndex = index;
    state = state.copyWith(
      localTrackKey: target.key,
      localState: MemberPlaybackState.buffering,
    );
    _sendMemberState();
    _publishAnchor(force: true, newEpoch: true, syncEvent: true);
    try {
      await _playback.runAsInternal(
        () => _playback.setQueue(songs, startIndex: index, autoPlay: false),
      );
      if (token != _hostBarrierToken) return;
      final ready = await _playback.waitUntilReady(
        timeout: const Duration(seconds: 10),
      );
      if (token != _hostBarrierToken) return;
      if (!ready) throw StateError('track load timeout');
      state = state.copyWith(
        localTrackKey: target.key,
        localState: MemberPlaybackState.ready,
      );
      _sendMemberState();
      await _waitForGuestsReady(target.key, token);
      if (token != _hostBarrierToken) return;
      _hostPreparing = false;
      _hostPreparingTrack = null;
      _hostPreparingQueue = null;
      _suppressHostLocalEvents = true;
      try {
        await _playback.runAsInternal(() => _playback.play());
        if (token != _hostBarrierToken) return;
        _publishAnchor(
          force: true,
          syncEvent: true,
          positionOverride: _playback.currentPosition.inMilliseconds,
          playingOverride: true,
        );
      } finally {
        _suppressHostLocalEvents = false;
      }
    } catch (_) {
      if (token == _hostBarrierToken) {
        _hostPreparing = false;
        _hostPreparingTrack = null;
        _hostPreparingQueue = null;
        state = state.copyWith(localState: MemberPlaybackState.unavailable);
        _sendMemberState();
        _playback.onMessage?.call('歌曲加载失败，无法同步起播');
        _publishAnchor(force: true, syncEvent: true, playingOverride: false);
      }
    }
  }

  Future<void> _waitForGuestsReady(String trackKey, int token) async {
    final deadline = DateTime.now().add(const Duration(seconds: 8));
    while (token == _hostBarrierToken && DateTime.now().isBefore(deadline)) {
      final members = _server?.members ?? state.members;
      final guests = members
          .where((m) => m.id != _selfId && !m.isHost)
          .toList(growable: false);
      if (guests.isEmpty) return;
      if (guests.every(
        (m) => m.state == MemberPlaybackState.ready && m.trackKey == trackKey,
      )) {
        return;
      }
      await Future<void>.delayed(const Duration(milliseconds: 120));
    }
  }

  /// 房客手动「立即同步」：按当前最新锚点强制对齐一次。
  void resync() {
    if (state.mode.isHost || state.mode == TogetherMode.idle) return;
    final endpoint = _endpoint;
    if (endpoint != null) {
      // 请求房主立刻回发一份当前进度；即使房主关闭了房客控制也允许。
      endpoint.send(
        RoomMessageType.command,
        data: {'command': RoomCommand.resync},
      );
      return;
    }
    final anchor = state.anchor;
    if (anchor == null) return;
    _appliedEpoch = -1;
    _appliedSyncSeq = -1;
    if (_resolving) {
      _queuedAnchor = anchor;
      return;
    }
    unawaited(_applyAnchor(anchor, force: true));
  }

  void sendChat(String text) {
    final trimmed = text.trim();
    if (trimmed.isEmpty) return;
    _endpoint?.send(
      RoomMessageType.chatSend,
      data: {'text': trimmed, 'name': _selfName},
    );
  }

  void setAllowGuestControl(bool allowed) {
    state = state.copyWith(allowGuestControl: allowed);
    _endpoint?.send(
      RoomMessageType.roomUpdate,
      data: {'allowGuestControl': allowed},
    );
    if (state.mode.isHost) _publishAnchor(force: true);
  }

  void _sendMemberState() {
    _endpoint?.send(
      RoomMessageType.reportState,
      data: {
        'member': RoomMember(
          id: _selfId,
          name: _selfName,
          isHost: state.mode.isHost,
          state: state.localState,
          latencyMs: state.latencyMs,
          trackKey: state.localTrackKey,
        ).toJson(),
        'localTrackKey': state.localTrackKey,
      },
    );
  }

  // ---------------------------------------------------------------------------
  // 工具
  // ---------------------------------------------------------------------------

  RoomTrack _roomTrackOf(Song song) => RoomTrack(
    key: _trackKeyOf(song),
    title: song.title,
    artist: song.artist,
    album: song.album,
    durationMs: song.duration > 0 ? song.duration * 1000 : 0,
    coverUrl: song.coverUrl,
  );

  String _trackKeyOf(Song song) =>
      TrackKey.build(title: song.title, artist: song.artist);

  void _setStatus(TogetherStatus status, {String? error}) {
    if (!mounted) return;
    state = state.copyWith(status: status, lastError: error);
  }

  @override
  void dispose() {
    unawaited(leave());
    final discovery = _discovery;
    _discovery = null;
    if (discovery != null) unawaited(discovery.dispose());
    _playbackSub?.cancel();
    super.dispose();
  }
}

class _ClockSample {
  const _ClockSample({required this.offset, required this.rtt});

  final int offset;
  final int rtt;
}
