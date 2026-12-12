# Shape: a native Mac app with a menu bar icon

The wallpaper is a small Mac-native background app that draws the animation behind the desktop icons, controlled from a menu bar icon with options to pause/play and quit. The user confirmed this was the shape they already had in mind. _Inferred_: macOS has no built-in way to add custom live wallpapers, and web-based wallpaper tools cannot hear system audio (see I01), so a native app is the only shape that meets the requirements; a menu bar icon is the natural control surface for an app with no window.

## Considered Options

- Screensaver: only shows when the Mac is idle, so it is not a wallpaper.
- Web page inside an existing wallpaper app: cannot capture what the Mac is playing.

## Consequences

- The menu is deliberately minimal: pause/play and quit. Anything beyond that (start at login, settings) is not yet decided.
