# 维护入口

- 从 [README](README.md) 进入组件。核对工作树、暂存区、远端 main 和正在运行的作业。将同一阶段的修复合并检查，少量提交直接推送 main。
- 在 GitHub Actions 的 [Tweaks](.github/workflows/tweaks.yml) 或 [IPA](.github/workflows/ipa.yml) 选择组件并手动触发。新增组件扩展对应的 `component` 选项和脚本分派，共用 Ubuntu 24.04。每个构建用一个作业，尽量控制在三到五步。把相关命令放在脚本里，复用依赖缓存。收齐改动后运行一次，查看最近同类运行的用时安排检查。
- [Retro](apps/retro/) 以 f0c2396 为基线，保留已发布的构建 33 和 iOS 9 适配。客户端使用独立后端。
- [设备自动化](device-automation/) 提供安装、交互和诊断。按系统版本记录通过的操作、提交、Actions 运行编号和产物 SHA-256。
- Retro 验收通过后推送带注释的 retro-v* 标签，注释首行使用 `retro-run=<Actions 运行 ID> sha256=<IPA SHA-256>`。发布作业校验同一份安装包后自动上传 Releases。
- [Yozora](tweaks/yozora/) 按 engine、tweak、tests、scripts 分目录维护，根目录保留说明、许可和上游锁文件。引擎直接使用 sqmrak/yozora 的上游源码和构建脚本。系统目标为越狱 iOS 9 和 10 ARM64。发布前检查网页接管、登录与会话隔离、开关和卸载恢复。
- 凭据交给本机凭据助手或 GitHub Actions Secrets。公开文档用具体操作和结果说明功能。清理工作流每天自动清理旧的失败、取消和清理记录，每个工作流保留最近十次运行。

## AirDrop 与中国电信 VoLTE

[AirDrop](tweaks/airdrop-fix/) 和 [VoLTE](tweaks/ctlte-ims-fix/) 的源仓库分别合并自 `2ca2e70` 和 `aca9ddf`。两个目录随普通克隆获取。使用 `git log 2ca2e70 -- src/airdrop_legacy.c` 或 `git log aca9ddf -- packaging/swap_recover.sh` 查阅合并前的历史。原 AirDrop 标签以 `airdrop-fix-` 为前缀。

1. 手动运行 [Tweaks](.github/workflows/tweaks.yml)，选择对应组件。[工具链脚本](.github/scripts/ios-kit.sh) 读取 Yozora 的工具链和 SDK 锁定值，[构建脚本](.github/scripts/ios-tweaks.sh) 编译和检查安装包。修改组件版本时同步检查打包脚本和 Debian 元数据。
2. 从 `tweaks-arm64` 取对应的 DEB 与 SHA-256。AirDrop 检查持续可见、双向传输和锁屏恢复，VoLTE 检查驻网、呼入呼出和换卡恢复。记录运行 ID、提交及包摘要。
3. 通过后在构建提交创建带注释的 `airdrop-fix-vX.Y.Z` 或 `ctlte-ims-fix-vX.Y.Z` 标签，首行写 `tweaks-run=<运行 ID> sha256=<对应 DEB 的 SHA-256>`。推送该标签后，[发布脚本](.github/scripts/release-tweak.sh) 核对工作流、提交、包名、版本和摘要，上传同一份 DEB 与校验文件。
