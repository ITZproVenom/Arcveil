# Native controls audit for the iOS beta

The two bundled Better xCloud builds expose 48 global and 32 stream keys. This is a source inventory. Device acceptance is still open. Changing a value in a sheet is only the first check. For each applicable row confirm its effect in a live session, its persistence after relaunch, and its behavior on reset and reconnect.

**Stream**, **Picture**, **Controller**, **Keys** and **Stats** refer to tabs in the native stream settings. **App** refers to standard Arcveil controls or behavior. **Web** identifies a browser or userscript feature with no corresponding page or DOM in the native path. **Excluded** identifies Remote Play. **Gap** requires a decision or working alternative before cutover.

## Global settings

| Key | Area | Native implementation or reason |
| --- | --- | --- |
| audio.mic.onPlaying | Picture | Explicit opt-in at launch with iOS microphone permission. Import never enables it. |
| audio.volume.booster.enabled | Picture | Raise the ceiling from 100% to 600% with the WebRTC audio source gain. |
| block.features | Web | Xbox site chat, social lists, invitation and achievement surfaces are absent. The microphone is independent. |
| block.tracking | App | The native path has no Xbox web analytics scripts. The session requests optional data collection off. Service telemetry can still exist. |
| gameBar.position | Stream | Four corners or hidden. Double-tap video to reopen a hidden menu. |
| game.fortnite.forceConsole | App | Native sessions already send touchInputEnabled false, matching the script’s console request. Confirm the actual mode with a live entitled account. |
| loadingScreen.gameArt.show | Stream | Show the selected game’s hero or poster while connecting. |
| loadingScreen.rocket | Stream | Loading animation switch, subject to Reduce Motion. |
| loadingScreen.waitTime.show | Stream | Display the service estimate during queueing. Missing estimates stay blank. |
| mkb.enabled | Keys | Virtual pad mode with per-key assignments and mouse-to-stick input. |
| mkb.cursor.hideIdle | Web | The script hides the CSS cursor. iPadOS controls its own pointer and auto-hide timing. Verify relative pointer behavior on iPad. |
| nativeMkb.forcedGames | Keys | Enable a game override and choose Native. Server-side support still applies. |
| nativeMkb.mode | Keys | Automatic according to title input metadata, forced native, off or virtual. |
| xhome.video.resolution | Excluded | Home-console Remote Play. |
| xhome.ipv6.prefer | Excluded | Home-console Remote Play. |
| screenshot.applyFilters | Picture | Apply the Metal picture controls to full-resolution SDR PNG captures. |
| server.bypassRestriction | Gap | The web patch changes the forwarded IP header. Arcveil offers only regions returned for the account and makes no access override. |
| server.ipv6.prefer | Stream | Try IPv6 ICE candidates first. The final path depends on ICE connectivity. |
| server.region | Stream | Account region or a per-launch server selected before play. |
| stream.video.codecProfile | Stream | Reorder the offered H.264 profiles. Check the negotiated codec after reconnect. |
| stream.video.combineAudio | Web | Workaround for separate HTML audio and video elements. Audio and video use a single native peer connection. |
| stream.video.maxBitrate | Stream | Offer video AS and TIAS bandwidth ceilings with cellular limits applied. |
| stream.locale | Stream | Send the game language with session creation. |
| stream.video.resolution | Stream | Auto, 720p, 1080p or 1080p HQ requests. The server chooses the actual size. |
| stream.video.preventResolutionDrops | Stream | Rate-limit resolution requests when decoded height drops below the selected target. |
| touchController.autoOff | Controller | Hide the touch pad when a physical pad connects. |
| touchController.opacity.default | Controller | Pad opacity and the in-game layout editor. |
| touchController.mode | Controller | Hidden, on supported games or every game. Verify the title capability list. |
| touchController.style.custom | Controller | Edited pad palette, including muted and white. Arcveil stores portrait and landscape layouts separately. |
| touchController.style.standard | Controller | Unedited pad palette. Verify the touch layout, including multi-touch. |
| ui.controllerFriendly | App | Standard native controls, iOS controller interaction, and optional double-View menu shortcut. Verify D-pad navigation on hardware. |
| ui.controllerStatus.show | Stream | Controller name or touch status in the full menu. |
| ui.feedbackDialog.disabled | Web | No post-play website survey. Xbox in-game prompts stay interactive. |
| ui.gameCard.waitTime.show | Stream | Fetch visible game wait badges from the selected region with a two-minute cache. |
| ui.hideSections | Stream | Hide individual native home shelves. Xbox website social and news modules are absent. |
| ui.systemMenu.hideHandle | Stream | Hide the menu button while keeping a double-tap fallback. |
| ui.imageQuality | Stream | Select thumbnails or full-resolution cover art. |
| ui.layout | Web | The website’s TV and desktop breakpoints do not apply. SwiftUI adapts to the iPhone and iPad window. |
| ui.reduceAnimations | App | Arcveil interface motion and iOS Reduce Motion. |
| ui.hideScrollbar | Web | Website scrollbar CSS has no target. Native scrolling uses iOS indicators. |
| ui.streamMenu.simplify | Stream | Compact mode hides the information header and keeps the actions. |
| ui.splashVideo.skip | App | No Xbox website splash. Arcveil’s opening animation can be disabled in Appearance. |
| ui.theme | App | Arcveil appearance and menu theme. Stream controls use dark presentation. |
| version.current | Web | Userscript version bookkeeping. |
| version.lastCheck | Web | Userscript update timestamp. |
| version.latest | Web | Latest userscript release. |
| bx.locale | Web | Userscript translation selector. Native menu text currently uses English. |
| userAgent.profile | Web | No browser user agent in native playback. |

## Stream settings

| Key | Area | Native implementation or reason |
| --- | --- | --- |
| audio.volume | Picture | Stream gain, mute, and volume shortcuts. |
| controller.pollingRate | Controller | Stick report interval, 4–60 ms. Buttons are event-driven. |
| controller.settings | Controller | Named per-slot presets for remapping, disabling, Xbox-button shortcuts, stick dead zones, trigger ranges and motor strength. |
| deviceVibration.intensity | Controller | Device effect scale combined with the selected controller profile. |
| deviceVibration.mode | Controller | Automatic fallback, on or off. Rumble also has a master switch. |
| keyboardShortcuts.preset.inGameId | Keys | Named shortcuts. Check collision priority over game keys. |
| localCoOp.enabled | Controller | Up to four native slots subject to title support. Test hot-plug and disconnect. |
| mkb.p1.preset.mappingId | Keys | Primary key map and mouse-to-stick tuning. |
| mkb.p1.slot | Keys | Virtual player assignment. |
| mkb.p2.preset.mappingId | Keys | Optional second map on the same keyboard. |
| mkb.p2.slot | Keys | Independent second player slot or Off. |
| nativeMkb.scroll.sensitivityX | Keys | Horizontal scroll scaling. |
| nativeMkb.scroll.sensitivityY | Keys | Vertical scroll scaling. |
| stats.colors | Stats | Connection quality colors. |
| stats.items | Stats | Clock, play time, battery, ping, jitter, resolution, FPS, bitrate, decode time, lost packets, dropped frames, bytes received and sent, codec, dynamic range, displayed FPS, render p95 and replaced frames. |
| stats.opacity.all | Stats | Whole HUD opacity. |
| stats.opacity.background | Stats | HUD background opacity. |
| stats.position | Stats | Six alignment points. |
| stats.quickGlance.enabled | Stats | Hold the visible menu button to glance at the HUD. |
| stats.showWhenPlaying | Stats | Show on first presented frame and channel readiness. |
| stats.textSize | Stats | Adjustable monospaced text. |
| video.brightness | Picture | Brightness before transfer conversion. |
| video.contrast | Picture | Contrast before transfer conversion. |
| video.maxFps | Picture | Cap presentations at the display link with an uncapped option. |
| video.player.type | Web | HTML video, WebGL and WebGPU choices are replaced by the native VideoToolbox and Metal path. |
| video.position | Picture | Five vertical placements for the video viewport. |
| video.player.powerPreference | Web | Browser graphics-adapter selection does not apply to the system Metal device. Frame limit and filter quality control GPU work. |
| video.processing | Picture | Contrast-adaptive sharpening or unsharp masking. |
| video.processing.mode | Picture | Four-neighbor or higher-quality diagonal filtering. |
| video.ratio | Picture | Source, fill crop, stretch, and explicit ratios. Imported web fill maps to stretch. |
| video.saturation | Picture | Chroma scaling. |
| video.processing.sharpness | Picture | Sharpness level with zero disabling the extra samples. |

## Verification still required

- Verify representative game-specific touch layouts, virtual input, iPad pointer capture, multi-controller rumble and every shortcut with physical devices. Native touch currently sends a virtual gamepad. Xbox-authored touch overlays and raw touch-only games have no verified equivalent.
- Confirm the supported server and edition options for entitled accounts. Keep the web player accessible until the region gap above and any other missing cloud behavior are resolved.
- Check the app’s standard shortcuts and the native menu together. Website-only links, such as the browser’s achievement lookup, do not launch from the native player.
- The inventory test compares the key sets and scopes of both pinned scripts with the tables. It cannot establish gameplay parity.
