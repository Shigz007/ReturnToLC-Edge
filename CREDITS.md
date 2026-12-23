# Credits / 致谢与贡献者

Thanks to the developers and projects whose work, ideas, and feedback helped shape ReturnToLC Edge.

感谢所有为 ReturnToLC Edge 提供支持、思路与反馈的开发者和项目。

---

## Contributors & Ideas / 贡献与思路致谢

- **[Decmoe47](https://github.com/Decmoe47)**
  Suggested the selective capture-hiding approach for screenshots and screen recordings in [PR #3](https://github.com/Shigz007/ReturnToLC-Edge/pull/3).
  在 [PR #3](https://github.com/Shigz007/ReturnToLC-Edge/pull/3) 中提出了截屏与录屏选择性隐藏的实现思路。

---

## Projects & References / 相关项目与参考

- **[LiveContainer](https://github.com/LiveContainer/LiveContainer)**
  Provides the guest container runtime, `TweakLoader`, and return entry that this tweak builds upon.
  提供容器运行环境、插件加载机制（`TweakLoader`）与返回入口，本插件围绕 LiveContainer 的使用场景构建。

- **[ScreenshotPreventing-iOS](https://github.com/yoxisem544/ScreenshotPreventing-iOS)** (by [yoxisem544](https://github.com/yoxisem544))
  Referenced by PR #3 for the secure `UITextField` canvas rendering technique. ReturnToLC Edge uses its own independent UIKit implementation and does not bundle the Swift package.
  PR #3 所参考的 `UITextField` 安全画布思路来源。ReturnToLC Edge 在此基础上使用独立的原生 UIKit 实现，未直接引入或合并该 Swift 包。

---

## License / 许可证

ReturnToLC Edge is licensed under [GNU AGPL-3.0](LICENSE).
ReturnToLC Edge 使用 [GNU AGPL-3.0](LICENSE) 许可证发布。
