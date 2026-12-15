import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../player/application/playback_controller.dart';
import '../../player/domain/models/playback_state.dart';
import '../application/together_providers.dart';
import '../data/relay_server_store.dart';
import '../domain/room_models.dart';
import '../domain/room_protocol.dart';
import '../domain/together_address.dart';

/// 「一起听」页面：开房 / 进房 / 房间内同步状态与聊天。
///
/// 三种连法在 UI 上并列摆出来，因为它们的适用场景不一样：
///  * 局域网：同一个 WiFi，最稳，零依赖（UU 联机房本质上也是把两台机器塞进
///    同一个虚拟局域网，所以它同样走这一条路，填对面显示的 IP 即可）；
///  * 公网中继：`server/lume-relay` 跑在任意一台有公网 IP 的机器上，
///    两边都连 relay，适合不同网络；
///  * 房间码：中继模式下只需要房号，不用记 IP。
class TogetherPage extends ConsumerStatefulWidget {
  const TogetherPage({super.key});

  @override
  ConsumerState<TogetherPage> createState() => _TogetherPageState();
}

class _TogetherPageState extends ConsumerState<TogetherPage> {
  final TextEditingController _roomNameController =
      TextEditingController(text: '我的房间');
  final TextEditingController _ipController = TextEditingController();
  final TextEditingController _codeController = TextEditingController();
  final TextEditingController _relayController = TextEditingController();
  final TextEditingController _chatController = TextEditingController();
  final TextEditingController _nicknameController = TextEditingController();

  bool _busy = false;
  String? _error;
  List<RelayServerEntry> _relayServers = const [];

  @override
  void initState() {
    super.initState();
    // 扫描局域网房间（页面活着的时候才扫）。
    ref.read(lanRoomsProvider);
    unawaited(_loadNickname());
    unawaited(_loadRelays());
    _relayController.addListener(_onRelayTextChanged);
  }

  void _onRelayTextChanged() {
    if (mounted) setState(() {});
  }

  Future<void> _loadNickname() async {
    final name = await ref.read(togetherSelfNameProvider.future);
    if (mounted) _nicknameController.text = name;
  }

  Future<void> _loadRelays() async {
    final saved = await RelayServerStore.load();
    final servers = RelayServerStore.withBuiltins(saved);
    final selected = await RelayServerStore.loadSelected();
    if (!mounted) return;
    setState(() {
      _relayServers = servers;
      if (selected.isNotEmpty) {
        _relayController.text = selected;
      } else if (servers.isNotEmpty) {
        _relayController.text = servers.first.url;
      }
    });
  }

  bool _isBuiltinRelay(String url) {
    final canonical = url.trim();
    for (final entry in RelayServerStore.builtinPublicServers) {
      try {
        if (TogetherAddress.displayRelay(entry.url) == canonical) return true;
      } catch (_) {}
    }
    return false;
  }

  Future<void> _saveCurrentRelay() async {
    final raw = _relayController.text.trim();
    if (raw.isEmpty) {
      if (mounted) setState(() => _error = '先填写中继地址');
      return;
    }
    String normalized;
    try {
      normalized = TogetherAddress.displayRelay(raw);
    } on FormatException catch (error) {
      if (mounted) setState(() => _error = error.message);
      return;
    }
    final servers = await RelayServerStore.add(name: '', url: normalized);
    await RelayServerStore.saveSelected(normalized);
    if (!mounted) return;
    setState(() {
      _relayServers = RelayServerStore.withBuiltins(servers);
      _relayController.text = normalized;
      _error = null;
    });
  }

  Future<void> _removeCurrentRelay() async {
    final raw = _relayController.text.trim();
    String normalized;
    try {
      normalized = TogetherAddress.displayRelay(raw);
    } on FormatException catch (error) {
      if (mounted) setState(() => _error = error.message);
      return;
    }
    final saved = await RelayServerStore.removeByUrl(normalized);
    final servers = RelayServerStore.withBuiltins(saved);
    await RelayServerStore.saveSelected(
      servers.isEmpty ? '' : servers.first.url,
    );
    if (!mounted) return;
    setState(() {
      _relayServers = servers;
      _relayController.text = servers.isEmpty ? '' : servers.first.url;
    });
  }

  @override
  void dispose() {
    _roomNameController.dispose();
    _ipController.dispose();
    _codeController.dispose();
    _relayController.dispose();
    _chatController.dispose();
    _nicknameController.dispose();
    super.dispose();
  }

  Future<void> _run(Future<void> Function() action) async {
    if (_busy) return;
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      await setTogetherSelfName(_nicknameController.text);
      await action();
    } catch (error) {
      if (mounted) setState(() => _error = '$error');
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final together = ref.watch(togetherControllerProvider);
    final theme = Theme.of(context);
    return Scaffold(
      appBar: AppBar(
        title: const Text('一起听'),
        actions: [
          if (together.hasRoom)
            IconButton(
              tooltip: '离开房间',
              onPressed: () => _run(
                () => ref.read(togetherControllerProvider.notifier).leave(),
              ),
              icon: const Icon(Icons.logout),
            ),
        ],
      ),
      body: SafeArea(
        child: together.hasRoom
            ? _buildRoom(context, together)
            : _buildLobby(context, together),
      ),
      backgroundColor: theme.scaffoldBackgroundColor,
    );
  }

  // ---------------------------------------------------------------------------
  // 未进房
  // ---------------------------------------------------------------------------

  Widget _buildLobby(BuildContext context, TogetherState together) {
    final theme = Theme.of(context);
    final rooms = ref.watch(lanRoomsProvider);
    return ListView(
      padding: const EdgeInsets.fromLTRB(16, 12, 16, 32),
      children: [
        if (together.lastError != null || _error != null)
          _ErrorBanner(text: together.lastError ?? _error!),
        Card(
          child: Padding(
            padding: const EdgeInsets.all(16),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text('我的昵称', style: theme.textTheme.labelLarge),
                const SizedBox(height: 8),
                TextField(
                  controller: _nicknameController,
                  decoration: const InputDecoration(
                    hintText: '房间成员列表里显示的名字',
                    isDense: true,
                    border: OutlineInputBorder(),
                  ),
                ),
                const SizedBox(height: 16),
                Text('创建房间', style: theme.textTheme.titleMedium),
                const SizedBox(height: 4),
                Text(
                  '在当前 WiFi 下开一个房间，同一 WiFi 的设备会发现它；'
                  '用 UU 联机房时，把这里显示的 IP 和房号发给对方即可。',
                  style: theme.textTheme.bodySmall,
                ),
                const SizedBox(height: 12),
                TextField(
                  controller: _roomNameController,
                  decoration: const InputDecoration(
                    labelText: '房间名',
                    isDense: true,
                    border: OutlineInputBorder(),
                  ),
                ),
                const SizedBox(height: 12),
                FilledButton.icon(
                  onPressed: _busy
                      ? null
                      : () => _run(() async {
                            await ref
                                .read(togetherControllerProvider.notifier)
                                .hostRoom(
                                  roomName: _roomNameController.text.trim(),
                                );
                          }),
                  icon: _busy
                      ? const SizedBox(
                          width: 16,
                          height: 16,
                          child: CircularProgressIndicator(strokeWidth: 2),
                        )
                      : const Icon(Icons.wifi_tethering),
                  label: const Text('创建房间（本机开房）'),
                ),
              ],
            ),
          ),
        ),
        const SizedBox(height: 12),
        Card(
          child: Padding(
            padding: const EdgeInsets.all(16),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text('加入局域网房间', style: theme.textTheme.titleMedium),
                const SizedBox(height: 4),
                Text(
                  '房主开房后，这里会自动出现；没出现就手动填 IP 和房号。'
                  'UU 联机房两边填对方显示的那串地址。',
                  style: theme.textTheme.bodySmall,
                ),
                const SizedBox(height: 8),
                rooms.when(
                  data: (list) {
                    if (list.isEmpty) {
                      return Padding(
                        padding: const EdgeInsets.symmetric(vertical: 8),
                        child: Text(
                          '正在搜索局域网房间…（同一 WiFi 下房主需要已经开房）',
                          style: theme.textTheme.bodySmall,
                        ),
                      );
                    }
                    return Column(
                      children: [
                        for (final room in list)
                          ListTile(
                            dense: true,
                            contentPadding: EdgeInsets.zero,
                            leading: const Icon(Icons.speaker_group_outlined),
                            title: Text(room.displayName),
                            subtitle: Text(
                              '${room.address}:${room.port} · 房主 ${room.hostName}',
                            ),
                            trailing: const Icon(Icons.chevron_right),
                            onTap: () => _run(
                              () => ref
                                  .read(togetherControllerProvider.notifier)
                                  .joinLan(
                                    host: room.address,
                                    port: room.port,
                                    roomId: room.roomId,
                                  ),
                            ),
                          ),
                      ],
                    );
                  },
                  loading: () => const LinearProgressIndicator(),
                  error: (error, _) => Text(
                    '搜索失败：$error',
                    style: theme.textTheme.bodySmall,
                  ),
                ),
                const SizedBox(height: 12),
                Row(
                  children: [
                    Expanded(
                      flex: 3,
                      child: TextField(
                        controller: _ipController,
                        decoration: const InputDecoration(
                          labelText: '房主 IP',
                          hintText: '192.168.1.7',
                          isDense: true,
                          border: OutlineInputBorder(),
                        ),
                      ),
                    ),
                    const SizedBox(width: 8),
                    Expanded(
                      flex: 2,
                      child: TextField(
                        controller: _codeController,
                        decoration: const InputDecoration(
                          labelText: '房号',
                          hintText: '6 位',
                          isDense: true,
                          border: OutlineInputBorder(),
                        ),
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 10),
                OutlinedButton.icon(
                  onPressed: _busy
                      ? null
                      : () => _run(() async {
                            final host = _ipController.text.trim();
                            final code = _codeController.text.trim();
                            if (host.isEmpty || code.isEmpty) {
                              throw Exception('IP 和房号都要填');
                            }
                            await ref
                                .read(togetherControllerProvider.notifier)
                                .joinLan(
                                  host: host,
                                  port: 47821,
                                  roomId: code,
                                );
                          }),
                  icon: const Icon(Icons.login),
                  label: const Text('连接'),
                ),
              ],
            ),
          ),
        ),
        const SizedBox(height: 12),
        Card(
          child: Padding(
            padding: const EdgeInsets.all(16),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text('跨网络（公共服务器 / 中继）', style: theme.textTheme.titleMedium),
                const SizedBox(height: 4),
                Text(
                  '不同 WiFi / 不同城市时不用开端口：直接选下面的免费公共服务器'
                  '（也可以填自建 lume-relay 或自己的 MQTT 服务器）。房主点「用中继开房」'
                  '拿房号，房客选同一个服务器、填房号加入即可。',
                  style: theme.textTheme.bodySmall,
                ),
                const SizedBox(height: 10),
                if (_relayServers.isNotEmpty) ...[
                  DropdownButtonFormField<String>(
                    key: ValueKey(
                      'relay-${_relayServers.map((e) => e.url).join(',')}',
                    ),
                    initialValue: _relayServers.any(
                      (e) => e.url == _relayController.text.trim(),
                    )
                        ? _relayController.text.trim()
                        : null,
                    isExpanded: true,
                    decoration: const InputDecoration(
                      labelText: '选择中继服务器',
                      hintText: '从已保存的服务器中选择',
                      isDense: true,
                      border: OutlineInputBorder(),
                    ),
                    items: [
                      for (final server in _relayServers)
                        DropdownMenuItem<String>(
                          value: server.url,
                          child: Text(
                            server.name == server.url
                                ? server.url
                                : '${server.name} · ${server.url}',
                            overflow: TextOverflow.ellipsis,
                          ),
                        ),
                    ],
                    onChanged: (value) {
                      if (value == null) return;
                      setState(() => _relayController.text = value);
                      unawaited(RelayServerStore.saveSelected(value));
                    },
                  ),
                  const SizedBox(height: 12),
                ],
                TextField(
                  controller: _relayController,
                  decoration: InputDecoration(
                    labelText: '服务器地址',
                    hintText: 'mqtts://broker.emqx.io:8084/mqtt 或 http://1.2.3.4:47830',
                    isDense: true,
                    border: const OutlineInputBorder(),
                    suffixIcon: IconButton(
                      tooltip: '保存当前地址为服务器',
                      onPressed: _busy ? null : () => _run(_saveCurrentRelay),
                      icon: const Icon(Icons.bookmark_add_outlined),
                    ),
                  ),
                ),
                if (_relayServers.any(
                      (e) => e.url == _relayController.text.trim(),
                    ) &&
                    !_isBuiltinRelay(_relayController.text))
                  Align(
                    alignment: Alignment.centerLeft,
                    child: TextButton.icon(
                      onPressed: _busy ? null : () => _run(_removeCurrentRelay),
                      icon: const Icon(Icons.delete_outline, size: 18),
                      label: const Text('删除当前服务器'),
                    ),
                  ),
                const SizedBox(height: 6),
                Row(
                  children: [
                    Expanded(
                      child: FilledButton.icon(
                        onPressed: _busy
                            ? null
                            : () => _run(() async {
                                  final relay = _relayController.text.trim();
                                  if (relay.isEmpty) {
                                    throw Exception('先填中继地址');
                                  }
                                  await ref
                                      .read(togetherControllerProvider.notifier)
                                      .hostRelayRoom(relayUrl: relay);
                                }),
                        icon: const Icon(Icons.podcasts),
                        label: const Text('用中继开房'),
                      ),
                    ),
                    const SizedBox(width: 10),
                    Expanded(
                      child: OutlinedButton.icon(
                        onPressed: _busy
                            ? null
                            : () => _run(() async {
                                  final roomId = ref
                                      .read(togetherControllerProvider.notifier)
                                      .shareRoomCode();
                                  if (roomId.isEmpty) {
                                    throw Exception('还没有房间');
                                  }
                                  await Clipboard.setData(
                                    ClipboardData(text: roomId),
                                  );
                                }),
                        icon: const Icon(Icons.copy_all),
                        label: const Text('复制房号'),
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 10),
                Row(
                  children: [
                    Expanded(
                      child: TextField(
                        controller: _codeController,
                        decoration: const InputDecoration(
                          labelText: '房号（房客填）',
                          isDense: true,
                          border: OutlineInputBorder(),
                        ),
                      ),
                    ),
                    const SizedBox(width: 10),
                    FilledButton.tonalIcon(
                      onPressed: _busy
                          ? null
                          : () => _run(() async {
                                final relay = _relayController.text.trim();
                                final code = _codeController.text.trim();
                                if (relay.isEmpty || code.isEmpty) {
                                  throw Exception('中继地址和房号都要填');
                                }
                                await ref
                                    .read(togetherControllerProvider.notifier)
                                    .joinRelay(
                                      relayUrl: relay,
                                      roomId: code,
                                    );
                              }),
                      icon: const Icon(Icons.public),
                      label: const Text('经中继加入'),
                    ),
                  ],
                ),
              ],
            ),
          ),
        ),
      ].map((child) => Padding(
            padding: const EdgeInsets.only(bottom: 0),
            child: child,
          )).toList(growable: false),
    );
  }

  // ---------------------------------------------------------------------------
  // 房间内
  // ---------------------------------------------------------------------------

  Widget _buildRoom(BuildContext context, TogetherState together) {
    final theme = Theme.of(context);
    final playback = ref.watch(playbackControllerProvider);
    final controller = ref.read(togetherControllerProvider.notifier);
    final anchor = together.anchor;
    final isHost = together.isHost;
    return Column(
      children: [
        Container(
          width: double.infinity,
          padding: const EdgeInsets.fromLTRB(16, 12, 16, 12),
          color: theme.colorScheme.primaryContainer.withValues(alpha: 0.4),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                children: [
                  Icon(
                    isHost ? Icons.wifi_tethering : Icons.group,
                    size: 18,
                    color: theme.colorScheme.primary,
                  ),
                  const SizedBox(width: 6),
                  Expanded(
                    child: Text(
                      together.roomName.isEmpty
                          ? 'Lume 一起听'
                          : together.roomName,
                      style: theme.textTheme.titleMedium,
                      overflow: TextOverflow.ellipsis,
                    ),
                  ),
                  if (together.status != TogetherStatus.connected)
                    Chip(
                      label: Text(together.status.name),
                      visualDensity: VisualDensity.compact,
                    ),
                ],
              ),
              const SizedBox(height: 6),
              Row(
                children: [
                  SelectableText(
                    '房号 ${together.roomId}',
                    style: theme.textTheme.bodySmall,
                  ),
                  IconButton(
                    visualDensity: VisualDensity.compact,
                    tooltip: '复制房号',
                    onPressed: () async {
                      await Clipboard.setData(
                        ClipboardData(text: together.roomId),
                      );
                      if (!context.mounted) return;
                      ScaffoldMessenger.of(context).showSnackBar(
                        const SnackBar(content: Text('房号已复制')),
                      );
                    },
                    icon: const Icon(Icons.copy, size: 16),
                  ),
                ],
              ),
              if (together.serverHint.isNotEmpty)
                Text(
                  isHost
                      ? '让房客填：${together.serverHint}'
                      : '已连接：${together.serverHint}',
                  style: theme.textTheme.bodySmall,
                ),
              const SizedBox(height: 4),
              Text(
                '延迟 ${together.latencyMs} ms · 时钟偏差 ${together.clockOffsetMs} ms'
                '${isHost ? '' : ' · 漂移 ${together.driftMs} ms'}',
                style: theme.textTheme.bodySmall?.copyWith(
                  color: theme.colorScheme.onSurfaceVariant,
                ),
              ),
            ],
          ),
        ),
        Expanded(
          child: ListView(
            padding: const EdgeInsets.fromLTRB(16, 12, 16, 16),
            children: [
              if (together.lastError != null)
                _ErrorBanner(text: together.lastError!),
              _NowPlayingCard(
                together: together,
                playback: playback,
                anchorPositionMs: anchor == null ? null : _anchorPosition(anchor),
              ),
              if (together.trackMissing)
                Padding(
                  padding: const EdgeInsets.only(top: 8),
                  child: Text(
                    '这首在本地所有音源里都没找到。可以在设置里加个规则源，'
                    '或者让房主换一首。',
                    style: theme.textTheme.bodySmall?.copyWith(
                      color: theme.colorScheme.error,
                    ),
                  ),
                ),
              const SizedBox(height: 8),
              _buildControls(theme, together, controller, playback),
              const SizedBox(height: 12),
              if (isHost)
                SwitchListTile(
                  contentPadding: EdgeInsets.zero,
                  title: const Text('允许房客控制播放'),
                  subtitle: const Text('关掉后房客只能看和听，不能切歌'),
                  value: together.allowGuestControl,
                  onChanged: (value) => controller.setAllowGuestControl(value),
                ),
              Text('房间成员（${together.members.length}）',
                  style: theme.textTheme.titleSmall),
              const SizedBox(height: 4),
              for (final member in together.members)
                ListTile(
                  dense: true,
                  contentPadding: EdgeInsets.zero,
                  leading: _memberDot(theme, member),
                  title: Text(
                    member.id == together.selfId
                        ? '${member.name}（我）'
                        : member.name,
                  ),
                  subtitle: Text(_memberStateText(member, together)),
                  trailing: member.isHost
                      ? Chip(
                          label: const Text('房主'),
                          visualDensity: VisualDensity.compact,
                          padding: EdgeInsets.zero,
                        )
                      : null,
                ),
              const SizedBox(height: 8),
              Text('聊天', style: theme.textTheme.titleSmall),
              const SizedBox(height: 4),
              if (together.chat.isEmpty)
                Text('还没有消息', style: theme.textTheme.bodySmall),
              for (final message in together.chat.reversed.take(30).toList().reversed)
                Padding(
                  padding: const EdgeInsets.symmetric(vertical: 2),
                  child: RichText(
                    text: TextSpan(
                      style: theme.textTheme.bodyMedium,
                      children: [
                        TextSpan(
                          text: '${message.senderName}：',
                          style: TextStyle(
                            color: message.system
                                ? theme.colorScheme.outline
                                : theme.colorScheme.primary,
                          ),
                        ),
                        TextSpan(
                          text: message.text,
                          style: TextStyle(
                            color: message.system
                                ? theme.colorScheme.outline
                                : null,
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
            ],
          ),
        ),
        SafeArea(
          top: false,
          child: Padding(
            padding: const EdgeInsets.fromLTRB(12, 4, 12, 8),
            child: Row(
              children: [
                Expanded(
                  child: TextField(
                    controller: _chatController,
                    decoration: const InputDecoration(
                      hintText: '说点什么…',
                      isDense: true,
                      border: OutlineInputBorder(),
                    ),
                    onSubmitted: (value) {
                      controller.sendChat(value);
                      _chatController.clear();
                    },
                  ),
                ),
                const SizedBox(width: 8),
                IconButton.filled(
                  onPressed: () {
                    controller.sendChat(_chatController.text);
                    _chatController.clear();
                  },
                  icon: const Icon(Icons.send),
                ),
              ],
            ),
          ),
        ),
      ],
    );
  }

  int _anchorPosition(PlaybackAnchor anchor) {
    if (!anchor.playing) return anchor.positionMs;
    final elapsed = RoomProtocol.nowMs() - anchor.anchorAtServerMs;
    if (elapsed <= 0) return anchor.positionMs;
    return anchor.positionMs + elapsed;
  }

  Widget _buildControls(
    ThemeData theme,
    TogetherState together,
    dynamic controller,
    PlaybackState playback,
  ) {
    final canControl = together.isHost || together.allowGuestControl;
    final playing = together.isHost ? playback.isPlaying : (together.anchor?.playing ?? false);
    return Row(
      mainAxisAlignment: MainAxisAlignment.center,
      children: [
        IconButton(
          iconSize: 32,
          onPressed: canControl
              ? () => controller.sendCommand(RoomCommand.previous)
              : null,
          icon: const Icon(Icons.skip_previous),
        ),
        const SizedBox(width: 12),
        IconButton.filled(
          iconSize: 40,
          onPressed: canControl
              ? () => controller
                  .sendCommand(playing ? RoomCommand.pause : RoomCommand.play)
              : null,
          icon: Icon(playing ? Icons.pause : Icons.play_arrow),
        ),
        const SizedBox(width: 12),
        IconButton(
          iconSize: 32,
          onPressed:
              canControl ? () => controller.sendCommand(RoomCommand.next) : null,
          icon: const Icon(Icons.skip_next),
        ),
        if (!together.isHost)
          TextButton.icon(
            onPressed: () => controller.resync(),
            icon: const Icon(Icons.sync, size: 18),
            label: const Text('立即对齐'),
          ),
      ],
    );
  }

  Widget _memberDot(ThemeData theme, RoomMember member) {
    final color = switch (member.state) {
      MemberPlaybackState.ready => Colors.green,
      MemberPlaybackState.buffering => Colors.orange,
      MemberPlaybackState.unavailable => theme.colorScheme.error,
    };
    return Container(
      width: 10,
      height: 10,
      decoration: BoxDecoration(color: color, shape: BoxShape.circle),
    );
  }

  String _memberStateText(RoomMember member, TogetherState together) {
    final base = switch (member.state) {
      MemberPlaybackState.ready => '已就绪',
      MemberPlaybackState.buffering => '缓冲中',
      MemberPlaybackState.unavailable => '本地没有这首',
    };
    if (member.latencyMs > 0) return '$base · ${member.latencyMs} ms';
    return base;
  }
}

class _NowPlayingCard extends StatelessWidget {
  const _NowPlayingCard({
    required this.together,
    required this.playback,
    required this.anchorPositionMs,
  });

  final TogetherState together;
  final PlaybackState playback;
  final int? anchorPositionMs;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final anchor = together.anchor;
    final title = together.isHost
        ? (playback.currentSong?.title ?? '还没开始播放')
        : (anchor?.track.title ?? '等待房主播放');
    final artist = together.isHost
        ? (playback.currentSong?.artist ?? '')
        : (anchor?.track.artist ?? '');
    return Card(
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                Icon(Icons.graphic_eq, color: theme.colorScheme.primary),
                const SizedBox(width: 8),
                Expanded(
                  child: Text(
                    title,
                    style: theme.textTheme.titleMedium,
                    overflow: TextOverflow.ellipsis,
                  ),
                ),
              ],
            ),
            if (artist.isNotEmpty)
              Padding(
                padding: const EdgeInsets.only(left: 32, top: 2),
                child: Text(artist, style: theme.textTheme.bodySmall),
              ),
            const SizedBox(height: 10),
            Row(
              children: [
                Text(
                  '房主进度 ${_fmt(anchorPositionMs ?? anchor?.positionMs ?? 0)}'
                  ' / ${_fmt(anchor?.track.durationMs ?? 0)}',
                  style: theme.textTheme.bodySmall,
                ),
                const Spacer(),
                if (!together.isHost)
                  Text(
                    '我 ${_fmt(playback.position.inMilliseconds)}',
                    style: theme.textTheme.bodySmall?.copyWith(
                      color: theme.colorScheme.onSurfaceVariant,
                    ),
                  ),
              ],
            ),
          ],
        ),
      ),
    );
  }

  static String _fmt(int ms) {
    if (ms <= 0) return '--:--';
    final total = ms ~/ 1000;
    final m = total ~/ 60;
    final s = total % 60;
    return '$m:${s.toString().padLeft(2, '0')}';
  }
}

class _ErrorBanner extends StatelessWidget {
  const _ErrorBanner({required this.text});

  final String text;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Container(
      margin: const EdgeInsets.only(bottom: 12),
      padding: const EdgeInsets.all(10),
      decoration: BoxDecoration(
        color: theme.colorScheme.errorContainer.withValues(alpha: 0.6),
        borderRadius: BorderRadius.circular(10),
      ),
      child: Row(
        children: [
          Icon(Icons.error_outline, size: 18, color: theme.colorScheme.error),
          const SizedBox(width: 8),
          Expanded(
            child: Text(text, style: theme.textTheme.bodySmall),
          ),
        ],
      ),
    );
  }
}
