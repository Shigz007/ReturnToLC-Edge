# ReturnToLC Edge

简体中文 | [English](README.en.md)

在 LiveContainer 里运行 App 时，轻点屏幕边缘的悬浮侧键，即可返回 LiveContainer 主界面。不用开多任务，也不用折腾快捷指令。

> 这是由 LiveContainer 加载的非官方 `.dylib` 插件，不是独立 App 或 IPA，不会出现在系统桌面、LiveContainer 主界面或未加载它的 App 里。

## 0.6.0 预览版

* **自定义侧键**：双击打开设置，可调整按钮大小、活跃透明度、静止透明度和自动淡出等待时间。设置按 App 独立保存。
* **闲置自动淡出**：取代原来的闲置收起，无操作时降低透明度，触摸屏幕后恢复。静止透明度设为 0% 时，侧键不可见，但仍可在原位置点击或拖动。
* **截屏时隐藏侧键（实验性）**：默认开启，可在设置中关闭。

<p align="center">
  <img src="docs/screenshots/portrait.png" width="260" alt="竖屏设置">
</p>
<p align="center">
  <img src="docs/screenshots/landscape.png" width="600" alt="横屏设置">
</p>

> 截图中未显示侧键是因为开启了截屏隐藏功能，实际使用时侧键位于屏幕右侧。

## 下载与加载

先确认目标 App 能在 LiveContainer 正常打开，且没有禁用 `TweakLoader`。

前往 [GitHub Releases](https://github.com/Shigz007/ReturnToLC-Edge/releases)，在对应版本的 **Assets** 里下载 `.dylib` 并存到「文件」（只用插件的话不用下 `Source code`）。

1. 打开 LiveContainer 的 **Tweaks**，点 **「＋」→「New Folder」**，新建一个文件夹（例如 `ReturnToLC`）。
2. 进入这个文件夹，点 **「＋」→「Import Tweak」**，导入下载的 `.dylib`。
3. 打开目标 App 的设置，在 **Tweak Folder** 里选中刚才建的文件夹。
4. 在系统 App 切换器里完全退出目标 App，再从 LiveContainer 打开。首次加载时，侧键默认停靠在屏幕右边约六成高度的位置。

> **单 App 与全局加载**：建议先给一个 App 测试。确认正常后，如果想让所有支持插件的容器 App 都显示侧键，可以把 `.dylib` 移到 `Tweaks` 根目录。**注意：不要在根目录和专用文件夹里同时保留两份。**
>
> **如果 `Tweak Folder` 是灰色的**：先确认你在管理主 LiveContainer。共享 App（Shared App）的这一项只读，可按 [LiveContainer 官方 Tweaks 指南](https://livecontainer.github.io/docs/guides/tweaks) 暂时切为私有 App，配置好后再切回。

## 侧键怎么用

* **轻点**：请求返回 LiveContainer 主界面（约 0.32 秒后触发，以区分双击）。若弹出切换确认，按提示继续即可。
* **双击**：打开设置面板，调整时可实时预览，设置自动保存。确认恢复默认设置后，会同时重置当前 App 的位置和外观。
* **长按并拖动**：原地按住约 0.35 秒，震一下后继续按着拖。松手时按位置和速度选边停靠，位置按 App 独立保存。
* **只长按、不拖动**：松手不会返回；还没到长按时间就明显滑动，既不会移动侧键也不会触发返回。
* **玻璃外观**：iOS / iPadOS 26 及以上请求 UIKit 原生 Liquid Glass，较早版本使用系统磨砂。如果目标 App 需要开启「强制 SDK」才能正常运行，保留该设置即可。

### 侧键设置

| 设置 | 范围 | 默认值 |
| --- | --- | --- |
| 按钮大小 | 65%–165% | 100% |
| 活跃透明度 | 10%–100% | 100% |
| 静止透明度 | 0%–100% | 32% |
| 自动淡出等待时间 | 0.5–30 秒 | 3 秒 |

启用系统「旁白」「切换控制」「降低透明度」或「增强对比度」时，侧键不会自动淡出。

「截屏时隐藏悬浮按钮」使用非官方的 iOS 安全渲染机制，不保证在所有系统版本和 App 中有效。如果截图或 Liquid Glass 显示异常，请关闭该选项。录屏效果尚未验证，请勿将此功能用于隐私保护。

## 为什么选择 ReturnToLC Edge ？
与 [LCFloatingMenu](https://github.com/dompling/LC-SS-widget-export/tree/lcss-original/LCFloatingMenu) 不同，ReturnToLC Edge 直接在目标 App 的现有窗口中显示侧键，而非创建独立的 `UIWindow`。这种实现方式可以减少对原有窗口层级、状态栏及横竖屏切换的干扰，避免部分 App 在横屏全屏播放时出现系统状态栏残留的问题。

## 更新、停用与排查

* **更新**：移出正在加载的旧版 `.dylib`，再导入新版，完全退出并重开目标 App（不要同时加载新旧两份）。
* **停用**：单 App 加载时清空它的 `Tweak Folder`；全局加载时从 `Tweaks` 根目录移出插件文件。改完完全退出并重开目标 App，不用卸载 App。
* **没看到侧键**：检查文件是否导入了正确的文件夹、目标 App 是否选中了该文件夹、`TweakLoader` 是否开启，以及是否已彻底退出并重开。
* **看得见但点不到**：先等页面切换动画完成。如果页面已经稳定仍复现，反馈时请附上 iOS 版本、LiveContainer 版本、目标 App 以及在哪一步开始点不到。
* **点了却没返回**：侧键复用的是 LiveContainer 自带的返回入口，先留意有没有被系统的切换确认弹窗挡住。

## 测试与构建

* **测试状态**：0.6.0 已完成真机测试，横竖屏切换及全屏播放均正常。尚未覆盖所有机型、系统版本和容器 App，因此仍标为预发行版。
* **自行构建**：可直接触发 GitHub Actions，或在装有 iPhoneOS 26 及以上 SDK 的 Mac 上运行 `bash build.sh`。产物在 `out` 目录中，包含 `arm64` `.dylib` 和用于校验的 `SHA256SUMS.txt`。

## 许可证与致谢

ReturnToLC Edge 使用 [GNU AGPL-3.0](https://github.com/Shigz007/ReturnToLC-Edge/blob/main/LICENSE) 许可证。

动态透明度和截屏隐藏分别参考了 [LCFloatingMenu](https://github.com/dompling/LC-SS-widget-export/tree/main/LCFloatingMenu) 和 [ScreenshotPreventing-iOS](https://github.com/yoxisem544/ScreenshotPreventing-iOS)。
