# Artwork: the PNG's shape as a stencil, recoloured by the app

The app uses only the outline (alpha channel) of `images/eye-of-the-universe.png` as a stencil and applies the purple itself. This refines I12 ("the existing image is the eye, used as it is"): the shape is kept exactly, the original pixel colours are not. Rejected: using the PNG's pixels unchanged, and waiting for cleaner art.

Facts measured from the files:

- PNG is 1950 x 1698, 94.9% transparent, 3.9% fully opaque, 1.2% partially transparent (anti-aliased edges).
- 93.5% of opaque pixels are one purple (about #6644AA); 3.1% are dark grey speckle artefacts.
- The SVG is a 182-path auto-trace with many grey fills and the same flaws, so it is not a cleaner source.
- The eye's central hole is centred at about (946, 858) with a radius of about 69 px, while the image centre is (975, 849). The hole, not the image centre, is the true centre of the eye.
