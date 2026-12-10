# ReturnToLC Edge

[简体中文](README.md) · English

ReturnToLC Edge is an unofficial tweak for LiveContainer. It adds an edge button inside container apps that load it. A tap calls LiveContainer’s existing return URL, without requiring multitasking or a separate Shortcut.

It is not a standalone app, an IPA, or a replacement for LiveContainer. It does not add a button to the Home Screen or to apps outside LiveContainer.

## Load the tweak in LiveContainer

Before you start, confirm that the target app already runs in LiveContainer and has TweakLoader enabled.

1. Download `ReturnToLC-Edge-v0.4.dylib` from [Releases](https://github.com/Shigz007/ReturnToLC-Edge/releases) and save it to Files. You do not need the source archive or Xcode to try it.
2. In LiveContainer, create and open a folder under **Tweaks** (for example, `ReturnToLC`). Choose **+ → Import Tweak** and select the dylib.
3. In the settings of one container app, set **Tweak Folder** to that folder. Fully quit the app and launch it again from LiveContainer. Disable any old copy when replacing it.
4. Test tap, hold and drag in that one app first. To enable the tweak more broadly, import it into the **Tweaks root**. This applies only to container apps that allow tweak loading, not to iOS system-wide.

**To disable it:** clear the app’s **Tweak Folder**, or remove the dylib from the folder that loads it, then restart the app. Do not uninstall the target app.

[Official LiveContainer Tweaks guide](https://livecontainer.github.io/docs/guides/tweaks)

## Gestures and appearance

| Gesture | Behavior |
| --- | --- |
| Tap | Requests a return to the LiveContainer home screen. The host may ask for confirmation. |
| Hold still for about 0.45 seconds | Attempts one haptic pulse. Releasing does not navigate. The pulse depends on device support. |
| Move about 4 pt, then drag | Does not navigate. On release, the key docks to the nearest edge and saves its position per container app. |

On iOS and iPadOS 26 or later, the tweak requests native UIKit Liquid Glass. Earlier versions use system blur. You do not need to recompile for each guest app, but host compatibility behavior, system settings and background content may change the look. Reduce Motion disables the custom press deformation and spring animations.

## Verification status

v0.4 is a prerelease. GitHub Actions passed the gesture logic tests, built for iOS arm64, and verified the architecture and ad hoc signature. **It has not been tested on a physical device.** Behavior may vary across apps, host SDKs, and secondary LiveContainer instances such as LC2 or LC3.

- **Tap does not return:** check whether the current LiveContainer can open `livecontainer://livecontainer-launch?bundle-name=ui` independently, and look for a confirmation prompt.
- **Missing or duplicate button:** check TweakLoader, the selected folder, and any old copy in the Tweaks root.
- **Glass looks flat or haptics are absent:** test over a detailed background and check system transparency and haptic settings. Neither behavior is device-verified.

## Build from source

Use [GitHub Actions](https://github.com/Shigz007/ReturnToLC-Edge/actions/workflows/build.yml) or run `bash build.sh` on a Mac with the iPhoneOS 26 SDK or newer. The outputs are `out/ReturnToLC.dylib` and `out/SHA256SUMS.txt`.

The tweak uses LiveContainer’s built-in return URL, with an edge control inspired by Andarium. Related upstream discussion: [LiveContainer #1293](https://github.com/LiveContainer/LiveContainer/discussions/1293).
