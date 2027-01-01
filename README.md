# Legacy SE

面向第一代 iPhone SE 的 iOS 9 和 iOS 10 项目。已发布的安装包和 SHA-256 见 [GitHub Releases](https://github.com/rexac/legacy-se/releases)。

- [Retro](apps/retro/) 是 Codex-WebApp 的原生 UIKit 客户端，支持 ARM64 iOS 9.0 及以上版本。参见[后端部署](apps/retro/README.md#部署后端)。
- [设备自动化](device-automation/) 通过配对 USB 操作应用、采集截图和检查系统库。
- [系统浏览器引擎](tweaks/yozora/)采用 [Yozora](https://github.com/sqmrak/yozora)，目标是让 iOS 9 和 iOS 10 的网页容器使用同一套新引擎。
- [AirDrop Legacy Fix](tweaks/airdrop-fix/) 改善 iOS 9 和 10 设备的 AirDrop 广播、发现与扫描恢复。
- [中国电信 VoLTE](tweaks/ctlte-ims-fix/) 为 iOS 9.3.4 的 N69AP 提供 IMS 配置和电信 SIM 换卡恢复。

## 手动构建

在 GitHub Actions 打开对应工作流，点 **Run workflow**，选择 `main` 和组件。构建运行在 Ubuntu 24.04，安装包和 SHA-256 随构建归档提供。

| 工作流 | 组件 |
| --- | --- |
| [Tweaks](https://github.com/rexac/legacy-se/actions/workflows/tweaks.yml) | `yozora`、`airdrop-fix`、`ctlte-ims-fix`。选 `both` 一起构建 AirDrop 和 VoLTE |
| [IPA](https://github.com/rexac/legacy-se/actions/workflows/ipa.yml) | `retro`、`se-browser`、`ui-tests-ios9`、`ui-tests-ios10` |

Yozora 的 `scope` 和 `version` 见[插件说明](tweaks/yozora/README.md#引擎构建)。构建 IPA 时将 `release_tag` 留空。按组件发布的流程见 [AGENTS.md](AGENTS.md)。
