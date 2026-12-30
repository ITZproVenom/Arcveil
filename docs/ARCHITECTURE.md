# GameStream Architecture

## iOS beta

SwiftUI owns the library, catalogue, search, settings, controller navigation and the player interface. The [native player](NATIVE-PLAYER.md) has a single launch path.

```text
Xbox web login or registered Microsoft system sign-in
    ↓
XboxAuth → short-lived Xbox cloud login
    ├── NativeGameCards → cloud titles and queue estimates
    └── StreamCoordinator → NativeStreamSession
            ├── XboxStreamingAPI → session, SDP, ICE, keepalive
            ├── NativePeer → WebRTC media and data channels
            ├── NativeVideoRenderer → Metal
            └── NativeInput → GameController, touch, mouse and keyboard
```

### Sign-in boundary

Only Xbox sign-in and its session check create WebKit views. Login uses persistent Microsoft and Xbox website data. The isolated login script completes the Xbox offering exchange on the verified Play origin. Only a scoped streaming response with validated Xbox endpoints reaches the native client. Sign-in windows block cloud session provisioning. The registered system sign-in option uses an iOS authentication sheet, PKCE and the device-only Keychain.

For Xbox pairing, a Safari sheet opens the verification site on the same device or the user can enter the displayed code on another device. Closing Safari never establishes access. Arcveil requires an Xbox cloud login before opening a session. If renewal is needed, it keeps the selected game while the login sheet is open. A separate console transfer challenge requires a registered, authorized login.

The five-tab [native settings menu](NATIVE-CONTROLS.md) replaces the browser controls. Historical page contracts live under `scripts/tests/legacy` and the old userscripts are excluded from the app bundle.

## Controller rumble

The rumble pipeline is separate from phone haptics:

```text
Xbox Cloud
   ↓
WebRTC input channel
   ↓
NativeInput
   ↓
ControllerRumble
   ↓
GameController / Core Haptics
   ↓
Physical controller
```

The Settings test controls exercise the physical controller path directly.

## Release channels

### Stable

`latest-ios` is the normal iOS release pointer.

### Beta

`latest-ios-beta` is the testing channel for experimental and in-development iOS work.

Experimental changes must not replace the stable pointer.

## Android

Android uses Kotlin + Jetpack Compose on the native side and WebView + Better xCloud for the cloud session.

## Guiding principles

1. Keep the native experience fast and predictable.
2. Keep streaming-specific code isolated from native catalog UI.
3. Prefer platform APIs over browser-only workarounds for controller features.
4. Treat stable and beta distribution as separate channels.
5. Keep the repository readable enough that the next change has an obvious home.
