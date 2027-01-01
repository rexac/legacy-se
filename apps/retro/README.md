# Retro — Objective-C / UIKit

面向 iOS 9 及以上版本的 ARM64 设备 的 Codex-WebApp 原生客户端。

## 安装与连接

从 [GitHub Releases](https://github.com/rexac/legacy-se/releases) 下载 Retro `.ipa` 和对应的 `.ipa.sha256`。核对文件摘要，再用设备支持的 ad hoc IPA 安装方式安装。`build-report.json` 记录部署目标、签名和加载格式。

首次启动默认连接 `http://127.0.0.1:8787`，即 iPhone 本机。Codex-WebApp 运行在局域网服务器时，在 Retro 登录页填入该服务器的地址和控制台密码。升级沿用已保存的地址。

## 部署后端

按照 [Codex-WebApp 上游部署指南](https://github.com/bianyh/Codex-WebApp/blob/main/README4HUMAN.md) 在服务器上安装 Web 与 runtime，设定控制台密码和工作目录。将 Web 服务绑定到指定局域网接口，并为手机所在网段开放服务端口。登录凭据通过部署终端和 Retro 的登录界面输入。

在服务器检查 `/api/healthz` 的 `runtimeConnected: true`，然后从 iPhone 打开同一服务器地址。最后在 Retro 中确认线程列表和新会话的流式回复。

## 实现范围

- 登录、Cookie 会话、线程抽屉、搜索分页、创建、重命名、归档、恢复和删除确认。
- `/mnt/HDD` 起始目录、内嵌文件夹选择以及统一的取消、使用此文件夹、创建线程按钮。
- 消息与执行过程、折叠和分页加载、消息跳转、时间、下一轮模型和执行设置。
- CommonMark/GFM、表格、原生数学公式、原生 Mermaid 图表、代码复制和源码查看。
- WebSocket 订阅、断线重连、HTTP 回读、服务器确认后清空草稿、线程间隔离草稿和附件。
- 最近消息编辑、分支、会话权限、审批横幅、问题回答、目标编辑和预算。
- Goal、Plan、Diff、Files、命令、Usage、队列、状态八个上下文分页；用量比例、文件上传、新建文件夹、队列行内编辑和排序。
- 原生 PDF（含加密 PDF）、图片、Markdown 和文本预览；相对文件链接、Markdown 图片、音视频播放和文件导出。
- 附件文件/照片选择、MIME、上传进度、201 响应处理、上传完成后启用发送，附件归入发起上传的线程草稿。
- 官方账号设备登录、默认/自定义模型、浅深色、可选随机背景及透明度和模糊设置。
- UIKit 用键盘结束位置计算输入区布局。

## 维护与发布

客户端代码位于 `ios/`。Ubuntu 24.04 使用锁定的 iOS 工具链和 SDK 交叉编译应用，缓存 Merman 静态库，生成最低系统版本为 iOS 9.0 的 ARM64 IPA。启动页资源 `LaunchScreen.storyboardc` 来自 Retro 构建 41（Actions 52323154659）。修改启动页时，同步更新编译资源和 `tools/build-ipa.py` 中的源码摘要。SocketRocket、iosMath、pulldown-cmark 和 Mermaid 渲染器的许可证随包保留。

在 GitHub 的 **Actions → IPA → Run workflow** 选择 `main` 和 `retro`，将 `release_tag` 留空，从构建归档 `retro-ipa` 取待验收包。在运行 iOS 9.3.4 的第一代 iPhone SE 上检查安装启动、登录、线程与流式回复、Markdown 与 Mermaid、键盘开合及旋转、文件共享和附件上传。验收通过后，将带注释的 `retro-v*` 标签指向构建提交。注释首行填写 `retro-run=<Actions 运行 ID> sha256=<IPA SHA-256>`。推送标签后，GitHub Actions 自动校验并发布该次构建的 IPA 和校验文件。

在 iOS 9 和 iOS 10 上，通过 Finder 或 iTunes 的文件共享将文件添加到 Retro，然后在文件面板点「上传文件」，或在消息中点「添加附件 → 选择文件」。在 iOS 11 及以上，这两个入口打开系统文件选择器。
