# ReturnToLC Edge

English | [简体中文](README.zh-Hans.md) | [繁體中文](README.zh-Hant.md) | [日本語](README.ja.md) | [한국어](README.ko.md)

While running an app inside LiveContainer, tap the floating edge button to return to the LiveContainer launcher. No multitasking or Shortcuts setup required.

> Unofficial `.dylib` tweak loaded by LiveContainer, not a standalone app or IPA. It only appears inside container apps where it's loaded—not on the Home Screen, in LiveContainer itself, or in regular apps.

## What's New in v0.6.0

* **Native settings sheet**: Real-time preview and exact numeric input for button size (`60%–140%`) and active/idle opacity (`30%–100%`).
* **Custom gestures & retraction**: Open settings via double-tap or hold-and-release, customize drag unlock, hold, and double-tap timings, toggle idle retraction and landscape Dynamic Island avoidance, and configure retraction depth (Shallow / Standard / Deep) and delay.
* **Global & per-app profiles**: Sync settings and position across all container apps, exclude individual apps, manually copy between global and per-app profiles, and reset categories individually or all at once.
* **Experimental screenshot & recording hiding**: Off by default; can be enabled in settings.
* **Localization**: Supports Simplified Chinese, Traditional Chinese, English, Japanese, and Korean. Follows **LiveContainer's host language preference** first, falls back to the guest app / system language if unset, and defaults to English for other languages.
* **Appearance & polish**: Refined Liquid Glass and legacy blur styling, adaptive outline, and dynamic shadow, plus improved touch handling, background recovery, 180° rotation, and Reduce Motion support.

## Choosing a Build

Go to [GitHub Releases](https://github.com/Shigz007/ReturnToLC-Edge/releases), download the `.dylib` you want from **Assets**, and save it to the Files app (you don't need `Source code` to use the tweak):

* **`ReturnToLC-Edge.dylib` (Full)**: Includes the native settings sheet, appearance and timing customization, cross-app global sync, and experimental screenshot/recording hiding.
* **`ReturnToLC-Edge-Lite.dylib` (Lite)**: Strips the settings sheet, global sync, and capture hiding—keeping only instant tap-to-return (no double-tap wait delay), 0.35s hold-and-drag, 3s idle retraction, landscape avoidance, 5-language alerts, and per-app saved position.

## Install & Load

First, make sure the target app opens normally in LiveContainer and `TweakLoader` isn't disabled.

1. Open **Tweaks** in LiveContainer, tap **+ → New Folder**, and create a folder (e.g. `ReturnToLC`).
2. Open that folder, tap **+ → Import Tweak**, and select the `.dylib` you downloaded.
3. Open the target app's settings in LiveContainer and choose that folder under **Tweak Folder**.
4. Force-quit the target app from the iOS App Switcher, then reopen it from LiveContainer. On first load, the button defaults to the right edge.

> **Per-app vs. global loading**: Try it on one app first. Once confirmed working, you can move the `.dylib` to the `Tweaks` root folder to enable it for all container apps that allow tweaks. **Do not keep copies in both the root folder and a dedicated folder, and do not load Full and Lite together.**
>
> **Upgrading from older `ReturnToLC.dylib`**: Because the release filename changed, remove the old `ReturnToLC.dylib` before importing the new version so two copies aren't loaded at once.
>
> **If `Tweak Folder` is grayed out**: Make sure you're managing the main LiveContainer instance. Shared apps have this option read-only—follow the [LiveContainer Tweaks Guide](https://livecontainer.github.io/docs/guides/tweaks) to temporarily switch the app to Private mode, configure it, and switch back.

## How to Use

* **Tap**: Requests to return to LiveContainer's main screen. If a switch confirmation prompt appears, follow it to continue.
* **Open settings (Full only)**: Double-tap the edge button by default (can be switched to hold-and-release in settings, or opened via the accessibility custom action).
* **Hold & drag**: Hold in place until it vibrates lightly (0.35s by default), then keep holding and drag. It docks based on position and release velocity, saved per app by default.
* **Hold without dragging**: Releasing without dragging won't trigger a return. Swiping noticeably before unlock completes won't move the button or trigger a return either.
* **Appearance**: Requests UIKit's native Liquid Glass on iOS / iPadOS 26 and later, and falls back to system blur with dynamic shadow and adaptive outline on older versions or compatibility hosts. If a target app requires **Spoof SDK Version** to run properly, keep that setting enabled.

## Updating, Disabling & Troubleshooting

* **Update**: Remove the old loaded `.dylib`, import the new version, then force-quit and reopen the target app (don't load two copies at once).
* **Disable**: Clear the app's `Tweak Folder` if loaded per-app, or remove the `.dylib` from the `Tweaks` root folder if loaded globally. Force-quit and reopen the target app—no need to reinstall the app.
* **Button doesn't show up**: Check that the `.dylib` is in the right folder, the target app has that folder selected, `TweakLoader` isn't disabled, and you force-quit and reopened the app.
* **Visible but unclickable**: Wait for the page transition animation to finish. If it still happens on a settled page, please include your iOS version, LiveContainer version, target app, and the exact step where it stops responding when reporting the issue.
* **Tapping doesn't return**: The button reuses LiveContainer's built-in return entry—check if a system confirmation prompt is waiting for input.

## Building from Source

Run the GitHub Actions workflow, or build on a Mac with iPhoneOS 26+ SDK installed:
* Full edition: `bash build.sh`
* Lite edition: `RTLC_LITE=1 bash build.sh`

Outputs are written to `out/`, including the `arm64` `.dylib` and `SHA256SUMS.txt`.

## Credits & License

* **Credits**: See [CREDITS.md](CREDITS.md) for contributors and referenced projects.
* **License**: ReturnToLC Edge is licensed under [GNU AGPL-3.0](https://github.com/Shigz007/ReturnToLC-Edge/blob/main/LICENSE).
