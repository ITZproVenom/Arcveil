# GameStream Architecture

GameStream is split around one deliberate boundary: **native app experience vs. cloud streaming session**.

## iOS

```text
SwiftUI
  │
  ├── GameHub
  ├── Search
  ├── Settings
  ├── Library / Favorites / Recents
  └── Controller navigation
        │
        ├── SessionStore
        ├── GameCatalog
        ├── AppearanceStore
        └── ControllerRumble
                 │
                 ▼
          Streaming boundary
                 │
                 ├── MicrosoftAuth
                 ├── SignInWebView
                 ├── StreamPlayerView
                 └── BetterXCloudInjector
                         │
                         ▼
                 Xbox Cloud Gaming
```

### Native layer

The native layer owns the parts of the product that should behave like a normal iOS application:

- navigation
- catalog presentation
- search
- game details
- favorites and recents
- queues and activity
- appearance
- settings
- controller navigation
- physical controller haptics

### Streaming boundary

The WebView is intentionally retained for the pieces that depend on the Xbox web client:

- Microsoft authentication
- Xbox Cloud Gaming playback
- Better xCloud injection
- WebRTC input and stream communication

This boundary keeps the native UI independent from the cloud site's catalog UI while preserving the actual streaming stack.

### Passkeys and Xbox pairing

Arcveil loads Xbox’s device-code page in the same persistent WebKit data store as the player. Users can approve the code on another device. For a passkey on the same iPhone, the user opens Xbox’s verification site in a Safari sheet and enters the displayed code. Microsoft decides which credentials it can offer. This flow does not rely on Arcveil being authorized to use Microsoft’s passkeys directly.

The app never copies a code or imports a Safari session. Closing Safari or returning from the Microsoft account site does not establish streaming access. Arcveil checks for a usable cloud gaming session on the Play origin. After a launch rejection, the player tries one refresh and then offers sign-in with the selected game retained. Only explicit sign-out clears website data.

## Controller rumble

The rumble pipeline is separate from phone haptics:

```text
Xbox Cloud
   ↓
WebRTC input channel
   ↓
GameStream bridge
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

Android follows the same product boundary with Kotlin + Jetpack Compose on the native side and WebView + Better xCloud for the cloud session.

## Guiding principles

1. Keep the native experience fast and predictable.
2. Keep streaming-specific code isolated from native catalog UI.
3. Prefer platform APIs over browser-only workarounds for controller features.
4. Treat stable and beta distribution as separate channels.
5. Keep the repository readable enough that the next change has an obvious home.
