# Yozora · iOS 9 / 10 ARM64

本组件采用 [sqmrak/yozora](https://github.com/sqmrak/yozora/tree/bfb3aacdfb6fdc6f2bdb66870955779846451308) v2.6.0-stable 的 WebKit 2.54.3 移植、页面输入和 Core Animation 场景视图。上游和本目录适配代码按 [GPLv3](LICENSE) 提供。字体、证书包及第三方库沿用各自许可。

## 引擎构建

在 Actions 选择 **Yozora ARM64 → Run workflow → main**。构建使用上游的 cctools、iPhoneOS 16.5 SDK 和 LLVM 23，生成面向 iOS 9.0 的 ARM64 动态库。上游清单提供 WebKit、ICU、C++ 运行库和其他依赖的版本及校验值。

- [engine.sh](engine.sh) 先编译页面视图，再调用上游的依赖和 WebCore 脚本，按上游 CMake 导出的链接顺序生成动态库。
- [prepare.py](prepare.py) 在临时检出目录选择 ARM64 库目标，用 UIKit 颜色和中文分享按钮替换独立浏览器的主题与翻译入口。
- [EngineView.m](EngineView.m) 管理每页的引擎实例、绘制、触控、键盘与前后台切换。站点数据目录位于宿主应用容器的 Application Support 内。

缓存键来自 [upstream.lock](upstream.lock) 和架构调整脚本。完整命中时仅编译视图并重新链接。依赖构建成功后若 WebCore 失败，下次可从依赖继续。

## 同步上游

1. 核对上游发行标签对应的提交、许可、`core/source.json`、`core/deps.json` 和 `core/core/yozora_core.h`，更新锁文件里的完整提交号和版本。
2. 复核 `prepare.py` 中每项调整。上游已提供相应参数时改用上游参数。脚本对每个替换点检查唯一性。
3. 在 main 触发一次构建，记录运行编号、动态库和安装包的 SHA-256。用设备自动化检查两个系统的导入符号、导航、页面交互、登录和开关恢复。
