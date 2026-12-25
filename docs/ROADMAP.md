# Eye of the Universe Roadmap

Description: A music-reactive animated wallpaper for macOS that draws the Eye of the Universe behind the desktop icons.

"Check N" refers to the numbered rows of the risk table in section 6 of `docs/PLAN.md`.

## M1 — Foundations

- [x] 1. Swift package: `EyeCore`, `EyeRender`, `EyeOfTheUniverse` and their test targets; `swift test` runs
- [x] 2. Menu-bar-only app shell: no Dock icon, single instance, a menu with Quit
- [x] 3. `scripts/bundle.sh`: assemble `Eye of the Universe.app` with its Info.plist and resource bundles
- [x] 4. Signing: the user creates the certificate; the script signs with it, with an ad-hoc fallback (check 3)
- [x] 5. `--selftest`: compile a shader from bundled source and exit with a status code, covered by a test
- [x] 6. `README.md`: how to build, bundle, sign and run the app, and how the certificate is made

## M2 — Platform proof

- [x] 1. Desktop windows: one black window per display behind the icons, following display changes (check 5)
- [x] 2. Metal view and frame pacing: a test pattern at 60 fps through the display link
      (checks 7 and 12; shader compile time for check 11)
- [x] 3. Audio tap prototype with a raw level readout
  - [x] 3.1. Tap setup and teardown, the permission prompt and the level readout (checks 1 and 4)
  - [x] 3.2. The permission survives a rebuild signed with the certificate (check 2)
  - [x] 3.3. Output device and sample-rate changes, sleep and wake, idle sleep not blocked (checks 9 and 10)
- [x] 4. Visibility: frames stop under a full-screen app, on lock and on sleep (check 6)
- [x] 5. Start at Login through `SMAppService` from the Applications folder (check 8)
- [x] 6. Close-out: every check's outcome recorded in `docs/CHECKS.md`; any conflict with a logged
      decision taken to the user

## M3 — Listening

- [x] 1. Ring buffer between the audio thread and the main thread, with wrap-around tests
- [x] 2. Spectrum analysis: loudness and bass, mid and high band energies, tested on synthetic signals
- [x] 3. Normalisation, silence gate and envelopes; volume independence proven by a test
- [x] 4. Beat detection and the drama value, tested on click tracks and steady tones
- [x] 5. Production audio tap: rebuild triggers, watchdog and the "can't hear audio" condition
  - [x] 5.1. Samples reach the analyser: mono mixdown into the ring buffer, the reader that feeds
        the analysis, and listening started only after the wallpaper has drawn
  - [x] 5.2. Rebuild triggers kept, the watchdog and the "can't hear audio" condition
- [x] 6. Synthetic test signal (`--test-signal`) feeding the analyser without making sound

## M4 — Drawing the eye

- [x] 1. Distance field from the stencil PNG, with accuracy and eye-centre tests; timed at launch
      (completes check 11)
- [x] 2. Renderer skeleton and preview window (`--window`), drawing from a hand-set scene state
- [x] 3. The eye at rest: sharp, coloured, centred on its hole and scaled to each display, with an
      offscreen render test
- [x] 4. Glow that hugs the shape
- [x] 5. Warp
  - [x] 5.1. Liquid wobble
  - [x] 5.2. Shockwave ripples, up to four rings at once
  - [x] 5.3. Bulge
- [x] 6. Rays: light pass and ray pass at half resolution, sharing the warp
- [x] 7. Particles: CPU simulation with a cap and seeded tests, drawn as additive sparks

## M5 — Sound into motion

- [x] 1. `Tuning`: every tunable parameter with its range and baked default
- [x] 2. Scene clock: `advance(to:)`, a clamped time step and integrated phases
- [x] 3. Director
  - [x] 3.1. Loudness to flow speed, wobble, glow and ray length
  - [x] 3.2. Bass to bulge and breathing; beats to rings, flashes and bursts
  - [x] 3.3. Highs to particles and ray flicker; drama ceilings
  - [x] 3.4. Idle floors, the cross-fade around silence, and the rest pose
  - [x] 3.5. Colour within the violet family
- [x] 4. Live wallpaper: tap, analyser, Director and renderer joined on every display, in sync
- [x] 5. Tuning panel: generated sliders, live meters, test signal switch, save, reset and copy as JSON
- [x] 6. Sound-to-screen delay: timed in the app from samples arriving to the frame shown, and
      displayed in the tuning panel

## M6 — Wallpaper behaviour

- [x] 1. Playback state machine, with a test for every transition
- [x] 2. Power monitor: battery and Low Power Mode, read at launch and on every change
- [x] 3. Pause and resume: settle to the rest pose, stop drawing and listening, ease back in
- [x] 4. Visibility suspension: per-display pause, listening stops when nothing is visible, rest frame redraw
- [x] 5. Menu
  - [x] 5.1. Eye glyph icon, dimmed while paused; Pause/Resume; status lines
  - [x] 5.2. Audio Access… and the "can't hear audio" warning line
  - [x] 5.3. Start at Login toggle, on by default, with the Applications-folder guard
  - [x] 5.4. Option-only items: Tuning…, Save Still Image…, Copy Diagnostics and the version
- [x] 6. Save Still Image: the rest pose for each display at its native size
- [x] 7. Copy Diagnostics report
- [x] 8. App icon

## M7 — Bells and whistles

- [x] 1. Performance against the budget: drawing time per frame, a steady 60 fps, sound-to-screen
      delay under 100 ms, near-zero cost when paused or hidden
- [x] 2. Quality levels, applied only if over budget: rays first, then particles, then glow
      (not built: within budget at M7.1)
- [x] 3. Look tuning by the user in the panel; Save as Default in the panel, so each Mac keeps its own default
      (tuned values not baked in, by the user's decision)
- [x] 4. Effect toggles: every effect switched on or off in the tuning panel
      (off means the effect holds its rest look and no longer animates, moves or reacts to the audio; it is not removed)
- [ ] 5. Extra effects (the budget is no longer a hard limit: an effect over it can be switched off).
      Built on the `experiments` branch, and merged into `dev` only once the user has tried each one
  - [x] 5.1. Embers: small, slow, faint purple embers that leave the spokes and wander outward
        (built on `experiments`; they follow the mids; not yet seen on screen by the user)
  - [x] 5.2. Voice feature: a signal that follows the vocals, made from the built-in sound
        classifier's confidence that it hears singing and from the centre of the voice band.
        It drives no effect yet; later effects may be joined to it
        (built on `experiments`; drives no effect yet; not yet checked with music by the user)
  - [x] 5.3. Colour band: soft rings of a hue from the other part of the eye's own hue range that
        ripple outward through the eye
        (built on `experiments`; launched by the highs, hue offset raised by the drama; the first
        build's colour left the violet family and the user rejected it, so the hue is now held within
        the eye's hue range; that build is not yet checked on screen by the user)
  - [x] 5.4. Maze beams: single beams of light, each with a brighter head and a fading tail, that
        travel slowly along precomputed paths through the eye's maze and shoot out of its openings,
        without casting rays
        (built on `experiments`, in three parts, all built; launched by the voice; not yet checked on
        screen by the user)
    - [x] 5.4.1. Maze paths: the routes from the hole through the maze's channels to its openings
          and on out, found from the artwork and baked into a bundled file
          (built on `experiments`; nothing drawn yet)
    - [x] 5.4.2. Beam drawing: a beam drawn along a route, following the warp
          (built on `experiments`; launched by a stand-in at a steady rate until 5.4.3; not yet
          checked on screen by the user)
    - [x] 5.4.3. Beam scheduling: the voice launches the beams: many at the start of a line (4 to 5
          for a small jump in the voice, 12 to 15 for a large one) and 1 to 3 at a time while it is
          sustained; how often they are launched and how fast they travel follow the voice's level;
          their brightness is a tuning value that does not follow the music
          (built on `experiments`; the details the user's description left open were chosen by the
          assistant and reported afterwards; not yet checked on screen by the user)
- [ ] 6. Extra features
- [x] 7. Bass and beats by their strength in the music: both are read against the loudness of the
      whole track and not against the bass's own peak, so music without strong bass has no strong
      pulse; the hue and the drama keep the old readings
      (built on `dev`)
  - [x] 7.1. The bass and the beats read against the track's loudness
        (the user tried it with two songs on 2026-12-26 and rejected it: strums and the dips within
        held bass notes still counted as beats, and the bulge followed a bass level that never fell)
  - [x] 7.2. Beats that stand out: a pulse band below the strings, beats found by their jump above
        the moments before them, and a bulge that each beat pushes out and that then settles
        (checked on recordings of the same two songs; tried by the user on 8 songs and provisionally
        accepted on 2026-12-26, with fine tuning to go on)

## M8 — Hardening

- [ ] 1. Robustness walkthrough: sleep and wake, lock, output device switches, Spaces, display hot-plug
- [ ] 2. Soak: eight hours with flat memory; thirty minutes of music with no fan noise
- [ ] 3. Evaluation: the function, look, performance and robustness criteria in PLAN section 7 checked off
