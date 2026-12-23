# Contributing to ReturnToLC Edge / 贡献指南

Contributions via Issues and Pull Requests are welcome. Please review the notes below before submitting changes to keep the tweak reliable across iOS versions and LiveContainer guest apps.

欢迎提交 Issue 和 Pull Request。为保证插件在各类 iOS 版本与 LiveContainer 容器 App 中稳定运行，提交前请先阅读以下说明。

---

## Requirements / 环境要求

- macOS with Xcode providing **iPhoneOS SDK 26 or newer** (deployment target: `iOS 15.0`, architecture: `arm64`).
  macOS，并安装包含 **iPhoneOS SDK 26 或更新版本** 的 Xcode（最低部署目标 `iOS 15.0`，架构 `arm64`）。
- Python 3 (only needed when editing localized strings; standard library only).
  Python 3（仅在修改多语言文案时需要，无第三方依赖）。

---

## Build & Test / 本地构建与测试

`build.sh` runs all macOS unit tests before building, signing, and verifying the `arm64` `.dylib` (`out/ReturnToLC.dylib`):
`build.sh` 会先运行全部 macOS 单元测试，再编译、签名并校验 `arm64` `.dylib`（产物位于 `out/ReturnToLC.dylib`）：

```bash
# Full edition (default) / 完整版（默认）
bash build.sh

# Lite edition / 极简纯净版
RTLC_LITE=1 bash build.sh

# Without UIWindow hitTest fallback / 无 UIWindow hitTest Hook 变体
RTLC_WINDOW_FALLBACK=0 bash build.sh
```

Unit tests / 单元测试：
- `tests/gesture.c`: hold/drag gestures, elastic stretch, docking math, landscape avoidance, and appearance scaling.
  长按、拖拽、弹性形变、停靠计算、横屏避让与外观比例逻辑。
- `tests/shared-profile.m`: 5-language resolution, `RTLCStrings.h` decompression check, and cross-app shared profile storage.
  5 语言解析、`RTLCStrings.h` 解压校验与跨 App 全局配置读写。

---

## Localization / 多语言文案维护

Supported languages / 支持语言：`en`, `zh-Hans`, `zh-Hant`, `ja`, `ko`.

1. Extract the compressed string table to JSON / 提取压缩字符串表为 JSON：
   ```bash
   python3 scripts/strings.py extract
   ```
2. Edit the generated `scripts/strings.json`, then pack it back into `RTLCStrings.h` / 编辑 `scripts/strings.json` 并重新打包回 `RTLCStrings.h`：
   ```bash
   python3 scripts/strings.py pack
   ```
3. Remove the temporary `scripts/strings.json` before committing and run `bash build.sh` to verify `tests/shared-profile.m`.
   提交前删除临时文件 `scripts/strings.json`，并运行 `bash build.sh` 确认 `tests/shared-profile.m` 校验通过。
4. If you change any of these 4 core strings, also update `RTLCLiteStrings` in `Tweak.m` (`RTLC_LITE=1`):
   如果改动了以下 4 条核心文案，请同步更新 `Tweak.m` 中 `RTLC_LITE=1` 分支里的 `RTLCLiteStrings`：
   `RTLC_S_OK`, `RTLC_S_A11Y_RETURN`, `RTLC_S_RETURN_FAIL_TITLE`, `RTLC_S_RETURN_FAIL_MSG`.

---

## Pull Request Guidelines / 代码与 PR 规范

- **Zero warnings / 零警告编译**：Changes must compile cleanly under `-Wall -Wextra -Werror` for both `RTLC_LITE=0` and `RTLC_LITE=1` (as well as `RTLC_WINDOW_FALLBACK=0/1`).
  改动需在 `-Wall -Wextra -Werror` 下通过，且同时兼容 `RTLC_LITE=0/1` 与 `RTLC_WINDOW_FALLBACK=0/1`。
- **No hard private dependencies / 保持零硬依赖**：Guard LiveContainer runtime helpers with `respondsToSelector:` and iOS 26+ APIs with `@available(iOS 26.0, *)`.
  访问 LiveContainer 扩展接口时需用 `respondsToSelector:` 运行时检测；iOS 26+ API 需用 `@available(iOS 26.0, *)` 保护。
- **Device verification / 手工验证**：For gesture, rotation, glass, or settings changes, verify tap-to-return, hold-and-drag, idle retraction, 180° flips, and Reduce Motion on a device; for capture hiding, test screenshots, screen recordings, and Liquid Glass appearance with the toggle both off and on.
  涉及手势、横竖屏、玻璃外观或设置面板的改动，建议在真机验证轻点返回、长按拖拽、闲置收起、180° 翻转及「减弱动态效果」；涉及截屏/录屏隐藏时，请在开关两种状态下分别验证截屏、录屏及液态玻璃显示。
- **Bug reports / 反馈信息**：Include device model, iOS version, LiveContainer version, target app, and reproduction steps.
  提交 Bug 或 PR 时请注明机型、iOS 版本、LiveContainer 版本、目标 App 与复现步骤。

---

## License / 许可证

By contributing to this repository, you agree that your contributions will be licensed under the [GNU AGPL-3.0](../LICENSE) license.

本项目采用 [GNU AGPL-3.0](../LICENSE) 许可证。提交代码即表示你同意以相同许可证发布你的贡献。
