# Yozora · iOS 9 / 10 ARM64

本组件采用 [sqmrak/yozora v2.8.0-stable](https://github.com/sqmrak/yozora/tree/bcd1974ce0a2944f466af2f1b8cd4772f3eaf800)，使用 WebKit 2.54.3 移植、页面输入和 Core Animation 场景视图。上游和本目录适配代码按 [GPLv3](LICENSE) 提供。字体、证书包及第三方库沿用各自许可。

[上游嵌入指南](https://github.com/sqmrak/yozora/blob/bcd1974ce0a2944f466af2f1b8cd4772f3eaf800/CONTRIBUTORS.md#put-the-engine-into-your-app)说明 C 接口、链接顺序、页面显示、后台处理和私密会话。升级时同步核对这份指南和头文件。站点数据存放在宿主容器。HTTP 和字节码缓存各设 64 MiB 上限，应用进入后台后由串行队列保存。

## 目录

系统范围包先识别宿主，再加载链接系统 WebKit 的 Adapter.dylib。原版 Yozora 浏览器使用自己的 JavaScriptCore 和应用内 JIT 设置。iOS 9 上，具有动态签名权限且尚未加载系统 WebKit 的应用，在两个开关都打开时会先初始化 JavaScriptCore，再加载适配库。

| 目录 | 内容 |
| --- | --- |
| [engine](engine/) | Yozora 引擎生命周期、页面呈现和输入 |
| [tweak](tweak/) | 网页容器适配、应用范围和设置开关 |
| [tests](tests/) | 使用系统 API 的独立测试应用 |
| [scripts](scripts/) | 上游同步预检、交叉编译与打包 |

## Alook 视频

Alook 冷启动时先通过本机会话页恢复标签页。[Adapter.m](tweak/Adapter.m) 在恢复出目标网址后停止系统加载，由 Yozora 通过 Alook 的导航策略打开网页。使用 [设备自动化](../../device-automation/README.md#alook) 中的 `--restore-video` 检查恢复后的播放进度。

普通 HTTP(S) 视频直链交给 Alook 原生播放器。YouTube 移动版和桌面版优先使用网站直接提供的视频流，避免 MediaSource 更新播放列表时反复重建播放器。

在 YouTube 视频开始播放后点画面左侧的「悬窗」。Alook 通过 Yozora 流代理打开视频，网页播放器暂停。原生悬窗从头播放，可拖动进度条选取位置。在 Alook 中切换标签页时保留原视频标签页，悬窗会继续播放。轻点悬窗显示控件，点左上角的关闭按钮退出。

其他使用页内悬窗的视频可在当前网页内拖动，点「返回」将画面放回网页原位。[PageMedia.m](engine/PageMedia.m) 管理视频图层，[EngineView.m](engine/EngineView.m) 将 YouTube 播放地址交给 Alook 的 VideoHandler，[MediaPlayback.patch](engine/MediaPlayback.patch) 适配上游播放器及流代理。

## 引擎构建

在 Actions 选择 **Tweaks → Run workflow → main → yozora-test**。构建使用上游的 cctools、iPhoneOS 16.5 SDK 和 LLVM 23，生成面向 iOS 9.0 的 ARM64 动态库。上游清单提供 WebKit、ICU、C++ 运行库和其他依赖的版本及校验值。

- [engine.sh](scripts/engine.sh) 先编译页面视图，再调用上游的依赖和 WebCore 脚本，按上游 CMake 导出的链接顺序生成动态库。
- [prepare.py](scripts/prepare.py) 在临时检出目录选择 ARM64 库目标，用 UIKit 颜色和中文分享按钮替换独立浏览器的主题与翻译入口。
- [EngineView.m](engine/EngineView.m) 管理每页的引擎实例、绘制、触控、键盘与前后台切换。弹窗沿用 WebCore 创建的子页面，保留 opener 关系和脚本上下文。
- [PageScript.cpp](engine/PageScript.cpp) 在 WebCore 线程访问页面脚本环境。WK 异步返回 JSON 兼容的值、空结果或错误，UI 同步返回字符串。每个 frame 在页面脚本运行前安装注册的消息接口，发送时由当前文档提供来源和主框架信息。
- [FrameMessages.m](tweak/FrameMessages.m) 用系统 WKScriptMessage 将正文、名称、宿主视图、frame 和来源传给注册的处理器。移除处理器后撤销排队的消息。每次宿主加载页面时按注册顺序同步 WKUserScript，由 WebCore 根据文档开始、结束和主框架范围执行。
- [NavigationPolicy.m](tweak/NavigationPolicy.m) 在宿主 WKWebView 发出请求前，把原生 WKNavigationAction 交给应用委托。主框架 HTTP GET 重定向和 reloadFromOrigin 通过独立的临时 WKWebView 获取原生动作。临时导航在发出网络请求前取消，应用委托接收原视图，WebCore 按委托决定处理加载。重定向沿用本次 WKNavigation。页面内导航和响应使用 WebCore 提供的请求、frame 和响应信息。停止加载或切换页面时撤销旧决定。
- [EngineView.m](engine/EngineView.m) 按次传递 GET、内存正文 POST、超时和请求头。支持 Accept、Accept-Language、Content-Type、User-Agent 和 X- 自定义字段。主文档默认采用设备首选语言，应用可在请求中指定 Accept-Language。跨源重定向移除主请求的 X- 字段。带自定义字段的请求跳过磁盘缓存，流式正文及其他请求策略由系统处理。关闭开关时只自动恢复 GET 和本地页面。
- [Adapter.m](tweak/Adapter.m) 向观察 WKWebView 的应用发送 URL、标题、加载状态、进度和前进后退状态的 KVO 通知。Login 用例核对 302 后的 URL 通知。
- 默认 User-Agent 使用上游的移动版或桌面版 Safari 18 字符串，结尾为 Safari 版本号。保留 Alook 等应用通过 `WKWebView.customUserAgent` 或请求头设置的值。Login 和 POST 用例比对首次请求、302 跳转和 `navigator.userAgent`。WK POST 用例还在同一页面清除和恢复自定义值，检查两种刷新方法与提交次数。
- WK 和 UI 的 `loadData` 直接传递应用提供的字节、MIME 类型和编码。支持 HTML、纯文本、XML、XHTML，以及 UTF-8、UTF-16、Windows-1252、GBK、GB18030、Big5 等编码。文件访问范围由系统文稿加载器处理。
- [EngineView.m](engine/EngineView.m) 在同一应用进程内共享最多 6 个历史页面名额。各标签页按自己的历史条目恢复脚本状态和滚动位置。导航时按空闲内存加一半非活跃内存估算余量，每 48 MiB 分配一个名额。进程占用接近物理内存的四分之一时，每保留一个名额还需 32 MiB 余量。容量缩减时先释放最早挂起的页面。收到内存警告后清空缓存，30 秒后恢复评估。重新加载的页面按历史条目恢复纵向位置。
- [DocumentHistory.h](engine/DocumentHistory.h) 按 Yozora 导航记录保存内存文档。WK 首次接管时保留系统页面和历史，等新文档提交后切换。刷新、后退和前进按位置恢复内容，同一基址可对应多个文档。每个视图的文档历史保留最多 96 MiB，超出容量时释放旧文档，访问已释放的记录会触发加载失败回调。
- [SafariService.m](tweak/SafariService.m) 根据远程视图控制器的宿主标识选择 Safari 页面。SafariViewService 复用 WK 请求处理、响应委托和状态通知。
- [HostNavigation.patch](engine/HostNavigation.patch) 从上游主框架取得加载、重定向、提交、完成和错误事件。[HostNavigation.inc](engine/HostNavigation.inc) 按页面和加载次序跟踪回调，在 UIKit 主队列调用宿主委托。主框架内点击的自定义链接按应用注册的 scheme 交给宿主，其他应用的链接由用户选择打开。
- [PagePicker.m](engine/PagePicker.m) 按请求编号响应单选、多选和文件选择。文件列表来自当前应用文稿目录的顶层，选中后点击完成交给网页。
- 长按文本框或再次轻点已聚焦的输入框可打开编辑菜单。上游 YZPageView 在当前 frame 内复制选区、粘贴纯文本。宿主通过 `yozora_set_clipboard_writer` 将复制结果写入系统剪贴板。密码框提供全选和粘贴。
- [embedding.py](scripts/embedding.py) 按[上游图形说明](https://github.com/sqmrak/yozora/blob/bcd1974ce0a2944f466af2f1b8cd4772f3eaf800/docs/graphics.md)选用 Skia 的 CPU 绘制路径，Core Animation 负责图层合成。上游的 Metal 绘制从 iOS 11 开始支持。
- [webkit.py](scripts/webkit.py) 校验 CookieJarDB.cpp 和应用上游 DNS 补丁后的 CurlRequest.cpp 摘要。curl 沿用已有的 Accept-Language，缺省时加入系统语言。Cookie 数据库按解析器使用的 Unix 时间检查 Cookie 过期时间。写入 `Max-Age=0` 时立即删除，读取时排除已到期的记录。

- [PrivateSession.cpp](engine/PrivateSession.cpp) 为每个临时 WKWebsiteDataStore 分配独立的 WebCore 会话、内存 Cookie 和 Cache API 存储。首次访问 IndexedDB 时为该容器创建内存数据库，容器及其页面释放后在存储队列关闭连接。[PrivateSession.patch](engine/PrivateSession.patch) 让页面、弹窗和重定向使用同一会话。私密请求跳过 HTTP 磁盘缓存，私密会话存续期间暂停进程的字节码缓存。下载交接仅支持普通页面。

缓存键来自 [upstream.lock](upstream.lock) 和架构调整脚本。构建按运行库与 ICU、完整依赖、引擎静态库逐阶段复用缓存。v2.8.0-stable 与上一锁定提交 `28be625b` 的引擎、依赖清单和构建输入一致，工作流可读取上一版缓存。[engine.sh](scripts/engine.sh) 按 Ninja 目标重建整份 YozoraCore 静态库、字体匹配和 Cookie 数据库对象，确保各文件使用同一份输入状态结构。完整命中时直接编译视图和适配器，重新链接引擎并打包。

## 当前测试范围

`yozora-arm64` 归档含 `yozora.deb`、SHA-256 和 `LegacyEngine.symbols.gz`。SE Browser 通过 **IPA → se-browser** 独立构建，`se-browser-ipa` 归档含 `Browser.ipa` 和 SHA-256。符号表首行给出引擎摘要，后续行按地址列出链接符号和长度。分析退出记录时用同一引擎的模块内偏移查找函数。安装包依赖 MobileSubstrate 和 PreferenceLoader。

- `yozora-test` 为默认值。[Filter.plist](tweak/Filter.plist) 选中 SE Browser、Alook 和 SafariViewService。Safari 视图按发起应用筛选。
- `yozora-system` 用于两套系统的测试范围检查通过之后。[SystemFilter.plist](tweak/SystemFilter.plist) 选中 UIKit 和 SafariViewService。适配器在应用主进程和 SafariViewService 内接管网页，SpringBoard 走系统路径。

打开「设置 → Yozora」。两个开关默认关闭。

- **启用 Yozora** 控制应用内网页接管。开启后重新打开目标页面。关闭或卸载时，已打开的 GET 和 HTML 页面交回系统。
- **启用 JIT** 在具有 `dynamic-codesigning` 权限且支持执行生成代码的应用中启用 JavaScriptCore 即时编译。更改后重新打开应用生效。iOS 9 使用系统的 `MAP_JIT` 申请代码池。申请失败时 JavaScriptCore 选择解释器并记录错误码。内嵌页面的样式表由 WebCore 的常规匹配器处理。每个应用在首个页面加载完成时清除启动标记。启动中断后，下次打开使用解释器，重新切换 JIT 可重试。

升级插件后重新启动宿主应用以载入新版本。

SE Browser 在初代 SE 上使用 320 × 568 点的窗口，顶部 100 点显示测试选项和结果，网页区域为 320 × 468 点。

- WK 和 UI 加载同一份 HTML，观察加载回调、BigInt 脚本、点击、键盘、文件读取和弹窗回传。依次点击 HTML、Data、File，在同一容器切换字符串、UTF-8 数据和文稿。前两项在 Yozora 中以 `about:blank` 加载，iOS 9.3.4 系统 UIWebView 显示 `applewebdata://`。最后一项由系统按应用指定的文件访问范围打开 Browser.txt。
- WK 的 Bridge 检查文档开始和结束时的脚本顺序、主页面与沙盒 iframe 的脚本范围、来源、端口、frame 信息与嵌套消息正文。页面显示 BigInt 或 Legacy JS。再点 HTML 移除处理器和脚本并重新加载。
- [DocumentCheck.m](tests/DocumentCheck.m) 由设备脚本的 `--documents` 启动。用同一基址依次加载 UTF-16LE HTML 和 Windows-1252 纯文本，核对刷新、后退、前进以及后退后新建页面的行为。
- [RestoreCheck.m](tests/RestoreCheck.m) 让 WK 和 UI 两个视图同时加载带代次标记的文档。关闭开关后检查系统自动恢复第一份内容，重新开启后加载第二份文档。卸载后核对第二份内容与系统脚本结果。操作见[设备自动化](../../device-automation/#前台卸载恢复)。
- Login 页检查 WK、UI 的导航许可。WK 还会先取消一次请求和一次响应，检查回环服务器收到的请求和页面提交记录。通过后显示 Policy OK。登录地址返回 302 和临时 HttpOnly Cookie。跳转页收到 Cookie 后显示 Return to app。回跳进入测试应用的 URL 处理器，核对本轮 state 后显示 App return OK。
- 在 Login 页选择 POST。回环服务检查 X-SE-Check、Content-Type 和含零字节的二进制正文。仅收到一次提交且 302 后以 GET 携带 Cookie 返回时，页面显示 POST OK。
- Private → Stores 让普通页和两个独立私密容器访问同一回环地址，检查 302 和 HttpOnly Cookie。各页写入自己的 Cookie、localStorage、sessionStorage 和同名 IndexedDB。Peer A 复用 Private A 的数据容器，应读到同一份 Cookie、localStorage 和数据库记录，sessionStorage 初始为空。最后逐一回读并清理。
- HTTPS 发起普通 GET 请求。Safari 用 SFSafariViewController 打开本机登录页。点击完成可检查初始加载回调，点击 Return to app 可检查 Safari 服务向 SE Browser 回传的 state 和本轮 HttpOnly Cookie。

## 同步上游

1. 核对上游发行标签对应的提交、许可、`core/source.json`、`core/deps.json` 和 `core/core/yozora_core.h`，更新锁文件里的完整提交号和版本。
2. 复核 `prepare.py` 中每项调整。上游已提供相应参数时改用上游参数。脚本对每个替换点检查唯一性。
3. 在 main 触发一次构建，记录运行编号、动态库和安装包的 SHA-256。用设备自动化检查两个系统的导入符号、导航、页面交互、登录和开关恢复。

## 发布

工作流读取当前提交历史中版本最高的 `yozora-vX.Y.Z` 标签，将补丁号加一。日常构建选 `yozora-test`，包版本追加 `~test<运行编号>.<重试序号>`。测试范围通过 iOS 9 和 10 的检查后，选择 `yozora-system` 生成候选包。版本和 SHA-256 见构建摘要。

使用[设备自动化](../../device-automation/#yozora-测试应用)检查同一份包在两个系统上的表现，覆盖新增宿主应用和 Safari 视图。全部功能通过后，在该构建提交上创建与包版本对应的带注释标签 `yozora-vX.Y.Z`，注释首行填写 `yozora-run=<Actions 运行 ID> sha256=<deb 校验值>`。

[发布脚本](scripts/release.sh)核对标签、成功运行的提交、包版本和系统范围过滤清单，按校验值将原包、SHA-256 和上游源代码上传至 GitHub Releases。当前测试包使用 `0.1~test` 版本前缀。
