# Arcveil Guide

[Back to the quickstart](README.md)

## Downloads

<table>
  <tr>
    <td width="50%">
      <h3>🧪 iOS Beta</h3>
      The newest features and experimental fixes.<br /><br />
      <a href="https://github.com/ITZproVenom/Arcveil/releases/download/latest-ios-beta/GameStream-unsigned.ipa"><img alt="Download beta IPA" src="https://img.shields.io/badge/↓_Download-IPA-8b5cf6?style=for-the-badge&amp;logo=apple" /></a><br />
      <sub><a href="https://github.com/ITZproVenom/Arcveil/releases/tag/latest-ios-beta">Release notes</a> · iOS 26+</sub>
    </td>
    <td width="50%">
      <h3>🛡️ iOS Stable</h3>
      The last manually promoted build.<br /><br />
      <a href="https://github.com/ITZproVenom/Arcveil/releases/download/latest-ios/GameStream-unsigned.ipa"><img alt="Download stable IPA" src="https://img.shields.io/badge/↓_Download-IPA-334155?style=for-the-badge&amp;logo=apple" /></a><br />
      <sub><a href="https://github.com/ITZproVenom/Arcveil/releases/tag/latest-ios">Release notes</a></sub>
    </td>
  </tr>
  <tr>
    <td>
      <h3>🤖 Android Beta</h3>
      <a href="https://github.com/ITZproVenom/Arcveil/releases/download/latest-android-beta/GameStream-release.apk">Download APK</a> · <a href="https://github.com/ITZproVenom/Arcveil/releases/tag/latest-android-beta">Release notes</a>
    </td>
    <td>
      <h3>🤖 Android Stable</h3>
      <a href="https://github.com/ITZproVenom/Arcveil/releases/download/latest-android/GameStream-release.apk">Download APK</a> · <a href="https://github.com/ITZproVenom/Arcveil/releases/tag/latest-android">Release notes</a>
    </td>
  </tr>
</table>

<sub>All builds are experimental, including stable. Beta never automatically replaces stable. <a href="https://github.com/ITZproVenom/Arcveil/releases">Browse release history ↗</a></sub>

<details>
<summary><strong>Installation & requirements</strong></summary>

### iOS

For the opt-in development build, see [Native streaming and SDR/HDR testing](docs/NATIVE-PLAYER.md).

Download the IPA, sign and install using a compatible sideloading method (such as AltStore or Sideloadly), then sign in to Xbox. The iOS beta requires iOS 26 or later. GitHub Actions artifacts are ZIP archives; the release links above provide the actual IPA.

### Android

Download the signed APK and allow installation from the source. See [Android notes](android/README.md).

GameStream requires an eligible Microsoft account, access to Xbox Cloud Gaming and a supported game. It does not provide games or subscriptions.

</details>

---

## Features

<p align="center"><strong>Designed around the player, not the browser.</strong></p>

<table>
<tr>
<td width="50%">
<h3>🌌 01 / Make it yours</h3>
Native Liquid Glass, accent colours, custom backdrops, card surfaces, motion and responsive portrait/landscape layouts.
</td>
<td width="50%">
<h3>🎮 02 / Take control</h3>
Physical gamepad mirroring, native controller navigation, virtual touch controls, stick inversion, D-pad mapping and rumble.
</td>
</tr>
<tr>
<td>
<h3>⚡ 03 / Tune the stream</h3>
Server selection, resolution and bitrate preferences, reconnect, adaptive quality and H.265 when available.
</td>
<td>
<h3>📚 04 / Your own GameHub</h3>
Browse, search, discover, favourite, queue and revisit games with a native library and cached artwork.
</td>
</tr>
<tr>
<td>
<h3>🎥 05 / Capture the moment</h3>
In-game HUD, screenshots, clip recording, optional microphone input and Xbox guide access.
</td>
<td>
<h3>📊 06 / Know your connection</h3>
Live FPS, bitrate, RTT, jitter, dropped frames, connection tests, session limits and battery warnings.
</td>
</tr>
</table>

<sub>Features shown are from the current iOS development line. Availability depends on the game, device, controller and Xbox service.</sub>

<details>
<summary><strong>More under the hood</strong></summary>

- Regional catalogue, game details and direct launch by product ID.
- Recents, continue playing, lists and activity.
- GameStream-native sharpness, saturation and contrast controls.
- Physical rumble capability tests and optional phone vibration fallback.
- Shortcuts, Spotlight, deep links and diagnostics.

</details>

---

## Native iOS beta

In the [native test build](docs/NATIVE-PLAYER.md), choose **Play native** and look for **Native WebRTC · Metal** on the launch screen. Open the **…** button during a game or **Settings → Native player → Native stream settings** to adjust the player. The five tabs cover streaming, picture, controllers, keyboard and mouse, and statistics. [Control coverage](docs/NATIVE-CONTROLS.md) documents differences from Better xCloud, browser-only features and pending checks. WebKit is reserved for Xbox login. Game playback never falls back to Xbox’s website.

## Controller and touch input

Connect a compatible controller using the device's supported connection method. GameStream mirrors controller input into the Xbox player and provides native navigation and rumble testing.

The iOS beta also includes native virtual touch controls. Touch preferences and the gamepad snapshot are reapplied across navigation and reconnects. You can configure whether touch controls hide when a physical controller is connected.

Open the in-game HUD using the menu button or the configured controller shortcut. If the menu button is hidden, double tap the player. Rumble support varies by hardware and OS.

## Architecture

```text
GameStream/
├── App/           App entry point
├── Core/          Xbox login, stream coordinator, logs
├── Models/        Game model and link parsing
├── Native/        Cloud API, WebRTC, Metal, input and stream settings
├── Services/      Catalogue, library, settings, input, capture, enhancements
├── UI/            Native screens, HUD, touch controls, themes
└── Assets.xcassets/
android/           Kotlin / Jetpack Compose Android app
scripts/           Icon preparation, source checks and page-script tests
.github/workflows/ Build and release automation
project.yml        XcodeGen project definition
```

The iOS beta runs the catalogue, search and active stream natively. See [Architecture](docs/ARCHITECTURE.md) for the login boundary.

## Release channels and CI

| Event | iOS result |
| --- | --- |
| Pull request targeting main | Validate code, run page-script tests, build an IPA and upload a CI artifact. No release promotion. |
| Relevant push to main | Build and publish an iOS beta; refresh `latest-ios-beta`. |
| Manual iOS beta workflow | Build and publish a beta. |
| Manual stable promotion workflow | Promote a selected existing beta IPA to `latest-ios` without recompiling it. |

The stable pointer is not changed by automatic beta builds. Previous beta releases remain available, and the workflow attempts to preserve the previous beta as `ios-known-good` for rollback.

Versions and numeric build numbers are stamped by CI. Check the release notes or the app's About screen to identify the installed build and source commit.

- [iOS beta workflow](.github/workflows/build-ipa.yml)
- [Stable promotion workflow](.github/workflows/promote-stable.yml)
- [Android build workflow](.github/workflows/build-apk.yml)

## Development

### iOS

Requirements: macOS, Xcode 26 with the iOS 26 SDK, XcodeGen, Python 3 and Node.js for the page-script tests.

```bash
python3 -m venv .icon-venv
.icon-venv/bin/pip install pillow
.icon-venv/bin/python scripts/install_icons.py
xcodegen generate
open GameStream.xcodeproj
```

Run the repository checks:

```bash
python3 scripts/scan.py
node scripts/tests/run.js
```

The suite checks Xbox login, native session requests, media, input, the stream menu and archived reference fixtures. Live Xbox playback and HDR output need device tests.

### Android

Download the signed APK and allow installation from the source. See [Android notes](android/README.md).

GameStream requires an eligible Microsoft account, access to Xbox Cloud Gaming and a supported game. It does not provide games or subscriptions.

</details>

---

## Features

<p align="center"><strong>Designed around the player, not the browser.</strong></p>

<table>
<tr>
<td width="50%">
<h3>🌌 01 / Make it yours</h3>
Native Liquid Glass, accent colours, custom backdrops, card surfaces, motion and responsive portrait/landscape layouts.
</td>
<td width="50%">
<h3>🎮 02 / Take control</h3>
Physical gamepad mirroring, native controller navigation, virtual touch controls, stick inversion, D-pad mapping and rumble.
</td>
</tr>
<tr>
<td>
<h3>⚡ 03 / Tune the stream</h3>
Server selection, resolution and bitrate preferences, reconnect, adaptive quality and H.265 when available.
</td>
<td>
<h3>📚 04 / Your own GameHub</h3>
Browse, search, discover, favourite, queue and revisit games with a native library and cached artwork.
</td>
</tr>
<tr>
<td>
<h3>🎥 05 / Capture the moment</h3>
In-game HUD, screenshots, clip recording, optional microphone input and Xbox guide access.
</td>
<td>
<h3>📊 06 / Know your connection</h3>
Live FPS, bitrate, RTT, jitter, dropped frames, connection tests, session limits and battery warnings.
</td>
</tr>
</table>

<sub>Features shown are from the current iOS development line. Availability depends on the game, device, controller and Xbox service.</sub>

<details>
<summary><strong>More under the hood</strong></summary>

- Regional catalogue, game details and direct launch by product ID.
- Recents, continue playing, lists and activity.
- GameStream-native sharpness, saturation and contrast controls.
- Physical rumble capability tests and optional phone vibration fallback.
- Shortcuts, Spotlight, deep links and diagnostics.

</details>

---

## Native iOS beta

In the [native test build](docs/NATIVE-PLAYER.md), choose **Play native** and look for **Native WebRTC · Metal** on the launch screen. Open the **…** button during a game or **Settings → Native player → Native stream settings** to adjust the player. The five tabs cover streaming, picture, controllers, keyboard and mouse, and statistics. [Control coverage](docs/NATIVE-CONTROLS.md) documents differences from Better xCloud, browser-only features and pending checks. WebKit is reserved for Xbox login. Game playback never falls back to Xbox’s website.

## Controller and touch input

Connect a compatible controller using the device's supported connection method. GameStream mirrors controller input into the Xbox player and provides native navigation and rumble testing.

The iOS beta also includes native virtual touch controls. Touch preferences and the gamepad snapshot are reapplied across navigation and reconnects. You can configure whether touch controls hide when a physical controller is connected.

Open the in-game HUD using the menu button or the configured controller shortcut. If the menu button is hidden, double tap the player. Rumble support varies by hardware and OS.

## Architecture

```text
GameStream/
├── App/           App entry point
├── Core/          Xbox login, stream coordinator, logs
├── Models/        Game model and link parsing
├── Native/        Cloud API, WebRTC, Metal, input and stream settings
├── Services/      Catalogue, library, settings, input, capture, enhancements
├── UI/            Native screens, HUD, touch controls, themes
└── Assets.xcassets/
android/           Kotlin / Jetpack Compose Android app
scripts/           Icon preparation, source checks and page-script tests
.github/workflows/ Build and release automation
project.yml        XcodeGen project definition
```

The iOS beta runs the catalogue, search and active stream natively. See [Architecture](docs/ARCHITECTURE.md) for the login boundary.

## Release channels and CI

| Event | iOS result |
| --- | --- |
| Pull request targeting main | Validate code, run page-script tests, build an IPA and upload a CI artifact. No release promotion. |
| Relevant push to main | Build and publish an iOS beta; refresh `latest-ios-beta`. |
| Manual iOS beta workflow | Build and publish a beta. |
| Manual stable promotion workflow | Promote a selected existing beta IPA to `latest-ios` without recompiling it. |

The stable pointer is not changed by automatic beta builds. Previous beta releases remain available, and the workflow attempts to preserve the previous beta as `ios-known-good` for rollback.

Versions and numeric build numbers are stamped by CI. Check the release notes or the app's About screen to identify the installed build and source commit.

- [iOS beta workflow](.github/workflows/build-ipa.yml)
- [Stable promotion workflow](.github/workflows/promote-stable.yml)
- [Android build workflow](.github/workflows/build-apk.yml)

## Development

### iOS

Requirements: macOS, Xcode 26 with the iOS 26 SDK, XcodeGen, Python 3 and Node.js for the page-script tests.

```bash
python3 -m venv .icon-venv
.icon-venv/bin/pip install pillow
.icon-venv/bin/python scripts/install_icons.py
xcodegen generate
open GameStream.xcodeproj
```

Run the repository checks:

```bash
python3 scripts/scan.py
node scripts/tests/run.js
```

The JavaScript tests extract the actual scripts from the Swift source, covering syntax, session configuration, server selection, gamepad mirroring, search and stream commands. Passing CI does not guarantee that Xbox's live web player behaves identically on a device.

### Android

```bash
cd android
./gradlew :app:assembleRelease
```

The Android project uses Kotlin, Jetpack Compose, Material 3 and WebView. See [Android notes](android/README.md) for its build details.

## Troubleshooting

- **Beta not showing:** Check [iOS build status](https://github.com/ITZproVenom/Arcveil/actions/workflows/build-ipa.yml). PR artifacts do not update the public beta release.
- **Missing native menu** — Confirm you installed the native test build. The public release can still use the earlier interface.
- **Stream not starting** — If Xbox requests console authorization, use Microsoft system sign-in in the player. Builds without a registered Microsoft client cannot complete this step. See [Xbox login](docs/NATIVE-PLAYER.md#xbox-login).
- **Touch controls missing:** Review the touch and controller settings and reconnect. Some input modes depend on the game.
- **Reporting bugs:** Include platform, app version, build/commit, reproduction steps and relevant Diagnostics output. Remove account details or sensitive information before sharing logs.

Report issues through [GitHub Issues](https://github.com/ITZproVenom/Arcveil/issues).

## Project documentation

- [Changelog](CHANGELOG.md)
- [Architecture notes](docs/ARCHITECTURE.md)
- [Android notes](android/README.md)
- [Credits](CREDITS.md)
- [MIT License](LICENSE)

## Credits

**Arcveil (formerly GameStream) is created and maintained by Bestin.**

Built with SwiftUI, WebKit, GameController, Jetpack Compose and the open-source ecosystem around Xbox Cloud Gaming. Better xCloud is developed by [redphx](https://github.com/redphx). See [Credits](CREDITS.md) for additional acknowledgements.

Xbox, Xbox Cloud Gaming and associated marks belong to their respective owners.

<p align="center">
  <strong>✦ ARCVEIL</strong><br />
  <sub>Play beyond the console.</sub>
</p>
