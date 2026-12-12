# Confirmed defaults: login, power, paused state, settings, sharing, art, done

At the end of the ideaman session the user was shown a list of assumptions and confirmed all of them ("Yes, all good"). All reasoning below is _Inferred_; the user confirmed the decisions, not the reasons.

- **Starts at login**, with a "Start at login" toggle added to the menu alongside pause/play and quit. A wallpaper is expected to simply be there after a restart.
- **Resumes by itself when power returns**, but only if it paused itself (see I10). If the user paused it by hand, it stays paused. The app should never override a deliberate choice.
- **While paused it shows a still frame** of the eye on black, not a blank screen or the normal macOS wallpaper. The desktop should look the same paused as running, just motionless.
- **No settings screen.** The look is tuned during development and both users get the same wallpaper. With two users who only want the result, configurability is cost without benefit.
- **Shared directly, not through the App Store.** The user sends the app to their friend, who approves it on first open and grants the system-audio permission once. Store distribution is far more effort than two machines justify.
- **The existing image is the eye**, used as it is with no redrawing. Whether the PNG or the SVG is the better source is left to the planner.
- **Done means** it runs on both Macs and does everything described in `docs/PLAN.md`.
