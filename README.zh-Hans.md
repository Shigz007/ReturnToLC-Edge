# ReturnToLC Edge

[English](README.md) | 简体中文 | [繁體中文](README.zh-Hant.md) | [日本語](README.ja.md) | [한국어](README.ko.md)

在 LiveContainer 里运行 App 时，轻点屏幕边缘的悬浮侧键，即可返回 LiveContainer 主界面。不用开多任务，也不用折腾快捷指令。

> 这是由 LiveContainer 加载的非官方 `.dylib` 插件，不是独立 App 或 IPA，不会出现在系统桌面、LiveContainer 主界面或未加载它的 App 里。

## v0.6.0 亮点

* **原生侧键设置界面**：支持实时预览与精确数值输入，可调节 `60%–140%` 侧键大小及 `30%–100%` 活跃/静止不透明度。
* **自定义手势与收起行为**：支持双击或长按松手进入设置，自定义拖动解锁、长按与双击触发时长；支持开关闲置自动收起与横屏灵动岛避让，并新增收起深度（浅、标准、深）和延时设置。
* **全局同步与独立配置**：支持跨 App 全局同步、排除单个 App、全局与独立配置手动互相同步，以及分项/全部恢复默认。
* **实验性截屏与录屏隐藏**：默认关闭，可在设置中按需开启。
* **多语言支持**：支持简体中文、繁体中文、英语、日语和韩语；优先跟随 **LiveContainer 主程序的语言设置**，未单独设置时回退到当前 App / 系统语言，其余语言自动显示英语。
* **外观与稳定性**：优化 Liquid Glass / 旧版兼容模式外观与动态阴影，改进页面切换、后台恢复、横屏 180° 翻转与「减弱动态效果」适配。

## 版本选择

前往 [GitHub Releases](https://github.com/Shigz007/ReturnToLC-Edge/releases)，在对应版本的 **Assets** 里按需下载 `.dylib` 并存到「文件」（只用插件不用下载 `Source code`）：

* **`ReturnToLC-Edge.dylib`（完整版）**：包含原生设置界面、外观与时长调节、跨 App 全局同步及实验性截屏/录屏隐藏等全部功能。
* **`ReturnToLC-Edge-Lite.dylib`（极简纯净版）**：不含设置界面、全局同步与截屏隐藏，仅保留轻点即刻返回（无双击等待延迟）、0.35 秒长按拖拽、3 秒闲置自动收起、横屏避让、5 语言弹窗与按 App 保存位置等核心功能。

## 安装与加载

先确认目标 App 能在 LiveContainer 正常打开，且没有禁用 `TweakLoader`。

1. 打开 LiveContainer 的 **Tweaks**，点 **「＋」→「New Folder」**，新建一个文件夹（例如 `ReturnToLC`）。
2. 进入这个文件夹，点 **「＋」→「Import Tweak」**，导入下载的 `.dylib`。
3. 打开目标 App 的设置，在 **Tweak Folder** 里选中刚才建的文件夹。
4. 在系统 App 切换器里完全退出目标 App，再从 LiveContainer 打开。首次加载时，侧键默认停靠在屏幕右边。

> **单 App 与全局加载**：建议先给一个 App 测试。确认正常后，如果想让所有支持插件的容器 App 都显示侧键，可以把 `.dylib` 移到 `Tweaks` 根目录。**注意：不要在根目录和专用文件夹里同时保留两份，也不要同时加载完整版和极简版。**
>
> **从旧版 `ReturnToLC.dylib` 升级**：由于文件名变更，导入新版前请先移出旧的 `ReturnToLC.dylib`，避免同时加载两份插件。
>
> **如果 `Tweak Folder` 是灰色的**：先确认你在管理主 LiveContainer。共享 App（Shared App）的这一项只读，可按 [LiveContainer 官方 Tweaks 指南](https://livecontainer.github.io/docs/guides/tweaks) 暂时切为私有 App，配置好后再切回。

## 侧键怎么用

* **轻点**：请求返回 LiveContainer 主界面。若弹出切换确认，按提示继续即可。
* **打开设置（仅完整版）**：默认双击侧键进入设置界面（可在设置中切换为长按松手，也可通过辅助功能自定义操作打开）。
* **长按并拖动**：原地按住至轻微震动（默认 0.35 秒）后继续按着拖。松手时按位置和速度选边停靠，默认按 App 独立保存位置。
* **只长按、不拖动**：松手不会返回；还没到解锁时间就明显滑动，既不会移动侧键也不会触发返回。
* **玻璃外观**：iOS / iPadOS 26 及以上请求 UIKit 原生 Liquid Glass，较早版本或兼容模式使用系统磨砂、动态阴影与自适应描边。如果目标 App 需要开启「强制 SDK」才能正常运行，保留该设置即可。

## 更新、停用与排查

* **更新**：移出正在加载的旧版 `.dylib`，再导入新版，完全退出并重开目标 App（不要同时加载两份）。
* **停用**：单 App 加载时清空它的 `Tweak Folder`；全局加载时从 `Tweaks` 根目录移出插件文件。改完完全退出并重开目标 App，不用卸载 App。
* **没看到侧键**：检查文件是否导入了正确的文件夹、目标 App 是否选中了该文件夹、`TweakLoader` 是否开启，以及是否已彻底退出并重开。
* **看得见但点不到**：先等页面切换动画完成。如果页面已经稳定仍复现，反馈时请附上 iOS 版本、LiveContainer 版本、目标 App 以及在哪一步开始点不到。
* **点了却没返回**：侧键复用的是 LiveContainer 自带的返回入口，先留意有没有被系统的切换确认弹窗挡住。

## 测试与构建

* **自行构建**：可直接触发 GitHub Actions，或在装有 iPhoneOS 26 及以上 SDK 的 Mac 上运行：
  * 完整版：`bash build.sh`
  * 极简纯净版：`RTLC_LITE=1 bash build.sh`
  * 产物位于 `out/` 目录，包含 `arm64` `.dylib` 与 `SHA256SUMS.txt`。

## 致谢与许可证

* **致谢**：查看 [CREDITS.md](CREDITS.md) 了解贡献者与相关参考项目。
* **许可证**：ReturnToLC Edge 使用 [GNU AGPL-3.0](https://github.com/Shigz007/ReturnToLC-Edge/blob/main/LICENSE) 许可证。
