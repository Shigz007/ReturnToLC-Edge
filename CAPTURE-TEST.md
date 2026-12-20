# Capture visibility preview

The option is off by default. Hold the edge button until the second haptic, release, then toggle the experimental screenshot/recording option in the settings sheet. The status describes whether the drawing layer mounted, not whether the OS actually excluded its pixels.

Test on the same screen with the option off and on. Check the live edge button and both the saved screenshot and a started/stopped screen recording. Rotate both directions, go back to portrait, and verify dragging and tap-to-return in each state. If the live glass looks wrong, turn the option off.

Thanks to [Decmoe47](https://github.com/Decmoe47) for the selective capture-hiding approach in [PR #3](https://github.com/Shigz007/ReturnToLC-Edge/pull/3), which references [ScreenshotPreventing-iOS](https://github.com/yoxisem544/ScreenshotPreventing-iOS). This preview uses its own UIKit implementation, is independent of the fork and Swift package, and has not merged the PR.
