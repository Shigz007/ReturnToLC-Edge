# ReturnToLC Edge

简体中文 | [English](README.en.md)

在 LiveContainer 里运行 App 时，轻点屏幕边缘的悬浮侧键，即可返回 LiveContainer 主界面。不用开多任务，也不用折腾快捷指令。

> 这是由 LiveContainer 加载的非官方 `.dylib` 插件，不是独立 App 或 IPA，不会出现在系统桌面、LiveContainer 主界面或未加载它的 App 里。

## 0.5.0 预览版

按住 0.35 秒后震动解锁。解锁前允许 10 pt 抖动，解锁后从当前指尖位置重新计算，拖动死区为 1.5 pt。轻拖就近吸附，快甩可以换边，停住再松手可消除惯性。闲置 3 秒后侧键向边缘收起 6 pt，触摸区域仍为 32 × 76 pt。

此分支的预览版在 Actions 构建产物中。默认版优先使用正常视图命中，页面切换后若被同窗口的其他视图遮挡则尝试恢复点击。`no-hook/` 版完全不替换 UIWindow 的方法，适合排查与其他插件的冲突，部分页面切换后可能点不到。两版只装一个。自行编译后者可运行 `RTLC_WINDOW_FALLBACK=0 bash build.sh`。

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

* **测试状态**：本地手势计算测试已通过。预览版仍需在设备上验证页面切换、返回失败提示、旋转、后台恢复、原生玻璃和触感。开启「减弱动态效果」可关闭惯性、形变、弹性和闲置位移。
* **自行构建**：可直接触发 GitHub Actions，或在装有 iPhoneOS 26 及以上 SDK 的 Mac 上运行 `bash build.sh`。产物在 `out` 目录中，包含 `arm64` `.dylib` 和用于校验的 `SHA256SUMS.txt`。

## 许可证

ReturnToLC Edge 使用 [GNU AGPL-3.0](https://github.com/Shigz007/ReturnToLC-Edge/blob/main/LICENSE) 许可证。
