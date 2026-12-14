# Eye of the Universe wallpaper

This project is a music-reactive animated wallpaper for macOS. It shows the Eye of the Universe emblem (the artwork in `images/`) at the centre of a black background and animates it in response to whatever the Mac is playing. It exists purely for its end result: the author wants it as their own wallpaper and will share it with one friend. It is not a learning exercise, a portfolio piece or a public product, so every choice favours reaching a good-looking, reliable result over being instructive, impressive or widely distributable. It is finished when it runs on both Macs and behaves as described here.

The wallpaper is a small native Mac app, written in Swift and rendered with Metal, that draws behind the desktop icons on every connected display. It has no window and no settings screen; a menu bar icon offers pause/play, quit and a "Start at login" toggle, and it starts at login by default. It listens to the Mac's own audio output rather than the microphone. Loudness sets the speed of the animation, bass hits and beats drive the pulse, and higher sounds drive the particles. The eye is accompanied by three kinds of light, a pulsing glow, rays and particles, and all of them expand, warp and pulse with the music while the background stays black. Everything remains in the violet/purple family, though shade and brightness may vary. The intensity sits between an ambient background and a full visualiser: calm most of the time, with heavy distortion reserved for the biggest moments, and a slow, gentle idle animation when nothing is playing. When the Mac switches to battery power or Low Power Mode the wallpaper pauses itself and shows a still frame of the eye; the user can resume it from the menu bar at full speed and frame rate, and it resumes by itself when power returns unless the user paused it by hand.

The scope is deliberately narrow. Only two machines are supported, an M5 Pro on macOS 26 and a friend's M3 Pro that is believed to be up to date, so the app targets Apple silicon and current macOS only; the friend's exact macOS version should be confirmed before a minimum is fixed. The app is shared directly rather than through the App Store, with the friend approving it and granting the system-audio permission on first run. The existing artwork is used as it is. Out of scope are user-configurable looks, colour cycling beyond the purple family, a background wash, microphone input, a reduced-quality power mode, and support for Intel or older macOS. The reasoning behind each decision is recorded in `docs/.guild/ideaman/` (I00 to I12); the detailed design, including how audio is captured and analysed and how the visuals are built, is left to the planner.

---

# Design

This section is the technical design produced by the planner. The idea above is unchanged and remains the ground rules. Each decision is logged in `docs/.guild/planner/` (P00 to P30); the numbers in brackets below refer to those logs and to the ideaman logs (I00 to I12). Where this section refines the idea above, this section is the one to follow.

## 1. Ground rules and established facts

### 1.1 Refinements to the idea

- **Artwork.** "The existing artwork is used as it is" now means the shape is kept exactly, while the colour is applied by the app. Only the PNG's alpha channel is used (P04).
- **Paused still.** The still frame shown while paused is always the rest pose, reached by easing over about a second, never a frozen mid-warp frame (P12).
- **Menu.** Beyond pause/play, Start at Login and Quit, the menu has an "Audio Access…" item (P18) and three items that appear only while Option is held: Tuning… (P15), Save Still Image… (P28) and Copy Diagnostics (P27).

### 1.2 Facts found during planning

| Fact | Source |
| --- | --- |
| The development Mac is an M5 Pro on macOS 26.7.3 with a 3024 x 1964 built-in display at 120 Hz. | Checked directly |
| macOS 27 is the current release, but both Macs are on macOS 26.7.3. The friend's version was confirmed by the user on 2026-12-12, after the design was approved. | SDK on disk; user (C00) |
| Xcode is not installed. The Command Line Tools provide Swift 6.4 and the macOS 27.0 and 26.5 SDKs; there is no `metal` shader compiler and no XCTest. | Checked directly |
| A swiftly-managed Swift 6.4.3 toolchain was installed during planning, and `.swift-version` in the project root pins it. It uses the same Command Line Tools SDKs. | Checked directly |
| There are no code-signing identities on the development Mac. | Checked directly |
| macOS has no public live-wallpaper API. The Wallpaper frameworks in the 27 SDK are private. | Research |
| A full build, test, bundle, sign and run cycle works without Xcode. Building and the shader self-test pass with both the Command Line Tools Swift 6.4 and the swiftly Swift 6.4.3; bundling and signing were exercised with the former. | Spike, run on this Mac |
| `swift test` passes as it is with the swiftly Swift 6.4.3. With the Command Line Tools Swift 6.4 it fails to find the Swift Testing macro plugin unless given `-Xswiftc -plugin-path -Xswiftc /Library/Developer/CommandLineTools/usr/lib/swift/host/plugins/testing`. | Checked directly at M1.1 |
| The built-in display runs in a scaled mode, 1800 x 1169 points at 2x, so a full-screen drawable is 3600 x 2338 pixels, about 42% more than the panel's native 3024 x 1964. | Checked at M2.2 |
| The PNG is 1950 x 1698; 94.9% transparent; 93.5% of opaque pixels are one purple (about `#6644AA`); 3.1% are grey speckle artefacts. | Measured |
| The eye's central hole is centred at about (946, 858) px with a radius of about 69 px. The image centre is (975, 849), so the hole, not the image centre, is the eye's true centre. | Measured |
| The SVG is a 182-path auto-trace with the same flaws and is not used. | Measured |

### 1.3 Platform target

- Apple silicon only (arm64). Minimum macOS 26.0. Both Macs run 26.7.3, so the app is built and verified on macOS 26 only.
- macOS 27 is deferred, by the user's decision (C00): the user will update the development Mac to 27 once the wallpaper is finished, and anything that breaks is fixed then, on that Mac.
- Built against the SDK the toolchain selects by default. Only APIs present in both the 26 and 27 SDKs are used. The Core Audio tap headers are byte-identical between the 26.5 and 27.0 SDKs.

## 2. Tech stack

| Concern | Choice |
| --- | --- |
| Language | Swift 6, Swift 6 language mode with strict concurrency. The swiftly 6.4.3 toolchain pinned by `.swift-version` is the standard one. The Command Line Tools 6.4 also builds the package, but its `swift test` needs an extra flag (see 1.2) |
| Third-party dependencies | None |
| App framework | AppKit: `NSApplication` delegate, `NSStatusItem` menu, `NSWindow`, `NSPanel` |
| Rendering | Metal, through a `CAMetalLayer`-backed `NSView` per display |
| Shaders | Metal Shading Language source files, shipped as text and compiled at launch with `MTLDevice.makeLibrary(source:)` (P19) |
| Frame pacing | `NSView.displayLink(target:selector:)`, limited to 60 fps (P05) |
| Audio capture | Core Audio process taps: `CATapDescription`, `AudioHardwareCreateProcessTap`, a private aggregate device and an IOProc (P17) |
| Signal processing | Accelerate (vDSP) |
| Cross-thread state | `Synchronization.Atomic` in a single-producer, single-consumer ring buffer |
| Power state | IOKit power sources and `ProcessInfo` Low Power Mode notifications |
| Start at login | ServiceManagement, `SMAppService.mainApp` |
| Image loading and saving | ImageIO and CoreGraphics |
| Persistence | `UserDefaults` for flags; a JSON file in Application Support for tuning values |
| Logging | `os.Logger`; no network use and no telemetry |
| Build | Swift Package Manager, plus `scripts/bundle.sh` to assemble the `.app` (P19) |
| Tests | Swift Testing (`import Testing`), run with `swift test` from the swiftly toolchain |
| Signing | `codesign` with a self-signed certificate, hardened runtime (P20) |
| Distribution | A zip made with `ditto`, handed over directly (I12) |

## 3. Architecture

### 3.1 Package layout

```
Package.swift                 swift-tools-version 6.2, platforms: [.macOS(.v26)]
Sources/
  EyeCore/                    Pure logic. No AppKit, no Metal. Fully unit-testable.
    Audio/                    RingBuffer, AudioFeed, HopFramer, SpectrumAnalyzer, FeatureExtractor,
                              OnsetDetector, DramaMeter, Normalizer, TapWatchdog, TestSignal,
                              AudioLevel, LevelCounters (M2.3.1)
    FrameRateMeter            Measures a rate over the last second (M2.2)
    Visibility                The rule for when a display's wallpaper is visible (M2.4)
    Scene/                    SceneState (M4.2, with the warp's fields from M4.5, the rays' from M4.6, the sparks' from M4.7 and the rays' shimmer from M5.3.3), ParticleSystem, Spark and SeededGenerator (M4.7), Tuning and TuningParameter (M5.1), SceneClock and Phase (M5.2), Director (M5.3.1, the loudness; M5.3.2, the bass and beats; M5.3.3, the highs and the drama ceilings; M5.3.4, the settle and the rest pose; M5.3.5, the colour), ColourShift (M5.3.5)
    Playback/                 PlaybackStateMachine
    Art/                      AlphaMask, DistanceField, EyeArt (the stencil's size, the eye's centre, hole radius and rim radius), ArtGeometry
  EyeRender/                  Metal renderer.
    Renderer, ShaderLibrary, DistanceFieldTexture
    Shaders/                  .metal source files, declared as .copy("Shaders"): Fullscreen, Scene, Warp (M4.5), Eye (M4.5, moved out of Scene), Light (M4.6), Rays (M4.6), Sparks (M4.7), Composite
  EyeOfTheUniverse/           Executable. AppKit shell and system integration.
    main, AppDelegate, InstanceLock, SelfTest, WallpaperWindowManager, MetalView, AudioTap, TestSignalTap,
    ListeningController (temporary until M6; holds the rebuild policy and the watchdog), DeferredStart, PowerMonitor, VisibilityMonitor, PlaybackController, StatusMenu,
    TuningPanel, StillExporter, Diagnostics, LoginItem, EyeStencil, DistanceFieldLoader, PreviewWindow, DemoScene (M4.5, temporary until the Director at M5.4), DemoAnimation (M4.7, likewise)
    Resources/                Eye stencil PNG (a copy of images/eye-of-the-universe.png, guarded by a test), menu bar glyph; declared as .copy("Resources")
Tests/
  EyeCoreTests/
  EyeRenderTests/
  EyeOfTheUniverseTests/
scripts/                      bundle.sh, package.sh
support/                      Info.plist template, app icon, read-me for the friend
images/                       Source artwork, and eotu.png, the user's reference for the glow's shade
```

Two rules follow from the spike. Every `.metal` file must live under the copied `Shaders/` folder, or the build tries to run the missing shader compiler and fails. No test target may import XCTest, or the whole test build fails.

### 3.2 Data flow

```
 Core Audio tap ─samples─▶ RingBuffer ─▶ AudioFeed ────────features─▶ Director ─▶ SceneState ─▶ Renderer ─▶ display 1
 (audio thread)                          (main thread)                   ▲            ▲            └──────▶ display 2 …
                                                                         │            │
                                                             Tuning ─────┘   ParticleSystem

 PowerMonitor ──┐
 VisibilityMonitor ──┼─events─▶ PlaybackController ─start/stop─▶ AudioTap, display links
 StatusMenu ────┘        (owns PlaybackStateMachine)
```

There is one scene. Every display renders the same `SceneState` at the same moment (P08).

### 3.3 Threads and timing

- **Audio thread.** The IOProc mixes the incoming buffer down to mono (the mean of the channels) straight into the ring buffer, and adds to the level counters that the diagnostics read. It allocates nothing, takes no locks and logs nothing.
- **Main thread.** Everything else runs here: display link callbacks, analysis, simulation, Metal command encoding, menu and panel. The workload is small, and keeping it on one thread removes a class of synchronisation bugs. All app types are `@MainActor`.
- **Background, once.** At launch `DistanceFieldLoader` decodes the stencil and computes the distance field off the main thread (a detached task); the texture is then made on the main thread and given to the renderer. The windows and views exist from the start and draw black until it is ready. If it fails, the error is logged once and they stay black. Shaders are still compiled synchronously on the main thread at launch.

Per frame, on the first display link callback for a given timestamp: drain the ring buffer, run the analysis hops in order, update the Director, advance the scene, then encode. Further callbacks for the same instant from other displays reuse the already-advanced scene. Until the frame loop exists (M5.4), `ListeningController` drains the ring buffer on a 60 Hz timer while listening.

## 4. Subsystems

### 4.1 App shell

- A menu-bar-only app: `LSUIElement` is true, so there is no Dock icon and no main window.
- Name "Eye of the Universe" (P24). Bundle identifier `local.eotu.wallpaper`. The identifier must never change, because the audio permission and login item are tied to it.
- `NSAudioCaptureUsageDescription`: "Eye of the Universe listens to what your Mac is playing so the wallpaper can move with the music. Nothing is recorded or saved."
- Single instance: a second launch exits immediately, with status 0. The guard is an exclusive file lock on `instance.lock` in `~/Library/Application Support/Eye of the Universe/`, so it covers the bare binary and the bundled app alike, and a crash leaves no stale lock. If the lock file cannot be opened, the app runs without the guard.
- The app sets the accessory activation policy in code as well, so the bare binary has no Dock icon either.
- Command-line flags for development: `--selftest` (compile shaders, build pipelines, generate the distance field, exit with a status code: 0 for a pass, 1 for a failure; it runs before the single-instance check and creates no menu-bar item, so it works while the wallpaper is running; from M1.5 it compiles the bundled shaders, and since M4.1 it also generates the distance field and its texture; later steps add the rest), `--window` (render in one ordinary resizable window, "Eye of the Universe Preview", instead of the desktop windows; closing it quits the app; everything else is as in the normal mode, including the single-instance rule, so a running wallpaper must be quit first), `--test-signal` (feed the analyser a synthetic signal instead of the tap; it starts by itself once the wallpaper has drawn, makes no sound, and never touches Core Audio, so there is no permission prompt and no recording indicator), `--stats` (print one line per display about once a second to standard output: callback and frame rates, intervals and drawable format, and at launch one `distance field:` line giving the time to make the field and when it was ready; while listening, it also prints `audio:` lines: the captured level and the analysed features with the beats counted, once a second, output device events and rebuilds, and the "can't hear audio" condition being raised and cleared), `--listen` (start listening at launch, once the wallpaper has drawn; for use through `open`, because macOS raises the permission prompt against whatever launched the process), `--no-rebuild` (print the rebuild triggers but leave the tap as it is; for trials only), `--no-suspend` (print the visibility signals and the hidden and visible changes but pause no display link; for trials only), `--demo` (draw `DemoScene.scene(at:)` in place of the rest pose, in the desktop mode and with `--window`: the rest pose with a wobble, a ring launched every 0.7 seconds and a bulge pulsing at each launch, and the rays pulsing with each launch, and from M4.7 particles (80 sparks a second and a burst of 80 with each launch, at a flow speed that is higher just after a launch), so the warp, the rays and the particles can be seen moving; temporary, the Director replaces it at M5.4). `--stats` also prints `visibility:` lines: each signal, and each display's change to hidden or visible with its reason and frames drawn. It also prints `login item:` lines: the status and location at launch, and each register, unregister or failure.

### 4.2 Wallpaper windows

- One borderless window per display, keyed by `CGDirectDisplayID` (I09, P16).
- Window level `CGWindowLevelForKey(.desktopWindow)`, which is behind the desktop icons.
- Collection behaviour `[.canJoinAllSpaces, .stationary, .ignoresCycle]`, `ignoresMouseEvents = true`, opaque, black background, frame equal to `screen.frame`.
- On `NSApplication.didChangeScreenParametersNotification`, the manager compares the current screens with its windows by display ID: it creates windows for new displays, closes windows for removed ones, and resizes the rest. `NSScreen` objects are never kept as identity.
- What the window cannot cover: the lock screen, login window, Mission Control overview and the widget adding and moving mode all show the real macOS wallpaper, and the menu bar takes its tint from it. The saved still (4.16) is what makes these match (P10). Show Desktop is not one of them: it keeps the wallpaper window in place behind the icons, as a look at M2.6 found.

### 4.3 Frame pacing and the scene clock

- Each window's view owns a display link from `NSView.displayLink(target:selector:)`, with a preferred frame rate range fixed at 60 (P05). If the range is not honoured on a 120 Hz display, the fallback is to render only when the target timestamp has advanced by at least 1/60 s. Check 7 found the range is honoured on the development Mac's 120 Hz display, so the fallback is not built.
- The scene exposes `advance(to: timestamp)`. It is monotonic and idempotent: it steps the simulation only if the timestamp is later than the scene's current time. This keeps displays with different refresh rates in step without a master display.
- The time step is clamped to 1/20 s, so a gap (after being hidden, or after a stall) never produces a jump.

Built at M5.2: `SceneClock`, a value type in `EyeCore/Scene/`, turns display-link timestamps into simulation steps. `advance(to:)` returns the step in seconds. It returns 0 on the first call, which only starts the clock, and 0 for a timestamp no later than the current one, so a second display asking for the same instant reuses the scene and time never runs backwards. Otherwise it returns the time since the last timestamp, at most `maximumStep`, 1/20 s. After a gap the clock jumps to the new timestamp, so the rest of the gap is dropped, not caught up. A timestamp that is not finite is ignored. The clock keeps `time` (the latest timestamp) and `elapsed`, the sum of the steps: the scene's own time, which never jumps over a gap, and from which the rings were to take their launch times; as built at M5.3.2 they keep an age instead (4.9), so nothing reads `elapsed` yet. Four decisions, approved by the user on 2026-12-14: (1) `advance(to:)` sits on the clock, not on a scene object as the first bullet words it, because the clock hands a step to the Director; the frame loop at M5.4 gets the step and, if it is above 0, reads the audio and updates the Director by that step, then draws, and the Director is tested with plain steps. (2) There is no master display: displays whose callbacks are offset each advance the scene by the time between them. (3) There is no minimum step. (4) The app is untouched: `--demo` keeps its own timing until the Director replaces it at M5.4, so M5.2 had no live check, and display sync is proven on screen at M5.4.

### 4.4 Visibility

- A display's wallpaper counts as visible when its window's `occlusionState` contains `.visible`, the screens are awake, the login session is active and the screen is not locked.
- Signals used: `NSWindow.didChangeOcclusionStateNotification`, `NSWorkspace` `screensDidSleep` / `screensDidWake` and `sessionDidResignActive` / `sessionDidBecomeActive`, and the `com.apple.screenIsLocked` / `com.apple.screenIsUnlocked` distributed notifications. The last two are undocumented and are treated as extra hints only.
- A hidden display's display link is paused (P09). When no display is visible for 2 seconds, audio capture stops too; it restarts when any display becomes visible. This is a suspension, not a pause: the playback state does not change and there is no rest-pose settle.
- Stopping capture while hidden also removes the purple indicator and lets the Mac idle-sleep normally. Check 9 found that a running tap holds an idle-sleep assertion, so stopping capture when nothing is visible, including when the display is asleep, is a requirement for the Mac to idle-sleep, not only a saving.
- Check 6 found that the system stops the display link by itself only while the display is asleep. Under a full-screen app and on the lock screen it keeps calling, so the pause is what saves the work there.
- The occlusion change can arrive late on display sleep (in one trial only at wake), so the screens signals stay beside it.
- The lock notifications arrived as a pair every time and also fire when the display sleeps without a password being required. They are subscribed with immediate delivery, because the distributed centre otherwise holds notifications back while the app is inactive.
- A window covering the desktop and Mission Control raise no signal, so the wallpaper keeps drawing behind them.
- Whenever a window is created, resized or becomes visible while the app is paused, one rest-pose frame is drawn so the screen is never stale or blank.

### 4.5 Playback state machine

Pure logic in `EyeCore`, driven by events. "Restricted power" means on battery, or Low Power Mode on, or both. A "power change" is any change to either of those two facts.

| State | Meaning |
| --- | --- |
| `running` | Animating and listening |
| `pausedByUser` | The user chose Pause |
| `pausedByPower` | The app paused itself because power is restricted |

| Event | From | To | Source |
| --- | --- | --- | --- |
| Launch, power not restricted | none | `running` | P13 |
| Launch, power restricted | none | `pausedByPower` | P13 |
| Power change, now restricted | `running` | `pausedByPower` | I10, P14 |
| Power change, now restricted | `pausedByUser` | `pausedByUser` | I12 |
| Power change, now restricted | `pausedByPower` | `pausedByPower` | |
| Power change, now unrestricted | `pausedByPower` | `running` | I12 |
| Power change, now unrestricted | `pausedByUser` | `pausedByUser` | I12 |
| Power change, now unrestricted | `running` | `running` | |
| User chooses Pause | `running` | `pausedByUser` | I04 |
| User chooses Resume | `pausedByUser` or `pausedByPower` | `running` | I10 |

Notes:

- The first row for "now restricted" applies even when the user had resumed by hand on battery: a manual resume lasts only until the next power change (P14). Turning Low Power Mode on while already on battery is a power change.
- A resume on restricted power runs at full speed and frame rate. There is no reduced mode (I10).
- A manual pause is not persisted. Every launch starts from the launch rows (P13).
- Entering a paused state: the Director eases all values to the rest pose over about 1 s, one final frame is presented, then display links and audio capture stop (P12).
- Leaving a paused state: capture and display links start, and the scene eases from the rest pose into live values over about half a second.
- The Director's side of both was built at M5.3.4 (4.9): the controller sets `isResting`, steps the Director until `isAtRest`, and presents that frame; `restEaseOut` (1 s) and `restEaseIn` (0.5 s) are the times. The controller itself is M6.

### 4.6 Power monitor

- Power source: `IOPSNotificationCreateRunLoopSource` for changes and `IOPSGetProvidingPowerSourceType` for the value. Anything other than "AC Power" counts as battery. A Mac with no battery reports AC.
- Low Power Mode: `ProcessInfo.processInfo.isLowPowerModeEnabled` and `NSProcessInfoPowerStateDidChange`. The notification arrives off the main thread and is forwarded to it.
- Both values are read once at launch, because only changes are notified.

### 4.7 Audio capture

Setup, in order:

1. Translate the app's own PID to an audio object with `kAudioHardwarePropertyTranslatePIDToProcessObject`.
2. Create `CATapDescription(stereoGlobalTapButExcludeProcesses: [own])`, private, with `muteBehavior = .unmuted`.
3. `AudioHardwareCreateProcessTap`.
4. Create a private aggregate device whose tap list contains the tap's UUID, with drift compensation on. Check 1's run confirmed that an aggregate holding only the tap delivers audio, with no output device in it.
5. Read the stream format from `kAudioTapPropertyFormat`. Nothing is assumed about the sample rate. At M2.3.3, on macOS 26.7.3, the tap reported 48000 Hz 2 ch whatever the output device's rate (built-in speakers at 44100 and 96000 Hz, Bluetooth headphones at 44100 Hz), so the format is still read every time.
6. Create an IOProc with `AudioDeviceCreateIOProcIDWithBlock` and start the device. The system permission prompt appears on the first start.

Teardown is strictly the reverse: stop, destroy the IOProc, destroy the aggregate device, destroy the tap.

Behaviour to handle:

- **No callbacks means silence.** On macOS 27 the IOProc fires only while something is playing. The analyser treats "no new samples for 150 ms" as silence. On macOS 26.7.3 the IOProc keeps firing with all-zero buffers when nothing is playing, so zeros are the normal silent case there.
- **Rebuild triggers.** The whole chain is torn down and rebuilt when the default output device changes, when the tap's format changes, and after wake from sleep. Check 10 found that device switches and wake rebuilds worked within about a second, and that a rate change on the same device raised no trigger and needed no rebuild. Triggers are coalesced into one rebuild 0.3 s after the first, with one retry after 1 s if it fails. A repeat with `--no-rebuild` found the rebuilds were not needed on the development Mac: the tap followed switches between the speakers, wired headphones and Bluetooth headphones, and resumed after wake, without being rebuilt. Other kinds of device are untested (USB, HDMI, DisplayPort, AirPlay, multi-channel interfaces), so at M3.5.2 all three triggers were kept: a rebuild costs a dip of about a second in the animation on a switch or a wake.
- **Watchdog.** If the default output device reports that it is running (`kAudioDevicePropertyDeviceIsRunningSomewhere`) but the tap has delivered only zeros or nothing for 5 s, rebuild once. If it is still silent after that, raise the "can't hear audio" condition, which shows the warning line in the menu (P18). Denied permission looks exactly like this, since macOS reports denial as silence and offers no public way to query it. As built at M3.5.2 (`TapWatchdog`, checked once a second):
  - Any non-zero sample clears everything, including the condition.
  - While the output device is idle, silence is correct and nothing is counted; a raised condition stays raised until something is heard.
  - After 5 s of silence with the output in use the tap is rebuilt once. After 5 s more the condition is raised, about 11 s after the sound began.
  - While the condition is raised and the output is in use, the tap is rebuilt every 30 s, in case access is granted in System Settings meanwhile.
  - Seen live at M3.5.2 on macOS 26.7.3: an app launched with its audio access switched off starts its tap without any error and receives only zeros; the condition was raised 13 s after launch. After access was switched back on, the same process heard audio again at its next 30 s rebuild, with no relaunch. Switching access off for a running app does not silence its tap: macOS offers to quit and reopen the app, and until it is quit the tap keeps delivering audio.
  - The app's own tap does not make the output device read as running. An app that holds the output open while playing nothing does, and looks the same as music: it raises the condition after about 11 s, and the first sound clears it. This false alarm is accepted.
- **A tap that cannot be started.** Listening is wanted from the moment it is started until it is stopped, whatever happens to the tap. A failed rebuild is retried once after 1 s; after that, and after a failed first start, the condition is raised at once and a start is tried every 30 s. A rebuild trigger during that wait tries again at once. The analysis is fed silence while the tap is down, so the features fall instead of freezing.
- **Use the function-pointer listener API from Swift** (`AudioObjectAddPropertyListener` and `AudioObjectRemovePropertyListener`) for the device and format listeners. `AudioObjectRemovePropertyListenerBlock` cannot remove a listener added with `AudioObjectAddPropertyListenerBlock`, because Swift wraps the closure in a new block on every call; removal still returns `noErr`, so the leak is silent.
- **A running tap holds an idle-sleep assertion** (check 9). The audio service holds a `PreventUserIdleSystemSleep` assertion for the app while the tap runs, even in silence, and releases it within about two seconds of the tap being torn down. The system also drops it during system sleep and restores it on waking.
- **Multi-channel interfaces** can attenuate a global tap. The normaliser (4.8) absorbs this.
- **The first start blocks the calling thread** until the permission prompt is answered (found at M2.3.2): the tap setup waits inside `AudioDeviceCreateIOProcIDWithBlock`. Capture then works without restarting the tap. Decided at M3.5.1: the tap stays on the main thread and is started only after the windows are up. With `--listen`, the start waits until a window has drawn its first frame, or two seconds. The wallpaper is then visible behind the prompt, but it does not animate and the menu does not respond until the prompt is answered. This happens once, on the first run.

Capture is started and stopped only by the playback controller: it runs when the state is `running` and at least one display is visible.

### 4.8 Audio analysis

All values below are starting points and are exposed in the tuning panel.

- **Input.** Mono samples from the ring buffer (capacity 16 384 frames, about 341 ms at 48 kHz; built at M3.1), read once per frame by `AudioFeed` (M3.5.1). A disabled stream counts as a channel of zeros in the mono mix. When the buffer is full the audio thread drops the newest samples and counts them, so it never touches unread data. The reader treats a rise in the dropped count as a break in the stream: it discards what is buffered and restarts its analysis window.
- **Framing.** 2048-sample Hann window, 512-sample hop, real FFT through vDSP. At 48 kHz that is one analysis step every 10.7 ms. Band edges are computed from the actual sample rate. No frame is produced until 2048 real samples have arrived, so analysis starts about 43 ms after a start or a break in the stream. The window size is fixed whatever the sample rate; at 96 kHz the bass band would hold only three bins, but the tap has reported 48 kHz in every trial (4.7).
- **Raw features per hop.** Overall loudness (RMS in dB), and energy in three bands: bass 30 to 150 Hz, mid 150 to 2000 Hz, high 2000 to 12 000 Hz. Loudness is the Hann-weighted mean square of the same frame the bands come from, and each band is the part of it in that band, on a scale where a full-scale sine is 0.5 (-3.01 dBFS). A frame holding a NaN or an infinity reads as silence.
- **Normalisation (P07).** Each feature is mapped to 0 to 1 against a slowly adapting reference: a running peak with a half-life of about 10 s, and a 30 dB window below it. A quiet track and a loud track therefore produce a similar range of motion, and the Mac's volume setting has no effect. Each of the four features has its own reference, in dB: it jumps up at once and falls 6 dB per half-life, so after a loud track one 20 dB quieter takes about 33 s to regain the full range. Two guards, added at M3.3: the loudness reference never falls below -35 dBFS (the silence threshold plus the window), and a band's reference is never more than 15 dB under the loudness reference, so a band holding only a trace of the sound is not stretched to full range. Because of the first guard, a source whose own peaks are below -35 dBFS (a very quiet track, or an app's own volume slider turned far down) shows gradually less motion; the system volume and mute never matter, since the tap is taken before them (check 1). An input level above +6 dBFS is read as +6, so one garbage buffer cannot pin a reference.
- **Silence gate.** If loudness stays below about -65 dBFS for half a second, the output is flagged silent, all features fall to zero and the references are frozen, so a pause between tracks does not reset the adaptation and noise is never amplified. The references move only on hops at or above the threshold, the flag clears on the first such hop, and the features fall through the release envelope. The gate advances once per hop, so when no samples have arrived for 150 ms (macOS 27 in silence, 4.7) `AudioFeed` feeds the analysis zeros for the missing time, at most one second per read, so that a long stall is not replayed.
- **Envelopes.** Each feature is smoothed with a fast attack (about 15 ms) and a slower release (about 250 ms), as time constants computed from the real hop duration.
- **Beat detection (P23).** Positive spectral flux in the bass band, compared with a threshold of 1.5 times the median flux of the last half second. A hit above the threshold emits a beat impulse with a strength from 0 to 1. A refractory period of 110 ms prevents double triggers. There is no tempo estimation. As built at M3.4: the flux is the power newly arrived in the bass bins as a fraction of the normaliser's bass reference, so it does not depend on the volume. The threshold is the largest of the median rule, a floor of 0.04, and a trace of the last beat's flux that fades with a 150 ms time constant; the trace stops a kick ringing over a sustained bass note from being counted several times, at the cost of ignoring a soft hit just after a strong one. A beat is confirmed one hop late, once the flux has stopped rising, because the first hop of a hit carries an unpredictable share of it; the strength is `sqrt(flux / 0.6)`, capped at 1, so a hit at half the amplitude of the track's strongest reads about 0.5. A beat is therefore reported 27 to 43 ms after the hit starts. There are no beats while silent, and the first frame after a start or a break in the stream cannot be one. After the music drops by 15 dB its kicks read under the floor for about 5 s, until the bass reference has followed.
- **Drama.** A 0 to 1 value that rises only when loudness is in the top part of its recent range and beats are strong, with a slow release. It is what reserves heavy distortion for the biggest moments (I08). As built at M3.4: each beat sets a beat energy to its strength, which fades with a 2 s time constant; a loudness factor is 0 at a `level` of 0.6 or less and 1 at 0.9 or more; drama follows their product, rising with a 2 s time constant and falling with a 4 s one. Loud kicks at 120 BPM take it to about 0.5 in 2 s and 0.9 in 10 s. Everything is relative to the track's own range, so a track that is loud with strong kicks throughout keeps drama high throughout; the thresholds are for M7.3 to tune.

Output, once per frame: `level`, `bass`, `mid`, `high`, `beat` (strongest impulse since the last frame), `drama`, `isSilent`. `FeatureExtractor` joins the stages: samples go in in chunks of any size, and each read returns the latest values and clears the pending beat. `AudioFeed` owns the extractor. When the tap is started or rebuilt it discards what is buffered and restarts the analysis window; at the same sample rate the adaptation is kept, and at a new rate the analysis starts over.

**Test signal (M3.6).** `TestSignal` is a 32-second loop at 48 kHz mono and 120 beats a minute, computed from the sample position alone: 4 s of silence, an 8 s quiet intro (a pad, with soft hats from half way), an 8 s groove (a 60 Hz kick on every beat), an 8 s loud passage (kicks three times stronger, a loud pad, a sustained 110 Hz bass note, hats twice a beat) and a 4 s tail that fades to silence. `TestSignalTap` stands in for the tap and writes it into the ring buffer in real time from a 100 Hz timer on the main thread, so everything from the ring buffer onward is the real path; after a stall it writes at most a quarter of a second and lets the signal lag. Through the analysis every loop gives exactly 32 beats for its 32 kicks, the silent flag during the silence, and drama from about 0.02 at the end of the intro to about 0.5 at the end of the groove and 0.83 at the end of the loud passage. On the first loop only, the intro reads loud, because nothing louder has been heard yet. The tuning panel's switch to the test signal at run time is M7.5.

Expected delay from sound to screen: about 10 to 20 ms for the tap, 21 ms because a frame describes the middle of its window, 11 ms for a hop and up to 17 ms for a frame, so about 70 ms at worst. A beat takes one hop longer, about 80 ms at worst, because of its confirmation; if that proves too slow, strong hits can be let through without the wait. M5.6 measures it.

### 4.9 Director: from sound to motion

The Director turns audio features into scene parameters using the tuning values. Every quantity is "idle floor plus audio-driven part", so idle and music are the same motion at different strengths (I02).

| Driver | What it controls |
| --- | --- |
| `level` | Flow speed (particle speed, ray shimmer, wobble rate), wobble strength, glow brightness, ray length |
| `bass` | Bulge of the centre, and the eye's overall breathing scale |
| `beat` | Launches a shockwave ring, flashes the glow, fires a particle burst |
| `high` | Particle emission rate, spark brightness, ray flicker |
| `drama` | Raises the ceilings on warp strength and expansion from "calm" to "full" |
| `isSilent` | Cross-fades everything to the idle floors over about 3 s (as built at M5.3.4, the swell's slower fall does this and the Director does not read the flag; see below) |

- **Speed is integrated, not multiplied.** Each moving quantity keeps a phase and adds `rate × dt` each frame, where the rate depends on `level`. Multiplying time by a changing speed would make the animation jump; integrating does not. This is how "faster when louder" is implemented (the original brief, I07). Built at M5.2 as `Phase`, a value type in `EyeCore/Scene/` holding one integrated angle. `advance(rate:by:)` adds the rate times the step, in radians; rates may be negative, and inputs that are not finite change nothing. The angle is held as a `Double` wrapped into [0, 2 pi), so it keeps its precision however long the app runs (a test runs eight hours of 60 fps steps and ends within 1e-6 rad of the exact phase), and `radians` gives it as a `Float` always below 2 pi, which is what `SceneState.wobblePhases` takes.
- **Shockwave rings (P01).** Up to four at once. Each has a launch time and strength, expands outward at a fixed speed and fades.
- **Colour (I06).** The base hue is that of the artwork (about 262 degrees). The hue may move within about 15 degrees either side; brightness and saturation follow `level`. Flashes move toward pale lavender, not white. Built at M5.3.5; see the as-built paragraph below.
- **The eye never rotates** (P00).
- **Rest pose.** The eye at rest size, undistorted, with a static soft glow, rays at their minimum and no particles. Used for pausing (P12) and for the saved still (P28). The Director's side of settling to it and easing back was built at M5.3.4 (`isResting`, `wake`, `isAtRest`; see below).

Built at M5.3.1: `Director`, a value type in `EyeCore/Scene/`, holds a `Tuning`, clamped whenever it is set, and the current `scene`. `update(features:by:)` takes the frame's `AudioFeatures` and the clock's step and rebuilds the scene. A step that is not finite or not above 0 changes nothing, and a feature that is not finite counts as 0 and is held to 0 to 1. A new tuning takes effect at the next update. Fields that M5.3.1 does not drive stay at the tuning's rest pose. From `level` two values are made each step: `loud = level ^ loudnessCurve`, and `swell`, which is `loud` smoothed with the time constant `loudnessSmoothing`, exact for any frame rate. Flow speed is `flowIdle + flowGain * swell`; the wobble's strength is `wobbleIdle + wobbleGain * swell`; the halo's and haze's strengths are their rest values times `(1 + glowGain * loud)`; the ray length is the rest length plus `rayLengthGain * loud`. The wobble's three layers each keep a `Phase` and advance at `Director.wobbleLayerRates[i] * wobbleRate * flowSpeed`, with layer rates (0.9, -1.3, 1.7), the `--demo` scene's. Five decisions, approved by the user on 2026-12-14: (1) one flow speed drives the wobble's rate now and the particles and the ray shimmer at M5.3.3. (2) Idle values arrive with each quantity: `flowIdle` and `wobbleIdle` now, while for the glow and the ray length the idle value is the rest value, so idle is the rest pose plus gentle motion; M5.3.4 adds the cross-fade around silence and the rest pose and reviews the floors as a set. (3) The flow and the wobble's strength follow `swell`, so the eye does not jolt with every hit, and the glow and the ray length follow `loud` directly, so they pulse with the music. (4) The gains are the calm ceilings, which drama raises at M5.3.3. (5) The Director is not joined to the app until M5.4, so M5.3.1 had no live check, and the new defaults are starting points chosen without seeing them, for the user to tune at M7.3.

Built at M5.3.2: the `Director` now also takes the bass and the beats. `Director.init(tuning:seed:)` takes a seed for the sparks' random values, so tests are repeatable. From `bass` two values are made each step: `thump = bass ^ bassCurve`, which follows each hit, and `breath`, which is `thump` smoothed with the time constant `breathSmoothing`. The bulge is `bulgeGain * thump`; the eye's scale is the rest size times `(1 + breathGain * breath)`. The bulge is the punchy, local pulse at the centre and the breath a rounder swell of the whole eye; if both followed each hit they would read as the same motion twice. `beat` is the strongest beat since the last frame, 0 to 1, or 0 for none, and each beat does three things, scaled by its strength. (a) A ring is launched at `ringStartRadius` with a push of `ringStrength * beat`; it expands at `ringSpeed` and its push fades with the square of the share of its life it has left, until `ringLifetime`. There are four slots: a new ring takes the first empty one or, when all four hold rings, replaces the weakest, and only if it is stronger, so a faint beat never cuts a visible ring off. (b) A flash value decays with the time constant `flashDecay` and jumps to the beat's strength when that is higher; the halo's and haze's strengths are their rest values times `(1 + glowGain * loud + flashGain * flash)`. (c) `burstCount * beat` sparks, rounded, are fired at once. The Director owns a `ParticleSystem`, whose settings follow the tuning. Each update fires any burst and then moves the sparks at the flow speed of M5.3.1, with no steady emission yet: the steady stream from `high` is M5.3.3, so until then sparks appear only on beats. `ParticleSystem` and `SeededGenerator` became `Equatable` so that `Director` stays `Equatable`. A step that is not finite or not above 0 still changes nothing, and a beat in such a call launches nothing; so the frame loop at M5.4 must read the features (which clears the pending beat) only when the step is above 0. Five decisions, approved by the user on 2026-12-14: (1) there are no idle values in this step: in silence the bulge is 0, the eye is at its rest size and there are no rings or sparks; whether idle gets a slow breath of its own is for M5.3.4. (2) The flash brightens the glow only; the rays' strength is left for M5.3.3 and the flash's shift towards lavender for M5.3.5. (3) Rings keep an age, not a launch time, because the Director is handed steps; `SceneClock.elapsed`, added at M5.2 for the rings, is not used by them and is left in place. (4) The gains are the calm ceilings, raised by drama at M5.3.3. (5) Still nothing is on screen until M5.4, so these defaults too were chosen without seeing them. One limit: the renderer holds a ring's push to half the ring width (0.035 at the default width of 0.07), so the top of the `ringStrength` range only takes effect with wider rings.

Built at M5.3.3: the `Director` now also takes the highs and the drama, and reads `level`, `bass`, `high`, `beat` and `drama`; `mid` and `isSilent` have no effect. From `high`, `sparkle = high ^ highCurve` follows each hit. The sparks' emission rate is `emissionIdle + emissionGain * sparkle`, sparks a second, and the Director's particle system now emits at it, so the steady stream M5.3.2 left out is in; the sparks' strength is the rest strength times `(1 + sparkGain * sparkle)`; and the rays' shimmer depth is `shimmerIdle + shimmerGain * sparkle`, held to 1. The shimmer is a renderer addition (4.12). The plan gave the rays a shimmer whose speed follows the flow and a flicker from the highs, but the rays as built at M4.6 were static. Two ways were put to the user: a whole-ray flicker in the Director alone, with every ray brightening and dimming together, which on hi-hats would read as a strobe and look much like the glow's flash; or a shimmer across the rays in the shader, which the user approved. `SceneState` has two new fields for it, `rayShimmer` and `rayShimmerPhase` (4.10), and the rest pose has no shimmer. The Director keeps a fourth `Phase` for it, which advances at `shimmerRate * flowSpeed`, radians per scene unit of flow. The drama ceilings raise the calm gains of M5.3.1 and M5.3.2: `warpCeiling = 1 + (dramaWarp - 1) * drama` multiplies the wobble gain, the bulge gain and a ring's launch strength, and `expansionCeiling = 1 + (dramaExpansion - 1) * drama` multiplies the breath gain and the ray length gain. At a drama of 0 nothing changes. Drama is used as it arrives, since the analyser already makes it slow. The glow, the flash, the burst count and the flow speed are not raised by drama. Five decisions, approved by the user on 2026-12-14: (1) the shimmer is built in the shader, as above. (2) There is an idle trickle of sparks: `emissionIdle` is 3 a second, and at the idle flow a spark takes about 20 s to leave, so roughly 60 drift outward in silence; the rest pose still has none, and M5.3.4 reviews it with the other floors. (3) There are two drama values, one for the warp and one for the expansion, not one for each quantity. (4) Drama raises nothing but the five gains named. (5) Still nothing is on screen until M5.4, so these defaults too were chosen without seeing them. One limit, as at M5.3.2: at full drama a full-strength ring's push would be 0.05, which the renderer holds at 0.035 with the default ring width, so rings reach their limit at about half drama.

Built at M5.3.4: the Director now also settles into silence and eases to and from the rest pose. The idle floors were all in place by M5.3.3: the idle flow (0.1), the idle wobble (0.004), a trickle of sparks (3 a second), a faint ray shimmer (0.1), and the glow and rays at their rest values; in silence there is no bulge, breath or ring. No new idle motion was added in this step, because nothing has been seen on screen yet and another blind addition was not worth it; if idle looks too still at M5.4, a slow idle breath of the eye's size and glow is the candidate, to be raised then. Settling into silence departs from the plan's wording, which had the silent flag cross-fade everything to the idle floors over about 3 s. The flag cannot do that: the analyser raises it only after half a second of quiet (`silenceHold`), by which time the features have already fallen to nearly 0 through their own release, so the glow, the rays and the bulge are already at their floors. Holding them back until the flag arrives would mean a jump when it does, or a slow release on every gap between hits, which would undo "pulse with the music". As built, the swell falls more slowly than it rises: it keeps its rise time constant, `loudnessSmoothing` (0.4 s, now labelled "Swell rise"), and has its own fall time constant, `loudnessSettle` (1 s, labelled "Swell fall"), about 3 s to settle; each step the constant is chosen by direction (`loud > swell` rises, otherwise falls). So the flow and the wobble glide down, the sparks coast and slow, and the last rings fade by themselves, while the values that follow each hit (the glow, the rays' length, the bulge, the shimmer's depth and the sparks' brightness) stop with the sound at the analyser's release. The slow fall applies always, not only in silence, so a quiet verse after a loud chorus also eases down. The Director does not read `isSilent` (or `mid`): in silence every feature is already 0, and what is left is the floors. The rest pose is for the playback controller of M6, which settles the scene before pausing and eases back on resume (4.5). `Director.isResting` is a settable flag. `wake` runs linearly with time from 1 to 0 over `restEaseOut` (1 s) while resting, and back to 1 over `restEaseIn` (0.5 s) otherwise; linear time was chosen because an exponential ease would never arrive and the controller needs a definite last frame. While `wake` is below 1 the scene is the live scene blended towards the tuning's rest pose by a smoothstep of `wake`: the eye's size, the halo and haze strengths, the wobble's strength, the bulge, the rays' length and shimmer depth and the rings' strengths are interpolated, the sparks' strength fades to nothing (not to the rest pose's, so the sparks are invisible by the time they are removed), and every other field is the live scene's (the two colours joined the blend at M5.3.5, below). When resting and `wake` reaches 0 the Director is at rest (`isAtRest`): the scene is exactly the rest pose, bit for bit (the frame the controller presents before stopping, and the one that matches the saved still); the swell, the breath and the flash are zeroed (and, from M5.3.5, the tone), the rings and the sparks are cleared (`ParticleSystem.removeAll()`, new, 4.13), the flow speed and emission rate are the idle ones, and the phases are kept; while at rest an update reads no features and changes nothing. At `wake` 1 the blend is skipped, so everything built before is unchanged, bit for bit. `Director.init` gained `atRest: Bool = false`, so the app can start from the rest pose and ease in. Three new tuning values (4.15): `loudnessSettle`, `restEaseOut` and `restEaseIn`. Three decisions, approved by the user on 2026-12-14: (1) no new idle motion, as above. (2) The swell's slower fall replaces the silent flag's cross-fade, as above. (3) The rest pose is reached by a linear `wake` blended by a smoothstep, as above. Still nothing is on screen until M5.4, so these defaults too were chosen without seeing them.

Built at M5.3.5: the Director now also moves the colour, within the violet family. This is the last substep of the Director (M5.3). The plan said the hue may move about 15 degrees either side of the artwork's, that brightness and saturation follow the level, and that flashes move toward pale lavender, not white; it did not say what moves the hue. As built, the Director keeps `tone`, the balance of the highs against the bass, `high - bass` (as read, not raised to their curves), smoothed with the time constant `hueSmoothing` (2 s) and held to -1 to 1; it is 0 in silence. The hue shift, in degrees, is `hueRange * clamp(hueGain * tone, -1 to 1)`, so it never passes the range (15 degrees). It is applied to both colours, the eye's (hue about 260 degrees) and the glow's (about 245), so they keep their relationship: bass leans them towards blue and highs towards magenta. In silence the hue returns to the tuning's. The eye's brightness and saturation are each multiplied by `1 + gain * swell` (`eyeBrightnessGain` 0.25, `eyeSaturationGain` 0.2) and held to 1. They follow the swell, the smoothed loudness, and not each hit: the glow already pulses with each hit and flashes on beats, and a large solid shape flickering as well would be tiring on a wallpaper. The glow's brightness is not changed here, since its strength already follows the loudness (M5.3.1). A flash multiplies the glow colour's saturation by `1 - flashPale * flash` (`flashPale` 0.6), leaving its hue and brightness alone and the eye's colour untouched. The glow, the rays and the sparks share the glow colour, so all the light pales together. The slider stops at 0.9, so a flash never reaches white. Before this the brightness shoulder (4.12) kept a strong flash fully saturated. `ColourShift.swift` (internal, `EyeCore/Scene/`) does the arithmetic as an extension of `SIMD3<Double>`: it takes hue, saturation and brightness as a colour picker shows them (HSV), from the same gamma-encoded Display P3 components the tuning stores; the hue is turned, the saturation and brightness are scaled and held to 0 to 1, and the colour is made again. With no hue shift and both factors 1 the colour is returned unchanged, bit for bit, so silence and the rest pose stay exact. There is no renderer change. M5.3.4's blend changed: the ease to the rest pose now also blends the two colours, component by component, and coming to rest sets `tone` to 0. As built at M5.3.4 the colours were left live, which would have jumped on the last frame once colour moved. `mid` and `isSilent` are still not read by the Director. Five decisions, approved by the user on 2026-12-14: (1) the hue follows the tonal balance; the alternative, a slow drift with the flow that ignores the music's content, was simpler but would say nothing about the song. (2) The glow can reach periwinkle: it already sits at the blue edge of violet, so a full swing towards bass takes it to about 230 degrees; it is pale, so this is expected to read as lavender-blue, and if it looks too blue at M5.4 the range is to be lowered. (3) The eye's colour follows the swell, not each hit. (4) `mid` stays unused. (5) Still nothing is on screen until M5.4, so these defaults too were chosen without seeing them. Six new tuning values (4.15), in a new group "Colour": `hueRange`, `hueGain`, `hueSmoothing`, `eyeBrightnessGain`, `eyeSaturationGain` and `flashPale`.

### 4.10 Scene state and coordinates

- The scene is defined in eye-centred units: the origin is the centre of the eye's hole, and 1.0 is half the display's shorter side. Each display maps this to its own pixels and aspect ratio, so the eye is the same relative size everywhere.
- The origin is placed at the exact centre of each display's full frame.
- `SceneState` holds: the phases, the active rings, eye scale, bulge, wobble strength, glow, ray parameters, colour and the particle buffer. So far (M5.3.3) it has twenty-three fields, `eyeScale`, `colour`, `glowColour`, `haloStrength`, `haloRadius`, `hazeStrength`, `hazeRadius`, `hazeOnset`, `hazeReach`, `wobbleStrength`, `wobblePhases`, `ringRadii`, `ringStrengths`, `ringWidth`, `bulge`, `bulgeRadius`, `rayStrength`, `rayLength`, `rayOnset`, `rayShimmer`, `rayShimmerPhase`, `sparks` and `sparkStrength`, and `SceneState.rest`. `colour` is Display P3, gamma-encoded with the sRGB transfer function (the values a colour picker shows); the renderer decodes it to linear light. The glow has its own colour, `glowColour`, in the same encoding, separate from the eye's. The rest eye scale, 0.9, is the default rest size; it is a tuning value in `Tuning` (M5.1), and `SceneState.rest` is `Tuning.defaults.restScene`. The glow has two parts. `haloStrength` is the brightness of the halo at the eye's edge and `hazeStrength` is the haze's strength, the brightness it would have at the eye's edge without an onset, both as multiples of the glow colour in linear light; with both at 0 there is no glow. `haloRadius` and `hazeRadius` are the distances, in scene units, over which each falls to 1/e moving away from the eye's edge, `hazeOnset` is the distance, in scene units, over which the haze builds up moving away from the eye's edge (0 is no onset), and `hazeReach` is the distance, in scene units, over which the haze falls to 1/e beyond the rim of the eye's core. The rest values are: `glowColour` (0.605, 0.574, 0.972), the user's reference shade, sRGB #9C92FF, in Display P3; `haloStrength` 0.035; `haloRadius` 0.018; `hazeStrength` 0.17; `hazeRadius` 0.10; `hazeOnset` 0.03; `hazeReach` 0.15. They are tuning values in `Tuning` (M5.1) and are tuned by the user at M7.3; requested changes to them are tracked in `docs/TUNING.md`. The warp's fields, all in scene units unless said otherwise, are: `wobbleStrength`, the largest distance by which the wobble moves any point of the eye (default 0, no wobble); `wobblePhases` (`SIMD3`, radians, default zero), one phase for each of the wobble's three layers; `ringRadii` and `ringStrengths` (`SIMD4`, default zero), the radius and the push at the crest of up to four rings, a slot with a strength of 0 being unused; `ringWidth`, shared by the rings (default 0.07); `bulge`, how much beyond 1 the centre is magnified (default 0, no bulge); and `bulgeRadius`, the distance at which that extra magnification has fallen to 1/e (default 0.3). `SceneState.rest` has no wobble, rings or bulge. The rays' fields (M4.6) are: `rayStrength`, the rays' brightness as a multiple of the glow colour in linear light, where the light they carry is 1 (default 0, no rays); `rayLength`, how far the rays carry light outward, in scene units (default 0.3); and `rayOnset`, the distance in scene units over which the rays build up moving away from the eye's edge (default 0, no onset). `SceneState.rest` has the rays at their minimum: 0.15, 0.3 and 0.03. They are tuning values in `Tuning` (M5.1) and are tuned by the user at M7.3. The sparks' fields (M4.7) are: `sparks`, the snapshot of the particles to draw, an array of `Spark` (default empty); and `sparkStrength`, the brightness of a spark of brightness 1 as a multiple of the glow colour in linear light (default 0, no sparks). `SceneState.rest` has no sparks, as the rest pose has no particles, and `sparkStrength` 1.5. The rays' shimmer fields (M5.3.3) are: `rayShimmer`, the depth of the shimmer across the rays, 0 to 1 (default 0, no shimmer); and `rayShimmerPhase`, its phase in radians (default 0). `SceneState.rest` has no shimmer. The other fields are added as the renderer comes to use them.
- The eye scale is the distance from the eye's centre to its furthest tip, in scene units, measured to `EyeArt.radius` (930 source pixels, the tip of the longest spike; measured as 929.6). A scale of 1.0 puts that tip at the edge of the display's shorter side. The scene is y-up: x right, y up.

### 4.11 Distance field (P21)

- The stencil PNG is loaded with ImageIO and its alpha channel extracted (`AlphaMask`). Colour is ignored, which also discards the grey specks. `EyeStencil` loads the copy bundled in the app and rejects one that is missing, of the wrong size or blank. The field is built at launch by `DistanceFieldLoader`, off the main thread, and handed to the renderer; `--selftest` builds it too, through the same `EyeStencil.makeField`.
- Values are signed distances in source pixels from each pixel's centre to the edge, positive outside the shape and negative inside. The edge is where coverage is one half, so the anti-aliasing in the source is preserved to a fraction of a pixel.
- Two exact nearest-pixel transforms (the Felzenszwalb and Huttenlocher two-pass method), one to the nearest covered pixel and one to the nearest uncovered pixel, run in parallel over columns and rows. Each value is then refined over the 5 x 5 window around the nearest pixel, using those pixels' coverage; this is what places the edge to a fraction of a pixel.
- The result is an `r16Float` texture at the source resolution (1950 x 1698), holding distance in source pixels, sampled with linear filtering (`DistanceFieldTexture`: half floats through vImage, shared storage, one mip level).
- The eye's centre, (946, 858), and the hole's radius, 69, are constants in `EyeArt`, in source pixels with the origin at the top-left corner. A test finds the largest empty disc within 200 px of the stencil's coverage-weighted centroid and allows the centre to be 3 px and the radius 1 px from the constants. It found a disc centred on (944.5, 859.5) with radius 69.15 px: 2.1 px and 0.15 px away. The hole is not a perfect circle, so the constants from this plan were kept.
- Measured accuracy in the tests: within 0.002 px (the 8-bit rounding) on axis-aligned edges; at most 0.24 px on discs and a ring, with an RMS of about 0.05 px within 2 px of the edge; at most 0.14 px on slanted straight edges; at most 0.34 px at the corners of a box.

### 4.12 Renderer

One `MTLDevice`. The distance field texture, particle buffer and pipeline states are shared; intermediate textures are per display.

Per display, per frame:

1. **Light pass**, half resolution, `r16Float`. Draws what the rays will be made from: a soft core light in the eye's hole, partly blocked by the warped eye shape, plus the eye's own emission. Built at M4.6 as `Light.metal`: per half-resolution pixel, read through the same `warp` as the eye, `L = core * (1 - cover) + 0.5 * cover`, where `cover` is the eye's coverage from one tap (a ramp one half-resolution pixel wide) and `core = exp(-(r / (0.75 * rimRadius))^2) * holeMask(r)`, with `r` the distance from the eye's centre in source pixels. So the light is the eye's own emission (0.5) plus a soft core light that shows only in the gaps of the pattern and is absent from the hole; 0.75 and 0.5 are shader constants, and the hole's mask is one function shared with the glow.
2. **Ray pass**, half resolution, `r16Float`. For each pixel, samples the light pass along the line toward the centre (32 samples by default) with a decay per step. This produces shafts through the gaps and along the spikes, following the artwork automatically (P02). A per-pixel jitter hides stepping. Built at M4.6 as `Rays.metal`: per half-resolution pixel at drawable position `P`, with `C` the eye's centre on screen, `v = P - C`, `r = |v|` in scene units and N = 32, `R = (2 / N) * sum over k of L(C + v * (1 - l_k / r)) * (1 - l_k / rayLength)`, with `l_k = (k + jitter) / N * rayLength`, stopping where `l_k >= r`. Light is carried outward along radial lines for up to `rayLength`, fading linearly; the plan's decay per step became this linear fade over the ray length, which makes the ray length a direct parameter for the Director. The jitter is the dither's hash of the pixel's coordinates, fixed per pixel and not animated, so the stepping is hidden and a still scene is identical from frame to frame. Built at M5.3.3, the shimmer: when `rayShimmer` (the depth) is above 0, the gathered light R is multiplied by `1 + depth * (0.6 sin(5 theta + phase) + 0.4 sin(8 theta - 2 phase))`, with `theta` the pixel's angle about the eye's centre, anticlockwise from +x with y up, and `phase` the scene's `rayShimmerPhase`. The lobe counts (5 and 8) are whole numbers so the pattern closes round the circle; the phase multipliers (1 and -2) are whole numbers so the pattern is continuous where the phase wraps, and of opposite sign so the two layers drift opposite ways; the shares (0.6 and 0.4) sum to 1 so the factor is never negative. They are shader constants (`shimmerLobes`, `shimmerShares` and `shimmerPhaseRates`). Light is moved between rays, not switched on and off. With a depth of 0 the term is skipped and the frame is bit for bit what it was. The cost is one `atan2` and two sines per half-resolution pixel, with no extra texture reads.
3. **Composite pass**, full resolution, into the drawable. Black background, plus the rays, plus a glow computed from the distance field so that it hugs the shape, plus the eye itself with an edge anti-aliased from the distance field, plus the particles as a second additive, instanced draw call. Colour is applied here. Built at M4.6 for the rays: `rays = rayStrength * R * holeMask(r) * (1 - exp(-outside / rayOnset))` (no onset factor when `rayOnset` is 0), with `outside` the distance outside the eye, and `rgb = colour * coverage + (1 - coverage) * glowColour * (G + rays)`, then the shoulder, encoding and dither as before. The rays are in the glow's colour, are drawn under the eye, never light the hole, and build up moving away from the eye's edge, so the gaps of the pattern and the eye's outline stay dark (the same reasoning as the haze's onset; see `docs/TUNING.md`, T5). Built at M4.7 for the particles, not as a draw straight into the drawable: the drawable holds encoded colour, after the shoulder and the dither, so adding there would not be adding light and would clip towards white. Instead a spark pass (`Sparks.metal`) first sums the sparks, with additive blending, into a full-resolution `r16Float` texture, one instanced draw of a quad per spark, and the composite adds them as light: `light += sparkStrength * S * holeMask(r)`, so `rgb = colour * coverage + (1 - coverage) * glowColour * (G + rays + sparks)`, then the shoulder, encoding and dither as before. This keeps the rule that everything is blended in linear light and encoded once. A spark's light is a Gaussian of the distance to its segment, lowered so that it reaches exactly 0 at three sizes out, where the quad ends; a spark is drawn no narrower than 0.8 pixels (`sparkSmallestSigma`), and dimmer by the same factor when it is widened. At most 4096 sparks are drawn, and the sparks are not warped. Like the rays, the sparks are in the glow's colour, are drawn under the eye (the eye's own colour is left exact where it covers a pixel; see `docs/TUNING.md`, T5) and never light the hole: the mask is taken at the warped position, so it follows the hole when the eye bulges. With no sparks the pass is not encoded, the texture is not made and the frame is identical to before.

Details:

- **Warp (P01).** A single shader function displaces the sampling position before the distance field is read: wobble (a few layers of flowing waves), ripples (a radial push at each ring's radius) and bulge (radial magnification near the centre). The light pass and the composite pass share it, so rays and eye always agree. Built at M4.5 as `warp(p, uniforms)` in `Warp.metal`: it takes a scene position and returns the scene position at which the eye is read, with every ingredient evaluated at `p` and `r = length(p)`: `bulged = r / (1 + bulge * exp(-(r / bulgeRadius)^2))`, `radial = bulged - sum over rings of A_i * exp(-((r - R_i) / ringWidth)^2)`, `q = p * (max(radial, 0) / r)`, then `q = q + wobbleStrength * sum over layers of share_i * n_i * sin(2 pi * frequency_i * dot(k_i, p) + phase_i)`. The wobble has three layers of flowing transverse waves at 25, 140 and 265 degrees, 0.9, 1.7 and 2.9 cycles per scene unit, with shares 0.5, 0.3 and 0.2 (shader constants); `k_i` is a layer's direction and `n_i` that direction turned a quarter turn, so each wave moves the shape sideways to its own travel and shears it without squeezing, which reads as liquid. The shares sum to 1, so `wobbleStrength` is the largest displacement. Each layer has its own phase, so the scene clock (M5.2) can advance each at its own rate and wrap it at 2 pi without a jump. A ring pushes outward by up to its strength near its radius, and `max(radial, 0)` keeps a ring near the centre from folding the picture through it. The uniforms clamp each ring strength to between 0 and half the ring width, and the bulge to between 0 and 1, so a bulge and rings together do not fold the picture over. Everything that reads the distance field goes through `warp`: the pixel-centre tap, every tap of the coverage grid, and the glow, whose distance from the eye's centre (for the haze's reach and the hole's mask) is taken from the warped position, so the eye, its anti-aliased edge, its glow and its black hole move together. The rays' light pass (M4.6) calls the same function. With no strength set `warp` returns the position unchanged, bit for bit, and each ingredient is skipped when its strength is zero, so the rest pose is undistorted. The edge's anti-aliasing keeps the one global scale; the warp's local stretch slightly widens or narrows the one-pixel ramp, which is accepted.
- **Brightness (P06).** Output stays in standard dynamic range. A soft shoulder curve prevents hard clipping when effects add up. Built at M4.4: when the brightest channel in linear light, `m`, passes a knee of 0.8, it is bent onto `0.8 + 0.2 * (1 - exp(-(m - 0.8) / 0.2))` and all three channels are scaled by the same factor, so a bright colour keeps its hue and never clips to white. Below the knee nothing changes; nothing in the rest pose reaches it.
- **Colour space.** The layer is tagged Display P3 for a more vivid violet on the MacBook displays. Colours are blended in linear light and encoded once, with the sRGB transfer function, into the Display P3 drawable.
- **Banding.** Dark gradients on black band easily. The drawable format is fixed at `bgr10a2Unorm`, which check 12 confirmed the layer accepts, and the composite pass always dithers. Built at M4.4: after encoding, a fixed per-pixel noise of up to half a code value either way, the same in all three channels, is added (a hash of the pixel's coordinates, not animated, so a still scene is identical every frame). Exact code values, black included, are left untouched. The step is 1/1023 for 10-bit targets, 1/255 for 8-bit ones and none otherwise.
- **Shader sources** are concatenated in a fixed order before compilation, because runtime compilation cannot `#include` other project files. The order is `Fullscreen.metal`, `Scene.metal` (uniforms, coordinate mapping, shoulder and encoding), `Warp.metal` (the warp), `Eye.metal` (the eye's distance, coverage and glow), `Light.metal` (the light pass), `Rays.metal` (the ray pass), `Sparks.metal` (the spark pass) and `Composite.metal`. `Scene.metal` also holds the hash that the dither and the rays' jitter share.

As of M4.7 there is one `Renderer` for every display, with pipelines cached per pixel format and one linear, clamp-to-edge sampler. When the scene has rays (`rayStrength > 0` and `rayLength > 0`) a light pass and a ray pass each draw into a half-resolution `r16Float` texture (`ceil(width / 2)` by `ceil(height / 2)`) before the composite pass; with no rays the two extra passes are not encoded and the output is identical to before. The two textures are kept per target size, at most four sizes, the least recently used dropped, and the light and ray pipelines are built once (`--selftest` builds them too). When the scene has sparks, a spark pass draws into a full-resolution `r16Float` texture before the composite pass, kept per target size in the same list (at most four sizes); the spark pipeline is built once, and `--selftest` builds it too. The sparks are copied once per `encodeFrame` call into a shared-storage buffer from a small pool, and a buffer returns to the pool when its command buffer completes. So at most four passes are encoded: light, ray, spark and composite. The composite pass clears to black and draws the eye in the scene's colour, with a glow in its own colour, from the distance field (which arrives after the renderer, through `setDistanceField`; until then every frame is black). The edge is anti-aliased from the field: with `s` drawable pixels per source pixel, one tap's coverage is `saturate(0.5 - d * s)`, a ramp one pixel wide however much the artwork is magnified. When the eye is drawn smaller than the artwork (`s < 1`) each pixel is sampled on an N x N ordered grid, with N = `clamp(ceil(1 / s), 1, 4)` computed on the CPU, and the coverage is the taps' mean; a pixel whose centre is at least 1.5 pixels from the edge skips the grid, so almost every pixel costs one tap. The glow is computed from the same pixel-centre tap, so it costs no extra texture read. With `d` the distance outside the eye (0 inside) and `r` the distance from the eye's centre, all in source pixels, it is `G = (halo + haze) * mask`, where `halo = haloStrength * exp(-d / haloRadius)`, `haze = hazeStrength * (1 - exp(-d / hazeOnset)) * exp(-d / hazeRadius) * exp(-max(r - rimRadius, 0) / hazeReach)` (without the second factor when `hazeOnset` is 0) and `mask = smoothstep(holeRadius, 1.25 * holeRadius, r)` (1 when `holeRadius` is 0). The halo is tight and hugs the whole outline, spokes included. The haze is wide. It builds up over its onset moving away from the edge, so it stays low in the narrow gaps of the eye's pattern, which would otherwise fill with light and wash the eye out, and its second falloff, with distance beyond the rim of the eye's core, gathers it around the core so that the spoke ends keep only the halo. The mask keeps the hole fully black and is the hole's own size, so the pattern around it keeps its glow: nothing within the hole's radius of the centre is lit and the glow returns smoothly by 1.25 hole radii, which takes in the corners where the hole's outline bulges beyond its circle (the two factors are shader constants, `glowMaskInner` and `glowMaskOuter`). `EyeArt.holeRadius` is 69 source pixels and `EyeArt.rimRadius` is 270, the approximate radius of the core, where the dense pattern ends and the spokes run on alone; the rim is a look constant, not a measured edge. The glow has its own colour, and the pixel is `rgb = colour * coverage + (1 - coverage) * glowColour * G`, in linear light, so the eye's own colour is unchanged. This is the revised glow: the M4.4 glow as first built had one strength and one radius, as a fraction of the eye's own colour, with no mask, no reach and no colour of its own, and it was revised twice after the user's reviews (see `docs/TUNING.md`). The display is larger than the artwork (at rest on the built-in display the screen reaches about 600 source pixels past the stencil on each side), so `eye_distance` clamps the position to the outermost texel centres and adds the distance beyond them; that is continuous across the border and never understates the distance. The colours are decoded to linear light, combined as above, passed through the brightness shoulder and encoded once at the end, with the dither added after encoding. `Scene.metal` holds the scene uniforms (`SceneUniforms`, now 192 bytes, mirrored in Swift; `ditherStep` sits at offset 36, then `haloStrength`, `haloRadius`, `hazeStrength`, `hazeRadius`, `hazeReach`, `rimRadius`, `holeRadius`, `hazeOnset`, `wobbleStrength` and `bulge` at 40, 44, 48, 52, 56, 60, 64, 68, 72 and 76, `colour` at 80, `glowColour` at 96, `wobblePhases` at 112, `ringRadii` at 128, `ringStrengths` at 144, `ringWidth` at 160, `bulgeRadius` at 164, `rayStrength` at 168, `rayLength` at 172 and `rayOnset` at 176, `sparkStrength` at 180, `rayShimmer` at 184 and `rayShimmerPhase` at 188, so the struct is 192 bytes with no padding, the depth being held between 0 and 1; the lengths of the glow are in source pixels), the coordinate mapping every pass shares, from drawable pixel to scene units to source pixels, and `encode_colour`; `Warp.metal` holds the warp and `Eye.metal` holds `eye_distance`, `eye_coverage` and the glow, which read the field at each tap's warped position. The composite pass takes the warped position of the pixel's centre for the glow and warps every tap of the coverage grid. The scene each view draws is the rest pose, or with the development flag `--demo` the pure function `DemoScene.scene(at:)` of the seconds since launch, until the Director replaces it at M5.4. Nothing of M4 is still to come in the renderer; the Director's use of the particles was built at M5.3.2 and M5.3.3.

**Quality levels (P25, P29).** If the measured cost exceeds the budget in section 7, effects are trimmed in this order: rays first (quarter resolution, then 16 samples), then the particle cap, then the glow. The eye itself is never simplified.

### 4.13 Particles (P03, P22)

- Simulated on the CPU, with a hard cap of 4096 and structure-of-arrays storage.
- Sparks are born on a small ring around the eye's hole and travel outward with some angular jitter. Their speed follows the flow speed; they fade and die once past the furthest screen corner.
- Emission rate follows `high`; a `beat` fires a burst.
- The random number generator is seeded, so tests are deterministic.
- The buffer is uploaded once per frame and drawn on every display.

Built at M4.7. `ParticleSystem` is in `EyeCore` (no Metal), with the hard cap `hardCap` of 4096 (a lower capacity can be asked for), and gets its randomness only from `SeededGenerator` (SplitMix64), so the same seed and calls give the same sparks. `ParticleSettings` holds its values; the defaults are a birth radius of 0.085 scene units (a ring just outside the hole at its rest size), an angular jitter of 0.2 rad, a speed of 0.6 to 1.4 (each spark's share of the flow speed), a size of 0.0015 to 0.0035 scene units, a brightness of 0.35 to 1, a fade-in distance of 0.05, a reach of 2.1 scene units, a fade-out start at 0.75 of the reach and a streak time of 0.03 s. `advance(by:flowSpeed:emissionRate:)` moves every spark outward along its own direction at its share of the flow speed, emits `emissionRate * dt` new sparks (carrying the fraction over), each born at a random moment within the step so that sparks never leave in shells one frame apart, and removes sparks at or beyond the reach. `burst(_:)` makes sparks at once. When the system is full, new sparks are dropped. `sparks()` gives the snapshot the renderer draws. A `Spark` is a head, a tail, a size and a brightness, 24 bytes. It is drawn as a soft streak from tail to head, as long as the spark travels in the streak time (no longer than it has travelled), so a fast spark reads as motion and not as a trail of dots. Brightness fades in over the first stretch of travel and out between 0.75 of the reach and the reach. The reach is 2.1 scene units, beyond the furthest corner of a 16:9 display (2.04). The settings other than the reach are tuning values (M5.1), made by `Tuning.particleSettings`; the reach is taken from the connected displays at M5.4.

Two differences from the plan above, both left to M5.4. The buffer is copied once per display per frame (at most 98 KB), not uploaded once and drawn on every display, because frames are not yet shared across displays. The reach is fixed and does not cover an ultrawide display's corners (about 2.54 at 21:9); taking it from the connected displays belongs with joining the displays. The Director's use of the particles is built: bursts on beats and the flow speed from `level` came at M5.3.2 (the flow speed's formula at M5.3.1), and the emission from `high` came at M5.3.3. `removeAll()` (M5.3.4) removes every spark and drops the share of a spark not yet emitted, keeping the room reserved and leaving the generator and the last flow speed as they are; the Director uses it when it comes to rest.

### 4.14 Menu

Always shown:

- A status line when relevant: "Paused: on battery power", "Paused: Low Power Mode", or the "can't hear audio" warning (P18).
- Pause / Resume.
- Start at Login (a checkmark toggle).
- Audio Access…, which opens the Screen & System Audio Recording page of System Settings (P18).
- Quit Eye of the Universe.

Until M6, the menu carries a temporary Start Listening / Stop Listening item above Quit, and listening does not start by itself. The Start at Login item exists from M2.5, between that item and Quit: when the location is not eligible it is disabled with a grey hint line under it, and when macOS reports that approval is needed its title is "Start at Login (Needs Approval…)" and clicking it opens Login Items in System Settings.

Shown only while Option is held: Tuning…, Save Still Image…, Copy Diagnostics, and the version number.

The icon is a simplified silhouette of the emblem as a template image, drawn dimmed while paused (P11).

### 4.15 Tuning panel (P15)

- A floating `NSPanel` whose sliders are generated from the `Tuning` type's parameter list, so adding a parameter needs no extra interface code.
- Every number in sections 4.8, 4.9, 4.12 and 4.13 marked as a starting point is a parameter, along with the eye's rest size.
- It also shows live meters for the audio features, the frame rate and the drawing time per frame, and can switch the analyser to the synthetic test signal.
- Changes apply live and are saved to `~/Library/Application Support/Eye of the Universe/tuning.json` on that Mac.
- "Copy as JSON" exports the values. Baking them in means pasting them into `Tuning.defaults` in the source, so the friend's copy starts with the tuned look. "Reset" returns to the baked defaults.
- This is a development tool reached through a hidden item, not a settings screen (I12).

Built at M5.1: `Tuning`, a struct in `EyeCore/Scene/` holding every tunable value, with the parameter list in `TuningParameter.swift`. It has 52 stored `Double` values, each with its baked default as its initial value, and `Tuning.defaults` is `Tuning()`. `Tuning.parameters` lists every value as a `TuningParameter`: its key (the property's name, and the JSON key at M5.5), label, unit, group (`TuningGroup`), slider range and key path. The panel (M5.5) builds its sliders from this list; the ranges are in it and are not repeated here. The nine groups are eye, glow, rays, sparks, warp, bands, normalisation, beats and drama. Values are `Double` because the analysis configurations hold their times as `Double`; every existing `Float` default narrows from its `Double` to the same bits. A write through the subscript is clamped to the parameter's range and a value that is not finite is ignored; `clamped()` holds every value in range and replaces a non-finite one with its default. The derived values `restScene` (`SceneState`), `particleSettings` (`ParticleSettings`) and `analysis` (`FeatureExtractor.Configuration`) start from `clamped()`, so they never trap: crossed spark ranges are ordered, the drama's full level is kept at least 0.01 above its start, and the band edges' slider ranges do not overlap. `SceneState.rest` is now `Tuning.defaults.restScene`, so the rest look is baked in one place. `ParticleSettings()` and the analysis `Configuration()` defaults are unchanged, and a test pins `Tuning.defaults` to them until tuned values are baked at M7.3. Not tunable: the analysis window and hop sizes, the particle cap and the ray quality (the quality levels of M7.2), and the sparks' reach (taken from the connected displays at M5.4). Three decisions, approved by the user on 2026-12-14: M5.1 holds the parameters whose meaning is fixed by built code, and each M5.3 substep adds the Director's parameters as its formulas are designed; the shader constants (the rim radius, the hole mask factors, the light pass's `lightCoreShare` and `lightEmission`, and the wobble's shape constants) stay constants, and any one can be promoted at M7.3 if the user wants to move it; and the eye's own colour is tunable, as three values, like the glow's. Nothing in the app reads a live `Tuning` yet (that is M5.4), so the app behaves as before. Reading and writing `tuning.json`, Copy as JSON and Reset are M5.5. M5.3.1 added a tenth group, "Loudness", after "Warp", with nine values (the Director's loudness curve, smoothing, flow, wobble, glow and ray length), making 61 values in ten groups. M5.3.2 added an eleventh group, "Pulse", after "Loudness", with eleven values (the Director's bass curve, bulge, breathing, rings, flash and burst), making 72 values in eleven groups. M5.3.3 added a twelfth group, "Highs", with seven values (the Director's high curve, spark emission and strength, and the rays' shimmer), and a thirteenth, "Drama ceilings", with two (the warp's and the expansion's), after "Pulse", making 81 values in thirteen groups. M5.3.4 added `loudnessSettle` (the swell's fall time constant) to "Loudness", and a fourteenth group, "Idle and rest", after "Drama ceilings", with two values (`restEaseOut` and `restEaseIn`, the time to settle to the rest pose and to return from it), making 84 values in fourteen groups; `loudnessSmoothing` keeps its key, default and range, and only its label changed, from "Smoothing" to "Swell rise". M5.3.5 added a fifteenth group, "Colour", after "Drama ceilings" and before "Idle and rest", with six values (`hueRange`, `hueGain`, `hueSmoothing`, `eyeBrightnessGain`, `eyeSaturationGain` and `flashPale`: how far and how fast the hue follows the balance of the highs against the bass, how far the eye brightens and saturates with the swell, and how far a flash pales the glow), making 90 values in fifteen groups.

### 4.16 Still image export (P10, P28)

"Save Still Image…" renders the rest pose offscreen for each connected display at its native pixel size and saves one PNG per display into a folder the user chooses. The user then sets it as the macOS wallpaper in System Settings. The app never changes the system wallpaper itself.

### 4.17 Diagnostics (P27)

"Copy Diagnostics" puts a plain-text report on the clipboard:

- App version, macOS version, Mac model.
- Per display: pixel size, scale, refresh rate, drawable format, visible or not.
- Playback state, power source, Low Power Mode.
- Audio: tap state, stream format, callbacks per second, time since the last non-zero sample, peak level over the last 10 s, rebuild count.
- Rendering: frame rate, average and worst CPU and GPU time per frame, current quality level.
- Start at Login status, whether the app is in the Applications folder, and whether it is signed ad-hoc or with a certificate.
- The app's own last 20 log lines.

It contains no audio, no device names and no file paths, and nothing is sent anywhere.

### 4.18 Start at login (I12)

- Uses `SMAppService.mainApp`. The toggle reflects its real status.
- On first launch the app registers itself once, since starting at login is the default. A flag in `UserDefaults` records that this was attempted, so a user who turns it off is not re-registered.
- The app must be in the Applications folder and not running from a quarantined location. If it is not, the toggle is disabled and the menu explains why.
- Check 8 confirmed that `SMAppService.mainApp` works for the self-signed app from `/Applications`, so no launch agent is needed. The status reads "not found" whenever the app is not registered, so it is treated as off.
- The location guard and the toggle were built at M2.5. Registering by default at first launch remains for M6.5.3.

### 4.19 Build, signing and packaging

- **Build.** `swift build -c release`, with the output directory taken from `--show-bin-path`.
- **Bundle.** `scripts/bundle.sh` creates `build/Eye of the Universe.app`: the binary in `Contents/MacOS`, the SwiftPM resource bundles in `Contents/Resources` (where the generated `Bundle.module` code looks first, with no fallback to the build folder), `support/Info.plist` copied as it is, and, from M6.8, an `.icns` made with `iconutil`. The version number is edited in `support/Info.plist` directly. The script builds with the swiftly toolchain when it is installed, otherwise with `swift` on the path; `SWIFT=...` overrides both.
- **Sign (P20).** The user creates a self-signed certificate once in Keychain Access (Certificate Assistant, Identity Type "Self Signed Root", Certificate Type "Code Signing"), named "Eye of the Universe Signing", with the validity period raised from the default 365 days to 3650. `scripts/bundle.sh` signs the inner resource bundles first, then the app with `--options runtime --timestamp=none`, never `--deep`, and finishes with `codesign --verify --strict`. Capture works under the hardened runtime with no entitlements (found at M2.3.1). It looks the certificate up with `security find-identity -p codesigning`, without the valid-only filter, because a self-signed certificate is listed as not trusted. If the certificate is missing, the script falls back to ad-hoc signing and prints a warning that the audio permission will be asked for again. If the certificate is present but signing with it fails, the script fails instead of falling back. `SIGN_IDENTITY=...` names a different certificate, and `SIGN_IDENTITY=-` forces ad-hoc signing.
- **Self-test.** As its last step, `scripts/bundle.sh` runs the signed app's binary with `--selftest` and fails if it does not exit 0. This is what proves that the bundled app finds its resources.
- **Package.** `scripts/package.sh` makes a zip with `ditto -c -k --keepParent` containing the app and a read-me.
- **Friend's read-me.** Unzip; drag the app into Applications; open it and dismiss the "Apple could not verify" message; go to System Settings, Privacy & Security, and choose "Open Anyway" (needs an administrator password or Touch ID); open it again; allow the audio prompt; hold Option on the menu, save the still image and set it as the wallpaper. A Terminal alternative, `xattr -dr com.apple.quarantine` on the app, is included in case "Open Anyway" misbehaves. This is repeated for each new version.
- **Updates.** A new zip, sent the same way. With the certificate, the audio permission should carry over. Check 2 confirmed this for rebuilds in place on the development Mac.

## 5. Technical decisions

| Log | Decision |
| --- | --- |
| P00 | The eye stays upright; the lights carry the motion |
| P01 | Warp is shockwave ripples, liquid wobble and bulge; no glitch tearing |
| P02 | Rays are shafts of light through the eye, following the artwork |
| P03 | Particles stream outward from the centre |
| P04 | The PNG's shape is a stencil; the app applies the colour |
| P05 | 60 fps, including on 120 Hz displays |
| P06 | Standard dynamic range; no HDR |
| P07 | Follows the music, not the system volume |
| P08 | All displays show the same animation in sync |
| P09 | Drawing stops when the desktop is hidden |
| P10 | The user sets a matching still as the macOS wallpaper by hand |
| P11 | The menu bar icon is a small eye glyph |
| P12 | Pausing settles to a rest pose |
| P13 | Always starts running, except on restricted power |
| P14 | Every switch to restricted power pauses again |
| P15 | A hidden live tuning panel |
| P16 | A window behind the desktop icons, public APIs only |
| P17 | Core Audio process taps |
| P18 | With no audio, idle and show a menu hint |
| P19 | Command Line Tools only; no Xcode |
| P20 | A self-signed certificate |
| P21 | The eye is drawn from a distance field |
| P22 | At most a few thousand particles |
| P23 | Beats are reacted to, not predicted |
| P24 | The app is named "Eye of the Universe" |
| P25 | Moderate power use, never noisy |
| P26 | The friend gets the finished app only |
| P27 | A hidden Copy Diagnostics item |
| P28 | The still is saved from the app on each Mac |
| P29 | Rays are simplified first if over budget |
| P30 | The filled-in details approved with the design |

## 6. Risks and early verification

Several facts this design leans on came from research, not from a test on this Mac. They are checked on the development Mac, with a bare-bones build, before the visuals are built. If a check fails in a way that conflicts with a logged decision, the choice goes back to the user.

| # | What is unconfirmed | Why it matters | How to check | If it fails |
| --- | --- | --- | --- | --- |
| 1 | Tapped audio is taken before the system volume and mute | P07 depends on it | Play music, change the volume and mute, watch the level meter | Read the output volume and compensate; a muted Mac may have to idle, which conflicts with P07 |
| 2 | A self-signed identity keeps the audio permission across rebuilds | P20 depends on it | Rebuild twice; confirm no new prompt and an identical `codesign -d -r-` | Accept repeated prompts, or reconsider a Developer account |
| 3 | A self-signed certificate made in Keychain Access is usable by `codesign` without extra trust settings | The build script depends on it | Sign once and verify | Adjust the certificate's trust for code signing |
| 4 | The purple indicator appears only while capturing and clears when capture stops | The user accepted it on that basis | Pause and resume while watching the menu bar | Document the real behaviour |
| 5 | The desktop-level window sits behind icons, passes clicks to Finder, and behaves across Spaces, Stage Manager, Show Desktop and desktop widgets | P16 | Manual walkthrough | Adjust window level or collection behaviour |
| 6 | `occlusionState` is reliable for a desktop-level window | P09 | Put an app full-screen, lock, sleep; confirm the frame counter stops | Add the app's own check on Space changes and window lists |
| 7 | The display link honours a 60 fps range on a 120 Hz display | P05 | Measure the callback rate | Skip alternate frames |
| 8 | `SMAppService` works for a self-signed app in Applications | I12 | Toggle, log out, log in | Fall back to a per-user launch agent |
| 9 | Listening does not stop the Mac from idle-sleeping | Battery and sleep behaviour | `pmset -g assertions` with the display asleep | Covered by stopping capture when hidden (4.4) |
| 10 | The tap survives output device changes, sample-rate changes and sleep | Robustness | Plug in headphones, connect Bluetooth, sleep and wake | Tune the rebuild triggers and watchdog |
| 11 | Shader compilation and distance field generation are quick at launch | Launch feel | Time the self-test; target under half a second in total | Cache the distance field in Application Support |
| 12 | A 10-bit drawable is accepted and dark gradients do not band | Look | Inspect the glow falloff on black | Stronger dithering |
| 13 | The friend's Mac (M3 Pro, macOS 26.7.3, the same version as the development Mac): the Gatekeeper flow, the tap and drawing | P26 means this is found only at the end | The friend's first run, with Copy Diagnostics if anything is wrong | Fix and resend |
| 14 | Behaviour on macOS 27 | Neither Mac runs it yet, so nothing here is verified on 27 | Deferred (C00): checked when the user updates the development Mac after the wallpaper is finished | Fix then, on the development Mac |

Other accepted limits: without Xcode there is no Metal debugger or Instruments, so visual bugs are found by eye and cost is measured in-app (P19); and the M3 Pro's real performance is known only from the friend's diagnostics report.

## 7. Evaluation criteria

The project is done when all of the following hold.

**Function**

- The animation appears behind the desktop icons on every connected display, identical and in sync, and survives displays being connected, disconnected and rearranged.
- It reacts to any audio the Mac plays. Loudness changes the speed, bass and beats drive the pulse, ripples and bulge, and higher sounds drive the particles.
- Changing the Mac's volume does not change the animation.
- In silence it idles gently, and it returns from idle within a moment of audio starting.
- Sound and motion feel simultaneous: under 100 ms from a beat to its visible response.
- Every row of the state table in 4.5 behaves as written, including starting paused on battery and pausing again on a second unplug.
- Pausing settles to the rest pose in about a second; the paused screen is never blank or stale.
- Start at Login, Audio Access…, Save Still Image… and Copy Diagnostics each work.
- With audio permission denied, the wallpaper idles and the menu shows the warning line.

**Look**

- The eye stays upright, sharp at any size, and within the violet family.
- It is calm in ordinary listening and dramatic only on the biggest moments.
- No visible banding in the glow and no visible stepping in the rays.
- The user signs off the tuned look, and the tuned values are baked in as defaults.

**Performance (P25)**

- While music plays: no fan noise over a 30-minute session, and GPU time of at most 2 ms per frame on the M5 Pro's built-in display at native resolution. This is a stand-in for "under a fifth of the graphics chip on the M3 Pro", assuming the M3 Pro is about half as fast; the real figure is read from the friend's diagnostics report.
- CPU use of at most a few percent of one core while music plays.
- While paused or hidden: no frames drawn, audio capture stopped, and effectively no CPU use.
- A steady 60 fps with no dropped frames in normal use.

**Robustness**

- An eight-hour run with flat memory use.
- Sleep and wake, locking, switching output device (speakers, headphones, Bluetooth) and switching Spaces all recover without a restart.
- `swift test` passes. The tests cover: band and beat detection on synthetic signals, volume independence, silence handling, every transition of the state machine, distance field accuracy on known shapes and the eye-centre check, particle cap and determinism, Director output ranges and the rest pose, ring buffer wrap-around, and shader compilation with an offscreen render of the rest pose.

**Delivery**

- Every check in section 6 has been run on the development Mac and its outcome recorded.
- The app is signed with the certificate, and a rebuild does not ask for the audio permission again.
- The friend can open the app by following the read-me, grant audio access, and see it react to music on their Mac.
