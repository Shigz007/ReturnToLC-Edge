# ReturnToLC Edge

简体中文 · [English](README.en.md)

ReturnToLC Edge 是一个非官方的 LiveContainer tweak。在启用它的容器 App 内，它会显示一枚贴边侧键。轻点侧键会调用 LiveContainer 已有的返回入口，无需打开多任务模式或额外创建快捷指令。

这不是独立 App、IPA 或 LiveContainer 的替代品，也不会在 iOS 主屏幕或普通 App 中添加按钮。

## 在 LiveContainer 中加载

前提：设备已经能通过 LiveContainer 运行目标 App，且该 App 未关闭 TweakLoader。

1. 在 [Releases](https://github.com/Shigz007/ReturnToLC-Edge/releases) 下载 `ReturnToLC-Edge-v0.4.dylib`，存到「文件」。只想试用的话，不需要下载源码或安装 Xcode。
2. 在 LiveContainer 的 **Tweaks** 中新建并打开一个文件夹（例如 `ReturnToLC`），点 **＋ → Import Tweak**，选择 dylib。
3. 打开一个容器 App 的设置，将 **Tweak Folder** 指向这个文件夹。完全退出该 App，再从 LiveContainer 重新打开。替换旧版时先停用旧副本，避免重复加载。
4. 确认轻点可返回、原地长按不跳转、拖动跟手且松手能吸边。确认单个 App 正常后，再考虑把 dylib 放在 **Tweaks 根目录**。这只会覆盖允许加载 tweak 的容器 App，不是系统全局。

**停用：**取消目标 App 的 **Tweak Folder**，或从它实际加载的 Tweaks 文件夹移走 dylib，然后重启目标 App。不要卸载目标 App。

[LiveContainer 官方 Tweaks 指南](https://livecontainer.github.io/docs/guides/tweaks)

## 手势和样式

| 操作 | 行为 |
| --- | --- |
| 轻点 | 请求返回 LiveContainer 主界面；宿主可能弹出切换确认。 |
| 原地长按约 0.45 秒 | 尝试触发一次震动，松手不跳转。设备是否支持震动以实机为准。 |
| 移动约 4 pt 后继续拖动 | 拖动时不触发返回；松手吸到最近一侧，并按容器 App 保存位置。 |

iOS / iPadOS 26 及以上优先使用 UIKit 原生 Liquid Glass，较早版本走系统磨砂。dylib 不需要为每个容器 App 单独编译，但玻璃效果仍可能受宿主兼容模式、系统设置和背景影响。开启「减弱动态效果」时不使用自定义形变和弹簧。

## 验证状态

v0.4 是预发行版。已在 GitHub Actions 通过手势逻辑测试、iOS arm64 编译、ad hoc 签名及架构校验。**没有做实机兼容性验证。** 不保证每个 App、不同 SDK 的宿主和 LC2 / LC3 都有相同表现。

- **按下没返回：**先单独验证当前 LiveContainer 能否打开 `livecontainer://livecontainer-launch?bundle-name=ui`，并留意是否弹出切换确认。
- **按钮没出现或出现两次：**检查 App 的 TweakLoader、Tweak Folder，以及全局目录是否仍有旧副本。
- **玻璃效果太淡或没有震动：**先用有明显色块的背景测试，并检查系统的透明度与触感设置；这两项尚未实机验证。

## 从源码构建

可使用 [GitHub Actions](https://github.com/Shigz007/ReturnToLC-Edge/actions/workflows/build.yml)，或在安装了 iPhoneOS 26 及以上 SDK 的 Mac 上运行 `bash build.sh`。输出为 `out/ReturnToLC.dylib`，旁边是 `SHA256SUMS.txt`。

项目用 LiveContainer 自带的 URL Scheme 实现返回，侧键灵感来自 Andarium。相关上游讨论：[LiveContainer #1293](https://github.com/LiveContainer/LiveContainer/discussions/1293)。
