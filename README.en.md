# ReturnToLC Edge v0.4.1

[简体中文](README.md) | English

## What it does

ReturnToLC Edge is an unofficial LiveContainer tweak that adds a draggable Liquid Glass floating back button to guest apps. Tap it to return to the LiveContainer launcher without enabling multitasking or setting up a Shortcut. It is not a standalone app or an IPA, and it does not appear on the Home Screen or in apps outside LiveContainer.

v0.4.1 fixes the side button appearing on the LiveContainer launcher when the tweak is loaded globally.

## Before you start

Make sure the target app already runs in LiveContainer with TweakLoader enabled. Download ReturnToLC-Edge-v0.4.1.dylib from Assets on the release page and save it to Files. You can ignore the source archives unless you want to build it yourself.

[Download v0.4.1](https://github.com/Shigz007/ReturnToLC-Edge/releases/tag/v0.4.1)

## Load the tweak in LiveContainer

1. Open Tweaks in LiveContainer and create a folder, such as ReturnToLC. Open that folder, tap Add, choose Import Tweak, and select the dylib.

2. Open the settings for one target container app. Set Tweak Folder to ReturnToLC. If an older copy was loaded, check both the Tweaks root and the app’s folder so that only one copy loads.

3. Fully quit the target app and relaunch it from LiveContainer. The button defaults to the right edge, about 60 percent down the screen. Returning to the Home Screen does not fully quit the app.

4. Test with one app first. To enable it for more container apps, put the dylib in the Tweaks root instead. Avoid keeping copies in both places. This applies only to container apps that allow tweaks, not to iOS system-wide.

If Tweak Folder is read-only, the official guide notes that shared apps cannot edit this setting. Follow the guide if you choose to switch that app to private mode.

[Official LiveContainer Tweaks guide](https://livecontainer.github.io/docs/guides/tweaks)

## Use the side button

- **Tap:** Requests a return to the LiveContainer home screen. If LiveContainer asks for confirmation, follow the prompt.

- **Hold still:** After about 0.45 seconds the tweak attempts one haptic pulse. Releasing does not navigate. Haptic feedback depends on device support and settings.

- **Drag:** Moving about 4 pt starts a drag and cancels the tap. When released, the button docks to the nearest side and saves its position per container app.

- **Appearance:** On iOS and iPadOS 26 or later the tweak requests UIKit Liquid Glass. Earlier versions use system blur. The background, accessibility settings and host compatibility behavior can affect the result.

## Disable, update or troubleshoot

- **Disable:** Clear Tweak Folder for a per-app setup, or remove the dylib from the Tweaks root for a global setup. Fully quit and relaunch the target app. You do not need to uninstall it.

- **Update:** Move the old dylib out of the folder that loads it, import the new copy, then restart the target app.

- **Missing or duplicate button:** Check TweakLoader, the selected folder, whether the app was fully restarted, and whether two copies are loaded.

- **Tap does not return:** Check for a confirmation prompt. You can also test `livecontainer://livecontainer-launch?bundle-name=ui` independently to check the return action itself.

## Testing status

v0.4.1 has been confirmed to run on the project author’s device. It has not been tested across all devices, OS versions, LiveContainer versions or container apps, so it remains a prerelease. GitHub Actions passed the gesture logic tests and verified the iOS arm64 build, architecture and ad hoc signature. SHA256SUMS.txt is available with the release.

## Build from source

Use GitHub Actions, or run bash build.sh on a Mac with the iPhoneOS 26 SDK or later. Build outputs are in out.

## License

ReturnToLC Edge is licensed under the [GNU Affero General Public License, version 3 (AGPL-3.0)](LICENSE).
