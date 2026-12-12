# Audio source: whatever the Mac is playing

The wallpaper reacts to the Mac's own audio output (Spotify, Apple Music, browser, games, anything routed to the speakers or headphones), not to the microphone. _Inferred_: the user described it as a "music motion" wallpaper, so it should follow the music being played regardless of which app plays it, and should not be disturbed by room noise or voices, or go dead when headphones are in use.

## Consequences

- Capturing system output on macOS needs a system-audio permission from the user on each Mac, and the available capture method depends on the macOS version. This constrains the platform and tooling choice.
