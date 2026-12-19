# Eye of the Universe

A music-reactive animated wallpaper for macOS that draws the Eye of the Universe behind the desktop icons. It is a small native app, written in Swift and Metal, that lives in the menu bar.

Status: the first six milestones are done, and the outcomes of the platform checks, including what is carried forward, are in `docs/CHECKS.md`. The app is a signed menu-bar app with a self-test, at version 0.2.0. It draws the eye in violet on black at 60 fps on each display, behind the desktop icons: sharp, with a soft glow, at rest while nothing plays, and warped (a liquid wobble, shockwave rings and a bulge), with rays and with sparks streaming outward, as the Director moves one shared scene with the audio. It listens to the Mac's audio by itself, rebuilds the listener when the output device changes or the Mac wakes, and measures the delay from sound to screen. Milestone M6, the wallpaper's behaviour, is complete. The app pauses and resumes from the menu, and by itself on battery power and in Low Power Mode, settling to a still of the eye at rest. Drawing pauses on a display whose wallpaper is hidden, under an app in full screen or while the display sleeps, and listening stops when no display is visible. The menu bar icon is a silhouette of the eye, dimmed while paused; the menu has a status line when the app has paused itself or cannot hear audio, Pause / Resume, Start at Login (on by default from the Applications folder) and Audio Access…. Opened with Option held, it also has the tuning panel, Save Still Image… (a matching still for the lock screen), Copy Diagnostics and the version. The app has its own icon. M7, bells and whistles, is under way: the performance check and Save as Default are done, and next are a switch for every effect in the tuning panel, extra effects and extra features. M8 is hardening. The design is in `docs/PLAN.md` and the steps are in `docs/ROADMAP.md`. Requested changes to the look are tracked in `docs/TUNING.md`.

## Requirements

- An Apple silicon Mac on macOS 26.
- The Xcode Command Line Tools. Full Xcode is not needed.
- The Swift 6.4.3 toolchain, managed by swiftly and pinned by `.swift-version`.
- No third-party dependencies.

The Command Line Tools' own Swift 6.4 can build the package, but its `swift test` cannot find the Swift Testing macro plugin unless given `-Xswiftc -plugin-path -Xswiftc /Library/Developer/CommandLineTools/usr/lib/swift/host/plugins/testing`. The swiftly toolchain is therefore the standard one.

Which Swift a shell picks up depends on its path. `swift --version` shows it: 6.4.3 is the swiftly one. `~/.swiftly/bin/swift` always names the swiftly one explicitly.

## Build and test

```
swift build
swift test
```

`swift build` makes a debug build. `swift test` runs the tests, which use Swift Testing; there is no XCTest on this setup. With the environment variable `EYE_RENDER_DUMP` set to a directory, the stencil render tests also write their frames there as PNGs, which is how renders are inspected without a screenshot.

```
swift run EyeOfTheUniverse
```

This runs the bare binary as a menu-bar app straight from the build folder. It keeps running until quit from its menu, so the command returns only then.

```
swift run EyeOfTheUniverse --selftest
```

This compiles the bundled shaders, builds the composite pipeline, loads the bundled eye stencil, builds its distance field and the texture for it, loads the baked routes through the eye's maze, and exits. On success it exits with status 0 and prints a `selftest: passed (...)` line, which gives the time taken by each part, for example `selftest: passed (shaders compiled in 0.3 ms; distance field made in 27.7 ms: decode 9.9, transform 16.6, texture 1.3; 48 maze routes loaded)`. On failure it exits with status 1 and prints a `selftest: failed: ...` line on standard error. It works while the app is running and shows no menu-bar item.

## Bake the maze routes

```
scripts/bake-maze-routes.sh
```

This builds a release build and runs it with `--bake-maze-routes <path>`, which finds the routes through the eye's maze and writes them to `Sources/EyeOfTheUniverse/Resources/maze-routes.bin`. The app loads that file at launch instead of searching for the routes. Run it when the stencil or the search (`MazePaths`) changes, and commit the file it writes. The flag can also be given to the binary directly with any path; it fails, and writes nothing, if the stencil has no route.

## Bundle and sign

```
scripts/bundle.sh
```

This can be run from any directory. In order, it:

1. builds a release build;
2. creates `build/Eye of the Universe.app` afresh, from the binary, `support/Info.plist` and the SwiftPM resource bundles (in `Contents/Resources`);
3. signs the app and verifies the signature;
4. runs the assembled app's `--selftest`;
5. prints the app's path as its last line.

`build/` is git-ignored.

Signing uses the certificate named "Eye of the Universe Signing", with the hardened runtime. Making that certificate is described in [Making the certificate](#making-the-certificate). With the certificate, the audio permission carries over from one build to the next (check 2).

- If no certificate with that name exists, the script prints a warning and signs ad-hoc instead. An ad-hoc signed app runs, but its identity changes with every build, so macOS will ask for the audio permission again after every rebuild.
- If the certificate exists but signing with it fails, the script stops with an error rather than falling back.

Two environment variables change its behaviour:

- `SWIFT=...` chooses the Swift to build with. By default the script uses `~/.swiftly/bin/swift` when it exists, otherwise `swift` on the path.
- `SIGN_IDENTITY=...` names a different certificate. `SIGN_IDENTITY=-` signs ad-hoc on purpose.

To inspect a signature:

```
codesign -dv --verbose=2 "build/Eye of the Universe.app"
codesign --verify --strict --verbose=2 "build/Eye of the Universe.app"
```

The version number is edited directly in `support/Info.plist` (`CFBundleShortVersionString` and `CFBundleVersion`). The bundle identifier is `local.eotu.wallpaper` and must never change, because the audio permission and the login item are tied to it.

## Run

```
open "build/Eye of the Universe.app"
```

There is no Dock icon and no ordinary window. Each display's desktop shows the eye behind the icons, in place of plain black: the eye sharp and in its violet on black, with a soft glow, at rest while nothing plays, and moving with the audio while it is listening. Clicks still reach Finder. A small silhouette of the eye appears in the menu bar, dimmed while the wallpaper is paused; its menu has a "Pause" / "Resume" item, a "Start at Login" item, an "Audio Access…" item that opens the page of System Settings holding the audio permission, and "Quit Eye of the Universe", which brings the normal wallpaper back. Opened with Option held, the menu also shows "Tuning…", "Save Still Image…", "Copy Diagnostics" and the app's version. The lock screen, Mission Control and the widget adding and moving mode show the real macOS wallpaper.

To see the frame rate, run the bundled binary in a terminal with the development flag `--stats`:

```
"build/Eye of the Universe.app/Contents/MacOS/EyeOfTheUniverse" --stats
```

It prints one line per display about once a second to standard output, for example:

```
display 1: 60.0 callbacks/s, 60.0 frames/s, interval 16.7–16.7 ms, screen max 120 Hz, drawable bgr10a2Unorm 3600x2338
```

The app listens by itself while it is running, once the wallpaper has drawn (or after two seconds). It taps everything the Mac plays except the app itself, and the first time, macOS raises a permission prompt for audio capture, which must be allowed. While the app is listening, the purple recording indicator shows in the menu bar.

"Pause" in the menu stops the wallpaper, and the item then reads "Resume". A pause lets the eye ease to its rest pose over about a second, stops listening, and then stops drawing. "Resume" eases it back in over about half a second and starts listening again. The app also pauses itself when the Mac goes on battery power or Low Power Mode turns on, and resumes when power returns, unless you paused it by hand; a pause by hand ends only with "Resume". If it is launched on battery power or in Low Power Mode, it starts paused, showing the resting eye.

Start the bundled app with `open` or from Finder. macOS raises the permission prompt against the app that launched the process, so a binary run directly from a terminal may be attributed to the terminal. For trials from a terminal, add the development flag `--no-listen`: nothing is listened to at all, and no prompt is raised. To see the output of `--stats` from an app opened with `open`, send its standard output to a file:

```
open --stdout <file> "build/Eye of the Universe.app" --args --stats
```

To look at the eye in an ordinary window instead of behind the icons, run the bundled binary with the development flag `--window`:

```
"build/Eye of the Universe.app/Contents/MacOS/EyeOfTheUniverse" --window
```

This opens one resizable window, "Eye of the Universe Preview", in place of the desktop windows; closing it quits the app. The rest is as in the normal mode, including the menu-bar item and the other flags. Only one instance runs at a time, so a running wallpaper must be quit first.

To see the eye move, play something. To see it move without playing anything, add the development flag `--test-signal`, in the desktop mode or with `--window`: it feeds the analysis a synthetic 32-second loop of silence, a quiet intro, a groove, a loud passage and a fade instead of the system audio, makes no sound and needs no permission. It is listened to by itself, like the real audio, so `--no-listen --test-signal` listens to nothing. The old `--demo` flag is gone, and so is `--listen`, which was needed before the app listened by itself. In silence, the eye idles: a faint glow, slow flow and a few sparks.

While the permission prompt is up the app is frozen: the wallpaper is visible behind it but does not move, and the menu does not respond until it is answered. This happens once, on the first run.

With `--stats`, `playback:` lines show the state. At launch there is `playback: running` or `playback: paused by power`. On each change there is a line such as `playback: event 14:02:11: paused by user` (or `paused by power`, or `running`). When a pause settles, one line gives the time and how long it took, for example `playback: settled 14:02:12 after 1.0 s, listening stopped`. If the scene had not come to rest in time (no display was drawing, for instance behind the lock screen), it is put at rest at once and the line says so: `playback: settled 14:02:12 after 1.5 s at the deadline, listening stopped`.

With `--stats`, listening also prints `audio:` lines to standard output: one when it starts, about one a second while it runs, one when it stops, and `audio: start failed: ...` if it cannot start. It also prints the output device (its kind and rate, never its name) after the start line, `audio: event` lines when the output device or the tap's format changes or the Mac sleeps or wakes, and `audio: rebuilt` lines when the tap is rebuilt in response. For example:

```
audio: rms -15.1 dBFS, peak -12.0 dBFS, 94 callbacks/s, 48128 frames/s, 48000 Hz 2 ch
```

Another `audio:` line gives the analysed features once a second, for example `audio: features level 0.84, bass 0.60, mid 0.70, high 0.30, drama 0.20, singing 0.02, voice 0.00, 2 beats (strongest 1.00)`, or `audio: features silent` while the analysis reads silence. From M7.5.2 it ends with `singing`, the sound classifier's confidence that it hears singing, and `voice`, the centre of the voice band while the classifier hears singing.

With `--stats`, the shared scene also prints a `scene:` line about once a second, whether or not anything is playing, for example:

```
scene: swell 0.42, flow 0.35, 212 sparks, 30 embers, 8 beams, wake 1.00
```

It gives the loudness swell, the flow speed, the number of sparks, embers and beams alive and the wake (1.00 awake, 0.00 at rest).

While it is drawing, `--stats` prints one more line per display about once a second, with the mean and the worst CPU and GPU time of the frames drawn over the last second, in milliseconds. For example:

```
display 1 time: CPU 0.31 ms (worst 0.52), GPU 1.48 ms (worst 2.71)
```

The GPU time depends on the GPU's clock speed, so on a lightly loaded GPU, which runs slowly, it overstates the load.

While it is listening, `--stats` also prints one more line per display about once a second, with the delay from sound to screen in whole milliseconds (see the tuning panel below): the mean for the steady features, the mean for beats and the largest beat delay in the last second. For example:

```
display 1 delay: 48 ms, beats 59 ms, worst 72 ms
```

The line is left out while there is no reading.

The tap rebuilds itself when the default output device or the tap's format changes, or after wake from sleep. The development flag `--no-rebuild` prints those events but leaves the tap as it is; it is for trials only.

Drawing pauses on a display whose wallpaper is hidden, and resumes when it is visible again. A paused display redraws its still frame when it is resized, when it becomes visible again and when the tuning changes. Listening stops once no display has been visible for 2 seconds, and starts again as soon as one is; it never starts while none is. This is not a pause: the app stays running. With `--stats`, `visibility:` lines show this: `visibility: event` lines for each signal (a display's occlusion changing, the screen locking or unlocking, the screens sleeping or waking, the session resigning or becoming active), and, per display, `visibility: display 1 hidden 21:30:21 (occluded), 2184 frames drawn` and `visibility: display 1 visible 21:30:32 after 11.3 s, 2184 frames drawn`. The same frame count on both lines means nothing was drawn in between. The lock and unlock lines are printed but hide nothing. Every launch prints one hidden and visible pair at the start. The development flag `--no-suspend` prints the same lines but pauses nothing (the hidden line ends `, not suspended`); it is for trials only. It also leaves listening alone.

With `--stats`, `playback:` lines also show listening stopping and starting while the app is running: `playback: event 14:02:13: listening suspended, nothing visible` and `playback: event 14:05:00: listening resumed, a display is visible`.

Start at Login is on by default: the first time the app is launched from the Applications folder it registers itself, once, and turning the menu item off afterwards is respected. It needs the app in the Applications folder. From the build folder the menu item is greyed out, with the line "Move the app to the Applications folder to use this" under it. With `--stats`, `login item:` lines show the status and location at launch and each register or unregister.

The app reads the Mac's power source and Low Power Mode at launch, and again whenever either may have changed and when the Mac wakes. The wallpaper pauses when a restriction arrives (the Mac goes on battery, or Low Power Mode turns on), as above. With `--stats`, `power:` lines show it: `power: on mains power, Low Power Mode off` at launch, and on each change `power: event 14:02:11: on battery power, Low Power Mode off`. A failed read of the power source counts as mains power.

While it is listening, the app currently keeps the Mac from idle-sleeping. Pause or quit to let it sleep. Listening also stops when no display is visible, and the system then drops the audio assertion that was keeping the Mac awake. The Mac going on to idle-sleep has not been observed directly yet.

Only one instance runs at a time. A second launch exits immediately with status 0 and the message "Eye of the Universe is already running." This also holds between the bare binary and the bundled app, because the guard is a lock file, `~/Library/Application Support/Eye of the Universe/instance.lock`.

## If something is wrong

Hold Option, click the menu bar icon and choose "Copy Diagnostics". A plain-text report is put on the clipboard, to paste into a message. It holds the app and macOS versions and the Mac's model, each display's size and drawing speed, the playback and power state, whether audio is arriving, whether the sound classifier is running, Start at Login and how the app is signed, and the app's last 20 log lines. It holds no audio, no device or display names and no file paths, and nothing is sent anywhere. To print the same report to the terminal instead, once, five seconds after launch and without touching the clipboard, run with the development flag `--print-diagnostics`.

## The tuning panel

Hold Option and click the menu bar icon, then choose "Tuning…", to open the tuning panel, or run with the development flag `--tuning` to open it at launch. The item is hidden unless the menu is opened with Option held. The panel is a floating window titled "Tuning". At the top are eight live meters (Level, Bass, Mid, High, Drama, Beat, Singing and Voice), a "Silent" label, and a line with the frame rate and the CPU and GPU time of a frame on the slowest display, for example `60.0 frames/s · CPU 0.42 ms · GPU 1.10 ms`. Under that is a line with the delay from sound to screen on the slowest display, for example `Sound to screen 48 ms · beats 59 ms · worst 72 ms`: the mean over the last second for the steady features, the same for beats, and the largest beat delay in that second; it reads `Sound to screen n/a` when there is no reading (not listening, or in a stretch where the stream is broken or fed silence). It counts from the moment the samples reach the app to the moment the frame built from them is shown, so it leaves out the tap's own delay before that (the plan's estimate is 10 to 20 ms) and the display's response time. At the right end of that line is a "Test signal" checkbox, which feeds the analysis the synthetic track in place of the Mac's audio (it only swaps what the app listens to: it never starts or stops listening). Below them are three buttons. "Copy as JSON" puts every value on the clipboard. "Save as Default…" asks first ("Save the current values as the default?") and then saves the current values as the default on this Mac; it is enabled only while the values differ from the default. "Reset…" asks first and then returns every value to its default. Under those is a slider for each of the 132 values, in 19 groups, with the value in a field that can be typed into and its unit; a name in bold means the value differs from the default. Thirteen of the groups (Glow, Rays, Sparks, Embers, Colour band, Beams, Warp, Loudness, Pulse, Highs, Voice, Drama ceilings and Colour) have an "Enabled" checkbox under their heading, on by default. Switching one off does not remove the effect: it stops animating, moving and reacting to the audio and holds the look it has in the rest pose, and the rows that no longer do anything are greyed. With all thirteen off the wallpaper looks like the paused one, but the app still draws and listens. "Copy as JSON" includes the switches, and they are saved, reset and saved as the default with the values.

The default is the saved default if there is one, and otherwise the values the app came with (the baked values). The tuned values are not built into the app: the friend's copy starts with the baked look until it is tuned there, and each Mac can make its own default whatever it likes. Once a default has been saved, "Reset…" has a third button, "Original Values": Reset returns to the default you saved, and Original Values returns to the values the app came with and keeps your saved default.

A change to the look shows on the next frame. A change to the analysis (the bands, the normalisation, the beats, the drama and the voice) is applied 0.3 s after the last change and makes the analysis relearn the level, which takes a second or two of sound. The tuning is saved to `~/Library/Application Support/Eye of the Universe/tuning.json` half a second after the last change, and when the app quits. Only the values that differ from the values the app came with are saved there, and there is no file while the values are the default. The saved default is in `default-tuning.json` in the same folder, in the same form, and there is no such file while the default is the values the app came with. Both files are read at launch: the tuning is `tuning.json` if it exists, and otherwise the default; unknown keys and values that are not numbers are ignored, and values are held to their ranges.

## A matching still for the lock screen

Hold Option, click the menu bar icon, choose "Save Still Image…" and pick a folder. The app saves one PNG per connected display, named for the display and its size, showing the eye at rest exactly as the paused wallpaper shows it with the current tuning, and shows the files in Finder. Set each as that display's wallpaper in System Settings, so that the lock screen, and the moment before the app starts, match. The app never changes the system wallpaper itself. Saving again replaces the earlier files.

## Making the certificate

Do this once on each Mac that builds the app. A Mac that only runs a copy of the app does not need it. These steps were followed successfully on macOS 26.7.3.

1. Open Keychain Access. On macOS 26 it is not in the Utilities folder; it is at `/System/Library/CoreServices/Applications/Keychain Access.app`. Use Spotlight, or run `open "/System/Library/CoreServices/Applications/Keychain Access.app"`. If macOS offers the Passwords app instead, choose to open Keychain Access.
2. In the menu bar, choose Keychain Access ▸ Certificate Assistant ▸ Create a Certificate…
3. On the first screen, set Name to `Eye of the Universe Signing` (exactly; the script looks it up by name), Identity Type to "Self Signed Root" and Certificate Type to "Code Signing", and tick "Let me override defaults".
4. Continue past the warning about creating a self-signed certificate.
5. On the Certificate Information screen, leave the serial number and set the validity period to 3650 days. The default is 365. An expired certificate cannot sign, and a replacement certificate is a different identity, so macOS would ask for the audio permission again.
6. On the personal details screen, note that the name and email address shown are embedded in the certificate, and the certificate is embedded in every app signed with it, including copies given to someone else. Clear the email field if it should not be included.
7. Continue through the remaining screens without changing anything, keep the keychain as "login" on the last one, and create the certificate.

Then check it:

```
security find-identity -p codesigning
```

It should list "Eye of the Universe Signing" with the note `CSSMERR_TP_NOT_TRUSTED`. That note is expected for a self-signed certificate, and signing works anyway; do not change the certificate's trust settings. The valid-only form of the command, with `-v`, does not list it.

- Create it only once. Two certificates with the same name make signing fail as ambiguous.
- The first time `scripts/bundle.sh` signs with it, macOS shows a dialog asking to let `codesign` use the key. Enter the login password and choose "Always Allow".
- Recreating the certificate later changes the app's identity, so macOS will treat the next build as a different app for the audio permission.

## Repository layout

- `Sources/EyeCore`: pure logic.
- `Sources/EyeRender`: the Metal renderer, and the `.metal` shader sources under `Shaders/`.
- `Sources/EyeOfTheUniverse`: the app.
- `Tests/`: the tests.
- `scripts/bundle.sh`: bundles and signs the app.
- `scripts/make-icon.sh`: makes the app's icon from the artwork; run again only when the artwork or `scripts/make-icon.swift` changes.
- `support/Info.plist`: the app's Info.plist.
- `support/AppIcon.icns`: the app's icon, the eye on a black rounded square.
- `images/`: source artwork.
- `docs/`: the design, the roadmap, the check outcomes and the tracked changes to the look.

Two rules, because breaking them breaks the build. Every `.metal` file must live in `Sources/EyeRender/Shaders/`: this setup has no Metal shader compiler, so shaders are compiled at launch from source. And no test may import XCTest.
