# 播放架构

栖流同时播放一路信号，所有频道共用一个视频元素。切台时，旧频道的异步任务可能在新频道开始解析后才完成。播放器需要区分用户选择的来源、一次连接尝试和正在使用的解码器。

## 修改入口

| 要修改的行为 | 代码位置 | 主要约束 |
| --- | --- | --- |
| 启动与跨模块操作 | `src/main.ts` | 连接各模块的回调，启动时先装配播放视图和来源管理，再恢复上次播放 |
| 界面操作与状态展示 | `src/ui/` | `sources.ts` 持有当前来源与收藏，`playback-view.ts` 持有播放状态与统计快照，子模块不反向导入入口 |
| 切台、切画质、暂停、断网、重连 | `src/playback-supervisor.ts` | 统一管理视频元素与重试计时器，同时最多持有一个协议会话 |
| 选线和 Bilibili 降档判定 | `src/playback-recovery-policy.ts` | 保持为可独立测试的策略函数 |
| HLS 或 FLV 的 SDK 事件 | `src/playback/hls-session.ts`、`flv-session.ts` | 每次挂载创建新会话，负责对应播放器、测速和资源释放 |
| 解析命令及返回结构 | `src/playback/backend.ts`、`types.ts` | 首次解析与虎牙 FLV 续接共用解析入口，变更字段时同步核对 Rust 的 `stream.rs` |
| 等待元数据、超时和可播放区间 | `src/playback/media.ts`、`buffer.ts` | 按连续区间判断可播放时长，不能跨时间戳空洞累加 |

## Rust 平台接口

`src-tauri/src/lib.rs` 保持前端命令和参数名不变。调用 `resolve_live_stream` 时，命令层将 `source`、`lineIndex`、`bitrate` 转为 `ResolveRequest`。内部字段 `quality` 为 0 时自动选择，非零值由平台解释，例如 Bilibili 的 QN 或虎牙的码率。

`src-tauri/src/providers.rs` 中的 `LiveClients::provider` 为解析与开播状态查询选择同一个客户端。每次调用只做一次平台路由，各客户端仍负责具体房间校验。虎牙续租和 Bilibili 登录继续复用对应客户端。IPTV 的频道目录、线路解析和分片读取共享一个客户端，状态查询直接返回「以实际播放为准」，不会为了刷新收藏列表而创建播放会话。缓存路径在应用初始化时取得，获取失败仅影响需要目录的 IPTV 操作。

### 新增平台

1. 在 `src/source-library.ts` 中补齐平台标识、链接规范化和收藏元数据校验，添加合法与非法链接用例。
2. 在 Rust 客户端实现 `resolve(source, line_index, quality)` 与 `is_live(source)`。普通直播间通过 `room_provider!` 实现 `LiveProvider`，需要额外上下文的来源可参考 `IptvProvider`。
3. 在 `providers.rs` 注册客户端、平台枚举、允许的主机和路由，补充路由测试。返回既有 `LiveStream` 时，无需新增通用播放命令。
4. 运行前后端测试。若需要新的媒体协议或平台专用加载器，再扩展相应的播放会话并验证资源回收。

## 生命周期

1. 用户切台、切画质、换线或停止时，控制器更新 `generation`，取消启动等待，清理定时器，销毁旧协议会话，再重置视频元素。旧的异步恢复操作依靠 `generation` 判断自己是否仍有效。
2. 每次连接使用独立的 `AbortController`。断网后即使重新连接同一频道，旧解析结果也会被丢弃。取消只影响前端等待和结果应用，已经发出的 Rust 解析命令仍可能完成。
3. 控制器根据格式和系统能力选择 FLV、HLS 或原生播放。IPTV 需要 MSE，播放列表就绪后还要等待实际媒体数据。回放定位和自动静音重试前都要核对这次连接是否仍有效。
4. 协议会话先处理可局部恢复的问题，例如虎牙续接和 HLS 解码器修复。启动阶段的失败通过 Promise 返回，运行中的失败走事件回调。跨线路重试由控制器统一安排。

控制器保留两种协议各自需要的事件接口。HLS 有直播同步点和租约，FLV 有连续时间轴和续接计数。新增平台如果复用现有协议，优先扩展对应加载器，避免把 SDK 依赖带入界面或恢复策略。

## 启动失败与续接

- HLS 清单解析完成后，回放定位和首次 `video.play()` 仍可能失败。控制器在这段时间继续接收启动错误，首次失败结束本次等待。切台和断网会取消旧连接，旧会话的事件不能影响新频道。
- Chrome 明确拒绝创建编码缓冲区时保留 `bufferAddCodecError`。WebKit 报告解码失败并重置 MediaSource 时，允许一次恢复。如果重置导致播放中止或连续解码失败，保留 `mediaSourceRequiresReset`。普通直播进入错误状态后保留手动切换入口，IPTV 仍可自动切换线路。
- 虎牙续接时，如果首次 FLV 头漏报了实际已输出的轨道，允许后续响应头补全声明。新增轨道、编码配置变化和过大的时间戳跳跃仍会触发重建。

## 回归检查

在仓库根目录运行 `npm test`。定位播放问题时可以单独运行以下用例。

```sh
npm test -- src/playback-supervisor.test.ts src/iptv-startup.test.ts src/playback/flv-session.test.ts src/huya-flv-timeline.test.ts
```

重点检查切台与旧频道就绪发生在同一轮事件循环、断网前的解析迟到、等待回放元数据时停止、旧播放请求被拒绝、HLS 连续修复和 FLV 卸载异常。测试使用模拟的媒体事件与 SDK，真实解码、长时间续接和设备兼容性需要在目标 WebView 上单独验证。
