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

应用启动、屏幕读取和系统符号读取使用 Apple 开发者服务。用 libimobiledevice 的 `ideviceimagemounter mount <image.dmg> <image.dmg.signature>` 挂载对应 iOS 版本的签名开发者镜像。

## Retro 安装与启动

在 iOS 9.3.4 上挂载对应的签名开发者镜像。从 Retro 构建取得 IPA 和 SHA-256，在本目录运行以下命令。它按系统版本选择手机，核对安装版本、启动进程并往返读写一份共享文件。

```sh
python retro.py <Retro.ipa> <sha256> --screenshot /tmp/retro-ios9.png
```

## USB 界面操作

在 iOS 9.3.4 上检查 Retro 时，选择 `9.0` 构建目标，并使用 `iOS9-UI-tests` 归档。安装后在会话中输入 `tap x y`、`drag x y x y` 或 `done`。

```sh
python ui.py --ios 9.3.4 install <LegacySE-Runner.ipa> <sha256>
python ui.py --ios 9.3.4 session retro /tmp/retro-ios9-interactions
python ui.py uninstall
```

`session` 支持 retro、browser、safari、alook、settings、filza 和 zebra。坐标以窗口左上角为原点，范围为 0 到 1。每次操作后保存一张截图，`check` 重新截图，`done` 退出。iOS 10 使用目标 10.0 和对应的运行器。

## Yozora 测试应用

解压本次构建的 `yozora-arm64` 归档到独立目录。用对应系统的 ARM64 缓存检查适配器、引擎和测试应用的导入符号。`--install-browser` 会在检查通过后安装 SE Browser，插件由下方的包管理命令安装。

```sh
python yozora.py /tmp/yozora-arm64 /tmp/dyld_shared_cache_arm64 --install-browser
python ui.py --ios 9.3.4 session browser /tmp/yozora-ios9
```

分别记录开关关闭、开启和卸载重启后的页面标题、脚本结果和输入响应。WK 与 UI 页显示 `Yozora · loaded`、`BigInt available` 且按钮可点击时，记录该容器完成新引擎渲染。Private 页预期显示系统容器。

在 WK 和 UI 页分别选择 Second，检查旁边出现相同文本。选择测试应用创建的 Browser.txt，点击完成后检查 File OK。点 Open popup 再点 Return，检查子窗口关闭、原按钮显示 Popup OK。页面同时检查消息来源窗口和来源域。

## 包管理与诊断

```sh
python device.py stage-deb yozora.deb <sha256>
python device.py install-deb yozora.deb <sha256> --ssh-host <alias>
python device.py uninstall-deb --ssh-host <alias>
python device.py crash-reports retro /tmp/retro-crashes
python device.py fetch-arm64-cache /tmp/dyld_shared_cache_arm64
python audit_system_imports.py /tmp/dyld_shared_cache_arm64 <Mach-O>
```

安装和卸载读取本机 SSH 别名，用 USB 标记核对同一台设备，并检查包标识和 dpkg 状态。系统导入检查读取独立的 Mach-O 和对应版本的 ARM64 缓存。
