# ReturnToLC Edge

[简体中文](README.md) | English

While running an app inside LiveContainer, tap the floating edge button to return to the LiveContainer launcher. No multitasking or Shortcuts setup required.

> Unofficial `.dylib` tweak loaded by LiveContainer, not a standalone app or IPA. It only appears inside container apps where it's loaded—not on the Home Screen, in LiveContainer itself, or in regular apps.

## What's New in v0.4.2

* **Restored tap after page transitions**: Fixes an issue where the edge button could get covered or become unclickable after switching pages in some container apps. (It may briefly ignore taps during transition animations and work again once the page settles.)
* **Hold to unlock dragging**: Prevents accidentally dragging the button away. Hold in place for about 0.45s until you feel a haptic tap, then drag without lifting your finger. Tapping to return still works the same.
* **Same appearance**: Continues to use native Liquid Glass without altering the container app's SDK compatibility settings.

## Download & Install

First, make sure the target app opens normally in LiveContainer and `TweakLoader` isn't disabled.

Go to [GitHub Releases](https://github.com/Shigz007/ReturnToLC-Edge/releases), download `ReturnToLC-Edge-v0.4.2.dylib` from the v0.4.2 release's **Assets**, and save it to the Files app. (You don't need `Source code` if you're only using the tweak.)

1. Open **Tweaks** in LiveContainer, tap **+ → New Folder**, and create a folder (e.g. `ReturnToLC`).
2. Open that folder, tap **+ → Import Tweak**, and select the `.dylib` you downloaded.
3. Open the target app's settings in LiveContainer and choose that folder under **Tweak Folder**.
4. Force-quit the target app from the iOS App Switcher, then reopen it from LiveContainer. On first load, the button defaults to the right edge, about 60% down the screen.

> **Per-app vs. global loading**: Try it on one app first. Once you've confirmed it works, you can move the `.dylib` to the `Tweaks` root folder to enable it for all container apps that allow tweaks. **Do not keep copies in both the root folder and a dedicated folder.**
>
> **If `Tweak Folder` is grayed out**: Make sure you're managing the main LiveContainer instance. Shared apps have this option read-only—follow the [LiveContainer Tweaks Guide](https://livecontainer.github.io/docs/guides/tweaks) to temporarily switch the app to Private mode, configure it, and switch back.

## How to Use

* **Tap**: Requests to return to LiveContainer's main screen. If a switch confirmation prompt appears, follow it to continue.
* **Hold & drag**: Hold in place for about 0.45s until it vibrates once, then keep holding and drag. It snaps to the nearest screen edge when released, and its position is saved per app.
* **Hold without dragging**: Releasing without dragging won't trigger a return. Swiping noticeably before the 0.45s hold completes won't move the button or trigger a return either.
* **Appearance**: Requests UIKit's native Liquid Glass on iOS / iPadOS 26 and later, and falls back to system blur on older versions. If a target app requires **Spoof SDK Version** to run properly, keep that setting enabled.

## Updating, Disabling & Troubleshooting

* **Update**: Remove the old loaded `.dylib`, import the new version, then force-quit and reopen the target app (don't load both versions at once).
* **Disable**: Clear the app's `Tweak Folder` if loaded per-app, or remove the `.dylib` from the `Tweaks` root folder if loaded globally. Force-quit and reopen the target app—no need to reinstall the app.
* **Button doesn't show up**: Check that the `.dylib` is in the right folder, the target app has that folder selected, `TweakLoader` isn't disabled, and you force-quit and reopened the app.
* **Visible but unclickable**: Wait for the page transition animation to finish. If it still happens on a settled page, please include your iOS version, LiveContainer version, target app, and the exact step where it stops responding when reporting the issue.
* **Tapping doesn't return**: The button reuses LiveContainer's built-in return entry—check if a system confirmation prompt is waiting for input.

## Testing & Building

* **Testing status**: Both the page-transition tap fix and hold-to-drag have been tested on the author's device and passed gesture logic tests. Since this hasn't been tested across all devices, OS versions, and container apps, it remains a Pre-release.
* **Build from source**: Run the GitHub Actions workflow, or run `bash build.sh` on a Mac with the iPhoneOS 26+ SDK installed. Outputs are written to `out`, including the `arm64` `.dylib` and `SHA256SUMS.txt` for verification.

## License

ReturnToLC Edge is licensed under [GNU AGPL-3.0](https://github.com/Shigz007/ReturnToLC-Edge/blob/main/LICENSE).
