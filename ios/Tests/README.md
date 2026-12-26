# 原生播放器实测 · 2026-12-25 JST

本次使用本机 iPhone 18 Pro 模拟器、真实公开房间和 AVPlayer。所有播放测试静音，未使用个人账号。时间为采样窗口中的媒体时间差，切换前后分别统计。样本可能随时下播。验证以新解码帧、媒体时间和画面抽查为准，播放器的丢帧计数无法识别所有损坏。以下结果不代表真机续航、音视频同步、长期稳定性或其他地区的可用性。

## 日志说明

- [首次测试](first-pass.txt) 记录了斗鱼在开始时重连，抖音旧房间已下播。虎牙第一版重复传了 ratio，选择 500 后仍然 720p。部分央视测试期间应用进入后台。
- [前台复测](quality-check.txt) 使用另一个抖音直播间。修正 ratio 后虎牙原画 1080p 曾停顿，450p 确认出画。央视 1 和 13 虽然媒体时间推进，但前台截图均为灰色花块，判失败。
- [目录及虎牙复测](backup-check.txt) 发现目录的 CCTV1.cn 对应花垣综合节目。已从目录中剔除该错误组合。虎牙恢复默认码率后，720p 播放 10.22 秒，450p 播放 4.14 秒；切线后多个 CDN 失败，最终回到第 2 线出画。
- [全平台实测](native-playback.txt) 包含所有平台、分辨率、码率、可用缓冲统计和二维码接口结果。WAIT 行中的 http 是 AVPlayerItemErrorLog 的 errorStatusCode，可能是负数的媒体内部错误码。日志没有保存登录凭据、签名流地址或媒体帧。

## 复测步骤

使用上级 README 所述的 Debug 测试构建，确保指定设备空闲。将下列参数作为 Xcode Scheme 的启动参数逐项传入，或通过已安装应用的 simctl launch 命令执行。测试结束后 Documents/playback-audit.txt 最后一行应为 DONE。

```sh
xcrun simctl launch 0D50E309-0554-429E-912C-E4824734D71A io.github.kiharari.Qiliu -uiTest -audit tv.cctv.com/live/cctv1/ tv.cctv.com/live/cctv13/ www.douyu.com/9263298 live.douyin.com/20064733164 www.twitch.tv/otplol_ www.huya.com/660000 live.bilibili.com/22907643 iptv:NHKWorldJapan.jp qr
```

UI 测试从齿轮进入电视、收藏和设置页，检查首项收藏、取消、扫码入口和返回。实测竖屏抽屉纵向偏移从 554 pt 到 0 再返回，横屏右栏横向偏移从 458 pt 到 0 再返回，每段 38 次中间采样。尚未验收 iPad 实际窗口、真机画中画、系统减少动态效果、控件拖动和键盘快捷键。B 站二维码只测到等待扫码。

## 分平台观察

| 来源与样本 | 全平台测试中的表现 |
| --- | --- |
| 斗鱼 9263298 | 2560 × 1440，媒体时间 10.04 秒，1 次卡顿。移动预览只返回一条未标分辨率的变体 |
| 抖音 20064733164 | 1088 × 1920，10.04 秒。选低档时平台清单变化，返回 720 × 1270。此前另一次实测从 720 × 1270 切到 480 × 846 |
| Twitch otplol_ | 1920 × 1080，10.21 秒。切到 284 × 160 后播放 4.22 秒 |
| 虎牙 660000 | 720p 一次仅推进 3.94 秒，换档后多线失败。另一次能播放 10.22 秒。该问题触发了额外的恢复改动与复测 |
| 哔哩哔哩 22907643 | 1280 × 720，10.18 秒。游客选择更高档仍返回 QN 250，切至第二线路后 4.25 秒 |
| IPTV NHKWorldJapan.jp | 8,510 个目录条目，自动切第二线，初始 416 × 234 后升至 1280 × 720，10.14 秒，第三线 640 × 360 |
| CCTV-1、CCTV-13 | 失败。前台能看到严重花屏，默认线路的检测分别在约 1.47 和 5.55 秒报错。强制 360p 仍可能输出损坏帧，不能只靠媒体时间判定成功 |

虎牙追加回归在 `-audit` 前加 `-longRun`，只传 `www.huya.com/660000`。首次播放窗口最长 100 秒，目标为同一播放项媒体时间推进 45 秒，重连后重新计时。GAP 标记相邻采样时间差大于 1.5 秒的跳变，RECONNECT 记录上一次播放项的样本量。

## 虎牙长测与播放中断

- [Mac 对照](mac-control.txt) 是临时命令行程序，复用当时的 Swift 房间解析、AVPlayer 和解码采样，移除 iOS 音频会话和界面，结果写入临时目录。该对照不属于 iOS 验收。100 秒窗口内默认档仅推进 3.80 秒。
- [模拟器直接播放](direct-huya.txt) 同一房间默认档推进 8.21 秒后未继续。之后改为 AVAssetResourceLoaderDelegate 读取公开 HLS 列表，分片仍使用平台原有 HTTPS 线路。不启动本地服务器。
- [保留连续分片地址后的中间记录](huya-window-excerpt.txt) 第 2 线取得 133 个采样并推进 28.98 秒，中间有一次约 4 秒的时间回退，随后重连。此文件为初播片段摘录。
- [660000 后续波动](huya-660000.txt) 发生在最终启动检查之前，平台显示开播，但没有解码出画面。测试同时尝试了原生资源加载和 HTTPS 直连。日志中 qiliu-hls 表示通过资源加载委托刷新列表，https 表示交回 AVPlayer 直接请求。线路失败后再试其他 CDN。

## 2026-12-27 兼容内核回归验收

不再以一次解码计数作为播放通过；对本地自行生成的 H.264 / HEVC
样本，需在实际播放器中连续推进至少 8 秒，媒体时间 / 实际时间
不低于 0.8，且兼容内核新增显示至少 100 帧。纯音频、持续灰屏
和纵向色块必须判为未通过。切换频道、停止和重启均包含于这组测试。
真实电视节目与本地样本分开报告；源清单可读不代表可播放，
未验证授权或明确限制的线路不纳入真实播放测试。

运行异常防护测试（macOS，模拟 VLC 输出停止后抛出 Objective-C 异常）：

```sh
clang -fobjc-arc -framework Foundation -Iios/Qiliu ios/Tests/VLCSnapshotGuardTests.m ios/Qiliu/VLCSnapshotGuard.m -o /tmp/qiliu-snapshot-guard-test
/tmp/qiliu-snapshot-guard-test
```

已配置的公开官方新闻频道可用 Debug 启动参数
`-uiTest -officialNewsAudit` 进行原生内核独立验收。
报告写入 Documents/official-news-audit.txt，仅记录数值和诊断，
不保存音视频；通过要求至少十秒实际媒体时间、图层准备就绪、
画面色彩抽样正常。无有效画面或无授权入口一律不算通过。

2026-12-27 02:05–02:08 JST 模拟器实测：

| 验收项 | 结果 |
|---|---|
| 720p H.264 / VLC | 8.25 秒，新增 206 个显示帧，通过 |
| 720p HEVC / VLC | 8.50 秒，新增 201 个显示帧，通过 |
| 纯音频 / VLC | 识别无视频，不通过播放验收（符合预期） |
| 均匀灰屏及纵向灰块 / VLC | 均判持续灰屏，不通过播放验收（符合预期） |
| 回环 HTTP 自制 HLS / VLC | 8.00 秒，新增 190 个显示帧，通过 |
| 回环 HTTP 自制 HLS / AVPlayer | 8.38 秒，图层与时钟正常，通过 |
| CCTV-13 原生公开新闻源 | 720p、576p、480p 样本检测异常；360p 图层和色彩通过，19.86 秒实际推进 |

CCTV-13 的此项测试只证明日本本地模拟器在该时段该线路有效，不代表
其他档位、其他时段或实体设备必然正常。用户当时已在实体机确认
CCTV-10、CCTV-13 原生画面出现，CCTV-1 音频但无画面，CCTV-5/6
播放失败。目录的 CCTV-5 暂无精确的公开媒体地址，CCTV-6/10 第三方
线路的分发授权尚未核实，因此不将它们的目录存在性当作播放验收。

回环 HLS 复现（媒体来自自己的合成视频，不使用任何外部节目）：
```sh
mkdir -p /tmp/qiliu-local-hls
ffmpeg -i /tmp/qiliu-tv-fixture/synthetic-h264.mp4 -c copy -hls_time 2 \
  -hls_playlist_type event -hls_segment_filename /tmp/qiliu-local-hls/segment%03d.ts \
  /tmp/qiliu-local-hls/synthetic-hls.m3u8
python3 -m http.server 18752 --bind 127.0.0.1 --directory /tmp/qiliu-local-hls
```
Debug 启动参数 `-uiTest -syntheticTVFixture -localHLSFixture`；
追加 `-compatibility` 验收 VLC，否则验收 AVPlayer。测试结束即关闭
回环服务；发行代码不允许 HTTP 环回例外。

同日 02:09 JST 对 CCTV-1 官方现有线路做相同原生验收：
720p、576p、480p 持续画面异常；360p 通过，媒体时间推进 17.44 秒。
因此自动起播优先两台共同实测通过的 360p，保留所有已公布质量及用户
显式选择。音频-only、异常画面优先尝试下一原生变体，确认解码或渲染
错误才自动进入兼容内核。新增默认画质和自动切换的红绿回归契约。

02:11 JST 再次验收时央视一套 360p 也曾失败；实际清单的
`EXT-X-TARGETDURATION` 为 4 秒，旧的四次异常采样判失败约 1.6 秒，
不足以跨过一个 HLS 分片。现要求至少 8 秒持续异常才拒绝线路，
正常画面需连续 6 秒且至少 12 个独立样本；时钟跳变不计入连续证据。
02:14 JST 最新构建央视一套原生 360p 首线通过，推进 10.13 秒。
此结果仍属于特定时段的模拟器实测，不保证长期稳定或真机表现。
