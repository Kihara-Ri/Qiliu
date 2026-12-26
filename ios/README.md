# 栖流 · iOS 与 iPadOS

用 Xcode 打开 `ios/Qiliu.xcodeproj`，选择 Qiliu。部署目标为 iOS / iPadOS 17.0。应用使用 SwiftUI、AVKit、AVFoundation、Core Image、Security、CryptoKit 和 Foundation。无 WebView、Rust 桥、第三方播放器或脚本执行环境。真机安装需在 Signing & Capabilities 选择自己的 Team，必要时更改 Bundle Identifier。没有配置发布签名。

## 操作

- 竖屏画面下方的控制条只放暂停、静音、画质和横屏全屏，线路、播放数据和重新连接在「⋯」菜单里。横屏控制条地方够，各自单独放。收藏页分「现在能看 / 暂时查不到状态 / 未开播」，横屏和 iPad 首页只推荐现在能看的收藏，没有时推荐电视频道。
- 右上角齿轮打开观看面板。在播放页粘贴直播间或 HTTPS 的 M3U8、MP4、M4V、MOV 地址。星标只收藏，播放成功后记住来源。可复制当前直播间地址、换线、选择平台画质、重连、查看播放详情。系统播放器提供画中画。
- 收藏页按需查询可见直播间的名称、头像和开播状态，每 90 秒更新。电视页提供央视 1、13 和 iptv-org 公开目录，可按国家或地区、语言、分类及关键词筛选。目录只列出未关闭、未标记成人内容且有 HTTPS M3U8 的频道。
- 设置页管理 B 站扫码登录、是否恢复上次播放、暖色与冰蓝配色、面板不透明度、控件可见度和位置。选择调整位置后拖动音量或齿轮，点击完成。外接键盘支持 I、Esc、⌘L、M、空格、上下方向键。
- 登录采用官方二维码生成、轮询和账号验证，成功后将会话存入此设备钥匙串。退出仅删除本机保存的登录。输入的媒体直链会原样保存在本机偏好中，避免使用带私密凭据的链接。平台临时直播间地址每次重新获取。
- 更新需重新安装签名构建。桌面运行时代码热补丁和安装器未移植。没有跨端同步。

## 代码结构

一个组件一个文件。`Viewer` 只持有界面状态、选择布局、处理快捷键与前后台；控件不直接读写 Viewer 的状态，而是通过参数、`@Binding` 和回调交互，共享数据走 `@EnvironmentObject Playback` 与 `@Environment(\.qiliuPalette)`。

```
Qiliu/
  Qiliu.swift                 App 入口与 AppDelegate
  Viewer/
    Viewer.swift              根视图：状态、键盘快捷键、空闲淡出、前后台、共用动作
    Viewer+Portrait.swift     竖屏 iPhone：16:9 画面 + 信息栏 + 常驻选台面板
    Viewer+Cinema.swift       横屏与 iPad：铺满画面 + 浮动标题/控制条 + 右侧抽屉
  Model/
    Source+Display.swift      标题清理、平台名、是否电视频道、画质名（App 与实况共用）
    FavoriteGroup.swift       收藏分组规则（同桌面 src/ui/sources.ts）
    ChannelFilters.swift      电视目录筛选条件
    UsageNote.swift / AppInfo.swift
  Components/
    Playback/  控制条（PortraitControlBar、CinemaControlBar）及其按钮、画质/线路菜单、「⋯」菜单、
               NowPlayingHeader、PlaybackNotice、StatsCard、SlimVolumeSlider、OrbitalRing
    Browse/    ChannelBrowser、LobbyView、SearchField、SourceRow、SourceAvatar、FavoriteList、
               TVChannelList、ChannelFilterMenu、SearchResults、AnchorResults、ParsedSourceCard
    Chrome/    CircleIconButton（齿轮、列表）、DrawerMotion（侧栏开合）
    Settings/  PhoneSettingsSheet、PadSettingsModal 及其四个分页、AccountRow、SettingCard
Shared/
  QiliuTheme.swift            配色令牌，App 与 QiliuLiveActivity 共用
```

约定：
- 新控件放进 `Components/` 对应分组，自己一个文件；需要在竖屏和横屏用不同尺寸时加参数或 `SurfaceDensity`，不要复制一份。
- 颜色只从 `QiliuPalette` 取（见下节），状态文字与分组规则只在 `Model/` 定义一次。
- Viewer 的 `@State` 为了让两个布局扩展文件访问而不加 `private`，组件里不要直接引用 Viewer。

## 配色

配色令牌集中在 `Shared/QiliuTheme.swift` 的 `QiliuPalette`，App 与 QiliuLiveActivity 两个 target 通过同一个同步文件夹 `Shared` 共用。数值与桌面 `src/watch-panel.css` 一一对应，改色时两端一起改。

| 令牌 | 暖瓷 | 冰蓝 | 用途 |
| --- | --- | --- | --- |
| accent | `#FFB58A` | `#93D5FF` | 正在看、已收藏、主要按钮 |
| onAccent | `#2A1710` | `#0C2233` | 强调色按钮上的文字 |
| accentSoft | `#4A332A` | `#263C4E` | 当前项底色 |
| ground / panel / panelRaised | `#121316` / `#1B1C1F` / `#2C2D31` | `#0F1319` / `#181D24` / `#29303A` | 由深到浅的底色 |
| ink / muted | `#F4F2EF` / `#B4B3B1` | 同左 | 主要、次要文字 |
| fillSubtle / fill / fillStrong / line | 白 4% / 7% / 13% / 11% | 同左 | 卡片、输入框、选中、描边 |
| live | `#5FD39A` | 同左 | 已开播 |
| danger | `#FFADAE` | 同左 | 失败、错误 |

规则：颜色只表达含义。界面代码不再直接写 `Color.white.opacity(...)`、`.black`、`.orange` 或 `.red`；视频本身和遮罩用的纯黑除外。应用固定深色外观。

## 播放实现

平台统一返回房间、画质及线路，由同一 AVPlayer 串行播放。每次解析最多轮询五条线路，通常在耗尽后重新解析一次，虎牙已起播后中断则优先重新解析，短期最多四次。网络接口及返回的授权档位可能变化。平台可能只提供单线、限制访问或提供不兼容的编码。

| 平台 | 入口与边界 |
| --- | --- |
| 虎牙 | 公开房间资料的 HLS 多线路和码率，默认跟随平台，下拉可选原画。仅支持资料中直接提供的 HLS 回放 |
| 哔哩哔哩 | 数字房间，优先 fMP4，再试 TS。画质以实际返回 QN 为准，选择更高档不保证账号有权限 |
| 斗鱼 | 数字房间、别名或 rid。使用移动 HLS 预览，预览可能限时，画质和线路数可能少于桌面 H5 端 |
| 抖音 | 解析公开页面嵌入的 roomStore 数据。短链接仅在跳转后有同样数据时可用 |
| Twitch | 公开频道的访问令牌和 HLS 主列表，按视频变体选择清晰度 |
| 央视 | CCTV-1 和 CCTV-13 官方播放列表。特定网络出现大片灰色花屏，起播时抽样检测，该检测无法识别所有损坏 |
| IPTV | 按目录中可用的 HTTPS 线路尝试，节目、画质及地区限制由各源站决定 |

## 本机验证

在仓库根目录执行。先确认指定设备可用且空闲。实测记录见 [Tests](Tests)。

```sh
~/.local/bin/build-retain ios-simulator -- xcodebuild -project ios/Qiliu.xcodeproj -scheme Qiliu -destination 'platform=iOS Simulator,id=0D50E309-0554-429E-912C-E4824734D71A' -derivedDataPath '{build_dir}' -parallel-testing-enabled NO ONLY_ACTIVE_ARCH=YES test
```

实播检查使用 Debug 版启动参数 `-uiTest -audit`，后跟空格分隔的公开直播间地址、频道 ID（例如 `iptv:NHKWorldJapan.jp`）或 `qr`。只传公开样本，参数原文会出现在应用 Documents/playback-audit.txt。测试偏好与正常播放记录隔离。每轮覆盖上一轮日志。采样使用播放器自身 AVPlayerItemVideoOutput，每 250 毫秒取一次新帧。RESULT 0 是初次播放，后续为切换画质或线路。samples 是采样次数，dt 为首尾采样媒体时间之差，不能据此推算实际帧率。需另看画面核实内容。qr 只验证生成与未扫码轮询，不需要实际登录。

## 动效回归

- ViewerTests.testPanel 从齿轮开合底部抽屉及横屏右侧面板，切换播放、电视、收藏、设置，收藏首条和删除最后一条，检查扫码入口。Debug 参数 `-traceDrawer` 在应用 Documents/drawer.txt 追加每次抽屉动画采样的展开比例和横纵偏移。
- 竖屏和横屏检查开合、反向与减少动态效果。宽度达到 640 pt 时侧靠，480 pt 以上的横向窗口也侧靠。连续调整窗口跟随输入，跨布局时过渡。检查窄分屏、全屏、键盘、旋转与大字。
- 检查竖屏「⋯」菜单里的线路子菜单、播放数据开关和重新连接；收藏在三个分组之间移动、首页快捷入口从电视换成收藏时的过渡；暖瓷与冰蓝两套配色下的设置表单、登录页和灵动岛。
- 检查画质和线路选项增减、播放详情展开和收起、错误提示出现和清除、频道加载与筛选、扫码弹窗打开和关闭、设置中拖动及恢复控件、空闲淡出。拖动过程直接跟手。
