# 栖流通知伴侣

现有 iOS 客户端是订阅的唯一编辑入口；书签和分组都不影响通知。原生 APNs 不可用时，服务器每 60 秒查询已明确订阅的公开直播间。通过安装到主屏幕的 Web App 接收标准 Web Push。无须加入 Apple Developer Program。

## 设计
- 单用户、原生客户端与 Web 伴侣分别一次性配对。配对码有效期有限、独立使用一次；原生凭证保存于钥匙串，Web 凭证为 HttpOnly/SameSite=Strict cookie。仅 HTTPS 反向代理，服务本身监听 localhost。服务端不接收平台账号/播放凭证。通知伴侣需先从 Safari 添加到主屏幕，再在独立 App 中配对；同一码的 native/web 两个用途各一次。
- `POST api/pair` `{code,role}` -> native 返回 bearer token；web 设置 cookie。`PUT api/rooms` `{enabled,rooms:[{id,title}]}` 原生专用，幂等同步完整铃铛列表；`GET api/status` 已配对客户端可用；`POST api/push` Web 专用，保存当前 Apple Web Push subscription；`POST api/test` Web 专用，发送一条测试通知。请求失败显式显示，不假设成功。未配对时原生本地提醒照常运行，配对后服务器为唯一通知来源。
- 未知 / 失败不覆盖上次有效状态；初始状态不提醒；仅确认 offline → live 生成事件。关闭全局、取消订阅或重新订阅不补发旧通知。Outbox 持久化、限时重试、每个事件唯一标签，Apple 410/404 需重新授权。外部请求仅向固定平台端点和 Apple Web Push 域名发出。
- 推送点击打开通知伴侣，显示「打开栖流」；iOS 通过自定义 URL scheme 验证 room 后进入直播间。锁屏或应用强退时服务器仍持续检测；送达依赖联网、通知权限、专注模式及苹果服务，不承诺实时或百分之百。

## 运维
`python notify.py --state /path/private/state --pair` 生成 16 位高熵配对码，有效 24 小时，分别可用于 Native 和 Web 一次。Web 配对后也能生成五分钟有效的一次性原生连接链接（仅配对到原生预设/已配置的 HTTPS 地址），不必手动输入第二次。配对失败不会泄露房间列表。`python notify.py --state /path/private/state` 运行服务；`python -m unittest discover -s tests -v` 测试。数据目录与密钥不进入 Git。部署目录由 systemd 管理；HTTPS 代理仅 `/qiliu-notify/`，Service Worker scope 不得覆盖其他路径。

## 当前部署与验收

示例部署：服务目录 `/opt/qiliu-notify`，Python venv 安装 `requirements.txt`，将源码复制到 `/opt/qiliu-notify/src/`，创建专用系统用户 `qiliu-notify`；将 `deploy/` 中示例 systemd / nginx 文件按实际路径安装。设置 `/etc/qiliu-notify.env` 中 `QILIU_NOTIFY_ORIGIN=https://notify.example.org`（替换为实际 HTTPS 域名，不带路径），部署时仅反代此路径。服务仅监听 127.0.0.1:18766，HTTP 路由为 `https://notify.example.org/qiliu-notify/`。环境密钥与 SQLite 库单独放在 mode 0700 的 `/var/lib/qiliu-notify` 目录，文件 mode 0600。不在 Git 存放配对码。反向代理修改前备份原配置；验证 `nginx -t` 再 reload，`GET api/health` 必须返回 200，未认证 `api/status` 必须返回 401。卸载时先停用服务，撤回通知路径和限流区（只撤该服务的配置），验证 nginx 后 reload；保留 state 作为备份。

原生签名试装时传入 `QILIU_NOTIFY_URL=https://notify.example.org/qiliu-notify/` 作为默认地址，可在设置中填写不同的 HTTPS 服务地址。通知伴侣未收到原生同步前显示「未同步」，而非 0 位。配对完成后需要回到栖流确认同步、在伴侣点发送测试通知，且在手机通知中心实际收到。模拟 PyWebPush API 接受状态不等于手机收到。

浏览器验收：在已装 Playwright 的环境运行 `QILIU_NOTIFY_TEST_URL=https://notify.example.org/qiliu-notify/ node tests/browser.cjs`。页面真实加载、API 拦截模拟配对、未同步/真实数量、原生连接链接以及测试推送，确保没有写入生产数据。可用 PLAYWRIGHT_MODULE / CHROMIUM_EXECUTABLE 选择现有工具。
