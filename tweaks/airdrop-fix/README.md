# AirDrop Legacy Fix

面向越狱的 iOS 9 和 iOS 10 ARM64 设备，改善第一代 iPhone SE 在附近设备的 AirDrop 列表中间歇消失的问题。安装包为 `com.airdroplegacy.fix`，依赖 MobileSubstrate，作用于 `sharingd`。

## 使用与检查

1. 从 [Releases](https://github.com/rexac/legacy-se/releases) 下载 `airdrop-fix.deb` 和同名的 `.sha256` 文件。使用设备上的软件包管理器安装，安装与卸载脚本都会重启 `sharingd`。
2. 开启 Wi-Fi 和蓝牙，解锁手机，打开 AirDrop 并选择接收范围。另一台设备打开 AirDrop，观察手机在 30 秒后及一分钟后是否仍可见。
3. 分别发送和接收一个文件，核对接收提示与文件内容。锁屏后再解锁，检查发现能否恢复。关闭 AirDrop，确认设备从列表消失。

1.5.14 保留原项目的证书兼容和对端信任处理。iOS 10 会改用 AirDrop 自签名身份，旧系统收发方检查和信任评估也沿用原项目兼容行为。

## 工作原理

- `src/airdrop_legacy.c` 在 AirDrop 启用时启动服务广播，处理旧版服务的 30 秒空闲超时和短暂连接错误。
- AWDL 扫描使用 WPAWDL 回调。启动阶段每秒重试一次，最多八次。停止回调根据 AirDrop 开关决定是否恢复扫描。关闭接收或锁屏后释放扫描资源。
- Bonjour 为 AirDrop 单独生成 `airdrop-<AirDropID>.local.` 目标名。文件通过 AWDL 点对点传输，两台设备可以连接不同的 Wi-Fi 网络。
- 证书兼容会使用 AirDrop 服务生成的自签名身份，并调整 iOS 9 和 iOS 10 旧版信任评估，以连接新旧系统。
- 在 Mac 上运行 `dns-sd -includeAWDL -B _airdrop._tcp local`，观察服务出现与消失的时间。使用 `dns-sd -includeAWDL -L <AirDropID> _airdrop._tcp local` 查看服务目标。

## 构建和维护

在 [AirDrop & VoLTE](../../.github/workflows/tweaks.yml) 工作流中选择 `main` 和 `airdrop-fix`。Ubuntu 上的 `build.sh` 编译 ARM64 动态库并签名，`tools/make_deb.py` 将动态库、注入范围和维护脚本打包。发布流程见 [维护入口](../../AGENTS.md)。

`deploy.sh` 从组件的 `dist/airdrop-fix.deb` 读取下载的包。USB 转发就绪后，可在本目录运行 `./deploy.sh <SSH端口> [主机]`。默认目标为本机回环地址，SSH 支持密钥或交互认证。

原仓库保留 14 条提交，历史标签以 `airdrop-fix-v` 开头。用 `git log 2ca2e70 -- src/airdrop_legacy.c` 从仓库根目录查看文件演进。
