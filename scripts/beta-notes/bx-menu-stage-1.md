### Better xCloud (legacy player)
- Recover when the native settings API silently fails to open its dialog, using the upstream header control as a fallback.
- Confirm that the real settings panel is visible before reporting success; fall back to the upstream back action if closing fails.
- Added regression tests for hidden, offscreen, missing, and stalled settings dialogs. Modern Xbox website compatibility is not included in this stage.
