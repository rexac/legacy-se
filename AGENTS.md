# 维护入口

- 从 [README](README.md) 进入组件。核对工作树、暂存区、远端 main 和正在运行的作业。将同一阶段的修复合并检查，少量提交直接推送 main。
- 所有构建都在 GitHub Actions 手动触发。每个构建用一个作业，尽量控制在三到五步。把相关命令放在脚本里，复用依赖缓存。收齐改动后运行一次，查看最近同类运行的用时安排检查。
- [Retro](apps/retro/) 以 f0c2396 为基线，保留已发布的构建 33 和 iOS 9 适配。客户端使用独立后端。
- [设备自动化](device-automation/) 提供安装、交互和诊断。按系统版本记录通过的操作、提交、Actions 运行编号和产物 SHA-256。
- Retro 验收通过后推送带注释的 retro-v* 标签，注释首行使用 `retro-run=<运行编号> sha256=<IPA SHA-256>`。发布作业校验同一份安装包后自动上传 Releases。
- [Yozora](tweaks/yozora/) 按 engine、tweak、tests、scripts 分目录维护，根目录保留说明、许可和上游锁文件。引擎直接使用 sqmrak/yozora 的上游源码和构建脚本。系统目标为越狱 iOS 9 和 10 ARM64。发布前检查网页接管、登录与会话隔离、开关和卸载恢复。
- 凭据交给本机凭据助手或 GitHub Actions Secrets。公开文档用具体操作和结果说明功能。清理工作流每天自动清理旧的失败、取消和清理记录，每个工作流保留最近十次运行。
