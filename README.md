# ReturnToLC Edge v0.4

在 LiveContainer 的 App 内显示一个贴边返回键。沿用 v0.2 的单根 9 × 58 pt 胶囊，默认在右侧，高度约 60%。已有的位置设置会继续生效。轻点打开 LiveContainer 主界面，按住拖动可调整高度或换边，松开后的位置保存在当前 App 的偏好设置中。

## 和 LiveContainer 原生功能的区别

LiveContainer 本身能处理返回主界面的 URL Scheme。ReturnToLC Edge 是一个非官方插件，只负责在容器 App 内加一颗常驻侧键，点按时调用这个返回入口。它不依赖多任务控制栏，也不要求额外创建快捷指令。上游关于类似需求的讨论见 [LiveContainer #1293](https://github.com/LiveContainer/LiveContainer/discussions/1293)。

## 在 iPhone 或 iPad 上安装

1. 在 [Actions](../../actions/workflows/build.yml) 打开最近一次成功的构建，下载 `ReturnToLC-dylib` 并解压，把 `ReturnToLC.dylib` 存到「文件」。如果已加载旧版，先在 LiveContainer 的 Tweaks 页停用 v0.2、v0.3 的旧副本，检查全局和 App 专用文件夹。
2. 在主 LiveContainer 中打开「Tweaks／插件」，新建并进入 `ReturnToLC` 文件夹。点「＋」→「Import Tweak」选取 dylib。
3. 长按要使用侧键的 App，打开设置，在「Tweak Folder」选择刚才的文件夹。彻底退出该 App，然后从 LiveContainer 重新启动。
4. 轻点胶囊返回。LiveContainer 可能显示切换确认框。移动达到 4 pt 后就只拖动，不会误触返回，即使最后拖回原位。原地按住约 0.45 秒会尝试触发一次震动，松手不会返回。

先单 App 测试。确认轻点、长按、拖动、横竖屏和重启后的位置都符合预期，再考虑把新版导入 LiveContainer 的 Tweaks 根目录。要回退时，在 Tweaks 里移除新版或取消 App 的对应 Tweak Folder，然后重启 App。

## 材质和交互

iOS / iPadOS 26 起，使用 UIKit 的 `UIGlassEffectStyleRegular`、交互属性及系统胶囊圆角。玻璃和 App 内容在同一个窗口内合成。表面去掉了 v0.2 的 90% 白色填充。玻璃外沿保留半点细线，闲置约三秒后细线淡出。玻璃材质本身保持完整，实际明暗随其下方的内容和系统设置变化。侧键在运行时按系统版本创建原生玻璃，插件无需用目标 App 的 SDK 重新编译。玻璃仍由当前宿主的 UIKit 合成，宿主兼容行为也可能影响呈现。可以把按钮移到照片或彩色列表上查看折射。

可见胶囊外还有 28 × 70 pt 的触摸范围。按下时胶囊增宽 20%、缩短 6%，松手时叠加约 0.36 秒的弹性回位。拖动使用更精细的触点坐标，扣除起步阈值后直接跟手移动。松手时用更高阻尼的弹簧吸边。拖动被系统取消时恢复上次保存的位置。开启「减弱动态效果」时，插件关闭自定义形变与弹簧。iOS 15 至 18 使用系统磨砂材质。

Andarium 的收起态有两根侧键，展开态使用交互式玻璃。此版本保留 ReturnToLC 的单键操作，用于返回主 LiveContainer。不同 App 的背景、系统辅助功能及宿主的显示兼容模式都会影响观感。参考 [Andarium 侧键源码](https://github.com/imxieyi/Kernarium/blob/main/Andarium/Andarium/Shared/SideKeys.swift) 和 [Apple 的 UIKit 玻璃交互演示](https://developer.apple.com/videos/play/wwdc2025/284/?time=1383)。

## 排查

- **按钮未出现**。确认 App 已完全退出重开，选中了包含 dylib 的文件夹，并允许加载 TweakLoader。
- **提示 Invalid Signature**。在 Tweaks 页点「Sign」重新签名，然后重启目标 App。
- **出现两个按钮**。检查全局 Tweaks 与 App 专用文件夹是否同时启用了旧版本。
- **玻璃看起来很平**。先用有明显色块和细节的背景观察。开启「降低透明度」时，系统会调整玻璃的呈现。
- **按钮能按，但没有切回主界面**。在「快捷指令」中用「打开 URL」单独测试 `livecontainer://livecontainer-launch?bundle-name=ui`。如果两处都失败，可据此排查当前 LiveContainer 实例的 URL 处理。LC2、LC3 及多任务窗口的切换未做实机验证。

[LiveContainer 官方插件指南](https://livecontainer.github.io/docs/guides/tweaks)

## 实机验收

- 轻点一次应返回；原地长按只尝试震动一次，松手仍留在原 App。
- 按下直接拖动应跟手，松手吸到最近一侧；取消手势不应跳转。
- 在浅色、深色和有细节的背景下观察玻璃；新旧 SDK 构建的宿主 App 分别试一次。
- 重启目标 App，确认侧键位置仍保留；未启用插件的 App 不应出现侧键。

## 构建与验证

已有 dylib 可直接导入。自行编译可在装有 iPhoneOS 26 或更新 SDK 的 Mac 上运行 `bash build.sh`，或使用随源码提供的 GitHub Actions 工作流。构建脚本先运行手势判定测试，再生成并验证签名。输出文件为 `out/ReturnToLC.dylib`。

CI 验证手势判定、iOS arm64 构建及 ad hoc 签名，不代表 iPhone / iPad 实机测试。侧键在不同宿主 App 内的玻璃显示、震感和跳转行为仍需要实机确认。
