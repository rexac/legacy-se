# ctlte_ims_fix

iOS 9.3.4（13G35）iPhone SE 第一代 / iPhone8,4（N69AP）、中国电信 4G、基带 `13.00.00` 的 VoLTE 修复源码、运营商配置和打包脚本。

> 适用前提：设备已越狱并保留 hacktivation，已安装 MobileSubstrate/Substrate 兼容运行环境；`chinasnow.ccpatch.plist` 必须保持**只注入 `CommCenter`**，不要加入 `CommCenterRootHelper`。

## 目录结构

```text
src/
  ctlte_ims.c                         CommCenter tweak 源码
  ctlte_ims.plist                     MobileSubstrate 过滤器（只注入 CommCenter）
  setstatusbar.c                      刷新 com.apple.carrier/StatusBarImages 缓存的小工具源码
  syncprefs.c                         同步 carrier/operator 偏好域的小工具源码
carrier/
  ChinaTelecom_USIM_cn_50.0_base.tar          完整 50.0 基础 bundle 归档
  ChinaTelecom_USIM_cn_24.0_stock.tar         原厂 9.3.4 24.0 bundle 归档（换卡自动恢复用）
  ChinaTelecom_USIM_cn_carrier.plist          carrier.plist
  ChinaTelecom_USIM_cn_overrides_N69.plist    overrides_N69.plist
  device+carrier+46011+N69AP+50.0.plist       overlay
prebuilt/
  ctlte_ims.dylib                     已验证的部署二进制
  ctlte_setstatusbar                  状态栏名称缓存刷新工具
  ctlte_syncprefs                     carrier/operator 偏好同步工具
packaging/
  postinst                            deb 安装后脚本
  swap_recover.sh                     电信 SIM 切回后的自动恢复脚本
  com.ctlte.imsfix.swapwatch.plist    launchd WatchPaths 事件触发配置
tools/
  build_deb.py                        无 dpkg-deb 依赖的 deb 构建脚本
build_deb.sh                          构建 deb 到 dist/
deploy.sh                             部署/恢复 stock bundle 脚本
Makefile                              使用 Xcode iPhoneOS SDK 构建 dylib
README.md
```

### 关于 carrier/* 和 base bundle

`carrier/*` **不会像 tweak 一样被“注入”**；它们是复制到设备对应路径的运营商配置文件。

从 **iOS 9.3.4 原厂 24.0 bundle** 出发部署时，只有三个 carrier plist 是不够的：最终 carrier/override 依赖 50.0 基础 bundle 的 `Info.plist`/`version.plist`、`overrides_N69.pri`、`signatures/` 和本地化资源。`deploy.sh deploy` 和 deb 的 `postinst` 都会先安装 `carrier/ChinaTelecom_USIM_cn_50.0_base.tar`（完整 50.0 基础 bundle），再覆盖 carrier/override，并清理 helper 缓存让其重建 50.0 overlay。

如果只想恢复 iOS 9.3.4 原厂 24.0 bundle（用于从干净基线验证插件），使用：

```sh
./deploy.sh restore-stock /path/to/bundle_24.0_original.tar
```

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
- `TriggerCSFBOnSDPError = False`、`DropRegistrationOnCSFB = False`：兜底，避免 SDP 异常触发 CSFB 并注销 IMS（本地无 2G/3G，会表现为无服务）。
- `RequireQoSBeforeRinging` 是 iOS 9 未识别的键（IMS 日志会报 `Unknown pref`），可保留为 `True`。

SHA-256：

```text
35c9b3f1786b735fd1b30345ad13f5c563c0952ef87fd491dff1cfd811e61c75  carrier/ChinaTelecom_USIM_cn_carrier.plist
e6e3a55ac96e9801361b08fbfb54206d6540a21d4e1c60ff948d5e853cd52c3a  carrier/ChinaTelecom_USIM_cn_overrides_N69.plist
2de5faea3555ee2bd9c0dc64340caf355ad9376af839f6b60c4a61cde8035930  carrier/device+carrier+46011+N69AP+50.0.plist
03a2271cd67f80942be95959e84252f3a2f7bed7a398d3a7b67b23a4d3cae5d3  carrier/ChinaTelecom_USIM_cn_50.0_base.tar
c63d81041ea1453c7c3b0bbb3bdf435b9f57a7b7909f202debd36850218c9694  carrier/ChinaTelecom_USIM_cn_24.0_stock.tar
```

## ctlte_ims 的作用

`src/ctlte_ims.c` 是注入 `CommCenter` 的最小 tweak，原理：

1. Hook iOS 9.3.4 CommCenter 的 `setParameters3GPP` / `setParameters3GPP2`（`slide+0x1009692f8` / `slide+0x10096a3d0`）。
2. 对 IMS APN 请求改写为 profile 1 only：外层 TLV `0x19=6`、`0x31=1`、`0x32=0xff`，并移除 `C0`、`C1` 两个内联 APN/地址 TLV。
3. 在放行改写后的 IMS `StartNetwork` 前，暂停该 QMI send，用初始 WDS client 通过 `slide+0x100638ddc` 发送 `ModifyProfile(0x28)`：
   - `01={0,1}`
   - `10="IMS"`
   - `11=3`
   - `14="ims"`
   - `1f=1`（PCO）
   - `22=1`（IMCN）
4. `ModifyProfile(0x28)` 可能返回 `0x0a INVALID_PROFILE`，但设置实际已在基带 RAM 生效；它是易失的，因此每次 IMS `StartNetwork` 前都会重复执行（约等待 1.5s）。
5. Hook `_ZN3qmi6Client5State4sendERNS0_9SendProxyE` 捕获 profile 状态并协调上述流程。

链路效果：IMS APN 使用 profile 1，PCO/IMCN 开启后网络在 Attach/默认承载期间返回真实 IPv6 P-CSCF；`pdp_ip2` 与 `ipsec0/ipsec1` 建立，完成真实 IMS/VoLTE 注册。

## 构建 dylib

需要 macOS + Xcode（含 iPhoneOS SDK）+ `clang`：

```sh
cd ctlte_ims_fix
make
```

产物在 `build/ctlte_ims.dylib`。如需要在越狱设备上额外做 ad-hoc 签名可执行：

```sh
codesign -s - -f build/ctlte_ims.dylib
```

已验证的部署二进制：

```text
prebuilt/ctlte_ims.dylib
SHA-256: c74efd30c39a4ca1c9ea00321828c75476901ccd8a4d5aa8145efbebbed67ba1
```

> `prebuilt/ctlte_ims.dylib` 是在本机 iOS 9.3.4 环境验证过的版本；重新编译后建议先在测试设备验证再替换。

## deb 安装（推荐）

构建插件 deb（不依赖主机上的 `dpkg-deb`）：

```sh
cd ctlte_ims_fix
./build_deb.sh
# 输出：dist/ctlte_ims_fix_1.0.7_iphoneos-arm.deb
```

设备上安装（Zebra/Filza 安装，或 SSH 执行）：

```sh
/usr/bin/dpkg -i /var/tmp/ctlte_ims_fix_1.0.7_iphoneos-arm.deb
```

deb 包含：
- `var/stash/_.ioxH0C/DynamicLibraries/ctlte_ims.dylib` 与 `.plist`（只注入 `CommCenter`）
- `/usr/share/ctlte_ims_fix/ChinaTelecom_USIM_cn.bundle`（完整 50.0 base + 最终 carrier/override）
- `/usr/share/ctlte_ims_fix/device+carrier+46011+N69AP+50.0.plist`（overlay fallback）
- `/usr/share/ctlte_ims_fix/ctlte_setstatusbar`（刷新状态栏运营商名称缓存）
- `/usr/share/ctlte_ims_fix/stock_24_bundle.tar`（原厂 24.0 bundle，供换卡自动恢复使用）
- `/Library/LaunchDaemons/com.ctlte.imsfix.swapwatch.plist`（launchd WatchPaths 事件触发，无轮询、无常驻循环）
- 安装后脚本会覆盖为 50.0 系统 bundle、清理 helper 缓存并重建 overlay/偏好链接、刷新状态栏缓存、重启 CommCenter 并 respring SpringBoard（不做整机重启）。

deb 的包 ID 为 `com.ctlte.imsfix`，版本 `1.0.7`，依赖 `mobilesubstrate` 与 `firmware (>= 9.0)`。安装后如无服务，开关一次飞行模式并等 1–3 分钟。

### 换卡自动恢复（1.0.7）

- launchd job `com.ctlte.imsfix.swapwatch` 使用 `WatchPaths` 监听 `Carrier Bundles/Overlay` 和 `Preferences` 目录，事件驱动，无常驻进程和轮询，因此对续航无持续影响。
- 插入联通/移动等非电信 SIM 时脚本只更新状态记录，不做恢复；
- 切回电信 SIM（carrier 目标包含 46011，含移动 46007 等其他 SIM 切回）且检测到目标变化时，脚本自动执行轻量恢复：恢复原厂 24.0 bundle → 等 15 秒（期间不重启 CommCenter）→ 写回 50.0 基础 bundle + 配置 → 清理缓存/重建 overlay/偏好链接 → 刷新 `StatusBarImages` 缓存 → **仅在最后重启一次 CommCenter**。不重启 SpringBoard（不会触发可见注销/respring），**不会调用 dpkg**；恢复期间用锁文件防止重复触发。
- 脚本对 `/var/mobile/...` 与 `/private/var/mobile/...` 两种同义路径做归一化，避免 helper 改写符号链接路径拼写后被误判为再次换卡而重复触发恢复。
- 已通过实际换卡测试：联通卡切回电信卡后无需手动操作即可恢复信号。


## SSH 部署脚本（备用）

`deploy.sh` 通过 SSH 操作已越狱设备，默认连接 `root@127.0.0.1:2222`。会先备份设备现有文件到 `/var/root/ctlte_ims_fix_backup/<时间戳>/`，并拒绝在 `chinasnow.ccpatch.plist` 含 `CommCenterRootHelper` 时继续。

```sh
cd ctlte_ims_fix

# 从 iOS 9.3.4 原厂 24.0 bundle 恢复干净基线（不会自动部署；需要时再执行 deploy）
./deploy.sh restore-stock /path/to/bundle_24.0_original.tar

# 部署完整 50.0 base bundle + 最终配置 + ctlte_ims tweak
./deploy.sh deploy
```

支持选项和环境变量：

```text
--dry-run              只打印操作，不修改设备
--no-reload            不执行 killall -9 CommCenter
SSH_TARGET=root@IP     默认 root@127.0.0.1
SSH_PORT=2222          默认 2222
SSH_PASSWORD=...       设备 root 密码；留空则使用交互式 SSH/密钥
DYLIB_PATH=...         默认 prebuilt/ctlte_ims.dylib
```

说明：`deploy.sh deploy` 每次都会从 `carrier/ChinaTelecom_USIM_cn_50.0_base.tar` 重新安装完整 50.0 基础 bundle，再覆盖最终 carrier/override，因此不会依赖设备上旧的残余配置。脚本只做 `killall -9 CommCenter`，不做整机重启。

## 设备部署路径

动态库（MobileSubstrate）：

```text
/var/stash/_.ioxH0C/DynamicLibraries/ctlte_ims.dylib
/var/stash/_.ioxH0C/DynamicLibraries/ctlte_ims.plist
```

`ctlte_ims.plist` 内容只注入 `CommCenter`：

```text
{ Filter = { Executables = ("CommCenter"); }; }
```

运营商配置：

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
