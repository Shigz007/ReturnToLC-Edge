# ReturnToLC Edge

简体中文 | [English](README.en.md)

在 LiveContainer 里运行 App 时，轻点屏幕边缘的悬浮侧键，即可返回 LiveContainer 主界面。不用开多任务，也不用折腾快捷指令。

> 这是由 LiveContainer 加载的非官方 `.dylib` 插件，不是独立 App 或 IPA，不会出现在系统桌面、LiveContainer 主界面或未加载它的 App 里。

## 0.5.0 预览版

* **长按与拖拽手感升级**：长按解锁缩短至 `0.35 秒` 并容许轻微抖动；拖动时加入弹性形变与边缘阻尼，慢拖就近贴边，横向快甩可直接换边（轻点返回不变）。
* **闲置自动收起**：无操作 `3 秒` 后向屏幕边缘收起一部分，减少内容遮挡，同时保留完整触摸范围。
* **横屏与无障碍适配**：自动避让灵动岛和屏幕圆角，横竖屏切换保持相对高度（修复 180° 翻转未及时更新的问题）；开启系统「减弱动态效果」时自动关闭惯性、形变和闲置位移。
* **稳定性优化**：改进页面切换后的触摸响应，并优化后台恢复、重复点击及返回失败时的处理。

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

* **轻点**：请求返回 LiveContainer 主界面。若弹出切换确认，按提示继续即可。
* **长按并拖动**：原地按住约 0.35 秒，震一下后继续按着拖。松手时按位置和速度选边停靠，位置按 App 独立保存。
* **只长按、不拖动**：松手不会返回；还没到长按时间就明显滑动，既不会移动侧键也不会触发返回。
* **玻璃外观**：iOS / iPadOS 26 及以上请求 UIKit 原生 Liquid Glass，较早版本使用系统磨砂。如果目标 App 需要开启「强制 SDK」才能正常运行，保留该设置即可。

## 更新、停用与排查

* **更新**：移出正在加载的旧版 `.dylib`，再导入新版，完全退出并重开目标 App（不要同时加载新旧两份）。
* **停用**：单 App 加载时清空它的 `Tweak Folder`；全局加载时从 `Tweaks` 根目录移出插件文件。改完完全退出并重开目标 App，不用卸载 App。
* **没看到侧键**：检查文件是否导入了正确的文件夹、目标 App 是否选中了该文件夹、`TweakLoader` 是否开启，以及是否已彻底退出并重开。
* **看得见但点不到**：先等页面切换动画完成。如果页面已经稳定仍复现，反馈时请附上 iOS 版本、LiveContainer 版本、目标 App 以及在哪一步开始点不到。
* **点了却没返回**：侧键复用的是 LiveContainer 自带的返回入口，先留意有没有被系统的切换确认弹窗挡住。

## 测试与构建

* **测试状态**：本地手势逻辑测试已通过，v0.5.0 默认版也已在作者的设备上试用。尚未覆盖所有机型、系统版本和容器 App，因此仍标为预发行版。开启「减弱动态效果」可关闭惯性、形变、弹性和闲置位移。
* **自行构建**：可直接触发 GitHub Actions，或在装有 iPhoneOS 26 及以上 SDK 的 Mac 上运行 `bash build.sh`。产物在 `out` 目录中，包含 `arm64` `.dylib` 和用于校验的 `SHA256SUMS.txt`。

## 许可证

ReturnToLC Edge 使用 [GNU AGPL-3.0](https://github.com/Shigz007/ReturnToLC-Edge/blob/main/LICENSE) 许可证。
