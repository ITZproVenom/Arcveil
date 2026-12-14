### Streaming efficiency

- Stop polling for physical controller input when none is paired. Touch remains event-driven and paired controllers keep their 16 ms sampling interval.
- Reuse unchanged gamepad readings and skip launch-page layout scans during play. Sample stream statistics every five seconds with the HUD closed and every second when visible. Video quality, frame rate and bitrate settings stay unchanged.
- Check hardware support for H.264 and HEVC in the player’s enhancements panel. WebKit’s live decoder efficiency appears separately when available.

### Streaming and controls

- Wait for a live game frame before adding a title to Recents or removing it from Up next. Trailers and hidden error dialogs no longer end the launch sequence.
- Advance the launch indicator as Xbox connects. Show the Xbox page to answer a prompt, or cancel even while that page is open.
- Retry persistent WebRTC disconnects when automatic reconnection is enabled. Ignore brief network handoffs and discard old player messages on reconnect.
- Start the native touch pad automatically in Every game mode on the standard player. Restore controller connection events and respect automatic hiding when a controller connects.
- Clear the last server override when you choose automatic selection. Update queue estimates from JSON responses and report FPS when WebKit only supplies frame counts.

### Discover and library

- Combine local and live matches in one ranked list. Keep brief results from virtual grids, ignore duplicate cards and keep saved matches visible during a live search failure.
- Use the selected catalog market for native requests and separate its cache. Keep cached details for listed games when a response is incomplete.
- Wait for sign-in and the catalog on cold-start Shortcuts. Send ambiguous titles to Discover. Include archived sessions in lifetime counts and queue estimates.

### Session and recording reliability

- Preserve the current session on failed sign-in checks and avoid clearing account data on temporary redirects.
- Release the hidden catalog page while streaming and downsample large artwork before displaying it.
- Keep late recording chunks out of subsequent clips and prevent the stats panel from pausing an entire ReplayKit recording.

Xbox availability depends on the account and region. Better xCloud still requires the legacy player.
