# Check outcomes

The outcome of each numbered check in the risk table in section 6 of `docs/PLAN.md`, run on the development Mac (M5 Pro, macOS 26.7.3). M2.6 closed out the milestone: the summary below gives every check's standing, and the last section lists what is carried forward.

## Summary after M2

This table was drawn up at M2.6 on 2026-12-13. The detail is in each check's section below.

| Check | Outcome | Step | Still open |
| --- | --- | --- | --- |
| 1 | Passed | M2.3.1 | Nothing |
| 2 | Passed | M2.3.2 | A zip sent to the friend (check 13) |
| 3 | Passed | M1.4 | Nothing |
| 4 | Passed | M2.3.1 | Nothing |
| 5 | Passed, with one accepted limitation (widget adding and moving) | M2.1, with a further look at M2.6 | External display and hot-plug (M8.1) |
| 6 | Passed | M2.4 | A second display; the screen saver; fast user switching (M6.4, M8.1) |
| 7 | Passed | M2.2 | Nothing |
| 8 | Passed | M2.5 | Staying off across a log-out; surviving an update (M6.5.3) |
| 9 | Failed; the planned fallback applies | M2.3.3 | The fallback itself (M6.4) |
| 10 | Passed | M2.3.3 | Other kinds of output device; the keep-or-drop decision on rebuild triggers (M3.5) |
| 11 | Shader half quick; not complete | M2.2 | Distance field timing (M4.1) |
| 12 | Passed | M2.2 | Nothing |
| 13 | Not run, by design | The friend's first run | All of it |
| 14 | Not run, deferred | After the user updates to macOS 27 | All of it |

No check failed in a way that conflicts with a logged decision, so no choice went back to the user. Check 9 is the only failure, and its fallback (stopping capture when nothing is visible) was already in the plan. The limitation in check 5 was accepted by the user when it was found.

## Check 1: tapped audio is taken before the system volume and mute

**Outcome: passed**, on 2026-12-13, at M2.3.1.

- Run with the app as the bundle signed with the certificate and the hardened runtime, with no entitlements, launched with `open` and `--stats`, with standard output going to a file.
- The first Start Listening raised a system permission prompt that named "Eye of the Universe", and it was allowed. When the prompt was raised again at M2.3.2, the usage text was confirmed as shown.
- Listening started with the tap's format reported as 48000 Hz, 2 channels (32-bit float), and about 94 callbacks per second, which is 512 frames each.
- The aggregate device holding only the tap delivers audio. The default output device does not need to be in it.
- The hardened runtime with no entitlements does not block capture.
- Over the session, listening was started and stopped three times from the menu, with no start failure.
- With nothing playing, callbacks kept arriving at about 94 per second carrying all zeros. PLAN 4.7 expects silence to show as no callbacks at all (it says that of macOS 27); on 26.7.3 zeros arriving is the normal silent case.
- Method: a 1 kHz sine at a quarter of full scale (so -12.0 dBFS peak and -15.1 dBFS RMS in the file) was played with `afplay` from another process. The output volume was stepped with `osascript` and the level was read from the `--stats` lines, three readings per step.
- Readings, as captured RMS and captured peak in dBFS:
  - volume 25 as found: -15.1, -12.0
  - volume 50: -15.1, -12.0
  - volume 25: -15.1, -12.0
  - volume 6: -15.1, -12.1
  - volume 0 (which macOS reports as muted): -15.1, -12.0
  - muted at volume 25: -15.1, -12.0
  - unmuted at 25: -15.1, -12.0
- So the captured level did not change with the volume or with mute, and it equals the file's own level. The tap takes audio before the system volume and mute, which is what decision P07 relies on.
- Scope: one output device, the one current at the time, at 48 kHz stereo. Other devices and sample rates are checked at M2.3.3.

## Check 2: a self-signed identity keeps the audio permission across rebuilds

**Outcome: passed**, on 2026-12-13, at M2.3.2.

- Method: the app's audio permission was reset with `tccutil reset AudioCapture local.eotu.wallpaper`, which reported success. Build A was launched with `open` and `--listen`; the prompt appeared and it was allowed. Then the app was rebuilt three times with `scripts/bundle.sh`, signed with the certificate each time: build B and build C each with a different throwaway source change so that the binary really differed, and build D with the source reverted. Each build was launched with `open` and `--listen` while a 1 kHz tone (-15.1 dBFS RMS in the file) played from another process with the output muted, which check 1 showed does not affect capture. The captured level was read from the `--stats` lines.
- Code hashes (CDHash): A `3b9a42bb1b74bd2530a26eb2467eb8f25d652623`, B `46ade491f9b55cdf8936d068c1898d06606d4031`, C `91f3bdf81ed36f028e5d462a00b0cb26ad98ca1e`, D `fb67e85244c125ab8b04fada7d2182cf6b3cbdc5`. These are four different binaries. D's source is the same as A's, but the build is not bit-for-bit reproducible.
- The designated requirement was identical on all four:
  `identifier "local.eotu.wallpaper" and certificate leaf = H"2ce091d47c4d874fb54aba52ee2ebe7292540d79"`.
- On B, C and D the first one-second reading after launch already showed the tone, at -15.1 to -15.2 dBFS RMS, and the following readings were -15.1 dBFS, with nobody touching anything. The user confirmed that no prompt appeared during those three launches.
- A supporting observation from before the reset: the grant made at M2.3.1 had been given to an earlier build (its code hash was not recorded), and build A, which differs from it by the `--listen` change, captured the tone at once with no prompt.
- So a grant made to one build signed with the certificate holds for later builds signed with it.
- Scope: rebuilds in place at the same path on the development Mac. An update delivered as a new zip to the friend's Mac is not covered by this run.
- The prompt named "Eye of the Universe", and the user confirmed that it shows the app's usage text from `NSAudioCaptureUsageDescription`. This settles the item left unconfirmed in check 1.
- First start, finding one: while the prompt was up, the app was frozen. The tap setup blocked the main thread inside `AudioDeviceCreateIOProcIDWithBlock` until the prompt was answered (seen in a sample of the process), and nothing was drawn or printed in that time. With `--listen` the start happens before the windows are created, so there was no wallpaper at all until the answer.
- First start, finding two: once the prompt was allowed, the same running copy captured the tone (-15.1 dBFS) with no restart of the app or of the tap. Before the answer it had delivered nothing, and directly after it, with no tone playing, it delivered all-zero buffers.

## Check 3: a self-signed certificate is usable by `codesign` without extra trust settings

**Outcome: passed**, on 2026-12-13, at M1.4.

- The certificate "Eye of the Universe Signing" was created in Keychain Access (Certificate Assistant, Self Signed Root, Code Signing, validity 3650 days) and its trust settings were left alone. It expires on 2036-12-09.
- The certificate was recreated the same day without an email address (its subject is only the name and the country), and every point below was rechecked with the new one, along with both ad-hoc paths (`SIGN_IDENTITY=-`, and a certificate name that does not exist).
- `security find-identity -p codesigning` lists it with the note `CSSMERR_TP_NOT_TRUSTED`; the valid-only form (`-v`) does not list it. `scripts/bundle.sh` therefore looks it up without `-v`.
- `scripts/bundle.sh` signed the inner resource bundle and the app with it, and `codesign --verify --strict` passed on both.
- The signed app launched with the hardened runtime on, and the running process verified against its signature.
- The designated requirement was the same on two builds in a row:
  `identifier "local.eotu.wallpaper" and certificate leaf = H"2ce091d47c4d874fb54aba52ee2ebe7292540d79"`.
  Whether the audio permission survives a rebuild on that basis is check 2, run at M2.3.2.
- The first signing shows a keychain dialog asking to let `codesign` use the key; "Always Allow" stops it appearing again.

## Check 4: the purple indicator appears only while capturing and clears when capture stops

**Outcome: passed**, on 2026-12-13, at M2.3.1.

- The purple indicator stayed in the menu bar for as long as the app was listening.
- On Stop Listening it disappeared almost at once, in under half a second.
- When listening was started and stopped in quick succession, the indicator appeared immediately and disappeared about a second after stopping.

## Check 5: the desktop-level window sits behind icons, passes clicks to Finder, and behaves across Spaces, Stage Manager, Show Desktop and desktop widgets

**Outcome: passed, with one accepted limitation** (widget editing, below), on 2026-12-13, at M2.1. Display changes on real hardware were not checked.

- Run on the development Mac with its built-in display only (1800 x 1169 points).
- From the system window list with the bundled app running, the app owns exactly one window, on screen, with bounds equal to the display's. Its layer is -2147483623, which is `CGWindowLevelForKey(.desktopWindow)`.
- Front to back around it: Finder's desktop-icon window at -2147483603, the app's window at -2147483623, a Dock window at -2147483624, the Wallpaper window at -2147483625. So it sits behind the icons and in front of the real wallpaper.
- The walkthrough passed for each of: icons staying visible on top of the black; clicks reaching Finder (selecting an icon, drag-selecting on empty desktop, right-clicking empty desktop); Spaces; Show Desktop; Stage Manager; a desktop widget, which renders above the black and responds to clicks once placed; a full-screen app; and Quit, after which the normal wallpaper returns.
- Limitation: while a widget is being added or moved, macOS shows the real wallpaper behind it instead of the black window. This was accepted on 2026-12-13 as a minor issue. It is in the same class as the lock screen and Mission Control, which also show the real wallpaper, so the saved still that is set as the macOS wallpaper (PLAN 4.16, decision P10) is what will make it match.
- A further look at M2.6, on 2026-12-13: with Show Desktop triggered, the wallpaper window stayed in place behind the icons. The user saw the test pattern, with its dot still moving, not the real macOS wallpaper. The app logged no visibility signal during it and kept drawing. So Show Desktop is not one of the states that show the real wallpaper.
- Not checked: connecting and disconnecting an external display, and changing resolution or arrangement, because no external display was to hand. The display-matching logic is covered by unit tests only so far. It remains to be checked on real hardware; the robustness walkthrough at M8.1 includes display hot-plug.
- No change to the window level or collection behaviour was needed.

## Check 6: `occlusionState` is reliable for a desktop-level window

**Outcome: passed**, on 2026-12-13, at M2.4. Run on macOS 26.7.3, on the built-in display only.

- Method: the app was launched through `open` with `--stats`, once with `--no-suspend` (to see the signals and what the system does by itself) and once in the default mode (to confirm that frames stop and resume). The results were read from the `visibility:` lines and the frame counts.
- Full-screen app, with `--no-suspend`: occlusion went hidden on entering full screen (21:24:33) and visible on leaving (21:24:49), 15.5 s. Drawing carried on at 60 frames per second throughout (930 frames, from 2986 to 3916), so the system does not stop the display link by itself under a full-screen app.
- Full-screen app, default mode: hidden at 21:30:21, visible at 21:30:32, 11.3 s. 2184 frames were drawn before and 2184 after, so nothing was drawn while hidden.
- Lock, with `--no-suspend`: "screen locked" and occlusion hidden arrived together at 21:25:47. Drawing carried on at 60 frames per second on the lock screen for 30 s, until the display slept at 21:26:17; then there were no callbacks until "screens woke" at 21:27:16. Occlusion visible and "screen unlocked" arrived at 21:27:17. 1846 frames were drawn while locked (7398 to 9244). So the system does not stop the display link by itself on the lock screen while the display is on.
- Lock, default mode: "screen locked" at 21:30:43, occlusion hidden at 21:30:44, occlusion visible and "screen unlocked" at 21:30:58, 15.2 s. 2871 frames were drawn before and 2871 after.
- The user saw the wallpaper resume cleanly after both full screen and lock in the default mode.
- Display sleep, default mode (automated with `pmset displaysleepnow`, about ten seconds): asleep for 9.3 s, with 299 frames drawn before and 299 after. "Screens slept" and "screen locked" arrived as it slept; "screens woke", occlusion hidden then visible, and "screen unlocked" arrived as it woke. In this run the occlusion change arrived only at wake, not at sleep, so occlusion alone would not have covered this sleep; "screens slept" did.
- Display sleep, with `--no-suspend`: the display woke by itself after 3.9 s. Occlusion hidden arrived at sleep this time. 16 frames were drawn in those 3.9 s (296 to 312), against about 235 at full rate.
- From an earlier session at M2.3.3, before any suspension code existed: with the display off for 15 minutes no display stats line was printed at all, so the system stops the display link by itself while the display is asleep.
- The occlusion state was reliable for a full-screen app and for lock. For display sleep it can be late, so the screens-slept signal is needed beside it, as PLAN 4.4 already has it.
- The two lock notifications arrived as a pair every time (two locks, two display sleeps). They also fire when the display sleeps without a password being required.
- A normal window stretched over the whole desktop, and Mission Control, raised no signal at all; the wallpaper carried on drawing behind them (tried with `--no-suspend` only).
- A newly created window reports occluded and then visible within the same second, so every launch prints one hidden and visible pair before the first frame.
- The session resigned and active signals never fired in these trials.
- The fallback (the app's own check on Space changes and window lists) was not needed and is not built.
- Not checked: the screen saver, fast user switching, and system sleep (in this step); an external or second display, and per-display suspension with more than one display; whether the lock notifications would arrive without the immediate-delivery subscription; a full-screen app or Space change while audio is being captured (capture is not suspended until M6.4).

## Check 7: the display link honours a 60 fps range on a 120 Hz display

**Outcome: passed**, on 2026-12-13, at M2.2.

- Run on the development Mac's built-in display, which runs at 120 Hz in a scaled mode of 1800 x 1169 points at 2x, so the drawable is 3600 x 2338 pixels.
- The app's own `--stats` output over six seconds read, on every line: `60.0 callbacks/s, 60.0 frames/s, interval 16.7–16.7 ms, screen max 120 Hz`.
- The app's meter ignores repeated timestamps, which could in principle hide a 120 Hz callback rate, so the rate was also measured independently. A separate throwaway program with the same kind of display link counted raw callbacks against the wall clock. Over five seconds it saw 61.0 callbacks in the first second and 60.0 in each of the other four, every callback with a distinct target timestamp, on a screen whose refresh interval was 8.33 ms.
- By eye, the orbiting dot of the test pattern moved smoothly, with no stutter.
- So the display link honours the 60 fps range, and the frame-skipping fallback in PLAN 4.3 was not built.

## Check 8: `SMAppService` works for a self-signed app in Applications

**Outcome: passed**, on 2026-12-13, at M2.5. Run on macOS 26.7.3. The app was signed with the self-signed certificate (hardened runtime, not notarised), copied with `ditto` to `/Applications/Eye of the Universe.app` (the copy carried no quarantine attribute, its signature verified, and its designated requirement was the same as the build's), and launched from there.

- Before registering, the status read "not found" (not "not registered") and the location read eligible; the menu showed Start at Login enabled and unchecked.
- The user clicked Start at Login: the app recorded `login item: registered, status enabled`; the menu showed the checkmark; and Eye of the Universe appeared under "Open at Login" in System Settings, General, Login Items & Extensions. No approval step was needed.
- The app was then quit before logging out, so that it could not come back through the system reopening apps that were running at log-out.
- The user logged out and logged in. The app was running without anyone launching it: started by `launchd` with no arguments from `/Applications`, at 21:42:20, two seconds after Finder and Dock (21:42:18) and eleven seconds after the login session began (21:42:09). Its launch line in the system log read `Launch: start at login status enabled, location eligible`. The user saw the menu-bar eye and the test pattern on the desktop about a second and a half after the desktop appeared, and Start at Login still checked.
- The user clicked Start at Login again: the checkmark went, and the entry disappeared from "Open at Login". Read at the next launch, the status was "not found" again, the same as before registering. No error was logged.
- Location guard: the copy in the build folder read `location not eligible`; the user saw Start at Login greyed out with the line "Move the app to the Applications folder to use this" under it.
- The copy in `/Applications` was removed afterwards and no launchd record of the app remained.
- `SMAppService.mainApp` works for this self-signed, un-notarised app from `/Applications`; the launch-agent fallback in PLAN section 6 is not needed and is not built.
- For this app the status reads "not found" whenever it is not registered, both before the first registration and after unregistering, so "not found" has to be treated as off, as the menu does.
- Not checked: that it stays off across a log-out after being turned off (off was confirmed by the status, the menu and System Settings only); the "requires approval" path, and a failing register or unregister (unit tests with a fake only); whether the registration survives the app being replaced by a newer build (an update); the user's own Applications folder, a subfolder of Applications, a quarantined or translocated copy (the guard for these is covered by unit tests only), and a restart as opposed to a log-out; the friend's Mac.

## Check 9: listening does not stop the Mac from idle-sleeping

**Outcome: failed; the planned fallback applies**, on 2026-12-13, at M2.3.3. Run on macOS 26.7.3, on battery power.

- Method: `pmset -g assertions` was read before launch, while listening with nothing playing and the display on, while listening with the display asleep, and after quitting.
- While the tap runs, the system audio service (`coreaudiod`) holds a `PreventUserIdleSystemSleep` assertion on the app's behalf. It is named `com.apple.audio.<UUID>.context.preventuseridlesleep`, is marked "Created for PID" with the app's PID, and has the resource `audio-in`. It is held even when nothing is playing.
- It was not there before launch, and it was gone after the app quit (quitting stops the tap first).
- Nothing attributed to the app prevents display sleep, and there is no `PreventSystemSleep` from it.
- Supporting observation from a later listening session the same day: the display was off for 15 minutes (905 s) with the app listening in silence, on battery, with system sleep set to 1 minute. The tap delivered callbacks in every one of those 905 one-second readings, so the Mac did not sleep. The assertion list was not read during that stretch, so other holders cannot be ruled out for it.
- Consequence: the fallback in PLAN 4.4 (stop capture when nothing is visible, which includes the display being asleep) is now required for the Mac to idle-sleep, not only a power saving. It is built at M6.4; the M2.4 prototype only stops frames. Until then the development build keeps the Mac awake for as long as it is listening.
- Stop Listening alone releases it (a second run the same day, the assertion list read once a second): the assertion went within about two seconds of Stop Listening while the app kept running, and stayed away. (The stop itself is not time-stamped, so the delay is judged from the one-second readings.)
- The system also drops the assertion by itself during system sleep. It was gone about 7 s after "will sleep" and was back within 2 s of waking, with no rebuild of the tap.
- Not checked: the Mac actually idle-sleeping with listening stopped, because another process held its own idle-sleep assertion during the readings.

## Check 10: the tap survives output device changes, sample-rate changes and sleep

**Outcome: passed**, with the rebuild triggers on and again with them off, on 2026-12-13, at M2.3.3. The app was launched through `open` with `--stats --listen`, and levels and events were read from the stats output.

- Sample-rate changes (automated: a 1 kHz test tone played with the output muted, built-in speakers switched 48000, 44100, 96000, then 48000 Hz, once in the default mode and once with `--no-rebuild`):
  - The tap's format stayed at 48000 Hz 2 ch throughout, and it kept delivering about 48100 frames per second.
  - No trigger fired in either mode: neither "tap format changed" nor "output device changed". So no rebuild happened, and none was needed.
  - The captured level stayed at -15.1 dBFS RMS / -12.0 dBFS peak (the file's own level), except that the one-second reading at each switch was about 1 dB low (-16.0 to -16.2 dBFS), which is a gap of roughly a fifth of a second.
  - A tap started while the speakers were set to 44100 Hz also reported 48000 Hz 2 ch and captured the tone at the right level. So on this Mac the tap's format does not follow the output device's sample rate.
- Output device switches (by the user, music playing from a music app, default rebuilding mode):
  - Wired headphones plugged in, then unplugged: each raised "output device changed" and one rebuild completed within about a second (for example event 20:54:42, rebuilt 20:54:43). The wired headphones are a separate output device whose transport kind is also "built-in", at 48000 Hz. Capture carried on after each rebuild at music level, and the user heard the music continue normally both times.
  - Bluetooth headphones connected: "output device changed (bluetooth, 44100 Hz)" at 20:56:19, rebuilt 20:56:20. The tap still reported 48000 Hz 2 ch and capture carried on at music level.
  - Bluetooth headphones disconnected: "output device changed (built-in, 48000 Hz)" at 20:56:43, rebuilt 20:56:44. The tap then delivered zeros because the music app paused itself on the disconnect (normal behaviour for the music app), and captured music again once the user resumed playback.
  - The user reported nothing odd in the music and that the wallpaper behaved normally throughout.
- System sleep and wake (by the user, music playing; four sleeps across two sessions, lasting about 2 s, 66 s, 28 s and 5 s):
  - Each time: "will sleep" and "screens slept" events, then no callbacks while asleep, then "woke from sleep" and "screens woke", and one rebuild within about a second of waking (for example woke 20:57:32, rebuilt 20:57:32; woke 09:44:38, rebuilt 09:44:39).
  - After the rebuild the tap delivered zeros until playback was resumed (the music app pauses on sleep and does not resume by itself), then music at normal level.
  - "screens woke" and "woke from sleep" arrived in either order.
- No rebuild failed in any trial, and nothing was printed on stderr.
- The same trials repeated with `--no-rebuild` (by the user, same order, music playing): the rebuilds were not needed.
  - The events were logged as before: wired headphones in at 21:07:39 and out at 21:07:56, Bluetooth headphones connected at 21:08:11 (44100 Hz) and disconnected at 21:08:32, system sleep at 21:08:56 and wake at 21:09:40.
  - With no rebuild after any of them, the tap kept delivering callbacks at 48000 Hz 2 ch and captured the music at its normal level on each new device, and again after the wake.
  - During the sleep there were no callbacks, and they resumed by themselves on waking.
  - So on this Mac, with these devices, the tap follows the default output device and survives sleep without being rebuilt. The rebuild triggers are a precaution here, not a necessity.
- Not checked: the "tap format changed" trigger never fired in any trial, so its path from Core Audio is exercised only up to the unit tests of the policy. The retry path (a rebuild failing) was never seen live, only in unit tests.
- Not checked: other kinds of output device (USB, HDMI or DisplayPort, AirPlay, multi-channel interfaces). An automated display-sleep trial was inconclusive: the display woke at once because another app was holding it awake. The app logged "screens slept" and "screens woke" and kept running.
- The watchdog does not exist yet (M3.5).

## Check 11: shader compilation and distance field generation are quick at launch

**Outcome: passed**, on 2026-12-14, at M4.1, completing the check begun on 2026-12-13, at M2.2. The target is under half a second in total. The worst case seen was about 55 ms: a cold shader compile (26.9 ms) plus the distance field (28.0 ms). The fallback (caching the distance field in Application Support) is not needed.

- Run on the development Mac. At this point the shader sources are `Fullscreen.metal` and `TestPattern.metal` only; they will grow.
- Warm, which is the usual launch because Metal caches compiled shaders: 0.3 to 0.4 ms, over six runs of `--selftest`.
- Cold: 41.4 ms on the first `--selftest` after the shader source changed.
- Measured separately, with the cache defeated by a unique comment in the source: 24.0 and 32.4 ms for the first compile in a fresh process, and 4.2 to 5.1 ms for later uncached compiles in the same process.

M4.1 measurements, on the development Mac (M5 Pro, macOS 26.7.3):

- Method: the app was assembled and signed with the certificate by `scripts/bundle.sh`, and the bundled binary's `--selftest` was run. The self-test now also loads the stencil, builds the distance field and makes its texture.
- Six consecutive runs, shaders warm: shaders compiled in 0.3 ms each time; distance field made in 27.7 to 27.9 ms (decode 9.7 to 9.9 ms, transform 16.5 to 16.8 ms, texture 1.2 to 1.4 ms).
- The first run after the rebuild, inside `scripts/bundle.sh`: shaders 1.0 ms, distance field 37.2 ms (decode 15.4, transform 20.4, texture 1.3).
- A copy of the app moved to another folder, run with the repository's `.build` folder temporarily renamed so that only the app's own bundles could be found: passed. Shaders compiled in 26.9 ms (a cold compile, since the copy is at a new path) and the distance field was made in 28.0 ms (decode 10.0, transform 16.7, texture 1.3). The stencil was found inside the app bundle.
- Not checked at M4.1: the timing was from the self-test in a fresh process, not yet from the real launch path. Measured on the development Mac only.
- M4.2 then timed the launch path and the new shaders (`Fullscreen.metal`, `Scene.metal` and `Composite.metal`); see the M4.2 live check. M4.3 changed the shaders again: the first run after the rebuild compiled them cold in 91.8 ms, and the worst total seen was about 122 ms (see the M4.3 live check). M4.4 changed them once more: cold compile 95.6 ms, and the worst total seen was about 125 ms (see the M4.4 live check). The revised glow changed them again: cold compile 94.2 ms, and the worst total seen was about 124 ms (see the M4.4 glow revision live check). M4.5 changed them again: cold compile 106.3 ms, and the worst total seen was about 136 ms (see the M4.5 live check). M4.6 changed them again: cold compile 99.0 ms, and the worst total seen was about 128 ms (see the M4.6 live check). M4.7 changed them for the last time in M4 (`Sparks.metal` is new): cold compile 101.0 ms, and the worst total seen was about 130 ms (see the M4.7 live check). Every M4 shader is now in, so that figure is final for M4.

## Check 12: a 10-bit drawable is accepted and dark gradients do not band

**Outcome: passed**, on 2026-12-13, at M2.2.

- Run on the development Mac's built-in display (3600 x 2338 pixel drawable).
- The drawable's texture reports `bgr10a2Unorm` at 3600 x 2338, read from the actual drawable, so the layer accepts the 10-bit format.
- The test pattern's glow fading to black was inspected, with the left half undithered and the right half dithered by about one least-significant bit of a 10-bit channel. No banding or other artefacts were seen on either half, and no difference between the halves.
- So 10-bit alone was enough on this display for this gradient. The plan's rule that the composite pass always dithers (PLAN 4.12) is left as it is.
- The format is a fixed constant in `MetalView`, not probed at run time, because there is no public way to ask a layer whether it accepts a format.

## Check 13: the friend's Mac (M3 Pro, macOS 26.7.3, the same version as the development Mac): the Gatekeeper flow, the tap and drawing

**Outcome: not run yet.** By design it is found only at the end (P26): the friend's first run, with Copy Diagnostics if anything is wrong. It will cover the Gatekeeper flow, the tap and drawing on the friend's Mac, and also what M2 could only show on the development Mac: the audio permission carrying over between versions sent as a zip (check 2 covered rebuilds in place only), and Start at Login on a second Mac (check 8).

## Check 14: behaviour on macOS 27

**Outcome: not run yet; deferred** (C00). Neither Mac runs macOS 27. It is checked when the user updates the development Mac after the wallpaper is finished. One thing already known to differ, from PLAN 4.7: on macOS 27 the IOProc is expected to fire only while something is playing, whereas on 26.7.3 it keeps firing with zeros.

## M3.5.1 live check: samples reach the analyser

**Outcome: passed**, on 2026-12-13, at M3.5.1. Run on macOS 26.7.3 with the built-in output, the output muted throughout (check 1 showed mute does not affect capture).

- Method: the app was built with `scripts/bundle.sh`, signed with the certificate, and launched through `open` with `--stats --listen`. A generated 12 s test track was played from another process: a 1 kHz tone with a little 5 kHz, and a 60 Hz kick every half second starting at 0.25 s (24 kicks). Levels, features and beats were read from the `audio:` stats lines.
- Silence: before the track every one-second reading was `silent (all zeros)` with about 94 callbacks/s, and the features line read `features silent`.
- Track playing: captured level -15.1 dBFS RMS, peak -2.8 dBFS. The features line showed 2 beats in every full second, strongest 1.00, matching the kicks. `level` read about 0.84, `mid` 1.00, `high` about 0.86. `drama` rose from 0.01 in the first second to 0.82 in the twelfth.
- After the track: the features read silent from the next one-second line.
- One extra beat: the run counted 25 beats for 24 kicks. The extra one, strength 0.36, fell in the first reading and is the abrupt start of the test tone from silence; a second, shorter run's counts fit the same explanation. It is the beat detector reacting to a real transient and was left as it is.
- First-run prompt: the audio permission was reset with `tccutil reset AudioCapture local.eotu.wallpaper` and the app relaunched with `--listen`. The wallpaper was already drawn behind the prompt (seen by the user). The app printed its launch lines and then nothing until the prompt was answered; after Allow, listening started at 48000 Hz 2 ch with no restart of the tap, the display ran at 60 frames/s, and four seconds of the track gave 2 beats a second. While the prompt is up the wallpaper does not animate and the menu does not respond; that is the accepted cost of keeping the tap on the main thread (PLAN 4.7).
- Supporting measurement for M3.5.2 (the watchdog): a throwaway probe read `kAudioDevicePropertyDeviceIsRunningSomewhere` on the default output device twice a second. It read idle with nothing playing; running within half a second of another process starting to play four seconds of digital silence, and idle again within half a second of it ending; and idle throughout seven seconds of this app listening in silence. So the app's own tap does not make the output device read as in use, and an app that holds the output open while silent looks the same as one playing music.
- Not checked: output devices other than the built-in speakers; real music (only the generated track was used).

## M3.5.2 live check: the watchdog and the "can't hear audio" condition

**Outcome: passed**, on 2026-12-13 (the last run ended just after midnight on 2026-12-14), at M3.5.2. Run on macOS 26.7.3 with the built-in output.

- Method: the app was built with `scripts/bundle.sh`, signed with the certificate, and launched through `open` with `--stats --listen`; everything was read from the `audio:` stats lines. Sound came from another process: 16 s of digital silence, and the generated test track from the M3.5.1 check. In the permission runs the output was not muted, so the track was played at about -54 dB, which the tap captured at -69.0 dBFS RMS; that is enough for the watchdog, which only asks whether anything non-zero arrived.
- False alarm, as expected: with the app listening, another process played digital silence from 23:49:49. The app printed `event: nothing heard` and rebuilt the tap at 23:49:55, and raised `can't hear audio: the output device is in use but nothing is heard` at 23:50:02, 13 s after the silent playback began. The test track started at 23:50:06 and the condition was cleared in the same second; beats then read 2 a second as before.
- Switching access off for a running app: with the app listening and the track playing, the app's audio access was switched off in System Settings (System Audio Recording Only). macOS showed a Quit & Reopen dialog. Until the app was quit it kept receiving audio: every reading stayed at about -69 dBFS with no all-zero reading. When Quit & Reopen was chosen (after switching access back on), the app printed `listening stopped` and exited cleanly, and macOS started a new copy three seconds later with no command-line flags, so not listening.
- Starting without access: with access switched off, the app was launched at 23:59:10. The tap started with no error and no prompt, at 48000 Hz 2 ch, and delivered only zeros at about 94 callbacks/s. The watchdog rebuilt the tap at 23:59:17 and raised the condition at 23:59:23, 13 s after launch. While it stayed raised the tap was rebuilt every 30 s (23:59:54 and 00:00:24).
- Access switched back on: access was switched on while that same process was running, and it was not quit. The rebuild at 23:59:54 still gave zeros; the reading straight after the rebuild at 00:00:24 heard the track, and the condition was cleared at 00:00:25. The process was the one started at 23:59:10, so no relaunch was needed. It was not established whether audio would have returned without a rebuild, since the moment of the switch-on relative to the rebuilds is not known.
- No start failure or rebuild failure was seen in any run, so the retry-every-30-s path for a tap that cannot start is covered by unit tests only.
- Not checked: output devices other than the built-in speakers; the first-run prompt answered with "Don't Allow" (access was switched off in System Settings instead); the "tap format changed" trigger, which has still never been seen live.

## M3.6 live check: the test signal

**Outcome: passed**, on 2026-12-14, at M3.6. Run on macOS 26.7.3.

- Method: the app was built with `scripts/bundle.sh`, signed with the certificate, and launched through `open` with `--test-signal --stats` (no `--listen`), left running for 41 s and then quit. Everything was read from the `audio:` stats lines. A probe read `kAudioDevicePropertyDeviceIsRunningSomewhere` on the default output device twice a second for the first six seconds.
- Start: the app printed `audio: test signal in place of the tap` and then `audio: listening started, 48000 Hz 1 ch` by itself, with no prompt. The output device read idle throughout the probe's six seconds, so nothing was played.
- One loop, as designed: four one-second readings of `silent (all zeros)` with `features silent`; eight seconds of the intro with no beats (captured level rising to -38.2 dBFS RMS, hats showing in `high` from the fifth second of it); eight seconds of the groove at -29.3 dBFS RMS with 2 beats in every second; eight seconds of the loud passage at -15.2 dBFS RMS, peak -3.7 dBFS, with 2 beats in every second; three seconds of the tail with no beats; then silent again. That is 32 beats for the loop's 32 kicks, with strengths from 0.96 to 1.00 in the one-second lines.
- Drama: 0.00 through the intro, rising through the groove from 0.20 to 0.56, and through the loud passage from 0.66 to 0.84; then falling through the tail (0.72, 0.57, 0.44).
- The first loop's intro read loud (`level` about 0.90), and the second loop's intro read quiet (`level` about 0.2), as expected: on the first pass the normaliser has heard nothing louder yet.
- Not checked: the Start/Stop Listening menu item with the test signal; a run longer than one loop and nine seconds.

## M4.2 live check: the renderer skeleton and the preview window

**Outcome: passed**, on 2026-12-14, at M4.2, for what was measured. Run on the development Mac (M5 Pro, macOS 26.7.3, built-in display). The preview window and the desktop were not looked at by eye in this check; see below.

- Method: the app was assembled and signed with the certificate by `scripts/bundle.sh`.
- Bundled `--selftest`: the first run after the rebuild, with the new shaders, compiled them cold in 90.1 ms and made the distance field in 29.2 ms (decode 10.4, transform 17.4, texture 1.4). Three further runs: shaders 0.3 ms, distance field 28.6 to 28.7 ms. So the worst total seen is now about 119 ms, against check 11's target of under half a second.
- The launch path, timed with `--stats` on the bundled binary run directly for about four seconds each time, with no other instance running:
  - Desktop mode, two runs: `distance field: made in 30.1 ms (decode 11.5, transform 17.6, texture 1.0), ready 79.9 ms into launch` and `made in 30.8 ms (decode 11.4, transform 18.4, texture 1.0), ready 69.5 ms into launch`. The display lines read 60.0 callbacks/s, 60.0 frames/s, interval 16.7–16.7 ms, drawable bgr10a2Unorm 3600x2338.
  - `--window`, two runs: made in 28.4 and 29.1 ms, ready 89.1 and 96.2 ms into launch; 60.0 frames/s, drawable bgr10a2Unorm 1920x1200 (the 960 x 600 point window at 2x).
  - "Into launch" is measured from the start of `applicationDidFinishLaunching`. Shaders are still compiled synchronously on the main thread at launch.
- The offscreen renders of the real stencil were inspected as PNGs (written with `EYE_RENDER_DUMP`): the eye is a flat violet silhouette on black, the right way round compared with `images/eye-of-the-universe.png`, with its hole at the centre of the frame in both the landscape (720 x 450) and the portrait (450 x 720) render. At that small size, with no anti-aliasing yet, the thinnest spikes break into dashes; that is M4.3's work. The coloured area in the tests was 7004 pixels against an expected 6969.7, 0.5% over, with a 3% allowance.
- Not checked: the preview window and the desktop were not looked at by eye (only the stats lines and the offscreen renders); the user has not yet looked at the preview. An external display. Resizing the preview window by hand.

## M4.3 live check: the eye at rest

**Outcome: passed**, on 2026-12-14, at M4.3, for what was measured. Run on the development Mac (M5 Pro, macOS 26.7.3, built-in display). The preview window and the desktop were again not looked at by eye in this check; see below.

- Method: the app was assembled and signed with the certificate by `scripts/bundle.sh`.
- Bundled `--selftest`: the first run after the rebuild, with the changed shaders compiled cold, took 91.8 ms for the shaders and 30.0 ms for the distance field. Three further runs: shaders 0.3 to 0.4 ms, distance field 28.7 to 29.4 ms. So the worst total seen is about 122 ms, against check 11's target of under half a second.
- The launch path, timed with `--stats` on the bundled binary run directly for about five seconds each time, with no other instance running:
  - Desktop mode: `distance field: made in 30.0 ms (decode 10.8, transform 18.3, texture 0.9), ready 77.6 ms into launch`. The four display lines all read 60.0 callbacks/s, 60.0 frames/s, interval 16.7–16.7 ms, drawable bgr10a2Unorm 3600x2338.
  - `--window`: `distance field: made in 28.7 ms (decode 10.0, transform 17.7, texture 1.0), ready 79.9 ms into launch`. The four display lines read 60.0, 58.5, 59.2 and 60.0 frames/s at 1920x1200. The second and third lines' window held one interval of 29.2 ms: one late callback, with callbacks and frames equal throughout. At M4.2 the same run showed no late callback. Not investigated; the drawing cost is measured at M7.1.
- The offscreen renders were inspected as PNGs (written with `EYE_RENDER_DUMP`): at 720 x 450 the thin spikes are now continuous to their tips, where at M4.2 they broke into dashes; at 3600 x 2338 (the built-in display's drawable size) the edges are clean and sharp, and the hole is at the centre of the frame. The colour is a flat violet.
- Not checked: the preview window and the desktop were not looked at by eye (only the stats lines and the offscreen renders); the user has not yet looked. An external display. How the Display P3 violet looks on the screen itself (a PNG viewed elsewhere does not show that).

## M4.4 live check: the glow

**Outcome: passed**, on 2026-12-14, at M4.4, for what was measured. Run on the development Mac (M5 Pro, macOS 26.7.3, built-in display). The glow was looked at in PNGs only, not on the screen; see below.

- Method: the app was assembled and signed with the certificate by `scripts/bundle.sh`.
- Bundled `--selftest`: the first run after the rebuild, with the changed shaders compiled cold, took 95.6 ms for the shaders and 29.1 ms for the distance field. Three further runs: shaders 0.3 to 0.4 ms, distance field 28.0 to 28.5 ms. So the worst total seen is about 125 ms, against check 11's target of under half a second.
- The launch path, timed with `--stats` on the bundled binary run directly for about seven seconds each time, with no other instance running:
  - Desktop mode: `distance field: made in 29.9 ms (decode 10.7, transform 18.2, texture 1.0), ready 64.2 ms into launch`. The six display lines all read 60.0 callbacks/s, 60.0 frames/s, interval 16.7–16.7 ms, drawable bgr10a2Unorm 3600x2338.
  - `--window`: `distance field: made in 28.0 ms (decode 9.9, transform 17.2, texture 0.9), ready 81.0 ms into launch`. The six display lines all read 60.0 frames/s, interval 16.7–16.7 ms, at 1920x1200. The one late callback seen at M4.3 did not recur.
- The offscreen renders were inspected as PNGs (written with `EYE_RENDER_DUMP`): a thin bright halo follows every spike and the outline of the core, and a dim violet haze, thickest around the core, fades to black well inside the frame. The hole is faintly lit, the eye's own colour is unchanged, and there is no streak or seam where the stencil's texture ends. The renders match the prototype the glow's values were chosen from.
- The user looked at the M4.3 build and said the shade of violet is good (2026-12-14).
- Not checked: the glow was not looked at on the screen itself, by the user or otherwise, only in PNGs, which are 8-bit and so are not a test of banding on the 10-bit display. An external display.

## M4.4 glow revision live check

**Outcome: passed**, on 2026-12-14, after M4.4, for what was measured. The glow was revised at the user's request: a black centre, a haze that gathers around the core and is stronger near the rim, and a colour of its own for the glow (see `docs/TUNING.md`, T1 to T3). Run on the development Mac (M5 Pro, macOS 26.7.3, built-in display). The revised glow was looked at in PNGs only, not on the screen; see below.

- `swift test`: all 391 tests pass (34, 195 and 162 in the three targets).
- Real stencil with the rest pose against the CPU reference, worst brightness difference: 0.0018 where there is only glow (allowance 0.005) and 0.0033 at the eye's edges (0.03) at 720 x 450; 0.0019 and 0.0035 at 1600 x 1000.
- Black centre: every pixel within 0.8 hole radii of the centre is exactly 0, 0, 0 at 720 x 450, 450 x 720 and 1600 x 1000 (448, 448 and 2244 pixels).
- At 1.15 rim radii from the centre, in eight directions, the glow level is 0.097 to 0.139 (required: at least 0.03). The four corners of a 1600 x 1000 frame are exactly black.
- Synthetic shapes: the halo and haze profiles are within 0.0006 of the formula (0.004); the reach is within 0.0003 (0.02); the hole mask leaves no lit pixel at two scales; the glow's colour ratios are within 0.002 (0.02) and the eye's own colour is unchanged inside the shape.
- Method: the app was assembled and signed with the certificate by `scripts/bundle.sh`.
- Bundled `--selftest`: the first run after the rebuild, with the changed shaders compiled cold, took 94.2 ms for the shaders and 29.5 ms for the distance field. Three further runs: shaders 0.3 to 0.4 ms, distance field 27.8 to 27.9 ms. So the worst total seen is about 124 ms, against check 11's target of under half a second.
- The launch path, timed with `--stats` on the bundled binary run directly for about seven seconds each time, with no other instance running:
  - Desktop mode: `distance field: made in 30.2 ms (decode 11.6, transform 17.7, texture 0.9), ready 67.2 ms into launch`. The six display lines all read 60.0 callbacks/s, 60.0 frames/s, interval 16.7–16.7 ms, drawable bgr10a2Unorm 3600x2338.
  - `--window`: `distance field: made in 30.5 ms (decode 11.5, transform 18.0, texture 1.0), ready 93.3 ms into launch`. The six display lines all read 60.0 frames/s, interval 16.7–16.7 ms, at 1920x1200.
- The offscreen renders were inspected as PNGs (written with `EYE_RENDER_DUMP`): the hole is fully black; a lavender haze gathers around the core and has faded by the middle of the spokes; the spoke ends carry only the thin halo; the glow is lighter and bluer than the eye, whose own violet is unchanged; the corners are black, with no streaks.
- Not checked: the revised glow was not looked at on the screen itself, by the user or otherwise, only in PNGs, which are 8-bit and so are not a test of banding on the 10-bit display. An external display.

## M4.4 second glow revision live check

**Outcome: passed**, on 2026-12-14, after M4.4, for what was measured. The user looked at the first revision on screen, accepted the glow around the spokes and its colour, and asked for two more changes: the glow masked only within the hole itself, and the eye no longer washed out by the glow (see `docs/TUNING.md`, T4 and T5). Run on the development Mac (M5 Pro, macOS 26.7.3, built-in display). The result was looked at in PNGs only, not on the screen; see below.

- What changed: the mask is the hole's own size (black to 1.0 hole radii, the glow back by 1.25; it was 1.2 and 1.6), and the haze builds up over an onset moving away from the eye's edge (`hazeOnset`, 0.03 scene units; `hazeStrength` went from 0.14 to 0.17), so it stays low in the narrow gaps of the pattern. The eye was already drawn over the glow; its own pixels were not changed by either revision.
- Chosen from prototype renders on the real stencil. Two alternatives were tried and dropped: fading the haze inward from the rim of the core left a visible ring or clouds, because the pattern's outline is not a circle; and masking the hole by what is visible from the centre left jagged streaks at the hole's edge.
- The hole, measured in the stencil along 120 rays from the centre constant: the first covered pixel is 68 to 86 source pixels out, apart from the channels that open into the hole.
- `swift test`: all 392 tests pass (35, 195 and 162 in the three targets). New or changed: the haze's profile with an onset is within 0.004 of the formula on a straight edge; on the real stencil every pixel within 0.9 hole radii of the centre is exactly black at 720 x 450, 450 x 720 and 1600 x 1000 (it was 0.8); in a test shape the glow is back in a gap 1.3 hole radii from the centre; the reference bounds of 0.005 and 0.03 hold as before.
- Method: the app was assembled and signed with the certificate by `scripts/bundle.sh`.
- Bundled `--selftest`: the first run after the rebuild, with the changed shaders compiled cold, took 92.6 ms for the shaders and 28.8 ms for the distance field. Three further runs: shaders 0.3 to 0.4 ms, distance field 27.8 to 28.1 ms.
- The launch path, timed with `--stats` on the bundled binary run directly for about seven seconds each time, with no other instance running:
  - Desktop mode: `distance field: made in 30.4 ms (decode 10.8, transform 18.6, texture 1.0), ready 64.4 ms into launch`. The six display lines all read 60.0 callbacks/s, 60.0 frames/s, interval 16.7–16.7 ms, drawable bgr10a2Unorm 3600x2338.
  - `--window`: `distance field: made in 29.5 ms (decode 9.9, transform 18.6, texture 0.9), ready 96.9 ms into launch`. The six display lines all read 60.0 frames/s, interval 16.7–16.7 ms, at 1920x1200.
- The offscreen renders were inspected as PNGs (written with `EYE_RENDER_DUMP`): the hole is black to its own edge and the gaps of the pattern right around it are lit again; the gaps between the strokes are dark, so the pattern stands out clearly in the eye's own violet; the haze sits in the open space around the core; the halo along the spokes is as before.
- Not checked: the result was not looked at on the screen itself, only in PNGs, which are 8-bit and so are not a test of banding on the 10-bit display. An external display.

## M4.5 live check: the warp

**Outcome: passed**, on 2026-12-14, at M4.5 (M4.5.1 the liquid wobble, M4.5.2 the shockwave rings, M4.5.3 the bulge), for what was measured. Run on the development Mac (M5 Pro, macOS 26.7.3, built-in display). The warp was looked at in PNGs only, not in motion on the screen; see below.

- `swift test`: all 423 tests pass (53, 205 and 165 in the three targets). The suite takes about 37 s, most of it the CPU reference in a debug build.
- The CPU reference in the tests applies the same warp. GPU against the reference, worst brightness difference (allowance 0.005 where there is only glow, 0.03 at the eye's edges): on the real stencil at 1600 x 1000, 0.0012 and 0.0034 with the wobble, 0.0012 and 0.0036 with four rings, 0.0013 and 0.0036 with the bulge; on a synthetic spoked shape with all three at once, at most 0.0024 and 0.0062 over three scales.
- Wobble: a straight edge follows the formula within 0.049 px (allowance 0.1); the wobble keeps a disc's area (ratio 0.99988, allowance 1%); adding 2 pi to every phase leaves the frame unchanged.
- Rings: a disc's edge moves 3.7031 px against a predicted 3.7037 px (within 0.1); a ring far from the disc changes nothing; a ring at the very centre leaves the centre black.
- Bulge: a disc's edge moves 3.4948 px against a predicted 3.5032 px (within 0.1); on the real stencil with a bulge of 0.25 every pixel within 1.1 hole radii of the centre is black (the hole is drawn larger), where without it 724 of those 4232 pixels are not.
- With no strength set the frame is identical, pixel for pixel, to the unwarped one (checked for each ingredient).
- A brief for M4.5.1 had one faulty test: the edge-position check summed coverage across a part of the test image that runs past the field's left border, where the eye ends a second time. The implementer stopped and reported it; the measurement was corrected to count from a column inside the field, and the bounds were not changed.
- Method: the app was assembled and signed with the certificate by `scripts/bundle.sh`.
- Bundled `--selftest`: the first run after the rebuild, with the changed shaders compiled cold, took 106.3 ms for the shaders and 29.6 ms for the distance field. Three further runs: shaders 0.4 ms, distance field 29.5 to 30.5 ms. So the worst total seen is about 136 ms, against check 11's target of under half a second.
- The launch path, timed with `--demo --stats` on the bundled binary run directly for about eight seconds each time, with no other instance running:
  - Desktop mode: `distance field: made in 30.3 ms (decode 10.9, transform 18.3, texture 1.1), ready 75.9 ms into launch`. The seven display lines all read 60.0 callbacks/s, 60.0 frames/s, interval 16.6 to 16.7 ms, drawable bgr10a2Unorm 3600x2338.
  - `--window --demo`: `distance field: made in 29.0 ms (decode 10.4, transform 17.7, texture 0.9), ready 98.0 ms into launch`. The seven display lines are at 1920x1200: six read 60.0 frames/s, interval 16.7–16.7 ms, and one read 59.2 frames/s with one interval of 29.2 ms (a single late callback, as seen once at M4.3; not investigated; the drawing cost is measured at M7.1).
- After M4.5.1 and M4.5.2 the pacing check was not run, because another instance of the app was already running (not started by this work) and the single-instance rule prevents a second. It was run once after M4.5.3, as above.
- The offscreen renders were inspected as PNGs: with the wobble the long spokes bow gently and the core's pattern is slightly sheared; with rings the core's pattern is pushed outward near each ring and the spokes stay straight (a radial push moves a radial spoke along its own length); with the bulge the hole and the innermost pattern are enlarged and the spoke tips are where they were; in a demo frame at 3.0 s all three act together. In every case the hole is black, the glow follows the outline, and there are no folds, seams or streaks.
- Not checked: the warp has not been looked at in motion on the screen by anyone, only as still PNGs, so how the movement reads (speed, smoothness, strength) is not judged. An external display.

## M4.6 live check: the rays

**Outcome: passed**, on 2026-12-14, at M4.6, for what was measured. Run on the development Mac (M5 Pro, macOS 26.7.3, built-in display). The rays were looked at in PNGs only, not on the screen; see below.

- Before this step, on 2026-12-14, the user looked at the warp in motion (M4.5) and said: "once again, accepted provisionally".
- `swift test`: all 436 tests pass (60, 210 and 166 in the three targets). The suite takes about 38 s.
- The CPU reference in the tests now works out the rays too (the light, the ray sum with the same jitter, the bilinear reads, the composite). GPU against the reference, worst brightness difference (allowance 0.01 where there is only light, 0.03 at the eye's edges): on a synthetic spoked shape with strong rays, at most 0.0022 and 0.0059 over three scales, and 0.0020 and 0.0056 with the whole warp on as well; on the real stencil with the rest pose at 720 x 450, 0.0015 and 0.0033.
- A beam beyond a bar follows the formula `(40 - t)^2 / (2 * 40^2)`: measured 0.4386, 0.2726, 0.1193 and 0.0287 against 0.4395, 0.2720, 0.1188 and 0.0282 at 2.5, 10.5, 20.5 and 30.5 pixels beyond the bar's end (allowance 0.03). Beyond the ray length, and off the bar's line, the frame is exactly black.
- The hole stays exactly black under the rays (a ring shape at two scales, and the existing black-centre checks on the rest pose, which now has rays). The rest pose's corners are still exactly black at 1600 x 1000.
- At 1600 x 1000 the rest pose's rays brighten 275,484 pixels by more than 4 code values and darken none.
- With no rays set the frame is identical, pixel for pixel, to the one before, and no half-resolution textures are made.
- The existing stencil tests that compare the rest pose with the reference under the tighter bound of 0.005 now draw it without its rays; the rest pose with its rays has its own comparison, above.
- Method: the app was assembled and signed with the certificate by `scripts/bundle.sh`.
- Bundled `--selftest`: the first run after the rebuild, with the changed shaders compiled cold, took 99.0 ms for the shaders and 28.6 ms for the distance field. Three further runs: shaders 0.3 to 0.4 ms, distance field 28.3 to 28.4 ms. So the worst total seen is about 128 ms, against check 11's target of under half a second.
- The launch path, timed with `--stats` on the bundled binary run directly for about nine seconds each time, with no other instance running, all on the built-in display:
  - Desktop mode, rest pose (rays at their minimum): `distance field: made in 29.7 ms (decode 10.5, transform 18.4, texture 0.9), ready 65.9 ms into launch`. The eight display lines all read 60.0 callbacks/s, 60.0 frames/s, interval 16.6 to 16.7 ms, drawable bgr10a2Unorm 3600x2338.
  - Desktop mode with `--demo` (the warp and pulsing rays): ready 69.5 ms into launch. The eight display lines all read 60.0 frames/s, interval 16.7–16.7 ms, at 3600x2338.
  - `--window --demo`: ready 106.6 ms into launch. The eight display lines all read 60.0 frames/s, interval 16.6 to 16.7 ms, at 1920x1200. The single late callback seen at M4.3 and M4.5 did not occur.
  - So the three passes hold 60 fps at the built-in display's full size. This is the frame rate only: the drawing time per frame is not measured until M7.1.
- The offscreen renders were inspected as PNGs: with strong rays, soft shafts spread all round the eye, brightest around the core, and beams carry on well past the tips of the long spokes, fading outward; the spokes stay sharp over them, the pattern keeps its dark gaps and outline, and the hole is black. In the rest pose the rays are faint. No grain or stepping is visible at the display's native size.
- Not built: a separate ray shimmer. The rays already move with the wobble, since the light pass reads through the warp; a shimmer of their own is left to M5, if the Director needs one.
- Not checked: the rays have not been looked at on the screen itself, still or in motion, only in PNGs, which are 8-bit and so are not a test of banding or grain on the 10-bit display. GPU time per frame. An external display.

## M4.7 live check: the particles

**Outcome: passed**, on 2026-12-14, at M4.7, for what was measured. Run on the development Mac (M5 Pro, macOS 26.7.3, built-in display). The particles were looked at in PNGs only, not on the screen or in motion; see below.

- `swift test`: all 466 tests pass (70, 216 and 180 in the three targets). The suite takes about 44 s.
- Simulation tests: the same seed and calls give equal sparks after every one of 600 steps, and another seed differs; the count never passes 4096 (or a lower capacity asked for) under an emission rate of 100,000 a second; emission gives 1000 sparks (within 1) after 100 steps at 600 a second; sparks are born on the birth ring, spread evenly round it, move within the angular jitter of straight outward, follow the flow speed, fade in, fade out and are all gone before the reach. SplitMix64's first three values for seed 0 match the published ones.
- Drawing, GPU against the formula (allowance 0.01 of the glow colour): a single dot at five distances, worst difference 0.0012 (0.38815 against 0.38939); a straight streak and a slanted one, worst 0.0012; two sparks at one place give 0.40009 against 0.4; a spark narrower than a pixel is drawn 0.8 pixels wide and a quarter as bright, 0.19998 against 0.2. Beyond three sizes from a spark the frame is exactly black.
- GPU against the CPU reference, which now works out the sparks and the shoulder as well (allowances 0.01 where there is only light, 0.03 at the eye's edges): a synthetic spoked shape with glow, rays, the whole warp and 500 sparks, at most 0.0028 and 0.0056 over three scales; the real stencil with the rest pose and 700 sparks at 720 x 450, 0.0058 and 0.0048.
- The reference in the tests did not model the shoulder before; the sparks are the first light bright enough to reach it, so it does now. No existing allowance changed.
- A large spark placed on the eye's centre leaves every pixel of the hole exactly black and every fully covered pixel of the eye identical to the frame without it. On the real stencil with sparks the hole stays exactly black.
- A scene with 5000 sparks draws the same frame as its first 4096. With no sparks the frame is identical to before and no spark texture or buffer is made. Twenty frames in a row used one spark buffer.
- `DemoAnimation` stepped at 60 a second holds 743 sparks after 5 seconds (747 at most on the way).
- Method: the app was assembled and signed with the certificate by `scripts/bundle.sh`.
- Bundled `--selftest`: the first run after the rebuild, with the changed shaders compiled cold, took 101.0 ms for the shaders and 28.6 ms for the distance field. Three further runs: shaders 0.4 ms, distance field 28.3 to 28.6 ms. So the worst total seen is about 130 ms, against check 11's target of under half a second.
- The launch path, timed with `--stats` on the bundled binary run directly for about eleven seconds each time, with no other instance running, all on the built-in display:
  - Desktop mode, rest pose (no particles): ready 67.3 ms into launch. The ten display lines all read 60.0 callbacks/s, 60.0 frames/s, interval 16.6 to 16.7 ms, drawable bgr10a2Unorm 3600x2338.
  - Desktop mode with `--demo` (the warp, pulsing rays and particles): ready 70.3 ms into launch. The ten display lines all read 60.0 frames/s, interval 16.6 to 16.7 ms, at 3600x2338.
  - `--window --demo`: ready 104.6 ms into launch. The ten display lines all read 60.0 frames/s, interval 16.6 to 16.7 ms, at 1920x1200. No late callback.
  - So all four passes hold 60 fps at the built-in display's full size. This is the frame rate only: the drawing time per frame is not measured until M7.1.
- The offscreen renders were inspected as PNGs (the demo after 6 seconds, at 1600 x 1000 and at 3600 x 2338): a few hundred short pale-lavender streaks, all pointing outward from the centre, spread over the whole frame and denser near the core; none is drawn over the eye's strokes or in the hole.
- Not checked: the particles have not been looked at on the screen itself or in motion, only in still PNGs, so how the stream, the bursts and the streaks read in motion is not judged. GPU time per frame. An external display. The user has not yet seen the rays (M4.6) or the particles (M4.7) on screen; the milestone review follows this step.

## M5.4 live check: the live wallpaper

**Outcome: passed**, on 2026-12-14, at M5.4, for what was measured. Run on the development Mac (M5 Pro, macOS 26.7.3), with the bundled binary run directly, `--window --test-signal --stats`, for 12 seconds.

- `swift test`: all 570 tests pass (75, 214 and 281 in the three targets). No test of `MetalView` passing its link's timestamp could be written, because a frame cannot be driven in the tests without restructuring the view.
- Every display line read 60.0 callbacks/s and 60.0 frames/s, interval 16.7 to 16.7 ms, at 1920x1200.
- The `scene:` lines followed the signal: in its opening silence, swell 0.00, flow 0.10 and the sparks growing by 3 a second (3, 6, 9, 12); with the tone at level 0.90, swell 0.81 and flow 0.59 (the level squared, and 0.1 + 0.6 times it); and once the highs arrived at 0.49 the spark count rose (26, 42, 57).
- Frames rendered through `dumpTheLiveScene` were looked at: the eye, the glow, the rays and the sparks are all drawn, and the idle frame shows the faint glow and a few sparks. At the peak of a full-strength beat the glow and the sparks read almost grey-white (noted in `docs/TUNING.md`).
- The user's check, on 2026-12-14: the user ran the app on one display for about 30 minutes and found it working. The user wants some structural changes and the numbers tuned, and has left both for M7. Not checked: sync across two displays.

## M5.5 live check: the tuning panel

**Outcome: passed**, on 2026-12-14, at M5.5, for what was measured. Run on the development Mac (M5 Pro, macOS 26.7.3), with the bundled binary run directly.

- `swift test`: all 627 tests pass (75, 257 and 295 in the three targets). Not tested: showing the panel on screen and its meter timer, because no test puts a window on screen.
- With a hand-written `tuning.json` holding `"flowIdle": 0.5`, `--window --tuning --stats` was run for 7 seconds in silence. The `scene:` lines read `flow 0.50` (the default is 0.10), so the file is read at launch.
- The display lines read 60.0 callbacks/s and 60.0 frames/s, interval 16.7 to 16.7 ms, at 1920x1200, with `--tuning` given (the panel itself was not seen from the terminal). The file was unchanged afterwards.
- The panel's layout was looked at in an image rendered off screen: the meters, the performance line, the controls, the group headings and the rows are laid out as designed, and a changed value's label is bold.
- The user's check, on 2026-12-14: the panel opens from "Tuning…" and with `--tuning`, the sliders and typing both work and change the look live, Reset and Copy as JSON work, and the meters read well with music. Not checked: the test-signal switch.

## M5.6 live check: sound-to-screen delay

**Outcome: passed**, on 2026-12-14, at M5.6, for what was measured. Run on the development Mac (M5 Pro, macOS 26.7.3), with the bundled binary run directly, in a window (`--window --stats`), 1920x1200 drawable, 60 frames a second.

- `swift test`: all 658 tests pass (75, 271 and 312 in the three targets). Not tested: Metal's presented handler itself, because no test presents a frame.
- With the Mac's real audio (`--listen`, nothing playing, so the tap delivered zeros at about 94 callbacks a second), 9 seconds: every delay line read 43 ms, beats 53 to 54 ms, worst 59 ms.
- With the test signal (`--test-signal`), two runs of 14 and 22 seconds: 47 to 49 ms, beats 57 to 60 ms, worst 66 to 69 ms. The test signal is pumped by a timer in larger chunks than the tap's buffers, which is the likely reason it reads a little higher (not verified).
- The number leaves out the tap's own delay before the samples reach the app (the plan's estimate is 10 to 20 ms) and the display's response time. Adding the estimate to the real-audio numbers gives about 65 to 75 ms for a beat on average and about 70 to 80 ms at worst, under the 100 ms criterion and in line with the plan's estimate of about 80 ms at worst. The tap's delay itself was not measured; Core Audio's capture time stamp was not verified to mean anything for a tap, and can be looked at at M7.1 if the number matters.
- Seen, to follow up at M7.1, not solved: in these windowed runs about a third of the once-a-second display lines showed one or two skipped callbacks (57.0 to 59.2 frames/s, largest interval 29.1 to 29.2 ms, once 62.4 ms), and the rest read 60.0 with 16.7 to 16.7 ms. The commit before M5.6 (`48a3408`), built separately and run twice the same way for 22 seconds, showed the same (8 and 7 of 21 lines), so M5.6 did not cause it. The earlier checks at M5.4 and M5.5 recorded only the last lines of their runs, which read 60.0. The cause was not investigated; the Mac had just finished builds each time.
- Known small inaccuracy, not fixed: for less than one hop (about 11 ms) after real samples resume following made-up silence, the computed arrival time can be too early, until the first hop completes on real samples.
- Not checked, and the user's to check: the line in the panel on screen, the delay with music playing, and whether sound and motion feel simultaneous.

## M6.2 live check: the power monitor

**Outcome: passed**, on 2026-12-14, at M6.2. Run on the development Mac (M5 Pro, macOS 26.7.3), with the app bundled by `scripts/bundle.sh` (signed with the certificate; the bundle's self-test passed) and the bundled binary run directly, `--window --stats`, for 6 seconds.

- `swift test`: all 692 tests pass (75, 292 and 325 in the three targets). The changes themselves are tested with fake facts only.
- The second line printed was `power: on mains power, Low Power Mode off`, while `pmset -g batt` reported "Now drawing from 'AC Power'" and `pmset -g` reported `powermode 2` (not Low Power Mode). The system log had `Power at launch: on mains power, Low Power Mode off` from the app.
- The user's check, on 2026-12-14, with the same binary and flags: every real change printed its line, and nothing else was printed for power. Unplugging and plugging in: `power: event 15:11:14: on battery power, Low Power Mode off`, then `power: event 15:11:22: on mains power, Low Power Mode off`. Low Power Mode on and off: `power: event 15:11:29: on mains power, Low Power Mode on`, then `power: event 15:11:35: on mains power, Low Power Mode off`. With the Mac put to sleep and the charger unplugged and plugged in: `power: event 15:12:15: on battery power, Low Power Mode off`, then `power: event 15:12:22: on mains power, Low Power Mode off`.
- In the sleep trial one display line read `display 1: n/a callbacks/s, n/a frames/s, interval n/a, screen max 120 Hz, drawable bgr10a2Unorm 1920x1200`; every other one read 60.0 callbacks/s and 60.0 frames/s, interval 16.7 to 16.7 ms. This is expected: the system stops the display link while the display is asleep (check 6), so the second that line covers had no callbacks to measure.
- Not checked: which signal carried the change in the sleep trial, the power source's own notification or the read at wake. The lines do not say.

## M6.3 live check: pause and resume

**Outcome: passed.** On 2026-12-14, at M6.3, on the development Mac (M5 Pro, macOS 26.7.3), the app was bundled by `scripts/bundle.sh` (signed with the certificate; the bundle's self-test passed) and the bundled binary run directly, `--window --test-signal --stats`, for 8 seconds, on mains power.

- `swift test`: all tests pass (75, 326 and 325 in the three targets). The controller is tested with fake collaborators, so its tests use no Metal and no tap.
- The run printed, in order, `audio: test signal in place of the tap`, `power: on mains power, Low Power Mode off`, `playback: running`, the `distance field:` line (ready 96.3 ms into launch), and then `audio: listening started, 48000 Hz 1 ch`, with no flag asking for it. From then on the `scene:` lines followed the signal (swell 0.00 in its opening silence, then 0.15, 0.54, 0.72) with `wake 1.00`, and the display lines read 60.0 callbacks/s and 60.0 frames/s. So listening starts by itself once the wallpaper has drawn.
- The user's check, on 2026-12-14, in one run of the bundled app from 15:44:59 to after 15:52:33: Pause and Resume work from the menu; a resume during the settle starts the slowdown and then picks up again without stopping; unplugging pauses and plugging in resumes; and the settled line read `playback: settled 15:50:53 after 1.0 s, listening stopped`.
- The app's own log of that run agrees. Nine pauses settled, each between 0.98 and 1.01 s after it began (four by the user, five by power), and none at the deadline. A resume by hand on battery was followed by plugging in, and the app kept running. A pause by hand on battery was ended by Resume. At 15:52:00 the charger was unplugged and at 15:52:01 plugged in again: the pause settled at 15:52:01.27 and the app was running again at 15:52:01.37.
- A launch on battery, the user's check, on 2026-12-14, in a later run with `--test-signal`: the app starts paused by power. Its output was `audio: test signal in place of the tap`, `login item: status not found, location not eligible`, `power: on battery power, Low Power Mode off`, `playback: paused by power`, and the `distance field:` line (ready 97.2 ms into launch). There was no `audio: listening started` line, so nothing listened.
- Not checked: a launch in Low Power Mode on mains power, pausing and resuming by Low Power Mode, a pause with the screen locked (the deadline), a second display, whether there is a hitch at the frame where the tap is stopped, and which of the user's trials used the real tap.

## M6.4 live check: visibility suspension

**Outcome: passed**, on 2026-12-14, at M6.4, on the development Mac (M5 Pro, macOS 26.7.3). The Mac idle-sleeping, a second display, and the redraw on a resize and on a tuning change are still unchecked.

- `swift test`: all tests pass (75, 351 and 325 in the three targets).
- The app was bundled with `scripts/bundle.sh` and the bundled binary run directly in the desktop mode with `--test-signal --stats`, on mains power, for about 22 seconds. At 6 seconds the display was put to sleep with `pmset displaysleepnow`.
- At launch the new window reported hidden and then visible within the same second, before the first frame, as check 6 found: `visibility: display 1 hidden 16:08:24 (occluded), 0 frames drawn`, then `playback: running`, then `visibility: display 1 visible 16:08:24 after 0.0 s, 0 frames drawn`, then `audio: listening started, 48000 Hz 1 ch`. So with nothing visible at the moment the controller started, no tap was started, and listening began when the display reported visible.
- The display did not stay asleep: `screens slept` and `screens woke` both arrived at 16:08:30 and the display was hidden for 0.2 s (`visibility: display 1 hidden 16:08:30 (screens asleep), 359 frames drawn`, then `visible 16:08:30 after 0.2 s`). The Mac was in use, which woke it. Listening was not stopped and no `playback:` line was printed, as intended for a gap under 2 s.
- The lock notifications are printed and hide nothing: `visibility: event 16:08:31: screen locked` and `visibility: event 16:08:31: screen unlocked` arrived with no hidden line of their own; the two hidden and visible pairs at 16:08:31 were `(occluded)`, each 0.0 s.
- The display lines read 60.0 callbacks/s and 60.0 frames/s, interval 16.7 to 16.7 ms, throughout, before and after.
- The user's check, on 2026-12-14, in two later runs of the bundled app: an app put in full screen suspended listening and leaving it resumed listening; with the wallpaper paused, locking and unlocking left the still intact; and with the real tap, the user noticed no stutter when the desktop reappeared.
- The app's own log of those runs agrees. In the first, listening was suspended at 16:14:23 and resumed at 16:14:47, and a pause by the user settled after 0.98 s at 16:14:55. In the second, with the real tap (`--stats` only), listening was suspended at 16:17:11 and resumed at 16:17:13, and suspended again at 16:18:25 and resumed at 16:18:30.
- The audio assertion goes with the suspension (check 9). The user could not run `pmset` while the Mac was locked, but the system's power log (`pmset -g log`) shows `coreaudiod` releasing its `PreventUserIdleSystemSleep` audio assertion, held for 1 min 12 s, at 16:18:25, the second the app logged the suspension. At 16:21:24, with the app listening again, `pmset -g assertions` showed a new one, "Created for PID" with the app's PID and the resource `audio-in`, held for 2 min 53 s, so made when listening resumed at 16:18:30. The log has no matching entry for the shorter suspension at 16:17:11.
- Not checked: the Mac actually idle-sleeping with listening suspended; a redraw of the still on a resize and on a tuning change; a second display.

## M6.5.1 live check: the menu bar icon and the status line

**Outcome: passed.** On 2026-12-14, at M6.5.1, on the development Mac (M5 Pro, macOS 26.7.3), the app was bundled by `scripts/bundle.sh` (the bundle's self-test passed) and the bundled binary run directly, `--window --test-signal --stats`, for about 8 seconds, on mains power.

- `swift test`: all tests pass (75, 359 and 325 in the three targets).
- The run launched and printed as before (`power: on mains power, Low Power Mode off`, `playback: running`, `audio: listening started, 48000 Hz 1 ch`), drew at 60 frames a second throughout, and logged no error.
- The glyph was looked at only as rendered off screen from the same path, at 18 points at 2x and enlarged, on a light and a dark background and dimmed: the core, the hole and the ten spikes read at that size.
- The user's check, on 2026-12-14, after M6.5.4, with the app relaunched from the fresh bundle: passed, with no issue reported. The user had already seen the icon in the menu bar after M6.5.1 and found its shape fine. The icon dims on Pause and on unplugging and brightens on Resume and on plugging in, without the menu being opened; the status line reads as designed on battery and in Low Power Mode, and is absent while running and after a pause by hand. Capturing the screen was not permitted to this session, so none of this was seen by it.

## M6.5.2 live check: Audio Access… and the warning line

**Outcome: passed.** On 2026-12-14, at M6.5.2, on the development Mac (M5 Pro, macOS 26.7.3).

- `swift test`: all tests pass (75, 361 and 325 in the three targets). `scripts/bundle.sh` built the app and its self-test passed.
- The link: `open "x-apple.systempreferences:com.apple.preference.security?Privacy_ScreenCapture"` started System Settings, which then reported its current pane as `com.apple.settings.PrivacySecurity.extension` ("Privacy & Security") and its window's title as "Screen & System Audio Recording". That is the page with the app's audio access.
- The new build was not launched: a copy of the app started by the user was already running, and the app allows only one.
- The user's check, on 2026-12-14, after M6.5.4, with the app relaunched from the fresh bundle: passed, with no issue reported. Audio Access… opens the Screen & System Audio Recording page. The warning line was raised by the false alarm recorded at M3.5.2 (another process playing 30 s of digital silence with nothing else playing): the menu's first line read "Can't hear audio: check Audio Access", and real sound cleared it. The warning with the permission actually denied was not run at this step; the condition itself was seen that way at M3.5.2.

## M6.5.3 live check: Start at Login on by default

**Outcome: passed.** On 2026-12-14, at M6.5.3, on the development Mac (M5 Pro, macOS 26.7.3), the app was bundled by `scripts/bundle.sh` (the bundle's self-test passed) and the bundled binary run from the build folder, `--window --test-signal --stats`, for 7 seconds.

- `swift test`: all tests pass (75, 367 and 325 in the three targets). The tests use a fake login item and a record kept in memory; one test writes the record to a preferences suite of its own and removes it.
- From the build folder nothing was registered and nothing stored: the run printed `login item: status not found, location not eligible` and no `first launch` line, and afterwards `defaults read local.eotu.wallpaper` reported that the domain does not exist. The rest of the launch was as before, at 60 frames a second.
- The user's check, on 2026-12-14, after M6.5.4, with the app relaunched from the fresh bundle: passed, with no issue reported. With the app copied to the Applications folder, the first launch from there turned Start at Login on by itself; turned off in the menu, it stayed off at the next launch.

## M6.5.4 live check: the Option-only items

**Outcome: passed.** On 2026-12-14, at M6.5.4, on the development Mac (M5 Pro, macOS 26.7.3), the app was bundled by `scripts/bundle.sh` (the bundle's self-test passed) and the bundled binary run from the build folder, `--window --test-signal --stats`, for 7 seconds.

- `swift test`: all tests pass (75, 370 and 325 in the three targets).
- The run launched, listened and drew at 60 frames a second as before, with no error. The bundle's `Info.plist` carries version 0.1.0 and build 1, so the version line should read "Version 0.1.0 (1)".
- The user's check, on 2026-12-14, after M6.5.4, with the app relaunched from the fresh bundle: passed, with no issue reported. A plain click shows neither Tuning… nor the version; a click with Option held shows both, and Tuning… opens the panel.

## M6.6 live check: Save Still Image

**Outcome: passed.** On 2026-12-14, at M6.6, on the development Mac (M5 Pro, macOS 26.7.3).

- `swift test`: all tests pass (75, 394 and 325 in the three targets).
- The full-size still: a test rendered the default tuning's rest pose at 3024x1964 and wrote it through the real encode-and-write path. The 16-bit PNG is 5,553,531 bytes (5.6 MB), rendered in 16 ms and written in 358 ms; the 8-bit alternative is 2,557,562 bytes (2.6 MB), rendered in 9.9 ms and written in 179 ms. `sips` reported 3024 x 1964, 16 bits per sample, 3 samples per pixel, no alpha, profile Display P3. Looked at scaled down, it shows the eye at rest in violet on black with its glow and rays.
- The app was bundled by `scripts/bundle.sh` (the bundle's self-test passed) and the bundled binary run from the build folder, `--window --test-signal --stats`, for 7 seconds: it launched, listened and drew at 60 frames a second as before, with no error.
- The user's check, on 2026-12-14: Save Still Image… works from the menu, and with the saved still set as the macOS wallpaper, the change from the system wallpaper to the app's own, paused, at login is seamless. So the 10-bit depth stays; the 8-bit fallback was not needed.
- Not checked: a second display, and the `still: saved` line with `--stats` in the user's run.

## M6.7 live check: Copy Diagnostics

**Outcome: passed.** On 2026-12-14, at M6.7, on the development Mac (M5 Pro, macOS 26.7.3).

- `swift test`: all tests pass (75, 436 and 333 in the three targets).
- The app was bundled by `scripts/bundle.sh` (the bundle's self-test passed) and the bundled binary run from the build folder, `--window --test-signal --stats --print-diagnostics`, for 9 seconds. Five seconds after launch it printed this report:

```
Eye of the Universe diagnostics, 2026-12-14 17:57:16
App: version 0.1.0 (1), running 5 s
System: macOS 26.7.3 (25G342), Mac17,9, Apple M5 Pro
Launch flags: --window --test-signal --stats --print-diagnostics

Preview window: 1920x1200 pixels, scale 2, 120 Hz, drawable bgr10a2Unorm, hidden (occluded)
  drawing 60.0 frames/s, CPU 0.3 ms (worst 0.5), GPU 1.5 ms (worst 2.7)

Playback: running
Power: mains, Low Power Mode off

Audio: listening, 48000 Hz 1 ch
  100 callbacks/s, last sound 0.0 s ago, peak -37.0 dBFS over the last 10 s
  rebuilds: 0, can't hear audio: no

Start at Login: unavailable (status enabled), in the Applications folder: no, signature: certificate

Last log lines:
  17:57:11 [login] Launch: start at login status enabled, location not eligible
  17:57:11 [power] Power at launch: on mains power, Low Power Mode off
  17:57:11 [playback] Playback at launch: running
```

- It agreed with the `--stats` lines of the same second: the drawable (bgr10a2Unorm 1920x1200), 60.0 frames/s, 100 audio callbacks/s, 48000 Hz 1 ch, and the peak (-37.0 dBFS, the peak of the one second of signal after the test signal's opening silence). The launch flags, mains power, the running playback, the certificate signature, and Start at Login `unavailable` from the build folder with the raw status `enabled` (the copy in the Applications folder is registered) are all as they were. The three log lines are the three the app had logged since launch.
- One wrinkle seen: the preview window was behind other windows, so the report said `hidden (occluded)` on the first line and `drawing 60.0 frames/s` on the second. Both are true: nothing suspends the `--window` preview, which is a development mode only.
- The user's check, on 2026-12-14: Copy Diagnostics from the menu and the pasted report look good, and the checks asked for were done (the report in desktop mode with the real tap, and one copied while paused), with nothing found wrong and nothing the user wanted left out.
- Not checked: the report on battery and with a display hidden; an error-level log line and a redacted one in a real report; a second display.

## M6.8 live check: the app icon

**Outcome: partly seen.** On 2026-12-14, at M6.8, on the development Mac (M5 Pro, macOS 26.7.3).

- `scripts/make-icon.sh` made `support/AppIcon.icns` (839 kB, ten sizes from 16 to 1024 pixels). Looked at as PNGs: at 512 pixels the eye with its glow on a black rounded tile; at 64 and 32 pixels still a violet starburst with a dark centre.
- `scripts/bundle.sh` built the app with `Contents/Resources/AppIcon.icns`; the signature verifies and the bundle's self-test passed. `swift test`: all tests pass (75, 436 and 333 in the three targets); no Swift source changed at this step.
- Asked for the bundled app's icon with `NSWorkspace.icon(forFile:)`, macOS returned this icon, with its own edge highlight and without the grey tile it puts behind an icon of the wrong shape.
- Not checked, and the user's to check: the icon as Finder shows it for the app; and the places an app with no Dock icon shows one: Login Items and the Screen & System Audio Recording list in System Settings, the audio permission prompt, and the app's alerts. Those may show the old generic icon until the copy in the Applications folder is replaced with a new build.

## M7.1 check: performance against the budget

**Outcome: passed, with two criteria reworded with the user**, on 2026-12-15, at M7.1, on the development Mac (M5 Pro, Mac17,9, macOS 26.7.3), built-in display, mains power.

Setup

- A small code change came first (commit `6118d82`): `--stats` now prints one more line per display about once a second, `display 1 time: CPU 0.31 ms (worst 0.52), GPU 1.48 ms (worst 2.71)` (that string is the format example from the test, not a measurement): the mean and worst CPU and GPU time of the frames drawn over the last second. `swift test`: all tests pass (75, 437 and 333 in the three targets).
- The app was bundled with `scripts/bundle.sh` (signed with the certificate; the bundle's self-test passed) and run in desktop mode with `--stats`, the output kept in a log, and the process sampled every 5 seconds with `top` (CPU, CPU time, memory).
- The drawable was 3600x2338 (bgr10a2Unorm): the built-in display was in a scaled mode, not its native 3024x1964, so about 1.4 times the pixels the criterion in PLAN section 7 assumed. Screen maximum 120 Hz.
- A first launch, with the binary run directly from the assistant's shell, heard nothing: the tap delivered all zeros, the watchdog rebuilt it twice (`nothing heard`) and the "can't hear audio" condition was raised, because macOS ties the audio permission to the process that launched the binary. The run that counts was started with `open --stdout`, as the README already says to. The two minutes of the first launch were kept as a reading with the tap delivering zeros: GPU about 4.4 to 4.8 ms a frame, CPU about 5.5 to 6% of one core by `top`.
- The user drove four stretches: real music, silence, paused from the menu, and hidden behind a full-screen app.

Music, 12:12:25 to 12:27:51 (926 s, 925 once-a-second readings)

- Every one of the 925 display lines read 60.0 callbacks/s and 60.0 frames/s, with the longest interval 16.7 ms. No skipped callback.
- CPU time per frame: mean 0.30 ms, 95th percentile of the one-second means 0.33 ms, worst single frame 0.88 ms.
- GPU time per frame: mean 5.36 ms, median 5.34, lowest one-second mean 4.79, 95th percentile 5.66, highest one-second mean 6.29, worst single frame 7.22 ms.
- Delay from sound to screen: mean 51.5 ms (highest one-second mean 52); beats mean 62.0 ms (highest 63); the worst beat in any second 72 ms, 67 ms on average. As at M5.6 this leaves out the tap's own delay (the plan's estimate is 10 to 20 ms), which was not measured; with it a beat is about 72 to 82 ms on average and about 82 to 92 ms at worst, under 100 ms.
- CPU by `top`: mean 6.1% of one core (56.37 s of CPU time over 919 s), highest 5-second reading 7.8%.
- Memory by `top`: 290 MB at the start and at the end of the stretch.
- Sparks: 838 on average, 1344 at most. Eight of the seconds were silent, probably gaps between tracks.

Silence, 12:27:51 to 12:30:05 (134 s)

- 133 of 134 seconds at 60.0. One second, 12:30:05, read 56.0 frames/s with a longest interval of 54.9 ms. The pause from the menu is logged at 12:30:06, so the menu was probably open; the cause was not investigated.
- CPU 0.24 ms a frame; GPU mean 4.81 ms (worst frame 8.33); delay 52 ms, beats 62 ms, worst 74 ms; `top` 5.4% of one core; memory 290 to 295 MB.
- So the GPU cost is nearly the same in silence as with music: it is the full-screen passes, not the sparks.

Paused, 12:30:08 to 12:32:54 (166 s)

- `playback: event 12:30:06: paused by user`, `audio: listening stopped`, `playback: settled 12:30:07 after 1.0 s, listening stopped`. No display, time or delay lines for the whole stretch, so no frames were drawn.
- CPU: 0.01 s of CPU time over 162 s (0.01% of one core). Memory fell from 224 MB to 161 MB.
- The system's power log (`pmset -g log`) shows `coreaudiod` releasing the app's `PreventUserIdleSystemSleep` audio assertion at 12:30:07, after 18 min 8 s.

Hidden, 12:33:00 to 12:35:03 (123 s)

- After a resume at 12:32:55, `playback: event 12:32:59: listening suspended, nothing visible`; `listening resumed, a display is visible` at 12:35:04. No display, time or delay lines in between.
- CPU: 0.09 s of CPU time over 117 s (0.08% of one core). Memory 162 to 180 MB.
- After the stretch the app drew at 60.0 again (37 seconds read, all 60.0) with memory at 251 MB.

Where the CPU goes

- A 5-second `sample` of the process while drawing in silence found no hot spot. The main thread was idle in about 97% of the samples; `MetalView.step` was in 62 of 3942 (1.6%), about half of that in Metal's encoder set-up inside `Renderer.encodeFrame`. The audio thread was in the app's IOProc in 2 of 3942 samples (under 0.1%). The rest of the 6% is Metal's and Core Animation's own threads submitting and presenting 60 frames a second.
- The app's own frame work, 0.30 ms a frame at 60 frames a second, is about 1.8% of one core.

GPU share of the chip

- The user ran `sudo powermetrics --samplers gpu_power -i 1000 -n 15` twice. Without the wallpaper running (12:40:06 to 12:40:20): GPU active 1.7% of the time on average, at 338 MHz, 10 mW. With the wallpaper drawing and music playing (12:43:16 to 12:43:30), at 3600x2338: GPU active 48.9% of the time on average, almost all of it at 338 MHz, the lowest of the GPU's clock speeds (the top one listed is 1620 MHz), 750 mW; over the same seconds the app's `time:` lines read GPU 5.33 ms a frame and 60.0 frames/s.
- So the time per frame is long because the GPU stays at about a fifth of its top clock speed. Scaled by clock speed (338/1620), 5.33 ms is about 1.1 ms at the top speed, and the whole system's GPU activity with the wallpaper drawing is about 10% of the chip (about 7% the wallpaper's own frames; most of the rest is the system compositing the desktop 60 times a second, not measured separately). This scaling assumes GPU throughput is proportional to clock speed, which was not measured.
- Estimate for the friend's M3 Pro, using the plan's assumption that it is about half as fast: roughly 14 to 20% of its GPU depending on the display's pixel count, at or just under a fifth. The real figure is still to be read from the friend's diagnostics report (check 13).

Against the criteria, decided with the user on 2026-12-15

- A steady 60 fps, the delay under 100 ms, and no frames, no capture and effectively no CPU while paused or hidden: met as written.
- GPU: 5.36 ms a frame is over the criterion's 2 ms as it was written. The 2 ms figure stood in for "under a fifth of the graphics chip" and assumed a GPU at full speed. The user approved rewording it to 2 ms at the GPU's top clock speed; by that measure the wallpaper is at about 1.1 ms. So quality levels (M7.2) are not needed and were not built.
- CPU: 6.1% of one core is above "at most a few percent". The user accepted it, since the app's own work is under 2% and the rest is the cost of presenting 60 frames a second, and the criterion was reworded to the measured figure.
- The user's own observations before the run, from the tuning panel over a long session (the process had been up 12 h 14 min when sampled): 60 fps stable, the largest sound-to-screen delay seen 63 ms and about 50 ms on average, beats about 60 ms on average and about 70 ms at worst, and the battery going from 95% to 94% over about 30 minutes of music on battery power. That process, sampled before the run: 5 min 38 s of CPU time in 12 h 14 min, 7.0 to 7.4% of one core while drawing, memory footprint 331 MB with a peak of 403 MB.

Not checked, or left open

- The tap's own delay (still the plan's estimate).
- The native 3024x1964 mode; by pixel count the GPU time there would be about 3.8 ms a frame at the lowest clock speed (an estimate).
- A second display.
- Whether memory is flat over hours: 290 MB was flat over 15 minutes here, and the 331 MB of the 12-hour process has no launch reading to compare with. This belongs to the soak at M8.2.
- Seen, for M8.1, not investigated: during the music stretch the power log shows a `PreventUserIdleDisplaySleep` assertion held by `coreaudiod` under the app's audio context for 18 min 8 s and released at the pause at 12:30:07, together with the system-sleep one. In a later listening stretch in silence `pmset -g assertions` showed only the `PreventUserIdleSystemSleep` one (`Created for PID` the app, resource `audio-in`) and no display-sleep assertion. What brings the display-sleep one about is not known.
- The one slow second at 12:30:05 (above).
- The M5.6 follow-up on skipped callbacks in windowed runs just after builds: in this desktop-mode run the only readings off 60.0 were the first second after launch (58.0 frames/s, longest interval 49.3 ms) and the one at 12:30:05. The windowed case itself was not rerun.

## M7.3 live check: Save as Default

**Outcome: not yet seen on screen; tests and bundle only.** On 2026-12-15, at M7.3, on the development Mac (M5 Pro, macOS 26.7.3).

- `swift test`: all tests pass (75, 458 and 333 in the three targets). 21 are new: 15 for the store and 6 for the panel. They cover loading with neither, either and both of `tuning.json` and `default-tuning.json`; a bad default file; saving as the default (the file written, `tuning.json` removed, a pending save cancelled, nothing applied); saving when the tuning is the baked values; a failed write changing nothing; both resets with and without a saved default; the round trip through a second store; and, in the panel, the button's title and enabled state, a declined confirmation, the three Reset choices, the bold state against the saved default, and both alerts' strings and button order. No existing assertion changed meaning.
- The app was bundled by `scripts/bundle.sh`, signed, and the bundle's self-test passed.
- Layout, measured off screen with a temporary test (since removed): with the checkbox on the buttons' line the content needed 443 points, more than the panel's default width of 440 and its minimum of 380. With the checkbox moved to the right end of the delay line, the content's fitting width is 346 points. At the minimum width the delay text can be cut short at its end.

Not checked, and the user's to check

- The panel on screen: no test shows a window, and the app was not run.
- The "Save as Default…" button between "Copy as JSON" and "Reset…", and both alerts: "Save the current values as the default?" (Save and Cancel), and "Reset every value to its default?" with its third button, "Original Values", once a default has been saved.
- The layout at the default width and at the minimum width, including the "Test signal" checkbox at the right end of the delay line.
- Saving a default on the user's Mac, then changing values and choosing Reset…, which should return to the saved default, and Original Values, which should return to the baked values and keep the saved default.
- That a label is bold against the saved default and not the baked value.

## M7.4 live check: effect switches

**Outcome: not yet seen on screen; tests and bundle only.** On 2026-12-17, at M7.4, on the development Mac (M5 Pro, macOS 26.7.3).

- `swift test`: all 904 tests pass (359 in EyeCore, 75 in EyeRender and 470 in the app target), against 866 (333, 75 and 458) before the step. New are `Tests/EyeCoreTests/DirectorSwitchTests.swift` (15 tests) and additions to the tuning, JSON, store and panel tests. They cover what each switch does to the scene when off, all nine off giving exactly the rest pose (`director.scene == tuning.restScene`), the switches in the saved and copied JSON (only a JSON boolean sets one), the store applying a switch at once and saving it without touching the analysis or a pending analysis update, and, in the panel, the nine checkboxes, their bold state and the greying of rows. Two existing tests' expected values changed because of the design: the count of the tuning's stored children (90 to 91, the switches being one stored set) and the member count of the full JSON text (90 to 99). No tolerance changed.
- The app was bundled by `scripts/bundle.sh`, signed, and the bundle's self-test passed.

Not checked, and the user's to check

- The panel on screen: no test shows a window, and the app was not run. That each of the nine headings (Glow, Rays, Sparks, Warp, Loudness, Pulse, Highs, Drama ceilings and Colour) has an "Enabled" checkbox directly under it, on by default, and that the other groups have none.
- The greying: with a switch off, its rows (and those of other groups that need it) are greyed, with the value and the bold marking kept; Glow's and Rays' own rows are never greyed.
- Each switch's effect with music playing: off, the effect holds its rest look and no longer animates or reacts, and the glow and rays stay on screen; on, it moves again at the next frame.
- All nine off: the wallpaper looks the same as the paused wallpaper (the app still draws and listens, so it does not save power).
- The switches surviving a relaunch, Reset and Save as Default: an off switch is still off after a relaunch, Reset returns it to the default, and Save as Default keeps it.

## M7.5.1 live check: embers

**Outcome: not yet seen on screen; tests, a byte-identity check, two off-screen stills and the bundle only.** On 2026-12-18, at M7.5.1, on the development Mac (M5 Pro, macOS 26.7.3).

- `swift test`: all 938 tests pass (386 in EyeCore, 80 in EyeRender and 472 in the app target), against 904 (359, 75 and 470) before the step. New are `SpokePointsTests`, `EmberSystemTests` and `DirectorEmberTests`, with additions to the renderer, loader, stencil, driver, tuning and panel tests. Existing tests whose expected values changed because of the design: the tuning's stored-value and parameter counts (90 to 104), the effects list and needs count (49 to 63), the JSON member count (99 to 114), the panel's row and checkbox counts (90 to 104 and 9 to 10), the stats line's text, the uniform layout (192 to 224 bytes), and `theMidAndSilenceHaveNoEffect`, renamed `theMidDrivesOnlyTheEmbersAndSilenceHasNoEffect` because the mids now drive the embers. No tolerance changed.
- Byte identity: four frames with no embers (the rest pose, two lively live scenes at 1920x1200 and 1600x1000, and an idle scene) were rendered before and after the change and compared with `cmp`; they are identical.
- Two off-screen stills, at 1920x1200 with the default tuning and steady features with the mids at 0.7, at 8 s and 11 s, with 64 and 67 embers alive beside 81 and 89 sparks, were looked at by the assistant. The embers show as small faint purple dots near the spokes, much dimmer than the sparks. Not judged: anything in motion.
- The app was bundled by `scripts/bundle.sh`, signed, and the bundle's self-test passed.

Not checked, and the user's to check

- That the embers are visible at all at the starting values. If not, Strength and Size are the sliders to raise.
- The wandering path, the rise and the blinking in motion.
- That they respond to the mids: more and brighter embers on vocals and guitars than on a bare kick.
- The shade against the eye: a shade darker, and following the eye's colour as it shifts.
- The panel: the Embers group after Sparks, with its "Enabled" checkbox on by default and its fourteen rows; off, no embers appear.
- Whether the effect is kept, which decides whether it is merged into `dev`.

## Vocal trial, before M7.5.2

**Outcome: a qualified success, by the user's judgement; the voice feature is to be built as M7.5.2.** On 2026-12-18, on the development Mac, with a throwaway app outside the wallpaper's source (`build/vocal-trial/`, which git ignores, with its log `vocal-trial-log.csv` beside it).

- Why: the user found the visuals dominated by the bass and the beats, with vocals barely reflected, and asked whether an effect could follow vocals as such and not the mids in general.
- What was tried: two signals over the system's audio, taken in stereo. One is the confidence of the built-in sound classifier (SoundAnalysis, `SNClassifySoundRequest`, version 1, which knows 303 sounds) that it hears `singing`, `choir_singing`, `rapping` or `humming`, the highest of the four, in windows of 1 s with a new answer four times a second. The other is the sustained sound between 300 Hz and 3.4 kHz in the centre of the stereo picture: per bin, the power of the middle signal less that of the side signal, no less than 0, with the median over about 150 ms taken to drop drum hits, read against a reference that follows the whole band. "Voice" was the centre band while a gate, opened by the classifier, was open.
- Checked by the assistant on made-up audio: a tone in one channel reads 0 in the centre and the same tone in both channels reads 1; centred clicks are dropped; a spoken clip reads 0.95 or more as speech and about 0.02 as singing.
- First round, by the user, on four tracks (a vocal-heavy jazz number, a classic rock song, a synth-heavy electronic song and a rap song): the classifier follows the vocals with about a second's delay; "voice" moves with the phrases; no false alarms were seen; heavily processed vocals and some rap phrases were lost in the middle of a line and picked up again by its end.
- Second round, by the user, on the same four tracks, about 6.5 minutes in all, with the gate's level and hold as sliders and the space bar held while singing was heard (the user called these marks imprecise, and late at the starts): 204 s were marked as vocal, and 100 s were instrumental (59 s unmarked and at least 4 s from any mark, and the openings of the jazz track, 23 s, and of the rap track, 22 s, which the user confirmed were instrumental).
- In the instrumental time the confidence idles at about 0.03 to 0.05 and rises in short blips, to 0.20 in the jazz opening and 0.24 in the rap one (the rap track was played with a 0.5 s window, where the idle level was nearer 0.10). When the singing starts it jumps: in the jazz track from 0.10 to 0.53 at second 24, where the lyrics start.
- So one level is not enough. A gate that opens at 0.15 and holds for 2.5 s misses 1.2% of the marked time but was open for 21.5 s of the 100 instrumental seconds, opening there 6 times; one at 0.25 misses 3.9% and opened there once. A gate with two levels, opening at 0.25, staying open while the confidence has been at or above 0.10 within the last 2.5 s, misses 1.2% and never opened in the instrumental time (it was open there for 1.4 s, all of it tails after phrases). It opened at 24.3 s in the jazz track and at 23.8 s in the rap track, against vocals from seconds 24 and 23, and 0.4, 0.4, 0.5 and 1.2 s after the user's marks at the four phrase starts where it had been closed just before.
- Cost: over a file of 182 s the classifier took about 1.1 s of processor time, about 0.6% of one core, whatever the window; this was measured on speech and counts processor time only.
- Limits: four tracks, 100 s of instrumental sound and imprecise marks, so the percentages are rough. The 0.5 s window was used for one track only and is not compared. A centred lead instrument is told from a voice by the classifier alone.

## M7.5.2 live check: the voice feature

**Outcome: not yet checked with music in the app; tests, a throwaway run of the classifier over synthesised speech and the bundle only.** On 2026-12-18, at M7.5.2, on the development Mac (M5 Pro, macOS 27.3), on the `experiments` branch.

- `swift build` was clean. `swift test`: all 1000 tests pass (426 in EyeCore, 80 in EyeRender and 494 in the app target), against 938 (386, 80 and 472) before the step. Existing tests changed in their expected counts and texts only: the tuning's stored-child and parameter counts (105 to 109 children, 104 to 108 values), the needs count (63 to 67), the JSON member count (114 to 119), the panel's row, checkbox and meter counts (104 to 108, 10 to 11 and 6 to 8), the features line's text, and the diagnostics report's example from 20 lines to 21. No tolerance changed.
- `scripts/bundle.sh` built and signed the bundle, and the bundle's self-test passed.
- A throwaway test, not kept, ran the app's real classifier and the extractor over a clip of synthesised speech (mono, 48 kHz, 182 s) as fast as it could be read. With the 1.0 s window the first answer came after 1.15 s of audio, the singing confidence had a median of 0.015 and a highest value of 0.16, the gate never opened and `voice` stayed at 0. With the 0.5 s window the first answer came after 0.64 s, the median was 0.12 and the highest value 0.26, the gate opened and `voice` reached 0.93. So the 0.5 s window reads speech much higher than the 1.0 s window does, and at the default levels it lets speech through at times; this agrees with the vocal trial, where the rap track played with a 0.5 s window idled near 0.10. The classifier's status stayed running throughout.
- Cost: processor time for the classifier, the extractor and the test's own copying together was about 2.3 s for the 182 s, about 1.3% of one core.

Not checked, and the user's to check

- Whether `voice` follows real singing inside the app, with music playing: the Singing and Voice meters in the tuning panel should rise with the vocals and fall in the instrumental passages.
- How the two classifier windows (0.5 s and 1.0 s, the "Classifier window" slider in the Voice group) compare on music: whether the analysis stays acceptable at 0.5 s, and whether the gate's levels need to move with it.
- The panel on screen: the Voice group after Highs with its "Enabled" checkbox on by default and four rows, and eight meters at the top.
- The switch: off, `voice` and `singing` read 0 and the classifier is not run (Copy Diagnostics then reads `Voice: off`); on, it runs again without the analysis relearning the level.
- `--stats`: the features line ends with `singing` and `voice`, and Copy Diagnostics has the `Voice:` line after the audio lines.

## M7.5.3 live check: the colour band

**Outcome: the first build was seen on screen by the user, who rejected its colour; the band's hue was then held within the eye's hue range, and that build is not yet checked on screen.** On 2026-12-19, at M7.5.3, on the development Mac (M5 Pro, macOS 27.3), on the `experiments` branch.

- `swift build` was clean. `swift test`: all 1,018 tests pass (440 in EyeCore, 84 in EyeRender and 494 in the app target), against 1,000 before the step. New are `DirectorColourBandTests` and, in the renderer's tests, one for the uniforms and three for the picture. Existing tests changed in their expected counts and layout only: the tuning's stored-child and parameter counts (109 to 117 children, 108 to 116 values), the needs count (67 to 75), the JSON member count (119 to 128), the panel's row and checkbox counts (108 to 116 and 11 to 12), and the uniform layout (224 to 304 bytes). No tolerance changed.
- Four stills were rendered off screen at 1800 x 1169 from the real stencil, through a temporary test (removed, not committed), with scenes made by the real Director at the default tuning, and looked at by the assistant. With the highs dominant and no drama, one band at radius 0.48 was blue, colour (0.324, 0.334, 0.906), against the eye's (0.485, 0.260, 0.725). With the bass dominant, the band was on the magenta side, (0.765, 0.324, 0.906), against the eye's (0.380, 0.260, 0.725). At full drama the highs-dominant band was (0.324, 0.624, 0.906). With an interval of 1.2 s at full drama, three bands at radii 0.90, 0.48 and 0.06 were all (0.908, 0.324, 0.778). The bands were visible in all four and confined to the eye's shapes; the calm 30 degree band was visible but subtle, and the full-drama one plain.
- What the stills showed about the shape: the eye's core ends at about 0.29 of the eye's radius (the rim radius, 270 of 930 source pixels), so at the default speed a band crosses the maze in under a second and spends the rest of its roughly 3.5 s as short dashes moving out along the spokes.
- `scripts/bundle.sh` built and signed the bundle from the step's commit, and its self-test passed.
- The user saw that build on 2026-12-19 and rejected the colour: "the colour average goes too far from the purple/violet hue I need from the Eye. We already had a colour change effect on the Eye, I want the bands to reflect those." The band's hue is now held within the eye's own hue range (`docs/PLAN.md` 4.13), with the offset's default 15 degrees (was 30) and its range 0 to 60 (was 0 to 180). The colours of the four stills above are the first build's.
- After the change `swift test` passed all 1,019 tests (441 in EyeCore): the hue tests of `DirectorColourBandTests` were rewritten for the new rule and one was added, by the assistant, with no tolerance changed. Two stills were rendered as before, with a 1.2 s interval. With the highs dominant and no drama, the bands were (0.500, 0.324, 0.908) against the eye's (0.517, 0.259, 0.727); with the bass dominant at full drama, (0.665, 0.324, 0.908) against (0.364, 0.259, 0.727). Both stayed violet; the calm band was faint, told apart mostly by its brightness, and the full-drama one plain. The bundle was rebuilt and its self-test passed.

Not checked, and the user's to check

- The band in motion, and its timing against music.
- Whether the trigger level (0.5) and the interval (3 s) suit real highs: they were chosen without any recording of the highs. The High meter in the tuning panel is the guide for the level, since the trigger reads the highs as the meter does.
- Whether the dashes on the spokes read as a band; if not, Speed and Width are the sliders to try first.
- The panel on screen: the Colour band group after Embers with its "Enabled" checkbox on by default and seven rows, and "Band hue at full drama" in the Drama ceilings group.
- The switches: Colour band off, no bands; Highs off, no new bands (those travelling go on).

## M7.5.4.1 check: the maze paths

**Outcome: the routes are found and baked, and checked by tests, by numbers and by a picture the assistant looked at; nothing is on screen yet, so there is nothing for the user to see.** On 2026-12-19, at M7.5.4.1, on the development Mac (M5 Pro, macOS 27.3), on the `experiments` branch.

- `swift build` and `swift build -c release` were clean. `swift test` passed all 1,047 tests (84 in EyeRender, 507 in the app target and 456 in EyeCore), against 1,019 before the step. No existing test line changed; tests were only added.
- On the real artwork there are 48 routes, 28 first and 20 second. `scripts/bake-maze-routes.sh` printed `48 maze routes (28 first, 20 second) ... 181620 bytes; search took 30.5 ms`. The implementer's runs took 28.8 to 33.8 ms; in a debug build the search took about 290 to 540 ms. Re-baking after the commit left the file byte-identical, and the test that recomputes the routes in the debug test build finds them exactly equal to the file baked by the release build.
- The picture written by the dump test (`EYE_RENDER_DUMP`, `maze-routes.png`) was looked at by the assistant: the routes run down the middle of the channels, smoothly, and their exit legs run straight out between the spokes.
- `--selftest` prints `...; 48 maze routes loaded)` and does not run the search.
- Baking saves about 30 ms a launch. The design had estimated 0.3 to 0.5 s of one background core, from the unoptimised prototype; the built search stops the second searches early, runs them in parallel and confines its arrays to the square round the rim circle.

Not checked

- Anything on screen: there is nothing to see until M7.5.4.2.
- `scripts/bundle.sh` was not run for this step.

## M7.5.4.2 check: the beams' drawing

**Outcome: the beams are drawn and checked by tests and by stills the assistant looked at; they are not yet checked on screen by the user.** On 2026-12-19, at M7.5.4.2, on the development Mac (M5 Pro, macOS 27.3), on the `experiments` branch.

- `swift build` was clean. `swift test` passed all 1,088 tests (95 in EyeRender, 511 in the app target and 482 in EyeCore), against 1,047 before the step. Existing tests changed in their expected counts, layout and texts only: the tuning's stored-child and parameter counts (117 to 123 children and 116 to 122 values), the needs count (75 to 81), the JSON member count (128 to 135), the panel's row and checkbox counts (116 to 122 and 12 to 13), the uniform layout (304 to 320 bytes), the stats line's text, the rest pose's expected scene (it gains the beams' strength and colour) and the helper that undoes what the Director drives. No tolerance changed.
- Four stills were written by the dump test (`EYE_RENDER_DUMP`: `beams-2s.png`, `beams-6s.png`, `beams-warped.png` and `beams-dense.png`) at 1800 x 1169, with the real Director, the default tuning, the real baked routes and silent features, and looked at by the assistant; the dense and the warped ones were also enlarged about the eye. The beams lie in the channels with a brighter head and a fading tail, leave by the openings and fade out between the spokes, and under the warp stay in their channels. At the default brightness of 2.5 they read as paler lavender dashes a little brighter than the eye's walls, fairly subtle rather than strongly neon. Whether that is enough is for the user to judge on screen.
- `scripts/bundle.sh` built and signed the bundle from the step's commit, and its self-test passed (`...; 48 maze routes loaded)`).

Not checked

- The beams in motion.
- The cost on the GPU, which was not measured: the design estimated one extra small pass and one more texture read per pixel, both skipped with no beams, well under the rays' cost. The tuning panel's frame-time line shows it.
- Anything on screen, including the panel's Beams group after Colour band with its "Enabled" checkbox on by default and six rows, and the switch: Beams off, no beams, and those alive removed.
- Whether the starting values (brightness 2.5 first) suit; the launch rate is a stand-in's, to be replaced at M7.5.4.3.

## M7.5.4.3 check: the beams' scheduling

**Outcome: the voice launches the beams, checked by tests, by a probe on the real routes and by stills the assistant looked at; it is not yet checked on screen by the user, and every starting value is the user's to tune.** On 2026-12-19, at M7.5.4.3, on the development Mac (macOS 27.3), on the `experiments` branch.

- `swift build` was clean. `swift test` passed all 1,118 tests (95 in EyeRender, 511 in the app target and 512 in EyeCore), against 1,088 before the step. Tests from before the step changed only as follows: the stand-in launcher's tests in `BeamSystemTests` and `DirectorBeamTests` were replaced by tests of the new behaviour; the counts (122 to 132 values, 123 to 133 stored children, 81 to 91 values with needs, 135 to 145 JSON members and 122 to 132 panel rows); `Renderer.beamSegmentLimit` (2,048 to 3,072), the test of that limit now being written in terms of it; the two tests that needed beams (`SceneDriverTests` and `MazeRoutesTests`) now feed a voice; and the dump test now feeds a voice that steps up and holds. No tolerance changed. While building, the implementer wanted to loosen two bounds in its own new tests and did not: it rewrote those two tests to expect exact values instead.
- A first build's trail dropped to the voice at once. The assistant replayed the launcher's rules over the vocal trial's log (`build/vocal-trial/vocal-trial-log.csv`, the voice feature recomputed from its columns at ten readings a second, five stretches of music of 39 to 109 seconds) and found 40 to 85 attacks a minute, an attack at nearly every syllable. The trail was given a release time of its own (`beamAttackRelease`, 1 second) and the threshold's default was raised from 0.15 to 0.2 before the commit.
- A throwaway probe, a temporary test removed before the commit, on the real baked routes and the committed code gave: among the 48 routes each shares more than 0.03 eye radii of its start with 1 to 10 others; in 300 bursts of 8 beams launched 0.025 s apart at 0.3 eye radii a second, 67 of the 8,400 pairs of beams were still on a stretch their routes share, against 845 of 8,400 with the routes picked at random; and the real launcher and Director at the default tuning, run at 60 frames a second over the same five stretches of logged voice (interpolated between readings), gave 6.9, 2.7, 29.0, 19.4 and 20.3 attacks a minute, 2.3, 1.8, 4.7, 3.2 and 3.0 beams launched a second, 4.6, 3.7, 9.7, 6.7 and 6.7 beams alive on average, and at most 18, 25, 26, 36 and 20 alive at once (the cap is 48). The spread between songs is wide: on the two with the steadiest voice attacks are rare and the sustain does most of the work.
- Four stills were written by the dump test (`EYE_RENDER_DUMP`: `beams-1s.png`, `beams-2s.png`, `beams-warped.png` and `beams-dense.png`; a voice that steps to 0.6 and holds, and for the dense one a voice of 1 with the most the tuning allows) and looked at by the assistant, `beams-1s.png` and `beams-dense.png` enlarged about the eye. After the burst the beams are spread around the maze on different channels, not bunched on one. Their brightness is as subtle as noted at M7.5.4.2.
- `scripts/bundle.sh` built and signed the bundle from the commit, and its self-test passed.

Not checked

- Anything on screen or in motion, including the panel's Beams group with its sixteen rows.
- Whether attacks fall where a listener hears a line begin: the log has no markings of lines.
- The cost on the GPU with up to 48 beams.
- Whether the starting values suit; they are the user's to tune.

## M7.7 check: bass and beats by their strength in the music

**Outcome: passed on stock loops, then rejected by the user on two real songs the same day; see the M7.7.2 check.** On 2026-12-26, at M7.7, on the development Mac (macOS 27.3), on the `dev` branch.

- The suites passed: 519 tests in EyeCore, 95 in EyeRender and 511 in the app target, 1,125 in all, against 1,118 before the step. No tolerance or bound changed. Existing tests changed as follows: the normaliser's tests read `ownBass` where they read `bass`; the counts (132 to 136 values, 133 to 137 stored children, 145 to 149 JSON members and 132 to 136 panel rows); and in two beat tests the steady tone went from 0.4 to 0.3, since kicks of 0.3 under a louder tone are, by the new rule, not full beats.
- A throwaway probe, outside the repository, ran 24 of Apple's stock loops and mixes of them, 30 s each, through the analysis before and after the step, at the default tuning. The table gives the mean of `bass` raised to the bass curve, which drives the bulge, and the beats a minute with their mean strength:

| Sound | Bulge before | after | Beats before | after |
|---|---|---|---|---|
| Contrails, acoustic guitar | 0.318 | 0.001 | 108 at 0.51 | 8 at 0.37 |
| Summers End, acoustic guitar | 0.455 | 0.008 | 232 at 0.45 | 68 at 0.46 |
| City of Angeles, choir | 0.190 | 0.000 | 20 at 0.43 | none |
| Summers End, guitar and bass | 0.753 | 0.541 | 238 at 0.56 | 238 at 0.70 |
| City Nights, four parts | 0.429 | 0.256 | 175 at 0.54 | 175 at 0.76 |
| Longing, four parts | 0.778 | 0.662 | 110 at 0.61 | 105 at 0.83 |

- The drama and `ownBass` had the same means before and after, to five decimals, in all 24.
- Limits: loops at their own levels, not finished songs, and no opera or low solo voice among them.

Not checked

- Anything on screen or with real songs, and the panel's new rows.

## M7.7.2 check: beats that stand out

**Outcome: on recordings of the two songs M7.7 failed on, the acoustic one no longer pulses and the bass-heavy one pulses about as often as the user tapped. The user then tried it on 8 songs and provisionally accepted it.** On 2026-12-26, at M7.7.2, on the development Mac (macOS 27.3), on the `dev` branch.

- How the songs were recorded: a throwaway app (`build/bass-recorder/`, which git ignores) saved 90 s of what the tap gives the wallpaper, in mono, with the moments the user tapped the space bar on a beat that should move the eye: none in the acoustic song, 58 in the bass-heavy one.
- What the recordings showed. Acoustic: 54% of the energy from 150 to 300 Hz, 11% from 100 to 150 Hz, 3% from 60 to 100 Hz and none to speak of below. Bass-heavy: 94% below 100 Hz, in long held notes.
- The finished code replayed over them with the user's own tuning, from 2 s in the acoustic song and from 22 s, where the bass enters, in the other:

| | Beats a minute, M7.7 | M7.7.2 | Mean strength, M7.7 | M7.7.2 | Bulge above 0.2, M7.7 | M7.7.2 |
|---|---|---|---|---|---|---|
| Acoustic song | 78 | 1 | 0.56 | 0.24 | 0% of the time | 0% |
| Bass-heavy song | 116 | 52 | 0.84 | 0.46 | 89% | 8% |
| Drum loop, City Nights | 55 | 49 | 0.96 | 1.00 | 0% | 25% |
| Drum loop, Longing | 85 | 68 | 0.94 | 0.92 | 0% | 35% |
| Drum loop, Accelerate | 270 | 126 | 0.80 | 0.76 | 83% | 62% |

- The user's taps cannot say which note is a beat: the old beats matched 46 of the 58, against about 36 for the same taps moved by a random time. How often they come can be used, and in stretches of 5 s the new beats and the taps differ by 1 or less in 14 of the 18, and by 3 at most; 4 faint beats fall in the quiet opening, where there are no taps.
- Three stock guitar loops give no beats. The drama and `ownBass` were the same as M7.7's on every hop of both songs.
- The eye's breathing over the bass-heavy song is as large as before (about 10% of its size with the user's Breath gain).
- The suites passed: 529 tests in EyeCore, 95 in EyeRender and 511 in the app target, 1,135 in all. No tolerance or bound was loosened. Existing tests changed as follows: the bulge's test was rewritten for the new behaviour; the counts (136 to 141 values, 137 to 142 stored children, 149 to 154 JSON members, 136 to 141 panel rows and 91 to 92 values with needs); the test signal's bass is read from `ownBass`, since its held note is at 110 Hz; the hits that merge now do so within the new gap (0.3 s, was 0.11 s); and some signals were changed so that what they test is in the pulse band and stands out: the bed under the kicks went from 0.3 to 0.1, the held bass note under the kicks from 0.3 to 0.2 with the 90 Hz kick moved to 70 Hz, and one steady tone from 100 to 60 Hz.
- Known consequences: a kick no louder than the bass held under it is a middling beat, not a strong one; and a kick or drum whose whole body lies above about 90 Hz is weak in the pulse band.

Not checked

- By the assistant, anything on screen, and any song but these two.

## Carried forward from M2

Things found or left open during M2, grouped by the step that closes them.

- M3.5.1 (production audio tap, first part): closed. The tap stays on the main thread and is started only once the wallpaper has drawn, and the first-run prompt was seen with the wallpaper behind it (see the M3.5.1 live check). This was the item "build the tap off the main thread, or at least after the windows are up" from check 2.
- M3.5.2 (rebuild triggers and the watchdog): closed. The watchdog treats zeros with the output device idle as the normal silent case. All three rebuild triggers were kept, because other kinds of output device (USB, HDMI or DisplayPort, AirPlay, multi-channel interfaces) are untried and a rebuild costs about a second. The "tap format changed" trigger and a failed rebuild have still never been seen live (see the M3.5.2 live check).
- M4.1 (distance field): closed. Generation was timed in the self-test, at about 28 ms; the worst total seen, with a cold shader compile, was about 55 ms, against the target of under half a second (check 11). M4.2 timed the launch path and the new shaders (see the M4.2 live check). M4.3 measured a cold compile of 91.8 ms and a worst total of about 122 ms (see the M4.3 live check). M4.4 measured a cold compile of 95.6 ms and a worst total of about 125 ms (see the M4.4 live check). The revised glow measured a cold compile of 94.2 ms and a worst total of about 124 ms (see the M4.4 glow revision live check). M4.5 measured a cold compile of 106.3 ms and a worst total of about 136 ms (see the M4.5 live check). M4.6 measured a cold compile of 99.0 ms and a worst total of about 128 ms (see the M4.6 live check). M4.7 measured a cold compile of 101.0 ms and a worst total of about 130 ms (see the M4.7 live check). Every M4 shader is now in, so that figure is final for M4.
- M6.4 (visibility suspension):
  - Stopping capture when nothing is visible is built (M6.4): it stops 2 s after nothing is visible, and the audio assertion is released with it (see the M6.4 live check). It is a requirement for the Mac to idle-sleep, not only a saving (check 9).
  - Confirm that the Mac does idle-sleep with capture stopped; that is still not observed directly.
  - The lock notifications question is decided: they are log-only (M6.4), because occlusion alone covered lock in every trial (check 6).
  - Per-display suspension with more than one display is still covered by unit tests only.
- M6.5.3 (Start at Login toggle): registering by default at first launch is not built yet. Still unchecked: that it stays off across a log-out, that the registration survives the app being replaced by a newer build, and the needs-approval path (check 8).
- M7.1 (performance): the built-in display runs in a scaled mode, so the drawable is 3600 x 2338 pixels, larger than the panel's native size, which is 3024 x 1964: about 42% more pixels (PLAN section 1.2).
- M8.1 (robustness walkthrough): connecting and disconnecting an external display, resolution and arrangement changes (check 5); the screen saver and fast user switching (check 6); other kinds of output device with the rebuild triggers (check 10).
- At the end: checks 13 and 14.
- Accepted, with no step: while a widget is being added or moved macOS shows the real wallpaper (check 5); a window covering the desktop and Mission Control raise no visibility signal, so the wallpaper keeps drawing behind them (check 6).
