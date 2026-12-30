# Native Xbox streaming in the iOS 26 beta

The iPhone and iPad build from this branch uses native playback for every game, retry and reconnect. **Play native** opens a screen labeled **Native WebRTC · Metal**. The same label appears in the expanded in-game menu, next to the current color mode. A beta installed before this change can still use the old player. Confirm the commit in Diagnostics.

## Xbox login

Without an app registration, the sign-in window is the only web interface. The login check runs on the visible Xbox document. Opening the sign-in sheet cancels any background restore. If Xbox rejects cloud access, use **Check** to retry after resolving the issue. The Xbox account grant stays on the verified Xbox origin. Login completes only after Xbox returns a short-lived streaming grant and a trusted regional endpoint. The app retains the streaming grant in memory and closes the login view. The catalogue, session, queue, signaling and keepalive use native HTTP requests. If a grant expires during launch, **Reconnect Microsoft account** opens login again and retains the game selection.

**Continue with Microsoft** opens Microsoft’s hosted email and password form when web sign-in is selected. If Microsoft offers several methods, use **Sign-in options → Use your password**. Microsoft controls the available methods and any additional verification. Arcveil never asks for your password itself. The account page returns you to Xbox automatically. If necessary, tap **Continue to Xbox** and sign in there to finish. **More options → Xbox sign-in** opens the Xbox page directly. Both use the same saved web session.

For a saved passkey, choose **More options → Use a saved passkey** or **Use a saved passkey** in the Xbox window. Remember the Xbox code and tap **Continue on this device**. Enter the code on Microsoft’s site and choose your passkey under **Sign-in options** if prompted. iOS handles Face ID, Touch ID or the device passcode. Microsoft controls when a passkey is offered. Arcveil cannot request a Microsoft passkey directly in its embedded browser because [Apple requires a matching associated domain](https://developer.apple.com/documentation/authenticationservices/supporting-passkeys).

Keep the pairing page open while approving. Xbox must confirm cloud access before the app signs in. Cancelling the system sheet should leave the original Xbox page available. To retry in Safari, select **Verify in Safari** in the sign-in menu. On another device, use xbox.com/tvsetup.

**More options → Private sign-in** opens Xbox code pairing in a temporary sign-in window. Approve only the code on your screen at xbox.com/tvsetup. The app keeps this session in memory and leaves the saved Xbox login intact. Sign out or quit to end the private session. On relaunch the saved account may be restored.

Some Xbox sessions return **ReadyToConnect** before streaming. This state requires a separate Microsoft grant to connect the cloud console. Web sign-in and passkey pairing give Arcveil catalogue access but cannot supply that grant. A build without a Microsoft client ID cannot start these sessions. Repeating web sign-in or changing your subscription won’t add that capability.

When the build has a registered Microsoft client, choose **Use Microsoft system sign-in** in the player. Arcveil releases the previous reservation before offering this action. Cancelling keeps your web login. On success Arcveil starts a new session for the selected game with the Microsoft account you chose. Microsoft must authorize the app for Xbox transfer. Sessions that go straight to **Provisioned** skip this step. There is no web playback fallback.

Keep stable releases separate pending live access, [control parity](NATIVE-CONTROLS.md) and device verification. Android and home-console Remote Play are outside this change.

## Try the display without a Microsoft registration

1. Install a signed copy of the draft build. On the sign-in screen choose **More options → Test SDR and HDR**. The same button appears under **Settings → Native player**.
2. Choose SDR, PQ or HLG. Each pattern contains eleven steps and a smooth ramp. Confirm the reported input bit depth, primaries, transfer and output. Go back to SDR and look for lingering brightness changes or black crush.
3. Choose **Movie…** to open a local reference video from Files. This silent test reads a video track with AVAssetReader. It requests P010 for confirmed 10-bit HEVC configurations and NV12 otherwise. Test clips stay on the device. The harness shares the player’s Metal renderer. It does not exercise the network decoder or establish that Xbox sends HDR.
4. **Stream settings** opens all five native tabs. Preferences live on the device. The beta does not open Xbox storage to import web player settings.

## Optional system sign-in

Use Arcveil’s own Microsoft public application registration for personal accounts. Register the iOS redirect URI `com.arcveil.app.auth://oauth` and confirm that the app is authorized for Xbox Live, cloud gaming offerings and console transfer. The registration’s client ID is a public UUID. Never put a client secret, password, cookie or token in the app, repository, Actions variables or issue reports.

For CI, set the optional repository variable `ARCVEIL_MICROSOFT_CLIENT_ID`. For local development, set the build setting with the same name on the GameStream target or pass it to xcodebuild after generating the project.

```bash
xcodegen generate
xcodebuild -project GameStream.xcodeproj -scheme GameStream \
  -destination 'generic/platform=iOS' \
  ARCVEIL_MICROSOFT_CLIENT_ID="$ARCVEIL_MICROSOFT_CLIENT_ID" \
  CODE_SIGNING_ALLOWED=NO build
```

Use the Xcode signing team and a matching callback registration for installed test builds. An empty, malformed or all-zero ID keeps native sign-in disabled.

- Choose **More options → Use iOS system sign-in** on the welcome screen or in **Settings → Native player**. Switching login methods clears the in-memory session, region and title data. Each login method keeps its own credentials. Sign out of each separately to clear both.
- For Microsoft device codes, enable public client flows in the same registration and select the code option. Only approve the displayed code on Microsoft’s site. Check that closing the sheet stops polling and that an expired code can be replaced. Both Microsoft methods require Xbox Cloud Gaming access.
- Continue in the iOS ASWebAuthenticationSession sheet. Check cancellation, a fresh sign-in and a cold restart. Arcveil checks the exact callback and state, exchanges a PKCE code, then checks Xbox user authentication, XSTS, GSSV offering and trusted regional origins. Only the rotating refresh credential goes into the device-only Keychain. The sheet uses an ephemeral session.
- Launch a game available to the account. Verify the native catalogue, region, queue, grant for console transfer, SDP, ICE, data channels, audio and displayed frames. The cloud login alone does not establish that console transfer is allowed. Playback starts after the messaging handshake, open control and input channels, and the first presented Metal drawable.
- Check expired-token recovery, grant denial, unsupported title, an interrupted queue, Wi-Fi changes, background and foreground, and retry. Confirm that **Leave stream** disconnects, **Quit game** requests server termination and cancelled launches clean up allocated sessions. Test sign-out and re-entry. Do not copy raw network responses into diagnostics.
- Check that choosing Xbox web sign-in changes only login. Both methods should show **Native WebRTC · Metal** when launching a game.

## What the video path does

The pinned WebRTC package supplies peer connections and the default H.264 decoder. Arcveil offers HEVC with a hardware VideoToolbox decoder. It reads the HEVC parameter sets, preserves 10-bit video and color attachments, and forwards mastering display and content-light data when present. Decoder availability, negotiated codec and Xbox’s source transfer function are separate conditions.

Metal samples the two YCbCr planes with their range and matrix. It converts primaries into linear Display P3, uses a floating-point layer, and enables EDR only for a confirmed 10-bit PQ or HLG signal on a capable display with Core Animation support. The SDR fallback tone maps HDR. Missing metadata, HEVC alone, a wide gamut and a bright screen do not trigger HDR. The output label describes the selected pipeline. Available headroom varies with brightness, ambient light, power state and display.

The renderer retains the newest pending frame and limits GPU work to two submissions. **Stats** separates network and decode metrics from displayed FPS, replaced pending frames and render p95. The latter measures the 95th percentile from decoded-buffer arrival at the renderer to drawable presentation. It excludes network, controller and decode time. Captures are SDR PNGs. Screen recordings use ReplayKit and can include touch controls. Neither is proof of HDR output.

## Acceptance record

Run **node scripts/tests/run.js** for the offline suite and **python3 scripts/scan.py** for the project scan. CI archives the app and checks packaged dependencies. The following rows still require signed builds and real equipment.

| Device | 8-bit SDR and 10-bit SDR | Confirmed PQ and HLG | Live Xbox, input and network | Sustained performance |
| --- | --- | --- | --- | --- |
| iPhone with EDR | Pending | Pending | Pending | Pending |
| iPhone with SDR output | Pending | Pending SDR tone mapping | Pending | Pending |
| iPad with EDR | Pending | Pending | Pending | Pending |
| iPad with SDR output | Pending | Pending SDR tone mapping | Pending | Pending |

For each row record the device, display, OS, beta build, game, region, negotiated codec, transfer, resolution, bitrate and network conditions. Compare against the previous web build using the same scene, quality settings and network. Alternate the order of at least three paired runs. Measure first-frame time separately from queue time. Use high-frame-rate video of the controller and screen for controller-to-photon median and p95. Compare small text, motion and dark-detail crops with filters off, then with sharpening enabled. Check audio sync and clipping, sustained FPS, decode time, replaced and dropped frames, heat and battery over a 30-minute session. Do not claim a latency or quality improvement without measurements.

Verify rotations, window resizing, headroom changes, HDR-to-SDR transitions, microphone permission, simultaneous pads, keyboard and mouse, touch controls, haptics, screenshots, recording and all [applicable menu rows](NATIVE-CONTROLS.md). Record outstanding gaps before promotion to stable.
