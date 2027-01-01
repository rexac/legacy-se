# ctlte_ims_fix

iOS 9.3.4（13G35）iPhone SE 第一代 / iPhone8,4（N69AP）、中国电信 4G、基带 `13.00.00` 的 VoLTE 配置修复与换卡自动恢复包。

> 适用前提：设备已越狱并保留 hacktivation，已安装 MobileSubstrate；`chinasnow.ccpatch.plist` 必须保持**只注入 `CommCenter`**，不要加入 `CommCenterRootHelper`。本包不再安装任何改写 QMI profile 的 tweak；IMS 承载由 CommCenter 使用正确签名的 50.0 运营商配置原生创建。

## 根因与方案

此前的“基带每 10–15 秒恢复一次 / 无服务”来自两个独立问题：

1. `chinasnow.ccpatch.plist` 同时注入 `CommCenterRootHelper` 会触发基带 recovery 循环（已改为仅 `CommCenter`）。
2. 早期 50.0 基础 bundle 使用了原厂 24.0 的 `signatures/`，并在 `overrides_N69.plist` 中残留旧的 `signature` / `PRISignature` / `PRIRawSignature`。iOS 9 CommCenter 推送 50.0 PRI 时签名不匹配，基带反复上报 carrier bundle changed，形成 15 秒软复位循环并导致无网络。

新方案使用 **iOS 15.8.8 原版 50.0 运营商 bundle 的官方签名与 PRI**，只保留 iOS 9 识别 50.0 版本所需的 `Info.plist`/`version.plist`，并写入最终 carrier/override 配置；不再携带 24.0 的旧签名字段。正确签名的配置被基带接受后，CommCenter 会自动创建 IMS profile，`pdp_ip2`、`ipsec0/ipsec1` 与 `EventRegistrationActive` 可原生建立，无需任何硬编码 profile 编号或 QMI 序列。

## 目录结构

```text
src/
  setstatusbar.c                      刷新 com.apple.carrier/StatusBarImages 缓存的小工具源码
  syncprefs.c                         同步 carrier/operator 偏好域的小工具源码
carrier/
  ChinaTelecom_USIM_cn_50.0_base.tar          带官方签名的完整 50.0 基础 bundle 归档
  ChinaTelecom_USIM_cn_24.0_stock.tar         原厂 9.3.4 24.0 bundle 归档（换卡自动恢复用）
  ChinaTelecom_USIM_cn_carrier.plist          carrier.plist（最终配置，无旧签名键）
  ChinaTelecom_USIM_cn_overrides_N69.plist    overrides_N69.plist（最终配置，无旧签名键）
  device+carrier+46011+N69AP+50.0.plist       helper 兼容的完整 merged overlay
prebuilt/
  ctlte_setstatusbar                  状态栏名称缓存刷新工具
  ctlte_syncprefs                     carrier/operator 偏好同步工具
packaging/
  postinst                            deb 安装后脚本
  swap_recover.sh                     电信 SIM 切回后的自动恢复脚本
  com.ctlte.imsfix.swapwatch.plist    launchd WatchPaths 事件触发配置
tools/
  build_deb.py                        无 dpkg-deb 依赖的 deb 构建脚本
build_deb.sh                          构建 deb 到 dist/
deploy.sh                             通过 SSH 部署 / 恢复 stock bundle 的脚本
Makefile                              构建 deb
README.md
```

### 关于 carrier/* 和 50.0 base bundle

`carrier/ChinaTelecom_USIM_cn_50.0_base.tar` 必须包含**官方 iOS 15.8.8 `signatures/`（`common.plist`、`overrides_N69.plist`，含 `overrides_N69.pri1`–`pri3`）与官方 `overrides_N69.pri`**，并且 `carrier.plist`/`overrides_N69.plist` 中不能重新加入旧的 `signature`、`PRISignature`、`PRIRawSignature` 键，否则会再次触发基带 PRI 签名不匹配和复位循环。

deb 安装时先解包 50.0 base bundle，再覆盖最终 carrier/override；`postinst` 清理 `/private/var/mobile/Library/Carrier Bundles` 和偏好链接，让 `CommCenterMobileHelper` 重新生成完整 merged overlay 与符号链接。若 helper 未在 25 秒内完成，则使用归档的完整 overlay 兜底。

## 最终生效配置

关键点都在 `IMSConfig.Signaling`：

```text
Preconditions = "Supported"
OnlyUpdatePreconditionsIfConfPresent = True
TriggerCSFBOnSDPError = False
DropRegistrationOnCSFB = False
```

- `Preconditions = "Supported"`：保证呼入正常振铃/接听。**不要改成 `None`**，否则本机会出现“主叫听到回铃音，本机不响铃/无未接来电”。
- `OnlyUpdatePreconditionsIfConfPresent = True`：解决呼出时 iOS 9 额外发送 precondition `UPDATE`、而电信 SBC 返回的 `200 OK` 不带 SDP，导致 `InvalidSdp` 并挂断的问题。
- `TriggerCSFBOnSDPError = False`、`DropRegistrationOnCSFB = False`：避免 SDP 异常触发 CSFB 并注销 IMS（本地无 2G/3G，会表现为无服务）。
- `RequireQoSBeforeRinging` 是 iOS 9 未识别的键（IMS 日志会报 `Unknown pref`），保留为 `True`。

SHA-256：

```text
bc797fea16cb082996bcfa875f7ffc7229f172721d8131493b3ad0f47233137f  carrier/ChinaTelecom_USIM_cn_carrier.plist
f3cbf70f95addc27c3e7dc68920737dd92a97b85b43ea527e04c0c9ac45ff5c3  carrier/ChinaTelecom_USIM_cn_overrides_N69.plist
b60f9718afb64928d85b3ce81851900dae03e88fb17806a26a0cccd500f32431  carrier/device+carrier+46011+N69AP+50.0.plist
b5c2add56dc5ee77670db943845f4439cb5946789c15b18c45c012eeea7f25a4  carrier/ChinaTelecom_USIM_cn_50.0_base.tar
c63d81041ea1453c7c3b0bbb3bdf435b9f57a7b7909f202debd36850218c9694  carrier/ChinaTelecom_USIM_cn_24.0_stock.tar
```

## 构建 deb

构建不依赖主机上的 `dpkg-deb`：

```sh
cd ctlte_ims_fix
./build_deb.sh
# 输出：dist/ctlte_ims_fix_1.0.8_iphoneos-arm.deb
```

设备上安装（Zebra/Filza 安装，或 SSH 执行）：

```sh
/usr/bin/dpkg -i /var/tmp/ctlte_ims_fix_1.0.8_iphoneos-arm.deb
```

deb 包 ID 为 `com.ctlte.imsfix`，版本 `1.0.8`，依赖 `mobilesubstrate` 与 `firmware (>= 9.0)`。包含：

- `/usr/share/ctlte_ims_fix/ChinaTelecom_USIM_cn.bundle`（带官方签名的 50.0 base + 最终 carrier/override）
- `/usr/share/ctlte_ims_fix/device+carrier+46011+N69AP+50.0.plist`（完整 merged overlay 兜底）
- `/usr/share/ctlte_ims_fix/ctlte_setstatusbar`、`ctlte_syncprefs`（刷新运营商名称缓存与偏好域）
- `/usr/share/ctlte_ims_fix/stock_24_bundle.tar`（原厂 24.0 bundle，供换卡自动恢复使用）
- `/Library/LaunchDaemons/com.ctlte.imsfix.swapwatch.plist`（launchd WatchPaths 事件触发，无轮询、无常驻循环）
- 安装后脚本会安装 50.0 系统 bundle、移除旧版 `ctlte_ims` tweak（若从 `<= 1.0.7` 升级）、清理 helper 缓存并让其重建 overlay/偏好链接、刷新状态栏缓存、重启 `CommCenter` 并 respring `SpringBoard`（不做整机重启）。

安装后如偶发无服务，开关一次飞行模式并等待 1–3 分钟；在基带状态已卡死时，需要一次整机重启才能完全恢复。

## 换卡自动恢复

- launchd job `com.ctlte.imsfix.swapwatch` 使用 `WatchPaths` 监听 `Carrier Bundles/Overlay` 和 `Preferences` 目录，事件驱动，无常驻进程和轮询，对续航无持续影响。
- 插入联通/移动等非电信 SIM 时脚本只更新状态记录，不做恢复；
- 切回电信 SIM（carrier 目标包含 `46011`）且检测到目标变化时，脚本自动执行轻量恢复：恢复原厂 24.0 bundle → 等 15 秒（期间不重启 CommCenter）→ 写回带官方签名的 50.0 基础 bundle → 清理缓存并让 helper 重建 merged overlay/偏好链接 → 刷新 `StatusBarImages` 缓存 → **仅在最后重启一次 CommCenter**。不重启 SpringBoard，**不会调用 dpkg**；恢复期间用锁文件防止重复触发。
- 脚本对 `/var/mobile/...` 与 `/private/var/mobile/...` 两种同义路径做归一化，避免 helper 改写符号链接路径拼写后被误判为再次换卡而重复触发恢复。

## SSH 部署脚本（备用）

`deploy.sh` 通过 SSH 操作已越狱设备，默认连接 `root@127.0.0.1:2222`。会先备份设备现有文件到 `/var/root/ctlte_ims_fix_backup/<时间戳>/`，并拒绝在 `chinasnow.ccpatch.plist` 含 `CommCenterRootHelper` 时继续。

```sh
cd ctlte_ims_fix

# 从 iOS 9.3.4 原厂 24.0 bundle 恢复干净基线（不会自动部署；需要时再执行 deploy）
./deploy.sh restore-stock /path/to/bundle_24.0_original.tar

# 部署带官方签名的 50.0 基础 bundle + 最终配置
./deploy.sh deploy
```

支持选项和环境变量：

```text
--dry-run              只打印操作，不修改设备
--no-reload            不执行 killall -9 CommCenter
SSH_TARGET=root@IP     默认 root@127.0.0.1
SSH_PORT=2222          默认 2222
SSH_PASSWORD=...       设备 root 密码；留空则使用交互式 SSH/密钥
```

说明：`deploy.sh deploy` 每次都会从 `carrier/ChinaTelecom_USIM_cn_50.0_base.tar` 重新安装带官方签名的 50.0 基础 bundle，再覆盖最终 carrier/override，因此不会依赖设备上旧的残余配置。脚本只做 `killall -9 CommCenter`，不做整机重启。

## 设备部署路径

```text
carrier/ChinaTelecom_USIM_cn_carrier.plist
  -> /System/Library/Carrier Bundles/iPhone/ChinaTelecom_USIM_cn.bundle/carrier.plist

carrier/ChinaTelecom_USIM_cn_overrides_N69.plist
  -> /System/Library/Carrier Bundles/iPhone/ChinaTelecom_USIM_cn.bundle/overrides_N69.plist

carrier/device+carrier+46011+N69AP+50.0.plist
  -> /private/var/mobile/Library/Carrier Bundles/Overlay/device+carrier+46011+N69AP+50.0.plist
```

要求：

- 系统 bundle 内文件 owner `root:wheel`，overlay 文件 owner `mobile:mobile`。
- `/private/var/mobile/Library/Carrier Bundle.bundle` 应由 `CommCenterMobileHelper` 维护为符号链接，不要手工创建同名目录。
- `com.apple.carrier.plist` / `com.apple.operator.plist` 应指向当前活跃的 overlay。
- 修改运营商配置后热重载：`killall -9 CommCenter`；如重启后偶发无服务，开关一次飞行模式并等待 1–3 分钟恢复驻网。
- 不要修改/删除 `com.apple.commcenter.device_specific_nobackup.plist` 整体；不要 `killall cfprefsd`。

## 本机号码说明

仓库不包含任何真实手机号码、ICCID、IMSI、IMEI 或设备 UDID。

在设备本地，如果 SIM 卡 EF_MSISDN 为空，可通过 CFPreferences（`_wireless` 身份）向 `/var/wireless/Library/Preferences/com.apple.commcenter.plist` 写入网络侧已识别的 MDN 字段，涉及键名：

```text
PhoneNumber
CDMANetworkPhoneNumber
CDMANetworkPhoneNumberICCID
```

这些值属于设备/SIM 本地数据，不应提交到仓库或日志。

## 交接

完整诊断记录、回退文件和日志归档位于仓库外的交接目录；本仓库只保留可复现的源码、最终配置、构建和打包脚本。
