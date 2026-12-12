# Battery: pause automatically, resume by hand at full quality

When the Mac switches to battery power or to Low Power Mode, the wallpaper pauses itself. The user can resume it from the menu bar, and when they do it plays at normal speed and frame rate, not a reduced one. _Inferred_: a constantly animating wallpaper costs battery life, so the default away from power should be to spend nothing; but when the user deliberately asks for it, they should get the full experience rather than a degraded version.

## Consequences

- There is no in-between "reduced" mode: the wallpaper is either paused or running at full quality.
- A manual resume on battery overrides the automatic pause and has to stick, rather than being paused again a moment later.
- Not yet decided: whether it resumes by itself when power returns, and what is shown on screen while paused.
