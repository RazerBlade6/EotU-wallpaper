# Listening: Core Audio process taps

System audio is captured with Core Audio process taps (a global stereo tap that excludes the app's own process, read through a private aggregate device). Rejected: ScreenCaptureKit audio, which needs the full Screen Recording permission, may ask for periodic re-approval and runs a video pipeline.

## Consequences

- Needs the `NSAudioCaptureUsageDescription` key and a one-time grant under "System Audio Recording Only".
- macOS shows a purple indicator while the app is listening; the user accepted this. It cannot be turned off.
- Tap APIs are unchanged between the macOS 26.5 and 27.0 SDKs.
- Unverified and to be tested early: that tapped audio is taken before the system volume and mute (P07 depends on it).
