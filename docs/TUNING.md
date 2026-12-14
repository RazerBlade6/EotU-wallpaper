# Tuning

This file tracks the changes to the look that the user asks for: what was asked, when, whether it was done at once or left for the tuning steps, what was done, and what is still open. An entry is added whenever the user asks for a change to the look. "Now" means it was built at once, because it changes what is drawn and is cheaper to change before the steps that build on it. "Later" means it is a matter of values and waits for the tuning steps: M5.1 (`Tuning`: every tunable parameter with its range and baked default), M5.5 (the tuning panel with sliders) and M7.3 (look tuning by the user in the panel, sign-off, and the tuned values baked in as defaults). The design itself stays in `docs/PLAN.md` and the measurements in `docs/CHECKS.md`.

## Current rest values

| Value | Rest value | Meaning | Set in |
|---|---|---|---|
| Eye scale | 0.9 | Distance from the eye's centre to its furthest tip, in scene units | `SceneState.rest` |
| Eye colour | (0.4, 4/15, 2/3), Display P3 | The eye's own violet, deliberately a little darker so that it stands out as a wallpaper | `SceneState.rest` |
| Glow colour | (0.605, 0.574, 0.972), Display P3 | The glow's shade; sRGB #9C92FF, read from the left half of `images/eotu.png` | `SceneState.rest` |
| Halo strength | 0.035 | Brightness of the thin halo at the eye's edge, as a multiple of the glow colour in linear light | `SceneState.rest` |
| Halo radius | 0.018 scene units | Distance over which the halo falls to 1/e | `SceneState.rest` |
| Haze strength | 0.17 | Strength of the wide haze, as a multiple of the glow colour in linear light: the brightness it would have at the eye's edge without the onset. With the onset its peak is about half of this, a little way out from the edge | `SceneState.rest` |
| Haze radius | 0.10 scene units | Distance from the eye's edge over which the haze falls to 1/e | `SceneState.rest` |
| Haze onset | 0.03 scene units | Distance from the eye's edge over which the haze builds up, so the narrow gaps in the pattern stay dark | `SceneState.rest` |
| Haze reach | 0.15 scene units | Distance beyond the rim radius over which the haze falls to 1/e | `SceneState.rest` |
| Rim radius | 270 source pixels | Approximate radius of the eye's core, where the dense pattern ends and the spokes run on alone; a look constant, not a measured edge | `EyeArt` |
| Hole radius | 69 source pixels | Radius of the eye's hole | `EyeArt` |
| Ray strength | 0.15 | Brightness of the rays, as a multiple of the glow colour in linear light, where the light they carry is 1; the rays' minimum | `SceneState.rest` |
| Ray length | 0.3 scene units | How far the rays carry light outward, fading linearly on the way | `SceneState.rest` |
| Ray onset | 0.03 scene units | Distance from the eye's edge over which the rays build up, so the gaps of the pattern and the outline stay dark | `SceneState.rest` |
| Spark strength | 1.5 | Brightness of a spark of brightness 1, as a multiple of the glow colour in linear light | `SceneState.rest` |
| Mask inner and outer | 1.0 and 1.25 hole radii | Nothing within the inner radius, the hole's own, is lit; the glow returns smoothly by the outer one | `glowMaskInner` and `glowMaskOuter`, shader constants in `Eye.metal` |
| Core light radius | 0.75 rim radii | Radius of the light pass's soft core light, which the rays are made from | `lightCoreShare`, shader constant in `Light.metal` |
| Emission | 0.5 | The eye's own light where it covers a point, as a share of a ray's full brightness | `lightEmission`, shader constant in `Light.metal` |

The particles' values, in `ParticleSettings` (M4.7), are not in `SceneState.rest`, because the rest pose has no particles:

| Value | Default | Meaning | Set in |
|---|---|---|---|
| Birth radius | 0.085 scene units | Radius of the ring the sparks are born on, just outside the hole at its rest size | `ParticleSettings` |
| Angular jitter | 0.2 rad | How far a spark's direction may differ from straight outward | `ParticleSettings` |
| Speed range | 0.6 to 1.4 | Each spark's share of the flow speed | `ParticleSettings` |
| Size range | 0.0015 to 0.0035 scene units | A spark's size: the distance from its centre line at which its light falls to 1/e | `ParticleSettings` |
| Brightness range | 0.35 to 1 | A spark's brightness | `ParticleSettings` |
| Fade-in distance | 0.05 scene units | Distance of travel over which a spark fades in | `ParticleSettings` |
| Reach | 2.1 scene units | Distance from the centre at which a spark dies, beyond the furthest corner of a 16:9 display | `ParticleSettings` |
| Fade-out start | 0.75 of the reach | Distance from which a spark fades out, reaching 0 at the reach | `ParticleSettings` |
| Streak time | 0.03 s | A spark is drawn as a streak as long as it travels in this time | `ParticleSettings` |
| Smallest drawn size | 0.8 pixels | A spark's size, the distance from its centre line at which its light falls to 1/e, is drawn no smaller than this, and the spark is dimmer by the same factor when widened | `sparkSmallestSigma`, shader constant in `Sparks.metal` |

The `SceneState` values become tuning values at M5.1. Whether the rim radius, the mask factors and the light pass's two constants become tunable is not decided.

## Changes

All were asked on 2026-12-14, after M4.4, and all were done at once: T1 to T3 in commit 8347909, T4 and T5 in commit 0b50416 after the user had looked at T1 to T3 on screen. Status: T2 and T3 accepted by the user ("The Glow around the spokes, and the colour of the glow, now look fine"); T1 superseded by T4; T4 and T5 looked at on screen and accepted for now ("This looks good for now, subject to nothing changing my opinion once all the effects are in", 2026-12-14), to be looked at again once all the effects are in.

| | Asked | Request | When | What was done |
|---|---|---|---|---|
| T1 | 2026-12-14 | "The glow should be removed from the centre. It should be fully black" | Now | A mask on the glow: nothing within 1.2 hole radii of the centre is lit, and the glow returns smoothly by 1.6. Every pixel within 0.8 hole radii measured exactly black. |
| T2 | 2026-12-14 | "The halo is fine, the haze is currently far too large near the ends of the spokes. Make the falloff a little stronger. The haze also needs to be stronger near the outer rim." | Now | The haze has a second falloff with distance beyond the rim radius, so it gathers around the core and the spoke ends keep only the halo. Its falloff from the edge went from 0.12 to 0.10 scene units and its strength near the core went up. The halo's radius is unchanged. |
| T3 | 2026-12-14 | "Change the glow colour to a different shade. I added a new image to the `images` directory, the pixel colour for the left side of that is the shade I want for the glow. NOTE: don't change the colour of the Eye itself, I deliberately made it slightly darker to ensure it popped more as a wallpaper." | Now | The glow has its own colour, `glowColour`, separate from the eye's `colour`, which is unchanged. The shade is sRGB #9C92FF, converted to Display P3. The halo's strength was restated against the new, brighter colour so that its brightness along the spokes is about the same. |
| T4 | 2026-12-14 | "when I said "the centre" has to have no glow, I meant only the black hole at the centre, not any portion of the pattern." | Now | The mask is now the hole's own size: black up to the hole's radius (1.0, was 1.2) and the glow back by 1.25 hole radii (was 1.6). The outer factor takes in the corners where the hole's outline bulges beyond its circle; measured from the centre constant, the hole's edge lies at 68 to 86 source pixels apart from the channels that open into it. |
| T5 | 2026-12-14 | "the glow colour causes the Eye itself to appear washed out now" and "Would it be possible to draw the glow first, and then draw the Eye on top of it to stop the colour from getting washed out" | Now | The eye was already drawn over the glow, and its own pixels were exactly its colour. What washed it out was the haze filling the gaps in the pattern: with the lighter glow colour the gaps were about 41% as bright as the eye in blue and 88% in green. The haze now builds up over an onset moving away from the edge (`hazeOnset`, 0.03 scene units), so it stays low in the narrow gaps and fills only the open space around the eye. Its strength went from 0.14 to 0.17 to keep the haze around the core about as bright as it was. The halo is unchanged. |

Why all were Now: each changes what the shader computes (a mask, a second falloff term, a second colour, an onset), which is cheaper to change before the warp (M4.5) and the rays (M4.6) are built on it.

## Later

- The numbers for the halo, the haze and the glow colour are to be tuned by the user at M7.3, once the rays, the particles and the reaction to music exist. Rays and particles will add light around the eye and the music will drive the glow above its rest level, so values tuned now would be redone. The values above were chosen from three prototype renders on the real stencil.
- The rays' values (strength, length and onset) are to be tuned by the user at M7.3 with the rest. The rest pose has them at their minimum; the values `--demo` pulses them to are placeholders.
- The user looked at the warp in motion (M4.5) on 2026-12-14 and accepted it provisionally: "once again, accepted provisionally".
- The particles' values (the table above, and the spark strength) are to be tuned by the user at M7.3 with the rest. The rates `--demo` uses (80 sparks a second, a burst of 80 with each launch, a flow speed of `0.4 + 0.4 * exp(-a / 0.4)` scene units a second) are placeholders.
- The sparks are drawn under the eye, like the glow and the rays, and never in the hole. It is a one-line choice in the composite, to be looked at again when the user has seen them.
- The warp's strengths (wobble, rings and bulge) are set by the Director from M5 and tuned by the user at M7.3; the rest pose has no warp, so they are not in the table above. The values `--demo` uses are placeholders.
- T4 and T5 are to be looked at again once all the effects are in.
- An open question from M4.1, still unanswered by the user: whether to move the eye-centre constant from (946, 858) to the measured centre of the hole, (944.5, 859.5). It would shift the black centre's mask and the haze's rim by the same amount.

## Reference image

`images/eotu.png`, added by the user: its left half shows the shade wanted for the glow.
