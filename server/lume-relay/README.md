# Lume Relay · 一起听中继

一个**零依赖、单文件**的 Dart 中继服务。它的全部工作是：把一个房间里的消息转发给其他成员，并保证「同一时刻只有一个房主在发播放锚点」。

音频**不经过**中继 —— 每台设备各自去音乐源取流、各自解码播放，中继只传「第几首、第几毫秒、放没放」这种几百字节的控制消息。所以一台 1 核 1G 的小机器就够几百个房间，带宽基本为零。

## 跑起来

```bash
# 需要 Dart 3.x（Flutter SDK 自带）
dart run lume_relay.dart --port 47830

# 或者先编译成单文件（部署时不需要 Dart）
dart compile exe lume_relay.dart -o lume-relay
./lume-relay --port 47830
```

参数：

| 参数 | 默认 | 说明 |
| --- | --- | --- |
| `--port` | `47830` | 监听端口 |
| `--bind` | `0.0.0.0` | 监听地址 |
| `--max-rooms` | `500` | 房间数上限（超过就拒绝新房间，防打爆内存） |

## Docker

```bash
docker build -t lume-relay .
docker run -d --name lume-relay -p 47830:47830 --restart unless-stopped lume-relay
```

或 `docker compose up -d`。

## 线上地址

- WS：`ws://你的域名:47830/room/<房号>`，HTTPS 反代后就是 `wss://`
- 健康检查：`GET /healthz`
- 房间列表：`GET /rooms`
- 房间详情：`GET /room/<房号>`
- 当前锚点：`GET /room/<房号>/state`

放在 Nginx / Caddy 后面记得转发 Upgrade 头：

```nginx
location /room/ {
    proxy_pass http://127.0.0.1:47830;
    proxy_http_version 1.1;
    proxy_set_header Upgrade $http_upgrade;
    proxy_set_header Connection "upgrade";
    proxy_read_timeout 3600s;
}
```

## 协议

和 App 里 `lib/features/together/domain/room_protocol.dart` 一一对应，信封是：

```json
{"v":1,"t":"playback_state","seq":12,"ts":1734180000123,"from":"host-001",
 "d":{"anchor":{"epoch":"e1","seq":12,"track":{"title":"晴天",...},
      "positionMs":42000,"playing":true,"anchorAtMs":1734180000123,
      "rate":1.0,"queueIndex":0,"queue":[...],"by":"host-001","byName":"小王"}}}
```

关键规则：

- 客户端发 `join_room`，`d.host=true` 表示「我是房主」，否则第一个进来的人当房主。
- **只有房主**的 `playback_state` 会被采纳并转发；房客发来的锚点直接丢弃。
- 房客的操作（播放/暂停/切歌/拉进度）走 `room_command`，中继转给房主，房主决定后广播新锚点。
- 房主掉线：中继把房主顺位交给最早进来的房客，并发一条 `system_message` 告诉所有人。
- 心跳 15 秒一次 ping，45 秒没动静就断开；空房间 30 分钟后回收。
- 聊天保留最近 50 条，新进房的人会补收到。

## 自测

```bash
dart run smoke_relay.dart
```

会真起一个中继进程，用两条 WebSocket 跑完整流程（入房、锚点同步、房客篡改被忽略、命令转发、聊天、HTTP 接口、时间同步、房主离开移交），21 项断言。
