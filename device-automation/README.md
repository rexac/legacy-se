# iPhone SE 设备自动化

本目录通过已配对的 USB 连接操作第一代 iPhone SE。支持 iOS 9 和 iOS 10。GitHub Actions 提供用于安装的 IPA、.deb 和 SHA-256。Mac 端使用 Python 3.11 或更新版本。

在仓库根目录创建独立环境并连接已解锁的手机。

```sh
python3 -m venv /tmp/legacy-se-device-automation
. /tmp/legacy-se-device-automation/bin/activate
python -m pip install -r device-automation/requirements.txt
cd device-automation
python device.py info
```

同时连接设备时，用 `idevice_id -l` 查看 UDID，通过 `ideviceinfo -u <UDID> -k ProductVersion` 对照系统版本。在各自的终端会话设置 `export LEGACY_SE_UDID=<UDID>`。之后安装、卸载、截图和测试命令会使用该设备。

两台设备可并行运行 Alook 和 HTTPS 检查。每台使用各自的 SSH 控制套接字和结果目录。手机端分别访问回环端口 18735 和 18736，Mac 为每轮检查分配独立的本地端口。

应用启动、屏幕读取和系统符号读取使用 Apple 开发者服务。用 libimobiledevice 的 `ideviceimagemounter -u <UDID> mount <image.dmg> <image.dmg.signature>` 挂载对应 iOS 版本的签名开发者镜像。

## Retro 安装与启动

在 iOS 9.3.4 上挂载对应的签名开发者镜像。从 Retro 构建取得 IPA 和 SHA-256，在本目录运行以下命令。它按系统版本选择手机，核对安装版本、启动进程并往返读写一份共享文件。

```sh
python retro.py <Retro.ipa> <sha256> --screenshot /tmp/retro-ios9.png
```

## USB 界面操作

### 唤醒与解锁

使用 **IPA** 工作流中对应系统的 `se-tap` 和配对手机的 USB SSH 连接。背光关闭时，程序向 SpringBoard 发送一次亮屏请求。随后检查显示供电和 640 × 1136 的竖屏画面，图像只在内存中处理。

```sh
python tap.py --wake --tap-helper ./se-tap <sha256> --ssh-control <socket>
```

已配对且未设锁屏密码的 SE 可在测试前运行以下命令。程序检查 SpringBoard 锁屏状态，已解锁时只检查显示。iOS 9 唤醒后从左向右滑动。iOS 10 熄屏时先短按 Home 唤醒，确认亮屏且仍锁定后再短按一次 Home。操作完成后复查锁屏状态与竖屏画面。

```sh
python tap.py --unlock --tap-helper ./se-tap <sha256> --ssh-control <socket>
```

用 `--check-unlock` 代替 `--unlock` 可检查一次完整流程。iOS 9 可由程序自动锁屏。iOS 10 从已锁定状态开始，可通过辅助触控的「设备 → 锁定屏幕」进入。程序确认锁定后执行唤醒和解锁。

### 按截图单次点击

在 **IPA** 选择 `ui-tests-ios9` 或 `ui-tests-ios10`，下载归档中的 `se-tap` 和 `se-tap.sha256`。使用配对手机的 USB SSH 控制套接字。以下示例在初代 SE 竖屏上点击 Alook 首页地址栏，使用左上角为原点的比例坐标。

```sh
python device.py screenshot /tmp/alook-home.png
python tap.py /tmp/alook-home.png /tmp/alook-address.png 0.32 0.074 --tap-helper ./se-tap <sha256> --ssh-control <socket>
```

查看第一张截图并核对目标位置。点击前脚本复查显示供电、分辨率、页面和目标区域，画面变化时重新取图。手机端程序发送一次按下和抬起，随后退出。脚本清理临时程序并保存第二张截图。使用新文件名保存每次操作的结果。

`tap.py` 可用 `--end x y` 指定滑动终点。设置流程会查找 Yozora，支持 PreferenceOrganizer 2 的「插件设置」分组，识别标签和开关后按目标状态点击，再读取开关颜色。页面流程依次检查 WK、UI、私密会话和 HTTPS。

```sh
python yozora-switch.py on --tap-helper ./se-tap <sha256> --ssh-control <socket>
python browser.py /tmp/se-pages --tap-helper ./se-tap <sha256> --ssh-control <socket>
python browser.py /tmp/se-safari --safari --tap-helper ./se-tap <sha256> --ssh-control <socket>
```

### XCTest 交互会话

在 iOS 9.3.4 上选择 `ui-tests-ios9` 构建目标，使用 `iOS9-UI-tests` 归档。安装后在会话中输入 `tap x y`、`hold x y`、`drag x y x y` 或 `done`。运行器第 10 版起支持原地长按 0.8 秒。

```sh
python ui.py --ios 9.3.4 install <LegacySE-Runner.ipa> <sha256>
python ui.py --ios 9.3.4 session retro /tmp/retro-ios9-interactions
python ui.py uninstall
```

`session` 支持 retro、browser、safari、alook、settings、filza 和 zebra。坐标以窗口左上角为原点，范围为 0 到 1。每次操作后保存一张截图，`check` 重新截图，`done` 退出。iOS 10 使用目标 10.0 和对应的运行器。

用 `python device.py display` 读取背光和显示控制器的供电状态、开发镜像挂载状态，以及最近三次复位、内核和界面进程报告的设备时间。这个命令只需配对 USB。供电状态为 0 表示该项已关闭，`null` 表示系统未返回该项。最近一次复位的 `watchdog` 表示看门狗复位，`buttons` 表示按键复位，`unknown` 表示原因待查。

启动应用前检查开发镜像。报告模式还会核对上次未激活窗口的进程号。上次窗口仍在等待激活时保留原进程，结束本轮检查。

SE Browser、Alook 和设置脚本重启目标应用前，以及运行器启动前，先检查供电状态，再检查截图。每次发送触控命令前复查截图。背光或显示控制器关闭、画面全黑、驱动连接超时或测试初始化超过 20 秒时结束本次操作。确认锁屏唤醒、Home 键和前台应用响应正常后再手动启动下一轮。

## Yozora 测试应用

将 **Tweaks → yozora** 的 `yozora-arm64` 和 **IPA → se-browser** 的 `se-browser-ipa` 解压到同一目录。以下命令用对应系统的 ARM64 缓存检查适配器、引擎和测试应用的导入符号，再安装插件和 SE Browser。仅更新插件时，解压 `yozora-arm64`，使用 `--install-deb --ssh-usb`。

```sh
python yozora.py /tmp/yozora-arm64 /tmp/dyld_shared_cache_arm64 --install-deb --install-browser --ssh-usb
python yozora-switch.py on
python browser.py /tmp/yozora-on
python browser.py /tmp/yozora-editing --editing
python browser.py /tmp/yozora-post --post
python browser.py /tmp/yozora-stores --stores
python browser.py /tmp/yozora-documents --documents
python browser.py /tmp/safari-on --safari
osascript -l JavaScript browser-results.js /tmp/yozora-on
python yozora-switch.py off
python browser.py /tmp/yozora-off --system
python browser.py /tmp/safari-off --safari --system
osascript -l JavaScript browser-results.js /tmp/yozora-off --system
python ui.py --ios 9.3.4 session browser /tmp/yozora-ios9
```

`yozora-switch.py` 用 Mac 上的 Vision 定位「设置 → Yozora」，读取目标开关颜色，按需点击并复查。默认操作总开关，附加 `--jit` 操作即时编译开关。用新进程运行脚本后，`browser.py` 读取 JavaScriptCore 的执行状态。active 表示已启用且有已提交的代码内存，unavailable 表示已请求且运行解释器，off 表示已关闭。

```sh
python yozora-switch.py on --jit --tap-helper ./se-tap <sha256> --ssh-control <socket>
python browser.py /tmp/se-jit-on --page --report --jit active
python yozora-switch.py off --jit --tap-helper ./se-tap <sha256> --ssh-control <socket>
python browser.py /tmp/se-jit-off --page --report --jit off
```

`python browser.py /tmp/se-jit-early --page --report --jit active --early-jit` 让 SE Browser 在 `UIApplicationMain` 之前初始化同一份插件引擎，用于比较原版的启动时机。先在设置中开启 JIT。检查解释器回退时使用 `--jit unavailable`。运行 `device.py logs` 可查看宿主权限和 iOS 9 代码池申请失败的 errno，值 0 表示 JavaScriptCore 选择了解释器且未记录分配错误。

`python browser.py /tmp/se-jit-probe --native --report --jit-probe` 在独立的 UIKit 进程中申请并释放一页 `MAP_JIT` 内存。成功时报告 `jit-reserved`，失败时报告 `jit-errno-<错误码>`。实际脚本执行模式由上面的页面检查确认。

已经在设置中保存过开关时，可通过 USB SSH 检查新启动的宿主读取偏好的行为。脚本核对 USB 和 SSH 指向同一台手机，写入前比对原文件并在替换后回读。总开关加 `--notify` 时，脚本通过 USB 发送设置面板使用的变更通知。关闭时观察当前页面恢复，开启后在同一进程中加载下一页检查接管。

```sh
python yozora-switch.py off --ssh-usb
python browser.py /tmp/se-page-off --page --system --report
python yozora-switch.py on --ssh-usb
python browser.py /tmp/se-page-on --page --report
python yozora-switch.py off --ssh-control <socket> --notify
python yozora-switch.py on --ssh-control <socket> --notify
```

开启插件使用 `browser.py`。关闭开关或卸载后加上 `--system`，每次指定一个新目录。程序重启测试应用，检查 640 × 1136 像素截图和上下黑边，按页面保存交互结果。初代 SE 的窗口应占满 320 × 568 点。

`--safari` 运行两次 SFSafariViewController。每次先识别 localhost、Return to app 和脚本结果。第一轮点击完成，检查 Safari closed 和 Load OK。第二轮点击回跳链接，由宿主检查本轮 state、Cookie 和加载回调，页面显示 Safari return OK 和 Load OK。

`browser-results.js` 使用 macOS Vision 在本机读取这些截图。它会检查两种容器的脚本、交互、文件、登录回跳、消息来源、存储与 HTTPS 标签。缺项时返回失败并列出需复查的截图和预期文字。回跳点击由开启组执行。

以下检查通过 USB 开发服务直接启动 SE Browser，由应用执行操作。默认使用 Mac 截图识别。USB 全黑帧表示此次画面采集失败。实屏正常时可以用应用报告核对前台状态与页面结果。

```sh
python browser.py /tmp/se-window --native --report
python browser.py /tmp/se-page --page --report
python browser.py /tmp/se-edit --editing --report
python browser.py /tmp/se-login --login --report
python browser.py /tmp/se-safari --safari --report
python browser.py /tmp/se-https --https --report --ssh-usb
```

报告模式可加 `--tap-helper ./se-tap <sha256> --ssh-control <socket>`。SE Browser 启动时若系统提示「储存空间几乎已满」，程序核对本轮进程、标题、说明和两个按钮的位置后点按「完成」，继续等待同一轮报告。

`--native` 只显示 UIKit 窗口。`--page` 分别核对 WK 和 UI 的容器、脚本运算及 BigInt 结果，关闭插件后加 `--system`。这两项使用 `--report`。编辑、POST、存储、文档及前台卸载也支持 `--report`。每次选一项，首次失败即停止。

报告模式检查背光和显示控制器供电。SE Browser 在窗口激活后核对 320 × 568 点的视图大小，经 USB 文件共享回传本次运行编号、进程号、前台状态、步骤和结果。Mac 核对运行编号、进程和预期步骤，保存 plist。启动超过 20 秒才激活的窗口结束本次检查。

- `--login --report` 在同一进程中先核对 WK 主框架和沙盒 iframe 消息，再让 WK 和 UI 依次完成回环登录。页面的轻点处理方法把点击交给 WebCore，应用收到本轮 scheme 和 state 后确认回跳。
- `--safari --report` 打开 Safari 登录页。页面在渲染时将脚本引擎结果回传到本轮地址，回环服务核对 HttpOnly Cookie。宿主核对初始加载回调，关闭面板后保存报告。系统组加 `--system`。完成按钮和回跳链接的点击使用上方 `--safari` 交互流程。
- 重装插件后，关闭正在使用的 Safari 面板，首次检查使用 `--safari --report --restart-service`。该选项结束上次驻留的 SafariViewService，系统在打开面板时重新加载服务。开关和卸载检查直接复用现有服务。
- `--https --report --ssh-usb` 依次检查 WK 和 UI 的 HTTPS。每个视图先加载 example.org，核对页面来源、标题和 BigInt，再通过 USB 回环端口 18736 访问临时自签证书。Mac 使用支持 `req -addext` 的 OpenSSL，临时文件在服务启动前清理。每个视图须上报 TLS 错误，且对应连接返回 unknown CA 警报或在发送应用数据前关闭。两次检查通过后保存报告。

- `--editing` 在 WK 和 UI 表单调用页面长按处理方法，用系统菜单动作复制示例词并粘贴到用户名和密码框，结束后还原剪贴板。截图应显示 Edit menus OK 和 Both fields OK。
- `--post` 分别在 WK 和 UI 中提交二进制正文，检查请求策略、导航回调与跳转结果。
- `--stores` 在四个 WK 页面间检查数据读写和清理。截图应显示 Stores isolated。
- `--documents` 在 WK 和 UI 中分别用相同基址加载不同编码的 HTML 和纯文本，检查原始字节、文档类型、刷新、后退、前进和历史分支。两张截图应显示 Documents OK。

### 前台卸载恢复

完成开启组和开关检查后，确认 Yozora 已开启。以下命令会卸载插件，保留同一个 SE Browser 进程检查 WK 和 UI。使用配对设备的 USB SSH 或下方包管理命令中的连接选项。

```sh
python browser.py /tmp/yozora-removal --uninstall --ssh-usb
```

一次检查开关与卸载时，先开启 Yozora，再用 `python browser.py /tmp/yozora-cycle --uninstall --cycle --report --ssh-usb`。保留原来的 WK 和 UI 视图，依次检查开启、关闭后自动恢复、重新开启后加载第二份文档、卸载后自动恢复。每个阶段都核对脚本结果、引擎视图和进程号。电脑写入偏好后，测试应用发出设置面板使用的通知。重新接管通过后才开始卸载。四份报告依次为 before、disabled、enabled 和 after。

应用上半屏为 WK，下半屏为 UI。启动后用 `before.png` 检查两个加载回调显示 Yozora，页面脚本显示 modern。通过后运行卸载命令，核对包状态与文件，再用 `after.png` 检查同一进程内两个回调显示 System，页面脚本显示 legacy。随后用 `--system` 检查新启动的宿主。

### 页面结果

核对 WK 和 UI 的交互截图。引擎开启时应显示 `Yozora · loaded`、`BigInt available` 和 Tapped。系统对照组显示 `System · loaded`、`Legacy JS` 和 Tapped。HTML、Data 加载本地内容，File 显示 Browser.txt 的正文。bridge.png 记录主页面和沙盒 iframe 的原生消息来源，after-bridge.png 记录移除处理器后的引擎。

Private 页创建临时容器。stores.png 展示普通页、两个私密容器及复用第一个私密容器的 Peer A。各行依次为 Cookie、localStorage、sessionStorage、IndexedDB。Peer A 应读到 Private A 的 Cookie、localStorage 和数据库记录，sessionStorage 初始为空。`shared` 表示出现意外共享，`quota` 表示存储配额受限，`absent` 或 `missing` 表示回读时缺少测试值。HTTP failed 表示回环重定向或 HttpOnly 检查失败。

`JS OK` 表示宿主能读到网页脚本创建的变量。WK 还检查数组、数字、布尔值、空值、主线程回调和脚本异常，UI 检查同步返回的字符串。

在 WK 和 UI 页分别选择 Second，检查旁边出现相同文本。选择测试应用创建的 Browser.txt，点击完成后检查 File OK。点 Open popup 再点 Return，检查子窗口关闭、原按钮显示 Popup OK。页面同时检查消息来源窗口和来源域。

登录用例在手机本机运行，每轮使用独立地址。对照 wk-login、ui-login 和相应的 return 截图，检查 Policy OK、Cookie OK 和 App return OK。WK 检查请求取消、响应取消和正常放行。正常加载的回调顺序为 start → 302 → commit → finish，四次回调应使用同一个 WKNavigation 对象。UI 检查导航许可、start → finish 和最终的 request.URL。

开启组的 wk-post、ui-post 截图检查 POST OK、Policy OK 和 BigInt。回环服务核对请求头与二进制正文，统计提交次数，并检查 302 后的 GET 请求和 Cookie。

## 系统 Safari

使用 `--history` 在同一 Safari 进程中从首页点击进入第二页，连续两轮点工具栏的后退和前进。程序检查两页各请求一次，后退后点击首页检查保留的访问标记，前进后点击第二页检查响应，将回调顺序和请求总数写入 `events.json`。

在竖屏 SE 上选择英文键盘，保持 Safari 顶部地址栏可见。程序每轮随机选择 USB 回环端口，在地址栏输入本轮地址，核对文档、脚本与图片请求的默认 UA、BigInt 和网页点击回调。系统范围插件使用默认参数。切回系统引擎后加 `--system`。结果保存在 `events.json`。

```sh
python safari.py /tmp/mobile-safari --restart --cycle --tap-helper ./se-tap <sha256> --ssh-control <socket>
```

开启 Yozora 后加 `--cycle`，程序在同一标签页关闭接管，收到系统引擎的加载回调后恢复开关，再点地址栏刷新。成功时依次记录 `load-modern`、`tap-modern`、`load-legacy`、`load-modern` 和 `tap-modern`。

## Alook

检查冷启动时，在 Alook 设置中开启恢复上次浏览页面，保留一个能自动播放的 YouTube 视频标签页。运行以下命令，程序重启 Alook，等待 Yozora 提交恢复的网页，并记录同一播放器连续 30 秒的进度。测试由 Alook 自行恢复地址。

```sh
python alook.py /tmp/alook-restored --restart --restore-video
```

在初代 SE 竖屏上开启 Yozora，使用 Alook 默认移动模式和英文键盘。选择一条能自动播放、时长超过 30 秒的公开视频，将链接中 `v=` 后的 11 位视频 ID 传给以下命令。

```sh
python alook.py /tmp/alook-video --restart --youtube "$VIDEO_ID" --tap-helper ./se-tap "$SHA256" --ssh-control "$SOCKET"
```

脚本重启 Alook，为本次进程开启 `SE_MEDIA_TRACE`，从 USB 回环页跳转到 YouTube。网页提交后，程序按进程和播放器编号检查连续播放时间。播放进度连续增长至少 30 秒后，`playback.json` 保存以秒为单位的采样序列。暂停、缓冲或进度跳变时重新计时。

使用独立点击程序时，在 Alook 首页运行 `python alook.py /tmp/alook-check --tap-helper ./se-tap <sha256> --ssh-control <socket>`。程序通过 USB 输入地址、识别蓝色按钮并点击，记录网页的两次脚本回调。开启接管时，使用 Alook 默认移动模式，程序比对文档、图片请求和 `navigator.userAgent` 的 Safari 18 标识。

使用 `--history` 时，程序在地址栏依次打开两个不同端口的回环页面，点击按钮将两页分别滚动到 637 和 1521 CSS 像素。连续两轮右滑后退、左滑前进，逐帧检查短滑回弹和页面过渡。每次切换后检查文档请求次数、脚本标记和滚动位置，将回调写入 `events.json`。纵向滑动时采集五行小字的边缘对比度，结果写入 `contrast.json`。

`--history-depth` 指定同一标签页连续打开的文档数，范围 2 至 7。各页从地址栏依次打开，每页滚动位置增加 884 CSS 像素。深度 5 对应 4 个挂起页和当前页。测试连续往返两轮，报告重新请求的页码和方向。

在 Alook 17.7 竖屏、仅打开一个测试窗口时，可加 `--tabs`。每次滑动前，程序新建窗口、切回原页面并关闭新窗口，再检查原页面的滑动动画和导航回调。

加入 `--navigate --menu-refresh` 时，按钮进入第二个文档，再从 Alook 菜单刷新当前页。`events.json` 保存加载与导航回调，`refresh.json` 保存刷新后发往当前文档的请求数量和回调。

使用 `--redirect` 从地址栏发起 HTTP 302 跳转。每轮使用独立的目标路径，`events.json` 中的 `redirectRequests` 和 `destinationRequests` 分别记录入口和目标文档的请求数。加入 `--menu-refresh` 后，刷新检查要求再次请求目标文档并收到加载回调。

使用 `--lan en0 18735` 在 Mac 指定网卡和端口运行相同的 HTTP 页面。将 Mac 和 iPhone 接入同一私有局域网，保持 USB 连接。程序从所选手机读取 Wi-Fi 地址，仅响应来自该地址的页面请求。双机并行时分配不同端口，例如 18735 和 18739。结果中的 `transport` 为 `lan`。

使用 `--https-redirect --restart` 单次检查从回环入口跳转到 `https://example.org/` 的过程。脚本按 Alook 进程号核对跳转放行、响应、文档提交和完成事件，并识别页面标题与正文。加入 `--menu-refresh` 后还会检查菜单刷新事件和刷新后的画面。结果写入 `https.json`。

使用 `--reject-certificate --restart` 从同一入口跳转到 USB 回环 HTTPS 服务。程序使用临时自签名证书，核对 Alook 放行跳转、TLS 连接结束和页面加载失败的结果，写入 `tls.json`。

初代 SE 上使用 Alook 17.7、竖屏和英文键盘。从 Alook 首页开始，程序通过 USB 上的 OpenSSH 转发回环端口 18735，输入测试页地址，核对页面加载与按钮点击回调，分别保存 load.png 和 tap.png。已有 USB 连接可指定 `--ssh-control <socket>`。

```sh
python alook.py /tmp/alook-on
python alook.py /tmp/alook-swipes --restart --history --tap-helper ./se-tap <sha256> --ssh-control <socket>
python alook.py /tmp/alook-depth --restart --history --history-depth 5 --tap-helper ./se-tap <sha256> --ssh-control <socket>
python alook.py /tmp/alook-tabs --restart --history --tabs --tap-helper ./se-tap <sha256> --ssh-control <socket>
python alook.py /tmp/alook-history --navigate --menu-refresh --tap-helper ./se-tap <sha256> --ssh-control <socket>
python alook.py /tmp/alook-redirect --restart --redirect --menu-refresh --tap-helper ./se-tap <sha256> --ssh-control <socket>
python alook.py /tmp/alook-jit --jit-fallback --restart --redirect --menu-refresh --tap-helper ./se-tap <sha256> --ssh-control <socket>
python alook.py /tmp/alook-https --restart --https-redirect --menu-refresh --tap-helper ./se-tap <sha256> --ssh-control <socket>
python alook.py /tmp/alook-tls --restart --reject-certificate --tap-helper ./se-tap <sha256> --ssh-control <socket>
python alook.py /tmp/alook-compare --compare --redirect --menu-refresh --tap-helper ./se-tap <sha256> --ssh-control <socket>
python alook.py /tmp/alook-lan --lan en0 18735 --compare --redirect --menu-refresh --tap-helper ./se-tap <sha256> --ssh-control <socket>
python alook.py /tmp/alook-navigation --scheme url
python alook.py /tmp/alook-off --system --reload --restart
```

`--compare` 会记录总开关原值，关闭接管并通知 Alook，优先沿用现有进程，把系统 WebKit 的结果写入 `system/`。随后通过 USB 发送开关通知，在同一进程重复地址栏操作，把 Yozora 的结果写入指定目录。每组操作共用一个截图连接，每次触控前核对画面与进程号，结束时恢复总开关。安装新版后加 `--restart` 可在第一组开始前重启 Alook。去掉 `--redirect --menu-refresh` 可单独对照加载和点按。

`--jit-fallback` 用于检查缺少动态签名权限的 Alook。开启接管后运行，工具临时打开 JIT、重启 Alook，将同一进程的权限日志与新引擎网页回调配对，写入 `jit.json`，最后恢复 JIT 设置。Alook 17.7 在 iOS 9.3.4 和 10.0.2 上运行 Yozora 0.1.1 时使用 JavaScriptCore 解释器。

若 USB 中断，重新连接原设备，使用同一结果目录执行 `python alook.py /tmp/alook-compare --restore-switch --ssh-control <socket>`。程序按设备匹配总开关或 JIT 记录，在恢复原值并发送通知后删除记录。

`--scheme url` 由 SE Browser 调用 Alook 的注册入口，传入完整的回环 URL。`--scheme host` 传入主机、端口和路径。附加 `--tap-helper ./se-tap <sha256> --ssh-control <socket>` 时，程序核对本轮请求、进程、弹窗标题与两个按钮的位置，点击「打开」后等待 20 秒。手动点击时等待两分钟。提示框仍在时，用新目录和 `--scheme resume` 恢复当前请求的回环页面。

服务端只接收本轮地址。第一页脚本在渲染后请求本轮回环资源，再导航到第二页。两页的脚本结果和 Alook 运行状态均符合预期时写入 navigation.txt。按钮点击由地址栏交互流程检查。

开启组应返回 load-modern 和 tap-modern。关闭开关或卸载后使用 `--system`，预期 load-legacy 和 tap-legacy。默认从地址栏输入主机和端口，检查浏览器自动补齐根路径。`--reload` 优先使用自动恢复的前台测试标签，缺少本轮回调时再输入地址。安装或卸载后用 `--restart` 重启 Alook。每轮回调使用独立路径。结束时程序撤销端口转发。

地址栏流程可加 `--menu-refresh` 和 `--tap-helper`。网页加载和点击通过后，程序在同一回环服务上打开 Alook 菜单、识别「刷新」，将新增文档请求数量和脚本回调写入 `refresh.json`。

## 包管理与诊断

手机安装 OpenSSH、MobileSubstrate 和 PreferenceLoader 后，可用 Mac 自带的 OpenSSH 直连配对设备。首次连接按设备记录主机密钥。交互终端可在 SSH 提示时输入设备密码，也可以在本机 SSH 配置中为 `legacy-se-usb` 指定身份。

```sh
python device.py stage-deb yozora.deb <sha256>
python device.py install-deb yozora.deb <sha256> --ssh-usb
python device.py logs --seconds 30
python device.py uninstall-deb --ssh-usb
python device.py crash-reports retro /tmp/retro-crashes
python device.py fetch-arm64-cache /tmp/dyld_shared_cache_arm64
python audit_system_imports.py /tmp/dyld_shared_cache_arm64 <Mach-O>
```

安装命令自动传输文件，核对手机上的 SHA-256、包标识、依赖和 dpkg 状态，并在安装结束时移除本次上传的副本。用 `stage-deb` 可将安装包留在设备上供手动安装。已有连接可将 `--ssh-usb` 换为 `--ssh-control <socket>` 或 `--ssh-host <alias>`。安装和卸载均用临时 USB 标记核对目标设备，并核对适配器、过滤清单、设置入口和引擎文件。单独卸载用 `device.py uninstall-deb`，同时检查前台页面恢复用 `browser.py --uninstall`。完成后重新启动宿主和 SafariViewService，再运行页面检查。

在 iOS 9.3.4 上，挂载开发者镜像后如果设置和测试应用都返回 `FBSOpenApplicationErrorDomain 3`，通过设备 SSH 执行 `launchctl stop com.apple.instruments.deviceservice`。再次运行 `python device.py launch browser` 会启动新的 Instruments 服务。
