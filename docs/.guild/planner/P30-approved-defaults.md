# Approved design and filled-in details

At the end of the planner session the user was shown a summary of the design and ten details the planner had filled in without asking, and approved them all ("Approve, write the plan"). The full design is in `docs/PLAN.md`.

The ten details:

1. The eye's hole sits at the exact centre of each display, sized relative to the display's shorter side; the rest size is a tuning slider.
2. Listening stops whenever the wallpaper is paused or hidden, so the purple indicator disappears then too.
3. The menu holds Pause/Resume, Start at Login, Audio Access… and Quit; holding Option adds Tuning…, Save Still Image…, Copy Diagnostics and the version.
4. The app must live in the Applications folder, or Start at Login will not work.
5. The friend receives a zip with a short read-me covering "Open Anyway", the audio prompt and saving the still; updates are sent the same way.
6. Colour is drawn in Display P3 for a more vivid violet on the MacBook displays.
7. Calls, videos and alert sounds also drive the wallpaper, since it hears everything the Mac plays.
8. No network use, and nothing is recorded or saved from the audio.
9. The unconfirmed macOS behaviours are tested on the development Mac before the visuals are built.
10. Performance is measured inside the app as drawing time per frame, since Xcode's profiler is not available.
