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
| Haze strength | 0.14 | Brightness of the wide haze at the eye's edge within the rim radius, as a multiple of the glow colour in linear light | `SceneState.rest` |
| Haze radius | 0.10 scene units | Distance from the eye's edge over which the haze falls to 1/e | `SceneState.rest` |
| Haze reach | 0.15 scene units | Distance beyond the rim radius over which the haze falls to 1/e | `SceneState.rest` |
| Rim radius | 270 source pixels | Approximate radius of the eye's core, where the dense pattern ends and the spokes run on alone; a look constant, not a measured edge | `EyeArt` |
| Hole radius | 69 source pixels | Radius of the eye's hole | `EyeArt` |
| Mask inner and outer | 1.2 and 1.6 hole radii | Nothing within the inner radius is lit; the glow returns smoothly by the outer one | `glowMaskInner` and `glowMaskOuter`, shader constants in `Scene.metal` |

The `SceneState` values become tuning values at M5.1. Whether the rim radius and the mask factors become tunable is not decided.

## Changes

All three were asked on 2026-12-14, after M4.4, and all three were done at once, in commit 8347909. Status of each: built and tested; waiting for the user to look at it on screen.

| | Asked | Request | When | What was done |
|---|---|---|---|---|
| T1 | 2026-12-14 | "The glow should be removed from the centre. It should be fully black" | Now | A mask on the glow: nothing within 1.2 hole radii of the centre is lit, and the glow returns smoothly by 1.6. Every pixel within 0.8 hole radii measured exactly black. |
| T2 | 2026-12-14 | "The halo is fine, the haze is currently far too large near the ends of the spokes. Make the falloff a little stronger. The haze also needs to be stronger near the outer rim." | Now | The haze has a second falloff with distance beyond the rim radius, so it gathers around the core and the spoke ends keep only the halo. Its falloff from the edge went from 0.12 to 0.10 scene units and its strength near the core went up. The halo's radius is unchanged. |
| T3 | 2026-12-14 | "Change the glow colour to a different shade. I added a new image to the `images` directory, the pixel colour for the left side of that is the shade I want for the glow. NOTE: don't change the colour of the Eye itself, I deliberately made it slightly darker to ensure it popped more as a wallpaper." | Now | The glow has its own colour, `glowColour`, separate from the eye's `colour`, which is unchanged. The shade is sRGB #9C92FF, converted to Display P3. The halo's strength was restated against the new, brighter colour so that its brightness along the spokes is about the same. |

Why all three were Now: each changes what the shader computes (a mask, a second falloff term, a second colour), which is cheaper to change before the warp (M4.5) and the rays (M4.6) are built on it.

## Later

- The numbers for the halo, the haze and the glow colour are to be tuned by the user at M7.3, once the rays, the particles and the reaction to music exist. Rays and particles will add light around the eye and the music will drive the glow above its rest level, so values tuned now would be redone. The values above were chosen from three prototype renders on the real stencil.
- An open question from M4.1, still unanswered by the user: whether to move the eye-centre constant from (946, 858) to the measured centre of the hole, (944.5, 859.5). It would shift the black centre's mask and the haze's rim by the same amount.

## Reference image

`images/eotu.png`, added by the user: its left half shows the shade wanted for the glow.
