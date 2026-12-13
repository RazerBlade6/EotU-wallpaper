# Check outcomes

The outcome of each numbered check in the risk table in section 6 of `docs/PLAN.md`, run on the development Mac (M5 Pro, macOS 26.7.3). Checks are added here as they are run; M2.6 closes out the rest.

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

## Check 5: the desktop-level window sits behind icons, passes clicks to Finder, and behaves across Spaces, Stage Manager, Show Desktop and desktop widgets

**Outcome: passed, with one accepted limitation** (widget editing, below), on 2026-12-13, at M2.1. Display changes on real hardware were not checked.

- Run on the development Mac with its built-in display only (1800 x 1169 points).
- From the system window list with the bundled app running, the app owns exactly one window, on screen, with bounds equal to the display's. Its layer is -2147483623, which is `CGWindowLevelForKey(.desktopWindow)`.
- Front to back around it: Finder's desktop-icon window at -2147483603, the app's window at -2147483623, a Dock window at -2147483624, the Wallpaper window at -2147483625. So it sits behind the icons and in front of the real wallpaper.
- The walkthrough passed for each of: icons staying visible on top of the black; clicks reaching Finder (selecting an icon, drag-selecting on empty desktop, right-clicking empty desktop); Spaces; Show Desktop; Stage Manager; a desktop widget, which renders above the black and responds to clicks once placed; a full-screen app; and Quit, after which the normal wallpaper returns.
- Limitation: while a widget is being added or moved, macOS shows the real wallpaper behind it instead of the black window. This was accepted on 2026-12-13 as a minor issue. It is in the same class as the lock screen and Mission Control, which also show the real wallpaper, so the saved still that is set as the macOS wallpaper (PLAN 4.16, decision P10) is what will make it match.
- Not checked: connecting and disconnecting an external display, and changing resolution or arrangement, because no external display was to hand. The display-matching logic is covered by unit tests only so far. It remains to be checked on real hardware; the robustness walkthrough at M7.4 includes display hot-plug.
- No change to the window level or collection behaviour was needed.

## Check 7: the display link honours a 60 fps range on a 120 Hz display

**Outcome: passed**, on 2026-12-13, at M2.2.

- Run on the development Mac's built-in display, which runs at 120 Hz in a scaled mode of 1800 x 1169 points at 2x, so the drawable is 3600 x 2338 pixels.
- The app's own `--stats` output over six seconds read, on every line: `60.0 callbacks/s, 60.0 frames/s, interval 16.7–16.7 ms, screen max 120 Hz`.
- The app's meter ignores repeated timestamps, which could in principle hide a 120 Hz callback rate, so the rate was also measured independently. A separate throwaway program with the same kind of display link counted raw callbacks against the wall clock. Over five seconds it saw 61.0 callbacks in the first second and 60.0 in each of the other four, every callback with a distinct target timestamp, on a screen whose refresh interval was 8.33 ms.
- By eye, the orbiting dot of the test pattern moved smoothly, with no stutter.
- So the display link honours the 60 fps range, and the frame-skipping fallback in PLAN 4.3 was not built.

## Check 11: shader compilation and distance field generation are quick at launch

**Outcome: shader compilation is quick; the check is completed at M4.1, when distance field generation is timed**, on 2026-12-13, at M2.2. This entry covers the shader part only. The target is under half a second in total.

- Run on the development Mac. At this point the shader sources are `Fullscreen.metal` and `TestPattern.metal` only; they will grow.
- Warm, which is the usual launch because Metal caches compiled shaders: 0.3 to 0.4 ms, over six runs of `--selftest`.
- Cold: 41.4 ms on the first `--selftest` after the shader source changed.
- Measured separately, with the cache defeated by a unique comment in the source: 24.0 and 32.4 ms for the first compile in a fresh process, and 4.2 to 5.1 ms for later uncached compiles in the same process.

## Check 12: a 10-bit drawable is accepted and dark gradients do not band

**Outcome: passed**, on 2026-12-13, at M2.2.

- Run on the development Mac's built-in display (3600 x 2338 pixel drawable).
- The drawable's texture reports `bgr10a2Unorm` at 3600 x 2338, read from the actual drawable, so the layer accepts the 10-bit format.
- The test pattern's glow fading to black was inspected, with the left half undithered and the right half dithered by about one least-significant bit of a 10-bit channel. No banding or other artefacts were seen on either half, and no difference between the halves.
- So 10-bit alone was enough on this display for this gradient. The plan's rule that the composite pass always dithers (PLAN 4.12) is left as it is.
- The format is a fixed constant in `MetalView`, not probed at run time, because there is no public way to ask a layer whether it accepts a format.
