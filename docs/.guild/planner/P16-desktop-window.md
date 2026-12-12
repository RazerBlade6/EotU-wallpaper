# Technique: a window behind the desktop icons

The animation is drawn in an ordinary borderless window per display, placed at the desktop window level behind the icons, using only public macOS APIs. Rejected: the private `com.apple.wallpaper` extension point, which would also cover the lock screen and Mission Control but is undocumented and can break with any macOS update.

## Consequences

- macOS has no public live-wallpaper API (checked in the macOS 27 SDK: the Wallpaper frameworks are private only).
- The lock screen, login window, Mission Control overview and the "Show Desktop" state show the real macOS wallpaper, and the menu bar takes its tint from it. The still image from P10 is what makes these match.
