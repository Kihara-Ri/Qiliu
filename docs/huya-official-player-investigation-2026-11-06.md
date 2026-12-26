# 虎牙官网播放器逆向与连续播放方案核查

日期：2026-11-06（日本时间）。使用 reverse-engineer-anything 技能与 REA CLI 6.8.0；未修改 Qiliu 播放实现或安装包。

## 结论

连接生命周期不必等于播放器生命周期。官网当前播放器包含取流层切换、按音视频 DTS 过滤与衔接、缓冲调节、卡顿驱动码率控制；这比 Qiliu 每 100 秒创建独立 video / MediaSource 后渐变替换更完整。

已确认官网 CDN/PCDN 切换路径可以把新来源的数据继续送给同一个媒体处理实例。尚未证明普通 HTTP-FLV 每次 EOF 都使用这一路径，不能声称官网所有恢复都不重建：例如同一 bundle 的 HlsPlayer.reconnectLive 在直播分支确实 destroy/reset/start。

用户明确不采用双播放器替换作为长期方向。后续应验证单媒体时间轴的流级续接，不能只取消 100 秒定时器，也不能只保留 DOM 而重置 MediaSource。

## 取证对象与范围

- 官网入口：https://www.huya.com/691406 。本次该房间在重播，短浏览器采样不能替代真实直播验证。
- 当前实际下发脚本：https://a.msstatic.com/huya/h5player/room/2611021517/vplayer.js
- 原始脚本 1,759,466 bytes；SHA-256：`19827926af6cd665ccd13213bab872b226dc98c9bae76ab026dc28f83bb18b7b`。
- REA 静态 Evidence：`ev_14056c3a6e2abcd894b3fd122fa3a62b37ad38571fd788fe0dabefc0b97e8352`；恢复 51 个模块、解析错误 0。应用图与语义图覆盖均为 partial；语义节点/unknown 达到每文件 20000 上限，动态别名扩展也有限制。因此选定关键方法另外使用 Babel AST 抽取完整原文并人工检查，不能宣称已恢复所有调用关系。
- REA 短场景 Evidence：`ev_822e234da04f07745788e1e359381809d1333873a43b0e198c844bc2ba1ae7d8`；页面导航加等待，共约 39.9 秒，2143 个事件、未丢弃事件；捕获到回放相关请求。临时浏览器已正常结束。
- 原始脚本、REA 完整 Evidence、场景输入、选定方法 JSON 位于 `.tmp/huya-official-investigation/`。完整静态 Evidence 约 49 MB，没有必要为查看摘要重复分析。

## 真实直播房间运行采样

先通过虎牙 profileRoom 接口确认 `196645` 为 ON，再使用 REA 新建临时 Chrome 页面。页面初始导航等待 load 未完成，因此取消本次操作；REA 返回 cancelled 与 partial_observation，已完成步骤为 0，不能把它称为完成的 155 秒场景。实际保留约 265.953 秒网络事件，cleanup=complete、临时浏览器 terminated-owned-process。

部分网络记录仍提供直接证据（时间已换算为日本时间）：

| 请求 | 时间 | 主机 | startPts | 响应 |
|---|---|---|---|---|
| request-336 | 2026-11-06 00:38:14.789Z | al.flv.huya.com | None | 200 |
| request-541 | 2026-11-06 00:38:32.488Z | al.flv.huya.com | ['5417282'] | 200 |
| request-588 | 2026-11-06 00:41:00.359Z | al.flv.huya.com | ['5565282'] | 200 |

这证实本次官网直播后续 FLV 请求实际携带媒体位置参数，服务端接受并返回 200；也观察到此前的 P2P slice 请求。它不能证明 startPts 对所有 CDN/签名均有效，不能单凭 200 判断服务器已按请求位置返回准确内容，也不能证明 video/MediaSource 身份不变或视觉无停顿。没有记录解码后逐帧数据，不把静态无缝切换能力等同于本次全部切换无缝。

可分享的精简网络摘要：`.tmp/huya-official-investigation/live-network-summary.json`（不包含签名、完整 URL 或请求头）。原始部分记录保留在 `rea-live-browser-evidence.json`，它是取消结果而非成功 Evidence。

## 官网实际机制

下列 offset 为原脚本零起始 UTF-16 位置；完整选定方法见 `docs/huya-official-player-excerpts-2026-11-06.md`。这是静态代码事实，运行时是否命中受配置和协议影响。

### 1. 在加载器层接续，而非统一定时更换播放器

`FlvLoader.onclose`（548864）检测连接关闭并调用 getProxy；getProxy（550160）重置网络加载器并调用 FlvPlayer.requestUrl，重试间隔从 4 秒增长，上限 128 秒。requestUrl（643131）有域名候选时选择下一地址并 startUrl；没有候选时会升级到不可用事件及上层恢复。因此它是分层恢复，不能简单等同于永远复用 MSE。

`LoaderCtrl._connect`（579960 附近）读取媒体实例 getIframePts()，大于 0 时在连接参数中带上 startPts，并把该位置交给 FLV 流代理。这表明部分续接请求会携带媒体位置，区别于无条件从独立实时位置重新启动。

### 2. 新旧流按 DTS 交接、过滤重复数据

`LoaderCtrl._swapToPcdn`（590977）、`_swapToCdn`（592069）读取已有媒体解析位置/输出 DTS，在加载器间切换。CDN/PCDN 交接调用 setOutputDts；getCdnOutputDts（593050）分别取音频与视频最后输出 DTS 的最大值。

`FlvStreamProxy.startLoad`（542481）设置起始 DTS；`setOutputDts`（542809）保存输出边界；`_checkState`（544578）等新流越过边界后才输出，对跳变做检查；`_checkOutput`（546212）保留配置数据，过滤尚不应输出的 tag。FlvPlayer.onFlvTag 把结果送入现有 `this.mse.appendFlvTag`。

这条路径有的是两个取流来源，不等于两个独立解码播放器。借鉴重点是保留媒体处理实例、维护音视频输出边界，避免旧内容重播与时间轴重置。不能将独立 HTTP 响应字节直接拼接；仍需处理 header、codec configuration、IDR、DTS/PTS、重复与缺失样本及时间戳跳变。

### 3. 缓冲与播放速度协同

`MSEPlayer.onJitterTimer`（1001885）读取缓冲，依据 JITTER_BUFMIN / JITTER_BUFLEN / JITTER_BUFMAX 调整速度或追赶；`playbackRateSet` 存在逐步调整逻辑。类初始值是 1/4/8 秒，但 startUrl 会应用主播、码率、低延迟/实验配置；脚本 FLV 默认配置表另有 1.5 秒目标，因此不能把 4 秒当成官网本次运行的实际值。

重点是让消费速度适应可用缓冲，在延迟与稳定性间调节。Qiliu 当前虎牙仅在 waiting 时显示缓冲，积累 4 秒后再恢复的分支只适用于 Bilibili；缺少相同层级的虎牙缓冲反馈。

### 4. 把短卡顿交给码率控制

IPlayer._checkPaused 把卡顿时间和当前缓冲交给 ctrlBitrate.addBadQuality。`CtrlBitrate.addBadQuality`（1031368）在自动控制已启用、状态允许、坏质量判定成立时触发降档；`_switchDown`（1032055）选择可用较低码率，并对切换过程设置播放速度。自动控制有开关和约束，不能说所有用户都会自动降画质。

## 为什么 Qiliu 不能仅调用现有库完成相同效果

本地 mpegts.js 1.8.2 的 io-controller.js:612 仅在非直播且总字节长度已知时尝试按字节续传；直播 Early EOF 上报不可恢复错误。player-engine-main-thread.ts:199 的正常 EOF 会结束 MSE；load/unload 还会重置时间或 flush。现有库没有可直接替代双播放器的通用直播续接 API。

HLS.js 作为其他播放器机制的参照，会优先重试请求、处理缓冲空洞、随卡顿增加目标延迟；媒体重置属于另一层恢复。官方 API：https://github.com/video-dev/hls.js/blob/master/docs/API.md 。这不能证明虎牙运行时使用 HLS.js，也不能证明 Qiliu 之前遇到过问题的虎牙 HLS 链路现在已可靠。

## 后续实现约束

- 正常续接保持一个前台媒体渲染实例和连续媒体时间轴；取流连接可重建或短时并行。
- 在当前实际房间/CDN验证连接 EOF、签名与 startPts 行为，不把历史单一连接约 120 秒 EOF 当作全平台固定规则。
- 验证同编码配置下新 FLV 流的时间戳对齐、重复过滤、IDR 和音视频同步；发生不可恢复的解码/配置变化时才升级为播放器重建。
- 补足虎牙缓冲储备与重复短卡顿反馈；最终以多次连接切换后的内容连续性、缓冲频率、A/V 同步验收，不能只看元素未被销毁或测试通过。

本次只做调查与证据整理，没有把这些候选机制接入 Qiliu。
