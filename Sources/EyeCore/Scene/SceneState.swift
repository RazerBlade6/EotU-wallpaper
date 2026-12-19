/// Everything the renderer needs to draw one frame, in scene units.
///
/// Scene units (PLAN 4.10): the origin is the centre of the eye's hole, placed at the centre of the
/// display; 1.0 is half the display's shorter side; x points right and y up. Each display maps them
/// to its own pixels, so the eye is the same relative size on every display.
///
/// Only what the renderer draws so far is here. The other fields PLAN 4.10 lists (the phases) are
/// added as the renderer comes to use them.
public struct SceneState: Sendable, Equatable {
    /// The eye's size: the distance from its centre to its furthest tip, in scene units.
    public var eyeScale: Float
    /// The eye's colour in Display P3, gamma-encoded with the sRGB transfer function: red, green and
    /// blue from 0 to 1, the values a colour picker shows. The renderer decodes them to linear light,
    /// blends there and encodes once at the end, into a drawable tagged Display P3.
    public var colour: SIMD3<Float>
    /// The glow's colour, in Display P3 and gamma-encoded like `colour`. The glow has a colour of its
    /// own, so that the eye and the light around it can be told apart.
    public var glowColour: SIMD3<Float>
    /// The halo's brightness right at the eye's edge, as a multiple of the glow colour in linear
    /// light. The halo is the tight part of the glow that hugs the whole outline, spokes included.
    /// 0 is no halo.
    public var haloStrength: Float
    /// The distance, in scene units, over which the halo falls to 1/e moving away from the eye's
    /// edge. Being in scene units, the glow keeps its size relative to the display, like the eye.
    public var haloRadius: Float
    /// The haze's strength, as a multiple of the glow colour in linear light: the brightness it has at
    /// the eye's edge when there is no onset. With an onset it starts from nothing at the edge and
    /// peaks a little way out, below this. The haze is the wide part of the glow, gathered around
    /// the core. 0 is no haze.
    public var hazeStrength: Float
    /// The distance, in scene units, over which the haze falls to 1/e moving away from the eye's edge.
    public var hazeRadius: Float
    /// The distance, in scene units, over which the haze builds up moving away from the eye's edge,
    /// reaching 1 - 1/e of its strength. The gaps in the eye's pattern are narrow, so the haze stays
    /// low in them and the pattern keeps its contrast, while the open space around the eye fills. 0 is
    /// no onset: the haze is at full strength right at the edge.
    public var hazeOnset: Float
    /// The distance, in scene units, over which the haze also falls to 1/e moving outward beyond the
    /// rim of the eye's core, so the spokes' far ends are left with the halo alone.
    public var hazeReach: Float
    /// The wobble's strength: the largest distance, in scene units, by which it moves any point of the
    /// eye. The wobble is three layers of flowing waves that shear the eye sideways to their travel,
    /// so it sways like liquid without being squeezed. 0 is no wobble.
    public var wobbleStrength: Float
    /// The phases of the wobble's three layers, in radians. Each is a value of its own, so that each
    /// layer can be advanced at its own rate and wrapped at 2 pi without a jump.
    public var wobblePhases: SIMD3<Float>
    /// The radii of up to four shockwave rings, in scene units. A ring pushes the picture near its
    /// radius outward, away from the eye's centre.
    public var ringRadii: SIMD4<Float>
    /// How far each ring pushes the picture at its crest, in scene units. A slot with a strength of 0
    /// holds no ring.
    public var ringStrengths: SIMD4<Float>
    /// The rings' width, shared by all four, in scene units: a ring's push falls to 1/e this far
    /// either side of its radius.
    public var ringWidth: Float
    /// How much the bulge magnifies the picture at the eye's centre, beyond 1: the centre is drawn
    /// 1 + bulge times larger, and the magnification falls back to 1 with distance. 0 is no bulge.
    public var bulge: Float
    /// The distance from the eye's centre, in scene units, at which the bulge's extra magnification
    /// has fallen to 1/e.
    public var bulgeRadius: Float
    /// The rays' brightness, as a multiple of the glow colour in linear light, where the light they
    /// carry is 1. The rays are shafts of light that leave the eye along lines from its centre, made
    /// from the eye's own light. 0 is no rays.
    public var rayStrength: Float
    /// How far the rays carry light outward, in scene units: light reaches no further than this from
    /// where it leaves, fading on the way. 0 is no rays.
    public var rayLength: Float
    /// The distance, in scene units, over which the rays build up moving away from the eye's edge,
    /// reaching 1 - 1/e of their brightness, as the haze's onset does, so that the narrow gaps of the
    /// eye's pattern and its outline stay dark. 0 is no onset.
    public var rayOnset: Float
    /// The shimmer's depth, from 0 to 1: how far the rays' brightness varies with the angle about the
    /// eye's centre, as a share of itself. Light is moved between rays rather than switched on and
    /// off. 0 is no shimmer.
    public var rayShimmer: Float
    /// The shimmer's phase, in radians. Advancing it drifts the pattern round the eye's centre.
    public var rayShimmerPhase: Float
    /// The sparks to draw, as `ParticleSystem.sparks()` gives them. The renderer draws no more than
    /// `ParticleSystem.hardCap` and ignores the rest.
    public var sparks: [Spark]
    /// The sparks' brightness, as a multiple of the glow colour in linear light, for a spark of
    /// brightness 1. The sparks are light in the glow's colour, like the glow and the rays. 0 is no
    /// sparks.
    public var sparkStrength: Float
    /// The embers to draw, as `EmberSystem.sparks()` gives them: round dots, each with its head and
    /// tail in one place. The renderer draws no more than `EmberSystem.hardCap` and ignores the rest.
    public var embers: [Spark]
    /// The embers' brightness, as a multiple of `emberColour` in linear light, for an ember of
    /// brightness 1. 0 is no embers.
    public var emberStrength: Float
    /// The embers' colour, in Display P3 and gamma-encoded like `colour`. The embers are light in a
    /// colour of their own, the eye's a shade darker, rather than in the glow's.
    public var emberColour: SIMD3<Float>
    /// The colour bands to draw, as `Director` makes them: soft rings of another colour travelling
    /// outward through the eye. The renderer draws no more than four and ignores the rest, and it
    /// applies them in this order, each over those before it.
    public var colourBands: [ColourBand]
    /// The colour bands' width, shared by all of them, in eye radii: a band's share of the eye's colour
    /// falls to 1/e this far either side of its radius.
    public var colourBandWidth: Float
    /// The beams to draw, as `BeamSystem.segments(routes:)` gives them: each beam cut into segments
    /// along its route through the eye's maze, in eye units rather than scene units, so that they are
    /// drawn over the artwork and bend with it. The renderer draws no more than
    /// `BeamSystem.hardCap` times `BeamSystem.segmentLimit` and ignores the rest.
    public var beams: [Spark]
    /// The beams' brightness, as a multiple of `beamColour` in linear light, for a segment of
    /// brightness 1. 0 is no beams.
    public var beamStrength: Float
    /// The beams' colour, in Display P3 and gamma-encoded like `colour`. The beams are light in a
    /// colour of their own, the eye's, rather than in the glow's.
    public var beamColour: SIMD3<Float>

    /// The glow's colour at rest: the reference shade, sRGB #9C92FF, converted to Display P3. It is
    /// lighter than the eye's own colour, so the eye stands out against its glow as a wallpaper.
    public static let restGlowColour = SIMD3<Float>(0.605, 0.574, 0.972)

    /// Without a halo or haze strength there is no glow, without a wobble, ring strength or bulge no
    /// warp, without a ray strength no rays, without a shimmer depth no shimmer, and without sparks or
    /// a spark strength no sparks, and without embers or an ember strength no embers, and without
    /// colour bands the eye is in its one colour, and without beams or a beam strength no beams, so
    /// callers that give only a scale and a colour draw the bare, undistorted eye.
    public init(
        eyeScale: Float,
        colour: SIMD3<Float>,
        glowColour: SIMD3<Float> = SceneState.restGlowColour,
        haloStrength: Float = 0,
        haloRadius: Float = 0.018,
        hazeStrength: Float = 0,
        hazeRadius: Float = 0.10,
        hazeOnset: Float = 0,
        hazeReach: Float = 0.15,
        wobbleStrength: Float = 0,
        wobblePhases: SIMD3<Float> = .zero,
        ringRadii: SIMD4<Float> = .zero,
        ringStrengths: SIMD4<Float> = .zero,
        ringWidth: Float = 0.07,
        bulge: Float = 0,
        bulgeRadius: Float = 0.3,
        rayStrength: Float = 0,
        rayLength: Float = 0.3,
        rayOnset: Float = 0,
        rayShimmer: Float = 0,
        rayShimmerPhase: Float = 0,
        sparks: [Spark] = [],
        sparkStrength: Float = 0,
        embers: [Spark] = [],
        emberStrength: Float = 0,
        emberColour: SIMD3<Float> = .zero,
        colourBands: [ColourBand] = [],
        colourBandWidth: Float = 0.08,
        beams: [Spark] = [],
        beamStrength: Float = 0,
        beamColour: SIMD3<Float> = .zero
    ) {
        self.eyeScale = eyeScale
        self.colour = colour
        self.glowColour = glowColour
        self.haloStrength = haloStrength
        self.haloRadius = haloRadius
        self.hazeStrength = hazeStrength
        self.hazeRadius = hazeRadius
        self.hazeOnset = hazeOnset
        self.hazeReach = hazeReach
        self.wobbleStrength = wobbleStrength
        self.wobblePhases = wobblePhases
        self.ringRadii = ringRadii
        self.ringStrengths = ringStrengths
        self.ringWidth = ringWidth
        self.bulge = bulge
        self.bulgeRadius = bulgeRadius
        self.rayStrength = rayStrength
        self.rayLength = rayLength
        self.rayOnset = rayOnset
        self.rayShimmer = rayShimmer
        self.rayShimmerPhase = rayShimmerPhase
        self.sparks = sparks
        self.sparkStrength = sparkStrength
        self.embers = embers
        self.emberStrength = emberStrength
        self.emberColour = emberColour
        self.colourBands = colourBands
        self.colourBandWidth = colourBandWidth
        self.beams = beams
        self.beamStrength = beamStrength
        self.beamColour = beamColour
    }

    /// The eye at rest, with the static soft glow of the rest pose, its rays at their minimum and
    /// without a shimmer, and no wobble, rings or bulge: the rest pose is undistorted. It has no sparks
    /// or embers either, since the rest pose has no particles; its spark and ember strengths are the
    /// ones they are drawn at when there are some. It has no colour bands, and their width is the one
    /// they are drawn at when there are some. It has no beams either; their strength and colour are
    /// the ones they are drawn at when there are some.
    /// The colour is the artwork's #6644AA taken as Display P3 components, which is more vivid than
    /// the sRGB original; it is deliberately darker than the glow, so that the eye stands out as a
    /// wallpaper. The scale, the colours, the glow's strengths and lengths, the rays' strength, length
    /// and onset, the sparks' strength, the colour bands' width and the beams' strength are tuning
    /// values: this is the rest
    /// pose of `Tuning.defaults`, whose values are baked in there and tuned by the user at M7.3.
    public static let rest = Tuning.defaults.restScene
}
