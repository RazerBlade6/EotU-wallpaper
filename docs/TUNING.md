# Tuning

This file tracks the changes to the look that the user asks for: what was asked, when, whether it was done at once or left for the tuning steps, what was done, and what is still open. An entry is added whenever the user asks for a change to the look. "Now" means it was built at once, because it changes what is drawn and is cheaper to change before the steps that build on it. "Later" means it is a matter of values and waits for the tuning steps: M5.5 (the tuning panel with sliders, built) and M7.3 (look tuning by the user in the panel, and sign-off; the tuned values are saved as the default on each Mac with "Save as Default…", not baked into the source). The design itself stays in `docs/PLAN.md` and the measurements in `docs/CHECKS.md`.

## How values are tuned now

From M5.5 the values are tuned in the tuning panel, opened from the "Tuning…" item at the top of the menu or at launch with `--tuning`. A slider or a typed number changes a value live, and a bold label marks a value that differs from the default (from M7.3, the saved default if there is one). The tuning is saved to `~/Library/Application Support/Eye of the Universe/tuning.json`, and only the values that differ from the baked defaults (`Tuning.defaults`) are saved: a value never touched follows a later change to the baked defaults, and while the tuning is the default there is no file. "Reset…" returns every value to its default and removes the file. On 2026-12-15, at M7.3, the user decided that the tuned values are not baked into `Tuning.defaults`. Instead "Save as Default…" saves the current values as the default on that Mac, in `default-tuning.json` beside `tuning.json` (the same form, and no file while the default is the baked values); "Reset…" then returns to that default, and its "Original Values" button returns to the baked values and keeps the saved default. The baked values are unchanged, so the friend's copy starts with them until it is tuned there. "Copy as JSON" still puts all the values on the clipboard (108 from M7.5.2, 116 from M7.5.3, 122 from M7.5.4.2 and 132 from M7.5.4.3), for baking them in later if wanted, and from M7.4 the effect switches with them (eleven from M7.5.2, twelve from M7.5.3 and thirteen from M7.5.4.2). From M7.4 each of nine groups (Glow, Rays, Sparks, Warp, Loudness, Pulse, Highs, Drama ceilings and Colour; eleven from M7.5.2, with Embers and Voice; twelve from M7.5.3, with Colour band; thirteen from M7.5.4.2, with Beams) has an "Enabled" checkbox under its heading, on by default. On 2026-12-17 the user decided that off does not remove the effect: it stops the effect animating, moving or reacting to the audio, so that it holds the look it has in the rest pose, and the rest values below are the values it holds. The rest pose and the saved still do not depend on the switches. A row that has no effect while a switch it needs is off is greyed (the slider and the field are disabled), but Glow's and Rays' own rows are never greyed, because they set the look that stays. The switches are saved with the values: `tuning.json` and `default-tuning.json` hold the switches that are off, as `glowOn`, `raysOn`, `sparksOn`, `embersOn`, `colourBandOn`, `beamsOn`, `warpOn`, `loudnessOn`, `pulseOn`, `highsOn`, `voiceOn`, `ceilingsOn` and `colourOn` set to `false`, and Reset and Save as Default cover them too. With all of them off the wallpaper looks the same as the paused one, but the app still draws and listens. Changes to the analysis groups (the bands, normalisation, beats, drama and voice) take effect after a short pause and make the analysis relearn the level, which takes a second or two of sound.

## Current rest values

| Value | Rest value | Range | Meaning | Set in |
|---|---|---|---|---|
| Eye scale | 0.9 | 0.3 to 1.2 | Distance from the eye's centre to its furthest tip, in scene units | `Tuning.defaults` |
| Eye colour | (0.4, 4/15, 2/3), Display P3 | 0 to 1 each | The eye's own violet, deliberately a little darker so that it stands out as a wallpaper | `Tuning.defaults` |
| Glow colour | (0.605, 0.574, 0.972), Display P3 | 0 to 1 each | The glow's shade; sRGB #9C92FF, read from the left half of `images/eotu.png` | `Tuning.defaults` |
| Halo strength | 0.035 | 0 to 0.2 | Brightness of the thin halo at the eye's edge, as a multiple of the glow colour in linear light | `Tuning.defaults` |
| Halo radius | 0.018 scene units | 0.002 to 0.1 | Distance over which the halo falls to 1/e | `Tuning.defaults` |
| Haze strength | 0.17 | 0 to 0.6 | Strength of the wide haze, as a multiple of the glow colour in linear light: the brightness it would have at the eye's edge without the onset. With the onset its peak is about half of this, a little way out from the edge | `Tuning.defaults` |
| Haze radius | 0.10 scene units | 0.01 to 0.5 | Distance from the eye's edge over which the haze falls to 1/e | `Tuning.defaults` |
| Haze onset | 0.03 scene units | 0 to 0.15 | Distance from the eye's edge over which the haze builds up, so the narrow gaps in the pattern stay dark | `Tuning.defaults` |
| Haze reach | 0.15 scene units | 0.01 to 0.6 | Distance beyond the rim radius over which the haze falls to 1/e | `Tuning.defaults` |
| Rim radius | 270 source pixels | not tunable | Approximate radius of the eye's core, where the dense pattern ends and the spokes run on alone; a look constant, not a measured edge | `EyeArt` |
| Hole radius | 69 source pixels | not tunable | Radius of the eye's hole | `EyeArt` |
| Ray strength | 0.15 | 0 to 1 | Brightness of the rays, as a multiple of the glow colour in linear light, where the light they carry is 1; the rays' minimum | `Tuning.defaults` |
| Ray length | 0.3 scene units | 0.05 to 1 | How far the rays carry light outward, fading linearly on the way | `Tuning.defaults` |
| Ray onset | 0.03 scene units | 0 to 0.15 | Distance from the eye's edge over which the rays build up, so the gaps of the pattern and the outline stay dark | `Tuning.defaults` |
| Spark strength | 1.5 | 0 to 5 | Brightness of a spark of brightness 1, as a multiple of the glow colour in linear light | `Tuning.defaults` |
| Mask inner and outer | 1.0 and 1.25 hole radii | not tunable | Nothing within the inner radius, the hole's own, is lit; the glow returns smoothly by the outer one | `glowMaskInner` and `glowMaskOuter`, shader constants in `Eye.metal` |
| Core light radius | 0.75 rim radii | not tunable | Radius of the light pass's soft core light, which the rays are made from | `lightCoreShare`, shader constant in `Light.metal` |
| Emission | 0.5 | not tunable | The eye's own light where it covers a point, as a share of a ray's full brightness | `lightEmission`, shader constant in `Light.metal` |

The particles' values, in `ParticleSettings` (M4.7) and baked in `Tuning.defaults` (M5.1) except the reach, are not in `SceneState.rest`, because the rest pose has no particles:

| Value | Default | Range | Meaning | Set in |
|---|---|---|---|---|
| Birth radius | 0.085 scene units | 0.02 to 0.3 | Radius of the ring the sparks are born on, just outside the hole at its rest size | `Tuning.defaults` |
| Angular jitter | 0.2 rad | 0 to 1 | How far a spark's direction may differ from straight outward | `Tuning.defaults` |
| Speed range | 0.6 to 1.4 | 0.1 to 2 (low), 0.1 to 3 (high) | Each spark's share of the flow speed | `Tuning.defaults` |
| Size range | 0.0015 to 0.0035 scene units | 0.0005 to 0.01 each | A spark's size: the distance from its centre line at which its light falls to 1/e | `Tuning.defaults` |
| Brightness range | 0.35 to 1 | 0 to 1 each | A spark's brightness | `Tuning.defaults` |
| Fade-in distance | 0.05 scene units | 0 to 0.3 | Distance of travel over which a spark fades in | `Tuning.defaults` |
| Reach | 2.1 scene units | not tunable, from the displays (M5.4) | Distance from the centre at which a spark dies, beyond the furthest corner of a 16:9 display | `ParticleSettings` |
| Fade-out start | 0.75 of the reach | 0.2 to 1 | Distance from which a spark fades out, reaching 0 at the reach | `Tuning.defaults` |
| Streak time | 0.03 s | 0 to 0.15 s | A spark is drawn as a streak as long as it travels in this time | `Tuning.defaults` |
| Shimmer's lobes, shares and phase rates | 5 and 8 lobes, shares 0.6 and 0.4, phase rates 1 and -2 | not tunable | The pattern of the shimmer across the rays (the Director sets its depth and speed): whole numbers of lobes and phase rates so it closes round the circle and is continuous where the phase wraps, and shares that sum to 1 so it is never negative | `shimmerLobes`, `shimmerShares` and `shimmerPhaseRates`, shader constants in `Rays.metal` |
| Smallest drawn size | 0.8 pixels | not tunable | A spark's size, the distance from its centre line at which its light falls to 1/e, is drawn no smaller than this, and the spark is dimmer by the same factor when widened | `sparkSmallestSigma`, shader constant in `Sparks.metal` |

Since M5.1 the `SceneState` values and the particles' values (except the reach) are tuning values in `Tuning`, baked in `Tuning.defaults`; the ranges above are the sliders' ranges, from `Tuning.parameters`, and the eye's colour is tunable as three values, like the glow's. On 2026-12-14 the user decided that the shader constants (the rim radius, the hole mask factors, the light pass's `lightCoreShare` and `lightEmission`, and the wobble's shape constants) stay constants, and that any one can be promoted to a tuning value at M7.3 if the user wants to move it. The shimmer's shape constants, added at M5.3.3, are shader constants on the same footing. The ring width (0.07, 0.02 to 0.25) and the bulge radius (0.3, 0.05 to 0.8) are tuning values too.

The analysis values are tuning values as well, with their baked defaults, which are the defaults of the analysis configurations, and the slider ranges in `Tuning.parameters`. The window and hop sizes are not tuned.

| Group | Value | Default | Range |
|---|---|---|---|
| Bands | Bass from, bass to mid | 30 and 150 Hz | 20 to 60 and 80 to 300 Hz |
| Bands | Mid to high, high to | 2000 and 12000 Hz | 1000 to 4000 and 6000 to 20000 Hz |
| Normalisation | Reference half-life | 10 s | 2 to 60 s |
| Normalisation | Window | 30 dB | 10 to 60 dB |
| Normalisation | Weak band limit | 15 dB | 0 to 40 dB |
| Normalisation | Bass full at, bass none at (M7.7; dB under the track's loudness) | 2 dB, 14 dB | 0 to 8 dB, 9 to 40 dB |
| Normalisation | Silence threshold, silence hold | -65 dBFS, 0.5 s | -90 to -40 dBFS, 0 to 3 s |
| Normalisation | Attack, release | 0.015 s, 0.25 s | 0 to 0.2 s, 0.02 to 2 s |
| Bands | Pulse to (M7.7.2) | 82 Hz | 50 to 160 Hz |
| Beats | Jump from, full jump (M7.7.2) | 1 and 6 dB | 0 to 5 and 5.5 to 20 dB |
| Beats | Look back, least gap (M7.7.2) | 0.4 s, 0.3 s | 0.1 to 2 s, 0.1 to 1.5 s |
| Beats | Weakest beat (M7.7.2) | 0.2 | 0 to 0.9 |
| Drama | Threshold ratio (this and the next two rows in the Beats group until M7.7.2) | 1.5 | 1 to 4 |
| Drama | Median window, refractory time | 0.5 s, 0.11 s | 0.1 to 2 s, 0.03 to 0.5 s |
| Drama | Threshold decay | 0.15 s | 0 to 1 s |
| Drama | Minimum flux, full flux (in the Beats group until M7.7; shares of the bass's own peak) | 0.04, 0.6 | 0 to 0.5, 0.1 to 3 |
| Drama | Level start, level full | 0.6, 0.9 | 0 to 0.95, 0.05 to 1 |
| Drama | Beat memory, attack, release | 2 s, 2 s, 4 s | 0.2 to 10 s, 0.1 to 10 s, 0.1 to 20 s |

The Director's loudness values (M5.3.1), in the "Loudness" group of `Tuning`:

| Value | Default | Range | Meaning |
|---|---|---|---|
| `loudnessCurve` | 2 | 0.5 to 4 | The power the loudness is raised to before it drives anything; 1 is a straight line |
| `loudnessSmoothing` | 0.4 s | 0 to 3 s | Labelled "Swell rise". Time constant with which the smoothed loudness (the swell) that drives the flow and the wobble's strength rises; 0 rises with the loudness at once |
| `loudnessSettle` | 1 s | 0 to 5 s | Labelled "Swell fall". Time constant with which the swell falls, so the flow and the wobble glide down when the music stops (about 3 s to settle); 0 falls with the loudness at once |
| `flowIdle` | 0.1 | 0 to 0.5 | Flow speed in silence, in scene units a second |
| `flowGain` | 0.6 | 0 to 2 | What full swell adds to the flow speed, in scene units a second |
| `wobbleRate` | 3 | 0 to 12 | Radians the wobble turns per scene unit of flow |
| `wobbleIdle` | 0.004 | 0 to 0.03 | Wobble strength in silence, in scene units |
| `wobbleGain` | 0.012 | 0 to 0.06 | What full swell adds to the wobble's strength, in scene units |
| `glowGain` | 0.8 | 0 to 3 | The share of the rest glow that full loudness adds to the halo's and haze's strengths |
| `rayLengthGain` | 0.3 | 0 to 1 | What full loudness adds to the rays' length, in scene units |

The Director's pulse values (M5.3.2), in the "Pulse" group of `Tuning`:

| Value | Default | Range | Meaning |
|---|---|---|---|
| `bassCurve` | 2 | 0.5 to 4 | The power the bass is raised to before it drives the breathing (and until M7.7.2 the bulge); 1 is a straight line |
| `bulgeGain` | 0.08 | 0 to 0.5 | The bulge at a full-strength beat (at full bass until M7.7.2): how much it magnifies the eye's centre, beyond 1 |
| `bulgeDecay` | 0.3 s | 0.05 to 2 s | Time constant with which the bulge settles after a beat (M7.7.2) |
| `breathSmoothing` | 0.25 s | 0 to 2 s | Time constant with which the eye's breathing follows the bass; 0 follows it at once |
| `breathGain` | 0.025 | 0 to 0.15 | What full bass adds to the eye's size, as a share of the rest size |
| `ringStrength` | 0.02 | 0 to 0.1 | The push at the crest of a ring launched by a full-strength beat, in scene units |
| `ringStartRadius` | 0.07 | 0 to 0.3 | The radius a ring is launched at, in scene units |
| `ringSpeed` | 0.55 | 0.1 to 2 | How fast a ring's radius grows, in scene units a second |
| `ringLifetime` | 1.8 s | 0.3 to 5 s | How long a ring lasts; its push fades with the square of the share of its life left |
| `flashGain` | 0.6 | 0 to 3 | The share of the rest glow that a full-strength flash adds to the halo's and haze's strengths |
| `flashDecay` | 0.15 s | 0.03 to 1 s | Time constant with which a flash fades |
| `burstCount` | 40 | 0 to 300 | Sparks fired at once by a full-strength beat, scaled by the beat's strength |

The Director's highs values (M5.3.3), in the "Highs" group of `Tuning`:

| Value | Default | Range | Meaning |
|---|---|---|---|
| `highCurve` | 2 | 0.5 to 4 | The power the highs are raised to before they drive the sparks and the shimmer; 1 is a straight line |
| `emissionIdle` | 3 | 0 to 40 | Sparks a second emitted with no highs; at the idle flow a spark takes about 20 s to leave, so roughly 60 drift outward in silence |
| `emissionGain` | 60 | 0 to 400 | Sparks a second that full highs add to the emission |
| `sparkGain` | 0.8 | 0 to 3 | The share of the rest spark strength that full highs add to the sparks' strength |
| `shimmerRate` | 4 | 0 to 20 | How fast the rays' shimmer drifts, in radians of phase for each scene unit of flow |
| `shimmerIdle` | 0.1 | 0 to 1 | The depth of the shimmer across the rays with no highs |
| `shimmerGain` | 0.5 | 0 to 1 | What full highs add to the shimmer's depth; the depth is held to 1 |

The Director's drama ceilings (M5.3.3), in the "Drama ceilings" group of `Tuning`:

| Value | Default | Range | Meaning |
|---|---|---|---|
| `dramaWarp` | 2.5 | 1 to 4 | The factor that full drama multiplies the wobble gain, the bulge gain and a ring's launch strength by; 1 is no rise |
| `dramaExpansion` | 2 | 1 to 4 | The factor that full drama multiplies the breath gain and the ray length gain by; 1 is no rise |
| `dramaBand` | 2 | 1 to 4 | The factor that full drama multiplies a colour band's hue offset by (M7.5.3); 1 is no rise; the band's hue is still held within the eye's hue range; needs Drama ceilings and Colour band; labelled "Band hue at full drama" |

The Director's colour values (M5.3.5), in the "Colour" group of `Tuning`:

| Value | Default | Range | Meaning |
|---|---|---|---|
| `hueRange` | 15 degrees | 0 to 30 degrees | The furthest the hue of the eye and of the glow moves either side of its own |
| `hueGain` | 2 | 0 to 6 | How strongly the balance of the highs against the bass moves the hue: the hue reaches the end of its range when this times the smoothed balance reaches 1 |
| `hueSmoothing` | 2 s | 0 to 10 s | Time constant with which the balance of the highs against the bass is smoothed; 0 follows it at once |
| `eyeBrightnessGain` | 0.25 | 0 to 1 | The share of the eye's brightness that a full swell adds; the brightness is held to 1 |
| `eyeSaturationGain` | 0.2 | 0 to 1 | The share of the eye's saturation that a full swell adds; the saturation is held to 1 |
| `flashPale` | 0.6 | 0 to 0.9 | The share of the glow's saturation that a full flash removes; it stops short of 1, so a flash is pale and never white; labelled "Flash paleness" |

The Director's idle and rest values (M5.3.4), in the "Idle and rest" group of `Tuning`:

| Value | Default | Range | Meaning |
|---|---|---|---|
| `restEaseOut` | 1 s | 0.1 to 5 s | How long the scene takes to settle to the rest pose, for pausing; labelled "Ease to rest" |
| `restEaseIn` | 0.5 s | 0.1 to 5 s | How long the scene takes to return from the rest pose to its live values; labelled "Ease from rest" |

The embers' values (M7.5.1), in `EmberSettings` and the "Embers" group of `Tuning`. All need only the Embers switch. The user asked on 2026-12-17 for small purple embers given off by the eye's spokes (T6 below); these starting values were chosen without seeing them, and are the user's to tune:

| Value | Default | Range | Meaning | Set in |
|---|---|---|---|---|
| `emberShade` | 0.75 | 0 to 1 | The embers' colour: the eye's colour with its brightness multiplied by this, so they track the eye and stay a shade darker | `Tuning.defaults` |
| `emberStrength` | 1 | 0 to 5 | Brightness of an ember of brightness 1, as a multiple of the ember colour in linear light (on a black wallpaper Shade and Strength both make the embers dimmer: Shade is the colour relative to the eye, Strength the amount of light) | `Tuning.defaults` |
| `emberEmissionIdle` | 6 a second | 0 to 40 | Embers born a second with no mids | `Tuning.defaults` |
| `emberEmissionGain` | 10 | 0 to 60 | Embers a second added by the mids | `Tuning.defaults` |
| `emberBrightnessGain` | 0.6 | 0 to 3 | How much the mids raise the embers' strength | `Tuning.defaults` |
| `emberMidCurve` | 2 | 0.5 to 4 | The power the mids are raised to before they drive the embers | `Tuning.defaults` |
| `emberSpeed` | 0.03 scene units a second | 0.005 to 0.2 | Outward speed (each ember takes 0.6 to 1.4 of it) | `Tuning.defaults` |
| `emberRise` | 0.02 | 0 to 0.2 | Speed straight up, added to every ember | `Tuning.defaults` |
| `emberWander` | 0.6 rad | 0 to 1.2 | The most an ember's heading may turn from its outward direction | `Tuning.defaults` |
| `emberWanderRate` | 0.8 | 0.1 to 3 | How fast the heading wanders | `Tuning.defaults` |
| `emberFlickerDepth` | 0.7 | 0 to 1 | How far an ember dims as it blinks | `Tuning.defaults` |
| `emberFlickerRate` | 0.8 Hz | 0.05 to 4 | How fast an ember blinks | `Tuning.defaults` |
| `emberLifetime` | 6 s | 1 to 15 | How long an ember lives (each takes 0.6 to 1.4 of it) | `Tuning.defaults` |
| `emberSize` | 0.002 scene units | 0.0005 to 0.01 | An ember's size (each takes 0.6 to 1.4 of it) | `Tuning.defaults` |

The colour band's values (M7.5.3), in the "Colour band" group of `Tuning`, after Embers. The user asked on 2026-12-17 for a band of the other end of the colour spectrum that ripples through the eye (T8 below); these starting values were chosen without seeing them in motion, and are the user's to tune. A band is launched by the highs, so the trigger level and the interval also need the Highs switch:

| Value | Default | Range | Needs | Meaning |
|---|---|---|---|---|
| `colourBandHue` | 15 degrees | 0 to 60 | Colour band | How far a band's hue is moved from the eye's, before the drama's ceiling on it, away from the side the eye's own hue has moved to, and no further than the end of the eye's hue range (`hueRange`) on that side; labelled "Hue offset" |
| `colourBandBrightness` | 1.25 | 0.5 to 2 | Colour band | A band's brightness as a multiple of the eye's; the brightness is held to 1 |
| `colourBandStrength` | 1 | 0 to 1 | Colour band | How fully a band's colour replaces the eye's at the band's radius; 0 is no visible band |
| `colourBandWidth` | 0.08 eye radii | 0.02 to 0.5 | Colour band | A band's share of the eye's colour falls to 1/e this far either side of its radius |
| `colourBandSpeed` | 0.35 eye radii a second | 0.05 to 2 | Colour band | How fast a band travels outward; 0 is the eye's centre and 1 its furthest tip |
| `colourBandTrigger` | 0.5 | 0.05 to 0.95 | Colour band, Highs | The highs, as read and not raised to the high curve, at or above which a band is launched, so it can be set against the High meter; labelled "Trigger level" |
| `colourBandInterval` | 3 s | 0.5 to 20 s | Colour band, Highs | The shortest time between the launches of two bands; labelled "Interval" |

The beams' values (M7.5.4.2 and M7.5.4.3), in the "Beams" group of `Tuning`, after Colour band: sixteen values from M7.5.4.3. The user asked on 2026-12-17 for beams of light that travel along paths through the eye's maze (T9 below); these starting values were chosen without seeing the beams in motion, and are the user's to tune. All need the Beams switch, and those marked also need the Voice switch, since the voice launches the beams. Lengths are in eye radii, as the routes are (1 is the eye's furthest tip), and the panel shows no unit for those. At M7.5.4.2 there was a `beamLaunchRate`, "Launch rate (stand-in)", 2 a second, for a stand-in launcher that launched beams on random routes whatever the audio; it went at M7.5.4.3, when the voice began to launch them. The rows are in the panel's order:

| Value | Default | Range | Needs | Meaning |
|---|---|---|---|---|
| `beamBrightness` | 2.5 | 0 to 8 | Beams | A beam's light at its head, as a multiple of its colour, the eye's, in linear light; 0 is no beams. It is not driven by the music |
| `beamWidth` | 0.006 eye radii | 0.002 to 0.03 | Beams | A beam's width: the distance from its centre line at which its light has fallen to 1/e; inside the maze the eye's walls clip it |
| `beamTail` | 0.10 eye radii | 0.02 to 0.5 | Beams | How far behind its head a beam's tail reaches; the light fades over it to nothing; labelled "Tail length" |
| `beamSpeed` | 0.15 eye radii a second | 0.02 to 1 | Beams | How fast a beam's head travels along its route before the voice raises it: each beam travels at this times 1 plus the speed gain times the voice at its launch, and keeps that speed |
| `beamSpeedGain` | 1.5 | 0 to 4 | Beams and Voice | The share of the speed that full voice adds to it; 0 gives every beam the speed above; labelled "Speed gain" |
| `beamSustainRate` | 1.5 a second | 0 to 6 | Beams and Voice | How many groups of beams the sustain launches a second at full voice; the rate is this times the voice; labelled "Sustain rate" |
| `beamSustainLeast` | 1 | 1 to 5 | Beams and Voice | The fewest beams in a group the sustain launches; labelled "Sustain beams, least" |
| `beamSustainMost` | 3 | 1 to 8 | Beams and Voice | The most beams in a group the sustain launches; each group is a random whole number from the least to the most; labelled "Sustain beams, most" |
| `beamAttackThreshold` | 0.2 | 0.02 to 0.9 | Beams and Voice | The jump in the voice above its trailing value, from 0 to 1, at or above which a vocal attack begins and launches a burst; labelled "Attack threshold" |
| `beamAttackFull` | 0.6 | 0.1 to 1 | Beams and Voice | The jump at or above which an attack launches the most beams; labelled "Attack full jump" |
| `beamAttackLeast` | 4 | 0 to 20 | Beams and Voice | How many beams an attack at the threshold launches; labelled "Attack beams, least" |
| `beamAttackMost` | 14 | 0 to 32 | Beams and Voice | How many beams an attack at or beyond the full jump launches; between the threshold and the full jump the number is in proportion; labelled "Attack beams, most" |
| `beamAttackMemory` | 0.5 s | 0.1 to 3 s | Beams and Voice | How fast the voice's trailing value rises towards the voice: a rise much slower than this is no attack; labelled "Attack memory" |
| `beamAttackRelease` | 1 s | 0 to 5 s | Beams and Voice | How fast the trailing value falls towards the voice: a dip in the voice much shorter than this is no new attack when the voice returns, while a pause of a few seconds is; 0 drops it to the voice at once; labelled "Attack release" |
| `beamBurstSpread` | 0.2 s | 0 to 1 s | Beams and Voice | How long an attack's burst is spread over; 0 is all at once; labelled "Burst spread" |
| `beamExitReach` | 0.25 eye radii | 0 to 0.7 | Beams | How far beyond its route's opening a beam flies on, fading as it goes, before it is gone; 0 is gone at the opening |

There are never more than 48 beams alive. With no voice no beam is launched, so in instrumental music the beams do not appear.

The voice feature's values (M7.5.2), in the "Voice" group of `Tuning`, after Highs. All need only the Voice switch, and all are analysis values: moving one makes the analysis start over and relearn the level. The feature drives no effect yet. The starting values come from the vocal trial of 2026-12-18 (`docs/CHECKS.md`), which was run on four tracks:

| Value | Default | Range | Meaning |
|---|---|---|---|
| `voiceOpenAt` | 0.25 | 0.05 to 0.9 | The sound classifier's confidence that it hears singing at or above which the closed gate opens; labelled "Gate opens at" |
| `voiceStayAt` | 0.10 | 0.02 to 0.5 | The confidence at or above which the open gate counts as still hearing singing (taken as no more than the opening level); labelled "Gate stays open above" |
| `voiceHold` | 2.5 s | 0 to 5 s | How long the open gate stays open after the confidence was last at or above the stay level; labelled "Gate hold" |
| `voiceWindow` | 1.0 s | 0.5 to 1.0 s | The window the sound classifier listens in, anywhere from 0.5 s to 1.0 s (the user asked for it so as to see whether the analysis stays acceptable at 0.5 s); labelled "Classifier window" |

## Changes

T1 to T5 were asked on 2026-12-14, after M4.4, and all five were done at once: T1 to T3 in commit 8347909, T4 and T5 in commit 0b50416 after the user had looked at T1 to T3 on screen. Status: T2 and T3 accepted by the user ("The Glow around the spokes, and the colour of the glow, now look fine"); T1 superseded by T4; T4 and T5 looked at on screen and accepted for now ("This looks good for now, subject to nothing changing my opinion once all the effects are in", 2026-12-14), to be looked at again once all the effects are in.

| | Asked | Request | When | What was done |
|---|---|---|---|---|
| T1 | 2026-12-14 | "The glow should be removed from the centre. It should be fully black" | Now | A mask on the glow: nothing within 1.2 hole radii of the centre is lit, and the glow returns smoothly by 1.6. Every pixel within 0.8 hole radii measured exactly black. |
| T2 | 2026-12-14 | "The halo is fine, the haze is currently far too large near the ends of the spokes. Make the falloff a little stronger. The haze also needs to be stronger near the outer rim." | Now | The haze has a second falloff with distance beyond the rim radius, so it gathers around the core and the spoke ends keep only the halo. Its falloff from the edge went from 0.12 to 0.10 scene units and its strength near the core went up. The halo's radius is unchanged. |
| T3 | 2026-12-14 | "Change the glow colour to a different shade. I added a new image to the `images` directory, the pixel colour for the left side of that is the shade I want for the glow. NOTE: don't change the colour of the Eye itself, I deliberately made it slightly darker to ensure it popped more as a wallpaper." | Now | The glow has its own colour, `glowColour`, separate from the eye's `colour`, which is unchanged. The shade is sRGB #9C92FF, converted to Display P3. The halo's strength was restated against the new, brighter colour so that its brightness along the spokes is about the same. |
| T4 | 2026-12-14 | "when I said "the centre" has to have no glow, I meant only the black hole at the centre, not any portion of the pattern." | Now | The mask is now the hole's own size: black up to the hole's radius (1.0, was 1.2) and the glow back by 1.25 hole radii (was 1.6). The outer factor takes in the corners where the hole's outline bulges beyond its circle; measured from the centre constant, the hole's edge lies at 68 to 86 source pixels apart from the channels that open into it. |
| T5 | 2026-12-14 | "the glow colour causes the Eye itself to appear washed out now" and "Would it be possible to draw the glow first, and then draw the Eye on top of it to stop the colour from getting washed out" | Now | The eye was already drawn over the glow, and its own pixels were exactly its colour. What washed it out was the haze filling the gaps in the pattern: with the lighter glow colour the gaps were about 41% as bright as the eye in blue and 88% in green. The haze now builds up over an onset moving away from the edge (`hazeOnset`, 0.03 scene units), so it stays low in the narrow gaps and fills only the open space around the eye. Its strength went from 0.14 to 0.17 to keep the haze around the core about as bright as it was. The halo is unchanged. |
| T6 | 2026-12-17 | Three extra effects, the first being small purple embers given off by the eye's spokes: very slow and subtle, following a little random path, still moving outward. Four changes were asked at the design on 2026-12-18: a shade darker than the eye while tracking its colour, blinking in and out like embers over a fire, a bias to rise as well as move away from the centre, and following primarily the mids | Now, on the `experiments` branch | Built as M7.5.1 (`docs/PLAN.md` 4.13): embers born on the eye's spokes, with the values in the table above. Not yet seen on screen; merged into `dev` only if the user keeps it. |
| T7 | 2026-12-18 | The visuals were dominated by the bass and the beats, with vocals barely reflected; the user asked whether an effect could follow vocals as such, and not the mids in general. After a trial (`docs/CHECKS.md`) the user approved a voice feature, with the classifier's window (0.5 or 1.0 s) added to the tuning panel so that both can be compared | Now, on the `experiments` branch | Built as M7.5.2 (`docs/PLAN.md` 4.8): the `voice` and `singing` features, with the values in the table above and two new meters in the panel. It drives no effect yet; whether the other extra effects are joined to it, or to some other feature, is to be decided once it is built (the colour band, M7.5.3, was joined to the highs instead: see T8). Not yet checked with music by the user. |
| T8 | 2026-12-17; two changes at the design on 2026-12-19 | Three extra effects, the second being "A colour band that ripples through the eye, with the other end of the colour spectrum (so, if the Eye is on bluish-purple, the band would be magenta, etc.)". At the design on 2026-12-19 two changes were asked: the trigger is the treble (the highs) instead of the voice, and the hue offset scales with the drama, "so that a treble effect is also touched by the drama ceiling" | Now, on the `experiments` branch | Built as M7.5.3 (`docs/PLAN.md` 4.13): soft rings of a contrasting hue launched by the highs, with the values in the table above and a third drama ceiling, `dramaBand`. The first build's hue offset was a fixed 30 degrees, 60 at full drama, whatever the eye's own range. The user saw it on 2026-12-19 and rejected the colour: "the colour average goes too far from the purple/violet hue I need from the Eye. We already had a colour change effect on the Eye, I want the bands to reflect those." The band's hue is now held within the eye's own hue range (15 degrees either side): the offset is 15 degrees, 30 at full drama, and stops at the end of the range. Merged into `dev` only if the user keeps it. |
| T9 | 2026-12-17; design approved 2026-12-19; scheduling described 2026-12-19 and built without a design review | Three extra effects, the third being single beams of light that thread along about 40 to 50 precomputed paths through the eye's maze, "Since the image is static, couldn't we precompute around 40-50 possible paths". The user later described how the beams should behave (recorded in `docs/ROADMAP.md` under 5.4.3) and asked that the step be divided into maze precomputation, shader drawing and scheduling. The design of the drawing was approved as presented on 2026-12-19, with the beams in the eye's own colour rather than the glow's lavender | Now, on the `experiments` branch | Built as M7.5.4.1 (the routes) and M7.5.4.2 (`docs/PLAN.md` 4.13): beams with a bright head and a fading tail, drawn along the routes and bending with the warp, with the values in the table above. At M7.5.4.2 a stand-in launched them at a steady rate; at M7.5.4.3 it was replaced by launches driven by the voice (`docs/PLAN.md` 4.9), with the values in the table above. The user's own description of the beams' behaviour, given when the step was divided: "- We are already distinguishing between vocal attack and sustain in our vocal gate; so let's also have it for the effect / - When the gate reads a jump in vocals, that corresponds to a vocal attack or the start of a line. / - Let's have those attacks draw many beams (the exact number depending on how high the jump in the reading was; 4-5 for small jumps, 12-15 for large ones). / - After the attack, a sustain draws beams 1-3 at a time / - beams scale with vocal levels, with these two parameters being the things that scale with music: frequency (how many beams are emitted per sec), and speed (how fast do they travel). Ad brightness as a tunable param, but not one that scales with music." While M7.5.4.2 was being built the user said: "start with 7.5.4.3 automatically once this is done, you don't need approval for it as I've already explained in detail what I want". So the design of the scheduling was not presented for approval first; the assistant chose the details the description left open (what counts as a jump, the sizes, the spread of a burst, the re-arming, the sustain, the speed, the choice of routes and the cap of 48 beams) and reported them to the user afterwards. Not yet seen on screen; merged into `dev` only if the user keeps it. |
| T10 | 2026-12-26 | After a week of use: "the effects for beats and bass (the bulge and the particles) are almost independent of the actual strength of the beat/bass in the the track playing", so that "heavy bass songs and no-bass songs" have "almost identical patterns of bulges and particles". The design was approved as presented, with the hue and the drama left as they were | Now, on `dev` | Built as M7.7 (`docs/PLAN.md` 4.8): the bass and the beats are read against the loudness of the whole track, with four values of its own, two of which M7.7.2 replaced. The user tried it with two songs on 2026-12-26 and rejected it. |
| T11 | 2026-12-26 | On M7.7: "I tried it on one acoustic song, it registered near continuous beats over every plectrum strum, and on a bass-heavy song the bulges were essentially continuously back and forth". The user recorded both songs, tapping the beats felt in the second, and approved the design made from the recordings | Now, on `dev` | Built as M7.7.2 (`docs/PLAN.md` 4.8): a pulse band below the strings, beats that must jump above the moments before them, and a bulge that each beat pushes out, with the values in the tables above. Provisionally accepted by the user on 2026-12-26 after 8 songs ("pretty good on all of them"); the user goes on fine tuning it. |

Why all were Now: each changes what the shader computes (a mask, a second falloff term, a second colour, an onset), which is cheaper to change before the warp (M4.5) and the rays (M4.6) are built on it.

## Later

- The numbers for the halo, the haze and the glow colour are to be tuned by the user at M7.3, once the rays, the particles and the reaction to music exist. Rays and particles will add light around the eye and the music will drive the glow above its rest level, so values tuned now would be redone. The values above were chosen from three prototype renders on the real stencil.
- The rays' values (strength, length and onset) are to be tuned by the user at M7.3 with the rest. The rest pose has them at their minimum; the values the removed `--demo` pulsed them to are placeholders.
- The user looked at the warp in motion (M4.5) on 2026-12-14 and accepted it provisionally: "once again, accepted provisionally".
- The particles' values (the table above, and the spark strength) are to be tuned by the user at M7.3 with the rest. The rates the removed `--demo` used (80 sparks a second, a burst of 80 with each launch, a flow speed of `0.4 + 0.4 * exp(-a / 0.4)` scene units a second) were placeholders.
- The sparks are drawn under the eye, like the glow and the rays, and never in the hole. It is a one-line choice in the composite, to be looked at again when the user has seen them.
- The warp's strengths (wobble, rings and bulge) are set by the Director from M5 and tuned by the user at M7.3; the rest pose has no warp, so they are not in the table above. The values the removed `--demo` used are placeholders.
- T4 and T5 are to be looked at again once all the effects are in.
- The Loudness values above (M5.3.1) were chosen without seeing them, because the Director is not joined to the app until M5.4; they are starting points, to be tuned by the user at M7.3.
- The Pulse values above (M5.3.2) were also chosen without seeing them, for the same reason, and are to be tuned by the user at M7.3. One limit: the renderer holds a ring's push to half the ring width (0.035 at the default width of 0.07), so the top of the `ringStrength` range only takes effect with wider rings.
- The Highs and Drama ceilings values above (M5.3.3) were also chosen without seeing them, for the same reason, and are to be tuned by the user at M7.3. One limit: at full drama a full-strength ring's push would be 0.05, which the renderer holds at 0.035 with the default ring width, so rings reach their limit at about half drama.
- The Loudness swell's fall and the Idle and rest values above (M5.3.4) were also chosen without seeing them, for the same reason, and are to be tuned by the user at M7.3. No new idle motion was added at M5.3.4; if idle looks too still at M5.4, a slow idle breath of the eye's size and glow is the candidate.
- The Colour values above (M5.3.5) were also chosen without seeing them, for the same reason, and are to be tuned by the user at M7.3. If the glow looks too blue on bass at M5.4 (a full swing towards bass takes it to about 230 degrees, periwinkle), the hue range is to be lowered.
- At M5.4, in a frame dumped through `dumpTheLiveScene`, the glow and the sparks at the peak of a full-strength beat read almost grey-white, since `flashPale` 0.6 removes most of the glow colour's saturation. It is for the user to judge on screen, at M7.3.
- The embers' values above (M7.5.1) were chosen without seeing them, and are to be tuned by the user. If the embers are not visible at all at the starting values, Strength and Size are the sliders to raise.
- The voice values above (M7.5.2) come from a trial on four tracks and are to be tuned by the user with music, using the Singing and Voice meters; the trial's own caveats (rough marks, the 0.5 s window tried on one track only) are in `docs/CHECKS.md`. In a later check on synthesised speech the 0.5 s window read speech higher than the 1.0 s window and let it through the gate at times, so the 0.5 s window may need a higher opening level.
- The colour band's values above (M7.5.3) were chosen without seeing them in motion, and are the user's to tune. If the dashes the band leaves on the spokes do not read as a band, Speed and Width are the sliders to try first; Trigger level and Interval set how often a band is launched, and the level 0.5 and the 3 s were chosen without any recording of the highs to test against.
- The beams' values above (M7.5.4.2) were chosen without seeing them in motion, and are the user's to tune. At the default brightness of 2.5 the beams read in off-screen stills as paler dashes a little brighter than the eye's walls, fairly subtle; if they are too faint, Brightness is the slider to raise first, then Width and Tail length. The launch rate was a stand-in's and went at M7.5.4.3, when the voice began to launch the beams.
- The beams' launching values above (M7.5.4.3) were also chosen without seeing them in motion, and are the user's to tune; the threshold's default and the trail's release came from replaying the rules over the vocal trial's log, not from hearing a line begin. If there are too many bursts, raise Attack threshold or Attack release; if too few, lower them. If the beams are too busy while a voice holds, lower Sustain rate. If they are too faint, raise Brightness. The spread between songs is wide (`docs/CHECKS.md`): on songs with a steady voice attacks are rare and the sustain does most of the work.
- The M7.7.2 values were chosen on two songs and a few stock loops, and are the user's to tune. If a track without real bass still pulses, lower Pulse to or raise Weakest beat; if beats are missed, lower Full jump or Weakest beat; if there are too many, raise Least gap or Jump from; if the bulge hangs or is too short, change Bulge settle. The breathing still follows the bass level: if a bass-heavy track moves the whole eye too much, lower Breath gain. Low voices, cellos and low piano notes are what to listen for.
- An open question from M4.1, still unanswered by the user: whether to move the eye-centre constant from (946, 858) to the measured centre of the hole, (944.5, 859.5). It would shift the black centre's mask and the haze's rim by the same amount.

## Reference image

`images/eotu.png`, added by the user: its left half shows the shade wanted for the glow.
