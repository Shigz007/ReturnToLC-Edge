# ReturnToLC Edge v0.4.1

简体中文 | [English](README.en.md)

## 用途

ReturnToLC Edge 是 LiveContainer 的非官方插件。它在加载插件的容器 App 内显示一个可拖动的 Liquid Glass 悬浮返回按钮，轻点即可请求返回 LiveContainer 主界面，无需开启多任务模式或设置快捷指令。它不是独立 App 或 IPA，不会在系统主屏幕或容器外的 App 中显示。

v0.4.1 修复了全局加载时 LiveContainer 主界面也显示侧键的问题。

## 准备工作

确认目标 App 已能从 LiveContainer 正常打开，并允许 TweakLoader 加载插件。从发行页的 Assets 下载 ReturnToLC-Edge-v0.4.1.dylib，存到「文件」。Source code 是源码，只试用的话不用下载。

[下载 v0.4.1](https://github.com/Shigz007/ReturnToLC-Edge/releases/tag/v0.4.1)

## 在 LiveContainer 中加载

1. 打开 LiveContainer 的 Tweaks，新建一个文件夹，例如 ReturnToLC。进入这个文件夹，点「＋」再选「Import Tweak」，导入刚下载的 dylib。

2. 打开一个目标容器 App 的设置，在 Tweak Folder 里选 ReturnToLC。如果装过旧版，检查全局目录和专用文件夹，只保留一份正在加载的插件。

3. 完全退出目标 App，再从 LiveContainer 打开。侧键默认出现在屏幕右边，约六成高度。只按了 Home 手势回到桌面不算退出 App。

4. 先在这一个 App 里测试。确认正常后，如果想让其他允许加载插件的容器 App 也显示侧键，可以把 dylib 放到 Tweaks 根目录。不要在根目录和专用文件夹同时放同一插件。这里的全局只指 LiveContainer 内允许加载插件的 App。

如果 Tweak Folder 是灰色，LiveContainer 的官方指南说明，共享模式下该设置只能查看；可以按官方指南切换到私有模式后配置。本插件不要求你切换不需要使用的 App。

[LiveContainer 官方 Tweaks 指南](https://livecontainer.github.io/docs/guides/tweaks)

## 侧键怎么用

- **轻点**：向 LiveContainer 发出返回主界面的请求。若出现 LiveContainer 的切换确认，按界面提示继续。

- **原地长按**：约 0.45 秒后尝试震动一次，松手不返回。是否能感到震动取决于设备和系统设置。

- **拖动**：手指移动约 4 pt 后进入拖动，不再触发返回。松手后侧键会吸到最近的一边，位置按容器 App 保存。

- **外观**：iOS 和 iPadOS 26 及以上请求 UIKit 原生 Liquid Glass，较早版本使用系统磨砂。背景、辅助功能设置和宿主兼容模式都会影响实际观感。

## 停用、更新与排查

- **停用**：只给单个 App 加载时，清除它的 Tweak Folder；如果从 Tweaks 根目录全局加载，就从根目录移出 dylib。然后完全退出并重开目标 App。无需卸载 App。

- **更新**：先把旧 dylib 从正在加载的文件夹移出，再导入新版，最后重启目标 App。

- **看不到侧键**：确认选了正确的 Tweak Folder、TweakLoader 没被关闭，并且确实重启了 App。出现两个侧键时，先检查有没有同时加载两份 dylib。

- **能点但没返回**：留意是否弹出切换确认。也可以单独测试当前 LiveContainer 能否打开 `livecontainer://livecontainer-launch?bundle-name=ui`，以区分是返回入口还是侧键的问题。

## 测试状态

v0.4.1 已在项目作者的实机环境中确认可正常运行。测试没有覆盖所有设备、系统、LiveContainer 版本和容器 App，因此仍标为预发行。GitHub Actions 已通过手势逻辑测试，并验证了 iOS arm64 构建、架构和 ad hoc 签名。发行页提供 SHA256SUMS.txt 供核对下载文件。

## 自行构建

可用 GitHub Actions，或在装有 iPhoneOS 26 或更新 SDK 的 Mac 上运行 bash build.sh。输出在 out 目录。

## 开源许可证

ReturnToLC Edge 按 [GNU Affero 通用公共许可证第 3 版（AGPL-3.0）](LICENSE) 发布。
