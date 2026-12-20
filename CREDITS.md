# Credits

## GameStream

**Created and maintained by Bestin.**

GameStream is an independent client project focused on giving Xbox Cloud Gaming a clean native application experience.

### Contributors

- **Bestin** — creator, maintainer, direction and testing.

### Built with

- SwiftUI and the iOS SDK
- GameController and Core Haptics
- WebKit / WKWebView
- Kotlin and Jetpack Compose
- Better xCloud
- XcodeGen

### Third-party code

- [Better xCloud 6.7.13](https://github.com/redphx/better-xcloud/releases/tag/v6.7.13) by redphx. The iOS beta includes the verified userscript and adapts its settings components for the current player. [MIT license and credits](GameStream/Resources/BetterXCloud-LICENSE.txt).

- **Prismal** by Saurav Sajeev — the Android liquid-glass rendering (MIT licence).
  Vendored under `android/app/src/main/java/com/styropyr0/prismal/`, with its
  licence alongside it. It draws the backdrop blur, the refraction and the
  specular rim that the Android interface is built from.

- GitHub Actions

### Acknowledgements

GameStream uses and integrates with open-source projects and platform technologies. Their respective names, licenses, and terms remain with their owners.

- **Better xCloud** for the userscript and streaming enhancements.
- **Apple** frameworks for the native iOS application, controller input, haptics, WebView, and SwiftUI.
- **Android / Jetpack Compose** for the Android application layer.
- **GitHub Actions** for automated builds and release packaging.

### Creator note

GameStream started as a small cloud-gaming client and has grown through many iterations of UI, streaming, controller, catalog, and stability work.

**Made with ♥ by Bestin.**

## Native iOS player

- [iGreenLight](https://github.com/andreencar/iGreenLight/tree/368b55f145705cddddf900bf67e78dba8738e2b7) by Andre Encarnacao, MIT. The session protocol, channel handling and VideoToolbox decoder adapt this work. See [the bundled notice](GameStream/Resources/iGreenLight-LICENSE.txt).
- [Starfold](https://github.com/JarvanSun/Starfold/tree/6a72044240a8e47307280651867976297011bc5f) for documentation of the Xbox streaming protocol.
- [WebRTC](https://webrtc.org/), distributed by [stasel/WebRTC](https://github.com/stasel/WebRTC/releases/tag/159.0.0). See [the bundled license](GameStream/Resources/WebRTC-LICENSE.txt).
