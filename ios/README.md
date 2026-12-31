# 栖流 · iOS 与 iPadOS

用 Xcode 打开 `ios/Qiliu.xcodeproj`，选择 Qiliu。部署目标为 iOS / iPadOS 17.0。应用使用 SwiftUI、AVKit、AVFoundation、Core Image、Security、CryptoKit 和 Foundation。无 WebView、Rust 桥、第三方播放器或脚本执行环境。真机安装需在 Signing & Capabilities 选择自己的 Team，必要时更改 Bundle Identifier。没有配置发布签名。

## 操作

- 竖屏画面上叠着两组控件，一起淡出：顶部是当前直播的头像、状态、开播提醒、收藏和设置，底部控制条只放暂停、静音、画质和横屏全屏，线路、播放数据和重新连接在「⋯」菜单里。横屏控制条地方够，各自单独放。收藏页分「现在能看 / 暂时查不到状态 / 未开播」，横屏和 iPad 首页只推荐现在能看的收藏，没有时推荐电视频道。
- 竖屏选台页是一页：上面一排收藏主播的头像（强调色圈正在看，绿圈开播，未开播压暗），下面是 4 列台标宫格（绿点表示本机曾检测到画面，不代表现在可用）和常用地区标签。长按头像或台标可收藏、开关开播提醒；「全部」打开分组列表。横屏与 iPad 抽屉仍是「收藏 / 电视」两页列表。
- 上拉拖条（或在列表上向上划）把画面缩成顶部迷你播放条；下拖拖条或迷你条、点迷你条恢复。
- 主播搜索优先显示昵称精确、前缀及包含匹配，然后才排列模糊匹配；相同匹配程度及开播状态下交错展示不同平台的结果。可筛选 Bilibili、虎牙或斗鱼，查询失败的平台会显示重试入口。
- 弹幕记录：看虎牙、Bilibili、斗鱼、Twitch 直播时，控制条上的弹幕按钮（或键盘 `C`）打开最近 3 分钟整理过的发言，整理规则同桌面 `src-tauri` 的实现。竖屏盖住画面下方的选台页；横屏与 iPad 是浮窗，拖标题移动、拖右下角缩放。播放成功后就在后台接收，只存内存，换台即丢弃；设置里可关闭。抖音没有。
- 取消收藏后底部出现「撤销」提示，5 秒后消失（打开旁白时保留）。
- 粘贴整段分享文案即可识别其中的直播间链接。
- 右上角齿轮打开观看面板。在播放页粘贴直播间或 HTTPS 的 M3U8、MP4、M4V、MOV 地址。星标只收藏，播放成功后记住来源。可复制当前直播间地址、换线、选择平台画质、重连、查看播放详情。系统播放器提供画中画。
- 收藏页按需查询可见直播间的名称、头像和开播状态，每 90 秒更新。 每个主播旁的铃铛是独立开播订阅，不受书签收藏影响，默认没有订阅任何主播；在设置「主播通知」中集中关闭或管理。电视页提供央视 1、13 和 iptv-org 公开目录，可按国家或地区、语言、分类及关键词筛选。目录只列出未关闭、未标记成人内容且有 HTTPS M3U8 的频道。
- 设置页管理 B 站扫码登录、是否恢复上次播放、暖色与冰蓝配色、面板不透明度、控件可见度和位置。选择调整位置后拖动音量或齿轮，点击完成。外接键盘支持 I、C、Esc、⌘L、M、空格、上下方向键。
- 登录采用官方二维码生成、轮询和账号验证，成功后将会话存入此设备钥匙串。退出仅删除本机保存的登录。输入的媒体直链会原样保存在本机偏好中，避免使用带私密凭据的链接。平台临时直播间地址每次重新获取。
- 更新需重新安装签名构建。桌面运行时代码热补丁和安装器未移植。没有跨端同步。

## 主播通知

铃铛与收藏独立。首次点亮铃铛时按需申请 iOS 通知权限；只监控明确订阅的房间。第一次查询建立该房间当前状态的基准，只有日后观察到明确的「未开播 → 直播中」才通知。回放不算直播，网络或接口异常不改变上次确认状态；持续直播不重复提醒。订阅与每个房间的基准保存在本机，关闭提醒会清除基准，重新订阅不补发旧事件。通知点按后可打开该主播直播间。

前台约每 90 秒并发检查订阅房间，后台通过 BGAppRefreshTask 向 iOS 申请不早于 15 分钟的系统调度（不是承诺周期）；每次后台处理最多四个房间并轮转。关闭后台 App 刷新、低电量、系统调度或强制退出均可能延迟或漏检。未配对时保留本地通知；现有个人开发签名未提供 APNs 权限。设置里可配对 [服务器通知伴侣](../server/notify/README.md)，将明确订阅的房间号与标题同步到自己的服务器，由服务器监控并通过已添加到主屏幕的 Web App 提供 Web Push。配对后本机轮询通知停止，避免重复推送；网络异常时明确提示同步失败，并于下次前台刷新重试。原生钥匙串存储配对凭证，不同步平台登录或收藏。锁屏/退出应用仍可接收系统推送，但需要用户授权且不保证百分之百送达。

状态机的无网络测试：
```sh
swiftc ios/Qiliu/Model/LiveWatchState.swift ios/Tests/LiveWatchStateTests.swift -o /tmp/qiliu-live-state-tests
/tmp/qiliu-live-state-tests
```
`ViewerTests.testLiveAlertsAreIndependentOfBookmarks` 通过模拟数据测试铃铛、收藏及设置之间的独立关系。

## 代码结构

一个组件一个文件。`Viewer` 只持有界面状态、选择布局、处理快捷键与前后台；控件不直接读写 Viewer 的状态，而是通过参数、`@Binding` 和回调交互，共享数据走 `@EnvironmentObject Playback` 与 `@Environment(\.qiliuPalette)`。

```
Qiliu/
  Qiliu.swift                 App 入口与 AppDelegate
  Viewer/
    Viewer.swift              根视图：状态、键盘快捷键、空闲淡出、前后台、共用动作
    Viewer+Portrait.swift     竖屏 iPhone：16:9 画面（信息叠在画面上）+ 可上拉展开的选台页
    Viewer+Cinema.swift       横屏与 iPad：铺满画面 + 浮动标题/控制条 + 右侧抽屉
  Danmaku/
    DanmakuDigest.swift       合并、限量、屏蔽规则（纯计算）
    DanmakuProtocols.swift    四个平台的收发包格式
    DanmakuConnection.swift   连接、心跳、重连（Network 框架；虎牙不接受 URLSession 协商的压缩）
    DanmakuFeed.swift         界面读取的记录；启动参数 `-danmakuFixture` 填离线演示数据
    DanmakuBox.swift          浮窗位置与尺寸（纯计算）
  Model/
    LiveWatchState.swift       开播状态机、平台明确状态解析
    AnchorSearchRanking.swift  主播昵称相关度与跨平台排序
    PlayerCollapse.swift      竖屏画面收起进度：跟手、吸附和缩放几何（纯计算）
    PickerFixture.swift       仅 Debug：选台页的离线演示数据
    Source+Display.swift      标题清理、平台名、是否电视频道、画质名（App 与实况共用）
    FavoriteGroup.swift       收藏分组规则（同桌面 src/ui/sources.ts）
    ChannelFilters.swift      电视目录筛选条件
    UsageNote.swift / AppInfo.swift
  Components/
    Danmaku/   DanmakuPanel、DanmakuList、DanmakuEmotes、DanmakuWindow
    Playback/  控制条（PortraitControlBar、CinemaControlBar）及其按钮、画质/线路菜单、「⋯」菜单、
               NowPlayingHeader、MiniPlayerBar、PlaybackNotice、StatsCard、SlimVolumeSlider、OrbitalRing
    Browse/    ChannelBrowser、LobbyView、SearchField、SourceRow、SourceAvatar、FavoriteList、
               TVChannelList、ChannelFilterMenu、SearchResults、AnchorResults、ParsedSourceCard、
               FavoriteStrip、LiveRingAvatar、ChannelTile（含 ChannelGrid）、RegionTag
    Chrome/    CircleIconButton（齿轮、列表）、DrawerMotion（侧栏开合）、CollapseDrag、PickerGrabber、
               HUDSurface（视频上的控件底板）、HUDScrim（画面上下遮罩）
    Settings/  PhoneSettingsSheet、PadSettingsModal 及其四个分页、AccountRow、SettingCard
Shared/
  QiliuTheme.swift            配色令牌，App 与 QiliuLiveActivity 共用
```

约定：
- 新控件放进 `Components/` 对应分组，自己一个文件；需要在竖屏和横屏用不同尺寸时加参数或 `SurfaceDensity`，不要复制一份。
- 颜色只从 `QiliuPalette` 取（见下节），状态文字与分组规则只在 `Model/` 定义一次。
- Viewer 的 `@State` 为了让两个布局扩展文件访问而不加 `private`，组件里不要直接引用 Viewer。

### 竖屏选台页

- 画面层始终是 `Viewer` 里的同一个视图，收起时只做缩放和平移，不重建播放层，也不打断画中画。`PlayerCollapse.progress`（0 到 1）同时驱动画面、迷你条底色和画面区高度，改尺寸只改这个结构里的常量。
- `ChannelBrowser(unified: true)` 是竖屏版本：`TVChannelList(grid: true, lead:)` 把收藏头像排放在宫格首页顶部。抽屉版本不传这两个参数。
- 强调色只给正在看的项。选台页设置环境值 `quietMarks` 并把 `tint` 设为文字色；收藏、铃铛这类标记读取 `quietMarks`。
- 离线查看：启动参数 `-uiTest -pickerFixture`，可在应用 Documents 放一个 `fixture.mp4` 作为画面。
- 几何测试：
  ```sh
  swiftc ios/Qiliu/Model/PlayerCollapse.swift ios/Tests/PlayerCollapseTests.swift -o /tmp/qiliu-collapse && /tmp/qiliu-collapse
  ```
  `ViewerTests.testPortraitPickerExpandsRestoresAndListsFavorites` 覆盖展开、恢复、全部收藏和地区页，并保存各状态截图。

### 弹幕测试

整理规则、各平台包格式、链接识别与浮窗几何的无网络测试；运行时在后面加直播间链接，会另外实连一次：
```sh
swiftc ios/Qiliu/{Sources,Resolver}.swift \
  ios/Qiliu/Model/{Source+Display,ChannelLogos,LiveWatchState,AnchorSearchRanking,TVDirectoryNavigation,TVCustomSources,TVPublicSources,PlaybackDiagnosis,TVAvailability}.swift \
  ios/Qiliu/Danmaku/{DanmakuDigest,DanmakuProtocols,DanmakuConnection,DanmakuBox}.swift \
  ios/Tests/{TVDirectoryTestSupport,DanmakuTests}.swift -o /tmp/qiliu-danmaku && /tmp/qiliu-danmaku
```
`ViewerTests.testDanmakuRecordAndUndoRemovedFavorite` 覆盖横竖屏面板、撤销取消收藏和设置开关。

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


浮在视频上的控件（横屏控制条、播放数据）统一用 `.hudSurface(形状)`：毛玻璃叠 `hudTint`（底色 62%），描边 `line`，打开「降低透明度」时用实色 `panel`。画面遮罩深度由 `hudScrimTop` / `hudScrimBottom` 控制，调整对比度时只改这几个令牌。
## 电视台标、原生观看与线路诊断

- IPTV 台标来自 iptv-org 独立的 `logos.json`（只选择在用的 HTTPS 栅格图，频道主台标优先于分台；没有可用图时保留中性占位）。CCTV-1／13 也有目录中确认的台标。台标索引在本机缓存 24 小时，图片按约 192px 降采样、内存去重；台标加载失败不影响频道列表。
- 电视默认进入「常用」，仅展示明确收藏的电视频道、实际成功观看后记录的近期频道（同一频道不会重复展示）、可编辑的常用地区和少量精选入口；默认地区依据系统地区与首选语言并建议中国／日本。其余频道进入「全部频道」，先按国家地区浏览，再按语言和类别筛选。
- 输入关键词会按名称、常见别名及全目录相关度搜索，精确匹配优先，收藏、近期观看和常用地区作为同级排序因素。「东京台」「テレ東」「东京电视台」匹配实际有媒体线路的电视东京条目，直接由应用内播放器尝试；无线路时不以官网入口替代。
- 自定义频道与 IPTV 目录、收藏及主播订阅相互独立。用户可手动输入 HTTPS 地址、名称、地区和类型，或选择 UTF-8 M3U 频道文件（1 MB／200 个频道，过滤重复和非 HTTPS 项，拒绝 HLS 媒体分片清单）。导入只解析本地文件，不连接其中地址；删除源会移除其近期观看记录。自定义地址只在本机保存，不嵌入源 ID；列表标为待验证。
- 常用／搜索／自定义频道模型使用无网络的合成测试：
  ```sh
  swiftc ios/Qiliu/Sources.swift ios/Qiliu/Resolver.swift \
    ios/Qiliu/Model/{Source+Display,ChannelLogos,LiveWatchState,AnchorSearchRanking,TVDirectoryNavigation,TVCustomSources,TVPublicSources,PlaybackDiagnosis,TVAvailability}.swift \
    ios/Tests/{TVDirectoryTestSupport,TVDirectoryNavigationTests}.swift -o /tmp/qiliu-tv-directory-tests
  /tmp/qiliu-tv-directory-tests
  ```

- 日本地区与其他地区一致，只显示带媒体线路的频道和用户添加的自定义源，不显示外部官网。NHK WORLD-JAPAN 与 Shop Channel 优先使用已检查可读的发布方域名清单，不以非官方镜像代替；实际可播仍以设备为准。テレ朝NEWS24 使用 YouTube 公开嵌入接口在应用内播放并保留其控制、广告、权限与来源信息。TVer／ABEMA 没有已核实可用的公开播放接口，不创建虚假的频道条目。CGTN 英语新闻使用两条可读的 CGTN 域名清单。社区 IPTV 目录中的条目只有静态格式筛选，不证明线路授权、可访问或可播；「曾检测到视频帧」只表示本机曾观察到实际解码帧，不是当前可用保证。，不会把旧的灰屏误作已验证画面。
- 播放失败时使用「线路诊断」，查看 AVFoundation 的逐线路实际结果；电视台起播必须观察到真实解码帧；播放时钟、真实解码帧、HTTP 错误、授权、解码、超时及未知原因分开显示。HTTP 403 不自动归因为地区限制。手动「检查线路清单」最多读取前 5 条明确 HTTPS .m3u8 的有限文本；不读取媒体分片、密钥或许可证。检查结果只说明清单是否可读及声明的编码／保护信号。
- 测试通过纯合成 manifest / NSError / logo 记录，无媒体请求：`swiftc ios/Qiliu/Model/ChannelLogos.swift ios/Qiliu/Model/PlaybackDiagnosis.swift ios/Tests/TVLineDiagnosisTests.swift -o /tmp/qiliu-tv-tests && /tmp/qiliu-tv-tests`。`ViewerTests.testTVDiagnosticsAndNativeJapanChannels` 使用合成失败数据，不打开任何直播或外部页面。

## 放不了的电视频道

- 列表里台标去色变灰，名称下写明原因（如「官方加密」「线路已失效」「源站拒绝访问」「只有声音」「画面异常」）；仍可点开看说明或重试。
- 央视官方线路（CCTV-1／13，流名带 `cdrm`）的画面经过加扰，AVPlayer 与 VLC 都只能放出声音，2026-12-29 实测确认。应用不再连接这些线路，也不解扰；目录或自定义频道里有同一频道的其他线路时照常播放。
- 目录线路接受公网 `http` 与 `https`，不接受本机、内网地址和账号信息。`http` 只对媒体播放放开（`NSAllowsArbitraryLoadsForMedia`），其他请求仍为 HTTPS。模拟器不支持该例外，`http` 线路须在真机上验证。`http` 线路不加密，同一网络可看到或改动内容，来源多为第三方转播，可用性与授权由源站决定。CCTV-1、CCTV-6 等频道主要依靠这些线路。
- 收藏和续播沿用频道身份，线路取目录中的现行线路。
- 其他频道播放失败时在本机记录原因，6 小时后过期，线路变化或重新出画后立即清除。本机断网、播放中途停住不记录。
- 打开电视首页和中国央视区时，后台读取清单文本（最多 40 个频道、同时 4 个、每个频道 30 分钟一次），只有源站明确返回 404、410、451、5xx 或地区限制才提前置灰。
- 测试：`swiftc ios/Qiliu/{Sources,Resolver}.swift ios/Qiliu/Model/{Source+Display,ChannelLogos,LiveWatchState,AnchorSearchRanking,TVDirectoryNavigation,TVCustomSources,TVPublicSources,PlaybackDiagnosis,TVAvailability}.swift ios/Tests/{TVDirectoryTestSupport,TVAvailabilityTests}.swift -o /tmp/qiliu-tv-availability && /tmp/qiliu-tv-availability`

## 播放实现

平台统一返回房间、画质及线路，由同一 AVPlayer 串行播放。每次解析通常最多轮询五条线路，通常在耗尽后重新解析一次，虎牙已起播后中断则优先重新解析，短期最多四次。网络接口及返回的授权档位可能变化。平台可能只提供单线、限制访问或提供不兼容的编码。

| 平台 | 入口与边界 |
| --- | --- |
| 虎牙 | 公开房间资料的 HLS 多线路和码率，默认跟随平台，下拉可选原画。仅支持资料中直接提供的 HLS 回放 |
| 哔哩哔哩 | 数字房间，优先 fMP4，再试 TS。画质以实际返回 QN 为准，选择更高档不保证账号有权限 |
| 斗鱼 | 数字房间、别名或 rid。使用移动 HLS 预览，预览可能限时，画质和线路数可能少于桌面 H5 端 |
| 抖音 | 解析公开页面嵌入的 roomStore 数据。短链接仅在跳转后有同样数据时可用 |
| Twitch | 公开频道的访问令牌和 HLS 主列表，按视频变体选择清晰度 |
| 央视 | 官方线路画面加扰，标为「官方加密」并置灰，不连接 |
| IPTV | 按目录中可用的 HTTP(S) 线路依次尝试（与桌面一致，HTTPS 优先），节目、画质及地区限制由各源站决定 |

## 本机验证

在仓库根目录执行。先确认指定设备可用且空闲。实测记录见 [Tests](Tests)。

```sh
~/.local/bin/build-retain ios-simulator -- xcodebuild -project ios/Qiliu.xcodeproj -scheme Qiliu -destination 'platform=iOS Simulator,id=0D50E309-0554-429E-912C-E4824734D71A' -derivedDataPath '{build_dir}' -parallel-testing-enabled NO ONLY_ACTIVE_ARCH=YES test
```

实播检查使用 Debug 版启动参数 `-uiTest -audit`，后跟空格分隔的公开直播间地址、频道 ID（例如 `iptv:NHKWorldJapan.jp`）或 `qr`。只传公开样本，参数原文会出现在应用 Documents/playback-audit.txt。测试偏好与正常播放记录隔离。每轮覆盖上一轮日志。采样使用播放器自身 AVPlayerItemVideoOutput，每 250 毫秒取一次新帧。RESULT 0 是初次播放，后续为切换画质或线路。samples 是采样次数，dt 为首尾采样媒体时间之差，不能据此推算实际帧率。需另看画面核实内容。qr 只验证生成与未扫码轮询，不需要实际登录。

## 动效回归

- ViewerTests.testPanel 从齿轮开合底部抽屉及横屏右侧面板，切换播放、电视、收藏、设置，收藏首条和删除最后一条，检查扫码入口。Debug 参数 `-traceDrawer` 在应用 Documents/drawer.txt 追加每次抽屉动画采样的展开比例和横纵偏移。
- 竖屏慢速上拉、下拖，停在半路松手应吸附到一端；画面不黑屏、不重建，减少动态效果时直接切换。
- 竖屏和横屏检查开合、反向与减少动态效果。宽度达到 640 pt 时侧靠，480 pt 以上的横向窗口也侧靠。连续调整窗口跟随输入，跨布局时过渡。检查窄分屏、全屏、键盘、旋转与大字。
- 检查竖屏「⋯」菜单里的线路子菜单、播放数据开关和重新连接；收藏在三个分组之间移动、首页快捷入口从电视换成收藏时的过渡；暖瓷与冰蓝两套配色下的设置表单、登录页和灵动岛。
- 检查画质和线路选项增减、播放详情展开和收起、错误提示出现和清除、频道加载与筛选、扫码弹窗打开和关闭、设置中拖动及恢复控件、空闲淡出。拖动过程直接跟手。
