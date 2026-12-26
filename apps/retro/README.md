# Retro — Objective-C / UIKit

面向 iOS 10 arm64 的原生客户端，使用 UIKit 绘制页面，没有 WebView、HTML 页面或 JavaScript 桥接。目标是复刻现有 Codex Console 的界面和操作。**完整 1:1 效果仍未通过当前版本的 iOS 10 真机验收。**

IPA 在本机构建，不含登录密码或 API key。

首次安装使用 Codex-WebApp 的默认地址 `http://127.0.0.1:8787`。这是 iPhone 自己的回环地址；如果后端运行在另一台设备上，请在登录页填写对应的局域网地址和端口。升级保留已保存的地址。

## 部署后端

Retro 连接的是自托管的 [bianyh/Codex-WebApp](https://github.com/bianyh/Codex-WebApp)。后端与 Codex CLI 安装在同一台电脑或服务器上，Retro 通过 HTTP 和 WebSocket 连接它。已有可用的 Codex-WebApp 时，直接在 Retro 登录页填写该服务的地址即可。

### 手动部署

1. 在服务器上准备 Git、Node.js 22.13+、npm 10+ 和官方 Codex CLI。用将要运行后端的非 root 用户登录并验证 Codex CLI 可用。API 提供商和密钥配在该用户的 Codex CLI 中；Retro 登录使用的是下一步单独设置的控制台密码。
2. 获取源码，安装依赖、构建并设置控制台密码（至少 12 个字符，按提示交互输入）：

   ```sh
   git clone https://github.com/bianyh/Codex-WebApp.git
   cd Codex-WebApp
   npm install
   npm run build
   npm run start -- password set
   ```

3. 为手机开放连接。提前确认防火墙只允许可信局域网访问 TCP 8787，上级路由没有把该端口转发到公网。下面的命令在前台运行，请把工作目录替换成真实路径：

   ```sh
   CODEX_CWD=/path/to/workspace CODEX_CONSOLE_HOST=0.0.0.0 CODEX_CONSOLE_PORT=8787 npm run start
   ```

   `0.0.0.0` 会监听所有 IPv4 接口；如果只需访问某个局域网接口，也可以将它替换为服务器该接口的 IP。默认监听的 `127.0.0.1` 只允许服务器自身访问，不能填作手机访问远程后端的地址。

4. 在服务器的另一个终端运行 `curl -fsS http://127.0.0.1:8787/api/healthz`，确认返回 `runtimeConnected: true`（若只绑定局域网 IP，检查时也使用该地址）。再用 iPhone Safari 打开服务器地址，例如 `http://192.168.1.20:8787`，确认 WebUI 可达。最后在 Retro 登录页填同一地址，输入控制台密码，确认能读取线程并收到新会话的流式回复。

长期运行请查阅[上游手动部署指南](https://github.com/bianyh/Codex-WebApp/blob/main/README4HUMAN.md)：使用 systemd 的 Linux 可安装 Web 和 runtime 两个用户服务，Windows 使用上游 PowerShell 脚本。Alpine/OpenRC 不使用 systemd 命令，先按上面的前台流程验证，再根据上游运行方式配置当地的服务管理器。已有部署升级前先等会话空闲，并保留原有数据目录。

### 交给 Agent 部署

在能够操作目标服务器的 Agent 里粘贴下面的提示词，先替换工作目录和允许访问的网段。密码、令牌和 API key 不要放进提示词。

```text
请在目标服务器部署 bianyh/Codex-WebApp，供局域网内的 Retro（iPhone SE 一代）连接。
上游：https://github.com/bianyh/Codex-WebApp
工作目录：<服务器上的绝对路径>
允许访问的网段：<可信局域网 CIDR，例如 192.168.1.0/24>
端口：8787；若被占用，先报告占用者，不要停掉现有服务。

先阅读上游的 AGENTS.md、README4HUMAN.md、docs/CODEX_SETUP.md 和
docs/TECHNICAL_DESIGN.md。检查操作系统、服务管理器、Node.js/npm、
Codex CLI 登录状态、现有 Web/runtime 服务、活动会话和端口占用。
若后端已正常运行，优先复用。用非 root 账户运行服务，保留既有配置、
数据、线程和凭据。不要中断活动会话。

如果是新部署，按上游说明安装依赖、构建并运行适用的测试。
需要密码或登录时让我交互输入；不要在聊天、命令参数、日志、配置提交
或最终报告中显示密码、令牌、Cookie 或 API key。按该系统的服务管理器
配置自启；Alpine/OpenRC 不套用 systemd 指令。只允许指定局域网访问，
不要启用公网转发、UPnP 或公共隧道。

验证 /api/healthz 返回 runtimeConnected: true，并从局域网验证登录页
可达。有合适客户端和授权时再验证线程列表与 WebSocket 更新；否则注明
需要我在 Retro 中验证。最后给出 Retro 应填写的 URL、服务状态、
验证结果及停止或回退方法。
```

## 实现范围

- 登录、Cookie 会话、线程抽屉、搜索分页、创建、重命名、归档、恢复和删除确认。
- `/mnt/HDD` 起始目录、内嵌文件夹选择以及统一的取消、使用此文件夹、创建线程按钮。
- 消息与执行过程、折叠和分页加载、消息跳转、时间、下一轮模型和执行设置。
- CommonMark/GFM、表格、原生数学公式、原生 Mermaid 图表、代码复制和源码查看。
- WebSocket 订阅、断线重连、HTTP 回读、服务器确认后清空草稿、线程间隔离草稿和附件。
- 最近消息编辑、分支、会话权限、审批横幅、问题回答、目标编辑和预算。
- Goal、Plan、Diff、Files、命令、Usage、队列、状态八个上下文分页；用量比例、文件上传、新建文件夹、队列行内编辑和排序。
- 原生 PDF（含加密 PDF）、图片、Markdown 和文本预览；相对文件链接、Markdown 图片、音视频播放和文件导出。
- 附件文件/照片选择、MIME、上传进度、201 响应处理、上传期间禁止发送、上传结果返回所属线程草稿。
- 官方账号设备登录、默认/自定义模型、浅深色、可选随机背景及透明度和模糊设置。
- 输入区按 UIKit 键盘结束位置计算，避免依赖网页视窗或累积补偿。

## 验证范围与限制

`dist/build-report.json` 对应当前 IPA 的 SHA256、iOS 10 部署目标、经典 dyld 加载格式和 ad-hoc 签名。

`tools/preview-server.py` 仅监听 `127.0.0.1:18889`，所有数据在内存中；其命令端点只返回固定文字，不执行系统命令，也不代理生产服务。Mac Catalyst 预览使用相同 UIKit 源码，以逐项等待界面与数据就绪的方式验证。测试截图来自测试应用自身的 CALayer，不能替代 iOS 10 的运行时或搜狗输入法测试。

此前版本已经安装到 iPhone SE（iOS 10.0.2），用户确认登录与线程列表可用，也曾通过 QuickTime 看到键盘上方输入区。**这些证据不等于当前 IPA 已通过实机验证。**

尚待实机确认：当前 IPA 安装和运行、搜狗键盘反复开合及旋转、文件与系统选择器、逐页视觉对照。原生图表/公式排版使用不同渲染器，表格当前以原生绘制附件显示，不能声称已证明与网页逐像素一致。

## 构建与测试

需要 Xcode 工具链。原生图表的静态库由 `tools/build-native-diagrams.py` 生成；Git 仓库只保留源码、锁文件和许可证。先按 `vendor/NativeDiagrams/ios-arm64/provenance.json` 锁定的 Merman 提交准备源码，并安装 Rust 的 `aarch64-apple-ios` 目标，然后运行 `python3 tools/build-native-diagrams.py --source /path/to/pinned/merman`。桌面预览另外需要构建 `--target aarch64-apple-ios-macabi`。

```sh
python3 tools/build-ipa.py
cc -std=c11 -Wall -Wextra -Werror -I ios/LegacyCodex tests/layout.c -o /tmp/native-layout-test
/tmp/native-layout-test
python3 tools/build-mac-preview.py
```

使用本机 Apple SDK、Clang、ld、ibtool 与 codesign 直接构建，不调用 xcodebuild。输出 `dist/Retro-0.1.0-ios10-arm64-adhoc.ipa`，ad-hoc 签名，无 Apple 描述文件；仅用于用户现有越狱设备安装方式。

SocketRocket、iosMath、pulldown-cmark 和原生 Mermaid 渲染器的许可证随包保留。Mac 专用 `LCPreviewAudit.m` 不打入 iOS 包。可选随机背景默认关闭。
