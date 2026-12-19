import EyeCore
import Foundation
import Metal
import Synchronization

/// The scene's uniforms, as every pass reads them. The layout must match `SceneUniforms` in
/// `Scene.metal`: `resolution` at offset 0, `artCentre` at 8, `artSize` at 16 (`SIMD2<Float>`, like
/// `float2`, is 8-byte aligned), `pixelsPerUnit` at 24, `unitsPerSourcePixel` at 28, `edgeSamples`
/// at 32, `ditherStep` at 36, `haloStrength` at 40, `haloRadius` at 44, `hazeStrength` at 48,
/// `hazeRadius` at 52, `hazeReach` at 56, `rimRadius` at 60, `holeRadius` at 64, `hazeOnset` at 68,
/// `wobbleStrength` at 72, `bulge` at 76, then `colour` at 80, `glowColour` at 96, `wobblePhases` at
/// 112, `ringRadii` at 128 and `ringStrengths` at 144 (`SIMD4<Float>`, like `float4`, is 16-byte
/// aligned), then `ringWidth` at 160, `bulgeRadius` at 164, `rayStrength` at 168, `rayLength` at 172,
/// `rayOnset` at 176, `sparkStrength` at 180, `rayShimmer` at 184 and `rayShimmerPhase` at 188, then
/// `emberColour` at 192, `emberStrength` at 208, `colourBandWidth` at 212, `beamStrength` at 216 and
/// the unused value `padding0` at 220, then `colourBand0` to `colourBand3` at 224, 240, 256 and 272,
/// `colourBandRadii` at 288 and `beamColour` at 304, 320 bytes in all, a multiple of the alignment, so
/// neither Swift nor Metal pads the struct.
public struct SceneUniforms: Equatable, Sendable {
    /// The drawable's size in pixels.
    public var resolution: SIMD2<Float>
    /// The eye's centre in source pixels.
    public var artCentre: SIMD2<Float>
    /// The distance field's size in source pixels.
    public var artSize: SIMD2<Float>
    /// Drawable pixels per scene unit.
    public var pixelsPerUnit: Float
    /// Scene units per source pixel.
    public var unitsPerSourcePixel: Float
    /// How many taps across and down the edge's coverage is supersampled with, from
    /// `edgeSamples(pixelsPerSourcePixel:)`.
    public var edgeSamples: UInt32
    /// One code value of the target, from `Renderer.ditherStep(for:)`: the size of the dither added
    /// to the encoded colour. 0 is no dither.
    public var ditherStep: Float
    /// The halo's brightness at the eye's edge, as a multiple of the glow colour; never negative.
    public var haloStrength: Float
    /// The distance over which the halo falls to 1/e, in source pixels.
    public var haloRadius: Float
    /// The haze's brightness at the edge of the eye's core, as a multiple of the glow colour; never
    /// negative.
    public var hazeStrength: Float
    /// The distance over which the haze falls to 1/e moving away from the eye's edge, in source pixels.
    public var hazeRadius: Float
    /// The distance over which the haze falls to 1/e moving outward beyond `rimRadius`, in source
    /// pixels.
    public var hazeReach: Float
    /// The radius of the eye's core, in source pixels, beyond which the haze's reach applies.
    public var rimRadius: Float
    /// The radius of the eye's hole, in source pixels, within which the glow is masked off; 0 is no
    /// mask.
    public var holeRadius: Float
    /// The distance over which the haze builds up moving away from the eye's edge, in source pixels;
    /// 0 is no onset.
    public var hazeOnset: Float
    /// The wobble's largest displacement, in scene units, the unit the warp works in; never
    /// negative, and 0 is no wobble.
    public var wobbleStrength: Float
    /// How much the bulge magnifies the picture at the eye's centre, beyond 1: from 0, none, to 1,
    /// twice the size.
    public var bulge: Float
    /// The eye's colour in linear light, red, green and blue; the fourth value is unused.
    public var colour: SIMD4<Float>
    /// The glow's colour in linear light, red, green and blue; the fourth value is unused.
    public var glowColour: SIMD4<Float>
    /// The phases of the wobble's three layers, in radians, in the first three values; the fourth is
    /// unused and 0.
    public var wobblePhases: SIMD4<Float>
    /// The radii of the four rings, in scene units.
    public var ringRadii: SIMD4<Float>
    /// How far each ring pushes the picture at its crest, in scene units; between 0 and half the
    /// width, and 0 is no ring.
    public var ringStrengths: SIMD4<Float>
    /// The rings' width, in scene units; never below 1e-6.
    public var ringWidth: Float
    /// The distance from the centre, in scene units, at which the bulge's extra magnification has
    /// fallen to 1/e; never below 1e-6.
    public var bulgeRadius: Float
    /// The rays' brightness, as a multiple of the glow colour, for light of 1; never negative, and 0
    /// is no rays.
    public var rayStrength: Float
    /// How far the rays carry light, in scene units, the unit the ray pass steps in; never negative,
    /// and 0 is no rays.
    public var rayLength: Float
    /// The distance over which the rays build up moving away from the eye's edge, in source pixels;
    /// 0 is no onset.
    public var rayOnset: Float
    /// The sparks' brightness, as a multiple of the glow colour, for a spark of brightness 1; never
    /// negative, and 0 is no sparks, as it is whenever the scene has none.
    public var sparkStrength: Float
    /// The depth of the rays' shimmer: how far their brightness varies with the angle about the eye's
    /// centre, as a share of itself; between 0 and 1, and 0 is no shimmer.
    public var rayShimmer: Float
    /// The shimmer's phase, in radians.
    public var rayShimmerPhase: Float
    /// The embers' colour in linear light, red, green and blue; the fourth value is unused.
    public var emberColour: SIMD4<Float>
    /// The embers' brightness, as a multiple of their colour, for an ember of brightness 1; never
    /// negative, and 0 is no embers, as it is whenever the scene has none.
    public var emberStrength: Float
    /// The colour bands' width, in source pixels, the unit the eye's radius is measured in: a band's
    /// share of the eye's colour falls to 1/e this far either side of its radius; never below 1e-6
    /// eye radii.
    public var colourBandWidth: Float
    /// The beams' brightness, as a multiple of their colour, for a segment of brightness 1; never
    /// negative, and 0 is no beams, as it is whenever the scene has none.
    public var beamStrength: Float
    /// Unused, and 0: it keeps the colour bands' colours on a 16-byte boundary.
    public var padding0: Float = 0
    /// The four colour bands, in the order they are applied: red, green and blue in linear light, and
    /// in the fourth value how fully the band's colour replaces the eye's at its radius, between 0 and
    /// 1, with 0 no band.
    public var colourBand0: SIMD4<Float>
    public var colourBand1: SIMD4<Float>
    public var colourBand2: SIMD4<Float>
    public var colourBand3: SIMD4<Float>
    /// The four colour bands' distances from the eye's centre, in source pixels, in the order of
    /// `colourBand0` to `colourBand3`.
    public var colourBandRadii: SIMD4<Float>
    /// The beams' colour in linear light, red, green and blue; the fourth value is unused.
    public var beamColour: SIMD4<Float>

    public init(
        resolution: SIMD2<Float>,
        artCentre: SIMD2<Float>,
        artSize: SIMD2<Float>,
        pixelsPerUnit: Float,
        unitsPerSourcePixel: Float,
        edgeSamples: UInt32,
        ditherStep: Float,
        haloStrength: Float,
        haloRadius: Float,
        hazeStrength: Float,
        hazeRadius: Float,
        hazeReach: Float,
        rimRadius: Float,
        holeRadius: Float,
        hazeOnset: Float,
        wobbleStrength: Float,
        bulge: Float,
        colour: SIMD4<Float>,
        glowColour: SIMD4<Float>,
        wobblePhases: SIMD4<Float>,
        ringRadii: SIMD4<Float>,
        ringStrengths: SIMD4<Float>,
        ringWidth: Float,
        bulgeRadius: Float,
        rayStrength: Float,
        rayLength: Float,
        rayOnset: Float,
        sparkStrength: Float = 0,
        rayShimmer: Float = 0,
        rayShimmerPhase: Float = 0,
        emberColour: SIMD4<Float> = SIMD4(0, 0, 0, 1),
        emberStrength: Float = 0,
        colourBands: [SIMD4<Float>] = [],
        colourBandRadii: SIMD4<Float> = .zero,
        colourBandWidth: Float,
        beamColour: SIMD4<Float> = SIMD4(0, 0, 0, 1),
        beamStrength: Float = 0
    ) {
        self.resolution = resolution
        self.artCentre = artCentre
        self.artSize = artSize
        self.pixelsPerUnit = pixelsPerUnit
        self.unitsPerSourcePixel = unitsPerSourcePixel
        self.edgeSamples = edgeSamples
        self.ditherStep = ditherStep
        self.haloStrength = haloStrength
        self.haloRadius = haloRadius
        self.hazeStrength = hazeStrength
        self.hazeRadius = hazeRadius
        self.hazeReach = hazeReach
        self.rimRadius = rimRadius
        self.holeRadius = holeRadius
        self.hazeOnset = hazeOnset
        self.wobbleStrength = wobbleStrength
        self.bulge = bulge
        self.colour = colour
        self.glowColour = glowColour
        self.wobblePhases = wobblePhases
        self.ringRadii = ringRadii
        self.ringStrengths = ringStrengths
        self.ringWidth = ringWidth
        self.bulgeRadius = bulgeRadius
        self.rayStrength = rayStrength
        self.rayLength = rayLength
        self.rayOnset = rayOnset
        self.sparkStrength = sparkStrength
        self.rayShimmer = rayShimmer
        self.rayShimmerPhase = rayShimmerPhase
        self.emberColour = emberColour
        self.emberStrength = emberStrength
        // Up to four bands, the rest ignored and the slots beyond those given left without a band.
        func band(_ index: Int) -> SIMD4<Float> { index < colourBands.count ? colourBands[index] : .zero }
        colourBand0 = band(0)
        colourBand1 = band(1)
        colourBand2 = band(2)
        colourBand3 = band(3)
        self.colourBandRadii = colourBandRadii
        self.colourBandWidth = colourBandWidth
        self.beamColour = beamColour
        self.beamStrength = beamStrength
    }

    /// The uniforms for drawing `scene` from a field laid out as `geometry`, on a target of `width` x
    /// `height` pixels, dithered by `ditherStep`.
    ///
    /// One scene unit is half the target's shorter side, and the eye's radius in source pixels is
    /// `scene.eyeScale` scene units, so every display shows the eye at the same relative size. The
    /// scene's colours are gamma-encoded; the uniforms carry them in linear light, where the composite
    /// pass blends. The glow's lengths are carried in source pixels, the unit the distance field is
    /// read in; a length of zero or less is taken as a tiny one, so the shader never divides by zero.
    /// The haze's onset is the exception: 0 means none, and the shader checks for it. The hole's and
    /// the core's radii are the geometry's, already in source pixels. The warp works in scene units,
    /// so the wobble's strength is carried as it is, no less than 0, and its phases unchanged; so are
    /// the rings' radii. The rings' width is no less than 1e-6, so the shader never divides by zero,
    /// and each ring's strength is held between 0 and half the width: a ring's push is steepest
    /// 0.71 widths from its radius, with a slope of 0.86 times its strength over the width, so at
    /// most 0.43 there: the radius read at keeps growing with the radius drawn at, so a ring's push
    /// never folds the picture over itself. The bulge is held between 0 and 1 and its radius is no
    /// less than 1e-6: with the bulge at most 1 the radius read at grows at least half as fast as the
    /// radius drawn at, which is more than a ring's steepest pull of 0.43, so a bulge and a ring
    /// together still do not fold the picture. The rays' strength and length are no less than 0, and
    /// the length stays in scene units, which the ray pass steps in on the screen; either at 0 means
    /// no rays. Their onset is carried in source pixels, like the haze's, with 0 meaning none. The
    /// shimmer's depth is held between 0 and 1, so the rays' brightness is never scaled below 0, and
    /// its phase is carried unchanged. The sparks' strength is no less than 0, and 0 when the scene
    /// has no sparks, so that a strength alone never asks for a spark pass with nothing to draw. The
    /// embers' strength is the same: no less than 0, and 0 when the scene has no embers. Their colour
    /// is carried in linear light, like the others. The first four colour bands are carried and the
    /// rest ignored: each band's colour in linear light, with its strength held between 0 and 1 beside
    /// it, and its radius in source pixels, the eye radii it is given in times the geometry's radius,
    /// as the shader measures the distance from the eye's centre. The bands' width is carried in source
    /// pixels likewise, from no less than 1e-6 eye radii, so the shader never divides by zero. The
    /// beams' strength is no less than 0, and 0 when the scene has no beams, as the embers' is, and
    /// their colour is carried in linear light.
    public init(scene: SceneState, geometry: ArtGeometry, width: Int, height: Int, ditherStep: Float = 0) {
        let pixelsPerUnit = 0.5 * Float(min(width, height))
        let unitsPerSourcePixel = scene.eyeScale / geometry.radius
        func sourcePixels(_ length: Float) -> Float { max(length, 1e-6) / unitsPerSourcePixel }
        let ringWidth = max(scene.ringWidth, 1e-6)
        func linear(_ colour: SIMD3<Float>) -> SIMD4<Float> {
            SIMD4(Self.decode(colour.x), Self.decode(colour.y), Self.decode(colour.z), 1)
        }
        let bands = scene.colourBands.prefix(4)
        var bandRadii = SIMD4<Float>.zero
        for (index, band) in bands.enumerated() {
            bandRadii[index] = band.radius * geometry.radius
        }
        self.init(
            resolution: SIMD2(Float(width), Float(height)),
            artCentre: geometry.centre,
            artSize: SIMD2(Float(geometry.width), Float(geometry.height)),
            pixelsPerUnit: pixelsPerUnit,
            unitsPerSourcePixel: unitsPerSourcePixel,
            edgeSamples: Self.edgeSamples(pixelsPerSourcePixel: pixelsPerUnit * unitsPerSourcePixel),
            ditherStep: ditherStep,
            haloStrength: max(scene.haloStrength, 0),
            haloRadius: sourcePixels(scene.haloRadius),
            hazeStrength: max(scene.hazeStrength, 0),
            hazeRadius: sourcePixels(scene.hazeRadius),
            hazeReach: sourcePixels(scene.hazeReach),
            rimRadius: geometry.rimRadius,
            holeRadius: geometry.holeRadius,
            hazeOnset: max(scene.hazeOnset, 0) / unitsPerSourcePixel,
            wobbleStrength: max(scene.wobbleStrength, 0),
            bulge: min(max(scene.bulge, 0), 1),
            colour: linear(scene.colour),
            glowColour: linear(scene.glowColour),
            wobblePhases: SIMD4(scene.wobblePhases, 0),
            ringRadii: scene.ringRadii,
            ringStrengths: scene.ringStrengths.clamped(
                lowerBound: .zero, upperBound: SIMD4(repeating: 0.5 * ringWidth)
            ),
            ringWidth: ringWidth,
            bulgeRadius: max(scene.bulgeRadius, 1e-6),
            rayStrength: max(scene.rayStrength, 0),
            rayLength: max(scene.rayLength, 0),
            rayOnset: max(scene.rayOnset, 0) / unitsPerSourcePixel,
            sparkStrength: scene.sparks.isEmpty ? 0 : max(scene.sparkStrength, 0),
            rayShimmer: min(max(scene.rayShimmer, 0), 1),
            rayShimmerPhase: scene.rayShimmerPhase,
            emberColour: linear(scene.emberColour),
            emberStrength: scene.embers.isEmpty ? 0 : max(scene.emberStrength, 0),
            colourBands: bands.map { band in
                var colour = linear(band.colour)
                colour.w = min(max(band.strength, 0), 1)
                return colour
            },
            colourBandRadii: bandRadii,
            colourBandWidth: max(scene.colourBandWidth, 1e-6) * geometry.radius,
            beamColour: linear(scene.beamColour),
            beamStrength: scene.beams.isEmpty ? 0 : max(scene.beamStrength, 0)
        )
    }

    /// How many taps across and down the edge's coverage takes in each pixel, when a source pixel
    /// is drawn `pixelsPerSourcePixel` drawable pixels wide.
    ///
    /// Drawn at the artwork's size or larger, one tap per pixel sees every part of the eye. Drawn
    /// smaller, one tap misses spikes thinner than a pixel, so the pixel is sampled on an N x N grid
    /// with N = ceil(1 / s), which puts the taps no further apart than a source pixel; four is the
    /// most, which the eye only needs when it is drawn under a third of its size.
    public static func edgeSamples(pixelsPerSourcePixel s: Float) -> UInt32 {
        // Not a positive number: there is no sensible size, so take the most careful grid.
        guard s > 0 else { return 4 }
        return UInt32(min(max((1 / s).rounded(.up), 1), 4))
    }

    /// A channel decoded from the sRGB transfer function to linear light, both from 0 to 1. Display
    /// P3 uses the same transfer function as sRGB.
    public static func decode(_ encoded: Float) -> Float {
        encoded <= 0.04045 ? encoded / 12.92 : pow((encoded + 0.055) / 1.055, 2.4)
    }

    /// A channel encoded from linear light with the sRGB transfer function, the inverse of `decode`,
    /// as `encode_colour` in `Scene.metal` does it.
    public static func encode(_ linear: Float) -> Float {
        linear <= 0.0031308 ? 12.92 * linear : 1.055 * pow(linear, 1 / 2.4) - 0.055
    }

    /// The soft shoulder on brightness, as `shoulder` in `Scene.metal` applies it to the largest of
    /// a colour's channels: the identity up to a knee of 0.8, then a curve that leaves it with the
    /// same slope and approaches 1 without passing it. The shader scales all three channels by the
    /// ratio this gives the largest, so a colour keeps its hue as it brightens.
    public static func shoulder(_ value: Float) -> Float {
        value <= 0.8 ? value : 0.8 + 0.2 * (1 - exp(-(value - 0.8) / 0.2))
    }
}

public enum RendererError: Error, CustomStringConvertible {
    case noCommandQueue
    case noSamplerState
    case missingFunction(String)
    case wrongDistanceFieldFormat(MTLPixelFormat)
    case wrongDistanceFieldSize(width: Int, height: Int, expectedWidth: Int, expectedHeight: Int)
    case noCommandBuffer
    case noRenderEncoder
    case noRayTexture(width: Int, height: Int)
    case noSparkTexture(width: Int, height: Int)
    case noSparkBuffer
    case noBeamTexture(width: Int, height: Int)
    case noBeamBuffer

    public var description: String {
        switch self {
        case .noCommandQueue:
            "could not create a Metal command queue"
        case .noSamplerState:
            "could not create a Metal sampler state"
        case .missingFunction(let name):
            "the shader library has no function named \(name)"
        case .wrongDistanceFieldFormat(let format):
            "the distance field texture has pixel format \(format.rawValue), not r16Float"
        case .wrongDistanceFieldSize(let width, let height, let expectedWidth, let expectedHeight):
            "the distance field texture is \(width) x \(height) pixels, not \(expectedWidth) x \(expectedHeight)"
        case .noCommandBuffer:
            "could not create a Metal command buffer"
        case .noRenderEncoder:
            "could not create a Metal render command encoder"
        case .noRayTexture(let width, let height):
            "could not create a \(width) x \(height) texture for the rays"
        case .noSparkTexture(let width, let height):
            "could not create a \(width) x \(height) texture for the sparks"
        case .noSparkBuffer:
            "could not create a Metal buffer for the sparks"
        case .noBeamTexture(let width, let height):
            "could not create a \(width) x \(height) texture for the beams"
        case .noBeamBuffer:
            "could not create a Metal buffer for the beams"
        }
    }
}

/// The buffers the sparks and the embers reach the GPU in, each able to hold `ParticleSystem.hardCap`
/// sparks followed by `EmberSystem.hardCap` embers, or, in a pool of their own, the buffers the beams'
/// segments reach it in, each able to hold `Renderer.beamSegmentLimit` of them.
///
/// A buffer is copied into on the CPU while the GPU may still be reading the frames before, so it
/// must not be one a frame in flight reads: each frame takes a free buffer, or makes one when none is
/// free, and gives it back when its command buffer has completed. Completed handlers run off the main
/// thread, so the free list is behind a lock.
private final class SparkBufferPool: Sendable {
    /// A buffer as the completed handler carries it across threads. Only one frame uses a buffer at a
    /// time, and the pool hands it on under its lock, so passing it between threads is safe.
    struct Buffer: @unchecked Sendable {
        let buffer: any MTLBuffer
    }

    private let free = Mutex<[Buffer]>([])

    /// A free buffer, if there is one, which is no longer free.
    func take() -> Buffer? {
        free.withLock { $0.popLast() }
    }

    /// Makes `buffer` free again, for a later frame.
    func giveBack(_ buffer: Buffer) {
        free.withLock { $0.append(buffer) }
    }
}

/// Draws the scene: a light pass and a ray pass at half resolution when the scene has rays, a spark
/// pass at full resolution when it has sparks or embers, a beam pass over the artwork at half its
/// resolution when it has beams, then a composite pass into the target, reading the eye's distance
/// field for the eye and its glow, the ray pass's texture for the rays, the spark pass's for the
/// sparks and the embers and the beam pass's for the beams.
///
/// One instance serves every display: composite pipelines are cached per pixel format, the other
/// passes' pipelines are built once, and the field and its sampler are shared. The field is made in
/// the background and arrives after the renderer; until it does, every frame is black.
@MainActor
public final class Renderer {
    public nonisolated static let vertexFunctionName = "fullscreen_vertex"
    public nonisolated static let fragmentFunctionName = "composite_fragment"
    public nonisolated static let lightFragmentFunctionName = "light_fragment"
    public nonisolated static let rayFragmentFunctionName = "rays_fragment"
    public nonisolated static let sparkVertexFunctionName = "spark_vertex"
    public nonisolated static let sparkFragmentFunctionName = "spark_fragment"
    public nonisolated static let beamVertexFunctionName = "beam_vertex"

    /// The format of the light pass's and the ray pass's textures: one channel, and enough precision
    /// that the light summed along a ray does not band.
    public nonisolated static let rayPixelFormat: MTLPixelFormat = .r16Float

    /// The format of the spark pass's texture: two channels, red for the sparks and green for the
    /// embers, each a float so that overlapping sparks sum beyond 1 without clipping, and blendable,
    /// which the additive sum needs.
    public nonisolated static let sparkPixelFormat: MTLPixelFormat = .rg16Float

    /// The format of the beam pass's texture: one channel, a float, and blendable, which taking the
    /// greater of two segments' light needs.
    public nonisolated static let beamPixelFormat: MTLPixelFormat = .r16Float

    /// The most beam segments drawn in a frame: `BeamSystem.segmentLimit` for each of
    /// `BeamSystem.hardCap` beams. Those beyond it are ignored.
    public nonisolated static let beamSegmentLimit = BeamSystem.hardCap * BeamSystem.segmentLimit

    /// How many target sizes the half-resolution and spark textures are kept for, together: one for
    /// each display, with room for the preview window being resized. Beyond it the least recently
    /// drawn size is dropped.
    public nonisolated static let rayTargetSizeLimit = 4

    /// The textures one target size has needed, each made on first need: the light pass's and the ray
    /// pass's, at half resolution, and the spark pass's, at full resolution.
    private struct TargetTextures {
        let width: Int
        let height: Int
        var light: (any MTLTexture)?
        var rays: (any MTLTexture)?
        var sparks: (any MTLTexture)?
    }

    public let device: any MTLDevice
    /// Where the eye sits in the distance field, and how big it is.
    public let geometry: ArtGeometry
    private let library: any MTLLibrary
    private let commandQueue: any MTLCommandQueue
    private let sampler: any MTLSamplerState
    private let lightPipeline: any MTLRenderPipelineState
    private let rayPipeline: any MTLRenderPipelineState
    private let sparkPipeline: any MTLRenderPipelineState
    private let emberPipeline: any MTLRenderPipelineState
    private let beamPipeline: any MTLRenderPipelineState
    private var pipelines: [MTLPixelFormat: any MTLRenderPipelineState] = [:]
    private var distanceField: (any MTLTexture)?
    /// The textures of each target size drawn with rays or sparks, the most recently drawn size last.
    private var targets: [TargetTextures] = []
    private let sparkBuffers = SparkBufferPool()
    /// The beam pass's texture, made on first need. It covers the artwork, whatever the target, so one
    /// serves every target: each frame's beam pass and composite pass are encoded together, and Metal
    /// keeps a later frame's beam pass from writing it until the frames before have read it.
    private var beamTexture: (any MTLTexture)?
    private let beamBuffers = SparkBufferPool()

    /// Whether the distance field has arrived; until it has, frames are black.
    public var hasDistanceField: Bool { distanceField != nil }

    /// How many target sizes the renderer holds half-resolution textures for, at most
    /// `rayTargetSizeLimit`.
    public var rayTargetSizeCount: Int { targets.count { $0.rays != nil } }

    /// How many target sizes the renderer holds a spark texture for, at most `rayTargetSizeLimit`.
    public var sparkTargetSizeCount: Int { targets.count { $0.sparks != nil } }

    /// How many buffers the renderer has made for the sparks and the embers: as many as there have been
    /// frames with sparks or embers in flight at once.
    public private(set) var sparkBufferCount = 0

    /// Whether the renderer has made the beam pass's texture: whether it has drawn a frame with beams.
    public var hasBeamTexture: Bool { beamTexture != nil }

    /// How many buffers the renderer has made for the beams: as many as there have been frames with
    /// beams in flight at once.
    public private(set) var beamBufferCount = 0

    /// Uses an already compiled library, so callers that compile it themselves do not compile twice.
    public init(device: any MTLDevice, library: any MTLLibrary, geometry: ArtGeometry = EyeArt.geometry) throws {
        guard let queue = device.makeCommandQueue() else {
            throw RendererError.noCommandQueue
        }
        // Linear filtering places the edge between texels. The shader reads no further out than the
        // outermost texels' centres and adds the distance beyond them itself; clamping makes sure
        // the filter never wraps the opposite edge round. The half-resolution textures are read with
        // the same filtering and clamping.
        let samplerDescriptor = MTLSamplerDescriptor()
        samplerDescriptor.minFilter = .linear
        samplerDescriptor.magFilter = .linear
        samplerDescriptor.sAddressMode = .clampToEdge
        samplerDescriptor.tAddressMode = .clampToEdge
        samplerDescriptor.label = "Linear, clamped"
        guard let sampler = device.makeSamplerState(descriptor: samplerDescriptor) else {
            throw RendererError.noSamplerState
        }
        self.device = device
        self.library = library
        self.geometry = geometry
        commandQueue = queue
        self.sampler = sampler
        lightPipeline = try Self.makeLightPipeline(device: device, library: library)
        rayPipeline = try Self.makeRayPipeline(device: device, library: library)
        sparkPipeline = try Self.makeSparkPipeline(device: device, library: library)
        emberPipeline = try Self.makeEmberPipeline(device: device, library: library)
        beamPipeline = try Self.makeBeamPipeline(device: device, library: library)
    }

    /// Compiles the bundled shader sources.
    public convenience init(device: any MTLDevice, geometry: ArtGeometry = EyeArt.geometry) throws {
        try self.init(device: device, library: ShaderLibrary.makeLibrary(device: device), geometry: geometry)
    }

    /// Gives the renderer its distance field: an `r16Float` texture of the geometry's size, as
    /// `DistanceFieldTexture` makes it. Frames drawn from now on show the eye.
    public func setDistanceField(_ texture: any MTLTexture) throws {
        guard texture.pixelFormat == DistanceFieldTexture.pixelFormat else {
            throw RendererError.wrongDistanceFieldFormat(texture.pixelFormat)
        }
        guard texture.width == geometry.width, texture.height == geometry.height else {
            throw RendererError.wrongDistanceFieldSize(
                width: texture.width,
                height: texture.height,
                expectedWidth: geometry.width,
                expectedHeight: geometry.height
            )
        }
        distanceField = texture
    }

    /// One code value of a target in `pixelFormat`, the size of the dither the composite pass adds
    /// to the encoded colour: half a step either way breaks a smooth gradient's bands up without
    /// moving an exact code value. Formats with more steps than that, such as half floats, are
    /// not dithered.
    public nonisolated static func ditherStep(for pixelFormat: MTLPixelFormat) -> Float {
        switch pixelFormat {
        case .bgr10a2Unorm, .rgb10a2Unorm:
            1 / 1023
        case .bgra8Unorm, .rgba8Unorm:
            1 / 255
        default:
            0
        }
    }

    /// Builds the pipeline for `pixelFormat`, or returns the cached one.
    @discardableResult
    public func preparePipeline(for pixelFormat: MTLPixelFormat) throws -> any MTLRenderPipelineState {
        if let pipeline = pipelines[pixelFormat] {
            return pipeline
        }
        let pipeline = try Self.makePipeline(device: device, library: library, pixelFormat: pixelFormat)
        pipelines[pixelFormat] = pipeline
        return pipeline
    }

    /// Builds the composite pipeline without a renderer, for callers off the main actor.
    public nonisolated static func makePipeline(
        device: any MTLDevice,
        library: any MTLLibrary,
        pixelFormat: MTLPixelFormat
    ) throws -> any MTLRenderPipelineState {
        try makePipeline(
            device: device, library: library, fragment: fragmentFunctionName, label: "Composite", pixelFormat: pixelFormat
        )
    }

    /// Builds the light pass's pipeline without a renderer, for callers off the main actor.
    public nonisolated static func makeLightPipeline(
        device: any MTLDevice,
        library: any MTLLibrary
    ) throws -> any MTLRenderPipelineState {
        try makePipeline(
            device: device, library: library, fragment: lightFragmentFunctionName, label: "Light", pixelFormat: rayPixelFormat
        )
    }

    /// Builds the ray pass's pipeline without a renderer, for callers off the main actor.
    public nonisolated static func makeRayPipeline(
        device: any MTLDevice,
        library: any MTLLibrary
    ) throws -> any MTLRenderPipelineState {
        try makePipeline(
            device: device, library: library, fragment: rayFragmentFunctionName, label: "Rays", pixelFormat: rayPixelFormat
        )
    }

    /// Builds the spark pass's pipeline for the sparks without a renderer, for callers off the main
    /// actor. Its blending adds each spark's light to what is there, both factors one, so the sparks
    /// sum, and it writes the red channel alone.
    public nonisolated static func makeSparkPipeline(
        device: any MTLDevice,
        library: any MTLLibrary
    ) throws -> any MTLRenderPipelineState {
        try makePipeline(
            device: device,
            library: library,
            vertex: sparkVertexFunctionName,
            fragment: sparkFragmentFunctionName,
            label: "Sparks",
            pixelFormat: sparkPixelFormat,
            blending: .add,
            writeMask: .red
        )
    }

    /// Builds the spark pass's pipeline for the embers without a renderer, for callers off the main
    /// actor: the sparks' own, with the same shaders and blending, but writing the green channel alone.
    public nonisolated static func makeEmberPipeline(
        device: any MTLDevice,
        library: any MTLLibrary
    ) throws -> any MTLRenderPipelineState {
        try makePipeline(
            device: device,
            library: library,
            vertex: sparkVertexFunctionName,
            fragment: sparkFragmentFunctionName,
            label: "Embers",
            pixelFormat: sparkPixelFormat,
            blending: .add,
            writeMask: .green
        )
    }

    /// Builds the beam pass's pipeline without a renderer, for callers off the main actor: its own
    /// vertex function, which places a segment over the artwork, and the sparks' fragment function.
    /// Its blending keeps the greater of what is there and what is drawn, so overlapping segments,
    /// of one beam or of beams sharing a channel, do not add up.
    public nonisolated static func makeBeamPipeline(
        device: any MTLDevice,
        library: any MTLLibrary
    ) throws -> any MTLRenderPipelineState {
        try makePipeline(
            device: device,
            library: library,
            vertex: beamVertexFunctionName,
            fragment: sparkFragmentFunctionName,
            label: "Beams",
            pixelFormat: beamPixelFormat,
            blending: .maximum
        )
    }

    /// How a pipeline blends what it draws with what is there.
    private enum Blending {
        /// No blending: what is drawn replaces what is there.
        case none
        /// The sum of the two, both factors one.
        case add
        /// The greater of the two.
        case maximum
    }

    /// A pipeline of the vertex function named `vertex`, the full-screen one unless given, and the
    /// fragment function named `fragment`, drawing into `pixelFormat`, with `blending`, and writing the
    /// channels of `writeMask`.
    private nonisolated static func makePipeline(
        device: any MTLDevice,
        library: any MTLLibrary,
        vertex vertexName: String = vertexFunctionName,
        fragment fragmentName: String,
        label: String,
        pixelFormat: MTLPixelFormat,
        blending: Blending = .none,
        writeMask: MTLColorWriteMask = .all
    ) throws -> any MTLRenderPipelineState {
        guard let vertex = library.makeFunction(name: vertexName) else {
            throw RendererError.missingFunction(vertexName)
        }
        guard let fragment = library.makeFunction(name: fragmentName) else {
            throw RendererError.missingFunction(fragmentName)
        }
        let descriptor = MTLRenderPipelineDescriptor()
        descriptor.label = label
        descriptor.vertexFunction = vertex
        descriptor.fragmentFunction = fragment
        let attachment = descriptor.colorAttachments[0]!
        attachment.pixelFormat = pixelFormat
        attachment.writeMask = writeMask
        if blending != .none {
            let operation: MTLBlendOperation = blending == .maximum ? .max : .add
            attachment.isBlendingEnabled = true
            attachment.rgbBlendOperation = operation
            attachment.alphaBlendOperation = operation
            attachment.sourceRGBBlendFactor = .one
            attachment.sourceAlphaBlendFactor = .one
            attachment.destinationRGBBlendFactor = .one
            attachment.destinationAlphaBlendFactor = .one
        }
        return try device.makeRenderPipelineState(descriptor: descriptor)
    }

    /// The index of the textures entry for a target of `width` x `height`, made empty if there is
    /// none and marked as the most recently drawn size: the last. Making one beyond
    /// `rayTargetSizeLimit` drops the least recently drawn size, textures and all.
    private func targetIndex(width: Int, height: Int) -> Int {
        if let index = targets.firstIndex(where: { $0.width == width && $0.height == height }) {
            targets.append(targets.remove(at: index))
        } else {
            if targets.count >= Self.rayTargetSizeLimit {
                targets.removeFirst(targets.count - Self.rayTargetSizeLimit + 1)
            }
            targets.append(TargetTextures(width: width, height: height))
        }
        return targets.count - 1
    }

    /// A one-channel texture of `width` x `height` that the passes draw into and read from. It stays
    /// on the GPU: only the passes write and read it.
    private func makePassTexture(
        _ label: String,
        pixelFormat: MTLPixelFormat,
        width: Int,
        height: Int,
        error: RendererError
    ) throws -> any MTLTexture {
        let descriptor = MTLTextureDescriptor.texture2DDescriptor(
            pixelFormat: pixelFormat, width: width, height: height, mipmapped: false
        )
        descriptor.usage = [.renderTarget, .shaderRead]
        descriptor.storageMode = .private
        guard let texture = device.makeTexture(descriptor: descriptor) else {
            throw error
        }
        texture.label = "\(label) \(width) x \(height)"
        return texture
    }

    /// The half-resolution textures for a target of `width` x `height`, made on first use and kept,
    /// the size marked as the most recently drawn. Half resolution rounds up, so every drawable pixel
    /// has a texel to read.
    private func halfResolutionTargets(width: Int, height: Int) throws -> (light: any MTLTexture, rays: any MTLTexture) {
        let index = targetIndex(width: width, height: height)
        if let light = targets[index].light, let rays = targets[index].rays {
            return (light, rays)
        }
        let halfWidth = (width + 1) / 2
        let halfHeight = (height + 1) / 2
        func makeTexture(_ label: String) throws -> any MTLTexture {
            try makePassTexture(
                label, pixelFormat: Self.rayPixelFormat, width: halfWidth, height: halfHeight,
                error: .noRayTexture(width: halfWidth, height: halfHeight)
            )
        }
        let light = try makeTexture("Light")
        let rays = try makeTexture("Rays")
        targets[index].light = light
        targets[index].rays = rays
        return (light, rays)
    }

    /// The spark texture for a target of `width` x `height`, the target's own size, made on first use
    /// and kept, the size marked as the most recently drawn.
    private func sparkTarget(width: Int, height: Int) throws -> any MTLTexture {
        let index = targetIndex(width: width, height: height)
        if let sparks = targets[index].sparks {
            return sparks
        }
        let sparks = try makePassTexture(
            "Sparks", pixelFormat: Self.sparkPixelFormat, width: width, height: height,
            error: .noSparkTexture(width: width, height: height)
        )
        targets[index].sparks = sparks
        return sparks
    }

    /// The beam texture, made on first use and kept: half the artwork's size, rounded up, so that it
    /// covers the artwork's whole rectangle.
    private func beamTarget() throws -> any MTLTexture {
        if let beamTexture {
            return beamTexture
        }
        let width = (geometry.width + 1) / 2
        let height = (geometry.height + 1) / 2
        let texture = try makePassTexture(
            "Beams", pixelFormat: Self.beamPixelFormat, width: width, height: height,
            error: .noBeamTexture(width: width, height: height)
        )
        beamTexture = texture
        return texture
    }

    /// A buffer for the beams' segments of one frame: a free one from the pool, or a new one.
    private func takeBeamBuffer() throws -> SparkBufferPool.Buffer {
        if let buffer = beamBuffers.take() {
            return buffer
        }
        let length = Self.beamSegmentLimit * MemoryLayout<Spark>.stride
        guard let buffer = device.makeBuffer(length: length, options: .storageModeShared) else {
            throw RendererError.noBeamBuffer
        }
        buffer.label = "Beams"
        beamBufferCount += 1
        return SparkBufferPool.Buffer(buffer: buffer)
    }

    /// Where the embers start in a spark buffer, in bytes: after room for `ParticleSystem.hardCap`
    /// sparks.
    private nonisolated static let emberBufferOffset = ParticleSystem.hardCap * MemoryLayout<Spark>.stride

    /// A buffer for the sparks and the embers of one frame: a free one from the pool, or a new one.
    private func takeSparkBuffer() throws -> SparkBufferPool.Buffer {
        if let buffer = sparkBuffers.take() {
            return buffer
        }
        let length = Self.emberBufferOffset + EmberSystem.hardCap * MemoryLayout<Spark>.stride
        guard let buffer = device.makeBuffer(length: length, options: .storageModeShared) else {
            throw RendererError.noSparkBuffer
        }
        buffer.label = "Sparks"
        sparkBufferCount += 1
        return SparkBufferPool.Buffer(buffer: buffer)
    }

    /// Encodes a full-screen pass of `pipeline` into `target`, reading `source` at texture 0. Every
    /// pixel is drawn, so the target's old contents are not loaded.
    private func encodeHalfResolutionPass(
        _ label: String,
        pipeline: any MTLRenderPipelineState,
        uniforms: inout SceneUniforms,
        source: any MTLTexture,
        into target: any MTLTexture,
        commandBuffer: any MTLCommandBuffer
    ) throws {
        let pass = MTLRenderPassDescriptor()
        pass.colorAttachments[0].texture = target
        pass.colorAttachments[0].loadAction = .dontCare
        pass.colorAttachments[0].storeAction = .store
        guard let encoder = commandBuffer.makeRenderCommandEncoder(descriptor: pass) else {
            throw RendererError.noRenderEncoder
        }
        encoder.label = label
        encoder.setRenderPipelineState(pipeline)
        encoder.setFragmentBytes(&uniforms, length: MemoryLayout<SceneUniforms>.stride, index: 0)
        encoder.setFragmentTexture(source, index: 0)
        encoder.setFragmentSamplerState(sampler, index: 0)
        encoder.drawPrimitives(type: .triangle, vertexStart: 0, vertexCount: 3)
        encoder.endEncoding()
    }

    /// Encodes the spark pass into `target`, cleared to 0 first: the first `count` sparks of `buffer`
    /// summed into its red channel, then the first `emberCount` embers, which start at
    /// `emberBufferOffset`, summed into its green channel. One instanced draw for each, a quad of four
    /// vertices per spark or ember, and none for a count of 0.
    private func encodeSparkPass(
        uniforms: inout SceneUniforms,
        buffer: any MTLBuffer,
        count: Int,
        emberCount: Int,
        into target: any MTLTexture,
        commandBuffer: any MTLCommandBuffer
    ) throws {
        let pass = MTLRenderPassDescriptor()
        pass.colorAttachments[0].texture = target
        pass.colorAttachments[0].loadAction = .clear
        pass.colorAttachments[0].clearColor = MTLClearColor(red: 0, green: 0, blue: 0, alpha: 0)
        pass.colorAttachments[0].storeAction = .store
        guard let encoder = commandBuffer.makeRenderCommandEncoder(descriptor: pass) else {
            throw RendererError.noRenderEncoder
        }
        encoder.label = "Sparks"
        encoder.setVertexBytes(&uniforms, length: MemoryLayout<SceneUniforms>.stride, index: 0)
        if count > 0 {
            encoder.setRenderPipelineState(sparkPipeline)
            encoder.setVertexBuffer(buffer, offset: 0, index: 1)
            encoder.drawPrimitives(type: .triangleStrip, vertexStart: 0, vertexCount: 4, instanceCount: count)
        }
        if emberCount > 0 {
            encoder.setRenderPipelineState(emberPipeline)
            encoder.setVertexBuffer(buffer, offset: Self.emberBufferOffset, index: 1)
            encoder.drawPrimitives(type: .triangleStrip, vertexStart: 0, vertexCount: 4, instanceCount: emberCount)
        }
        encoder.endEncoding()
    }

    /// Encodes the beam pass into `target`, cleared to 0 first: the first `count` segments of
    /// `buffer`, in source pixels, drawn over the artwork with the greatest of their lights kept. One
    /// instanced draw, a quad of four vertices per segment.
    private func encodeBeamPass(
        uniforms: inout SceneUniforms,
        buffer: any MTLBuffer,
        count: Int,
        into target: any MTLTexture,
        commandBuffer: any MTLCommandBuffer
    ) throws {
        let pass = MTLRenderPassDescriptor()
        pass.colorAttachments[0].texture = target
        pass.colorAttachments[0].loadAction = .clear
        pass.colorAttachments[0].clearColor = MTLClearColor(red: 0, green: 0, blue: 0, alpha: 0)
        pass.colorAttachments[0].storeAction = .store
        guard let encoder = commandBuffer.makeRenderCommandEncoder(descriptor: pass) else {
            throw RendererError.noRenderEncoder
        }
        encoder.label = "Beams"
        encoder.setRenderPipelineState(beamPipeline)
        encoder.setVertexBytes(&uniforms, length: MemoryLayout<SceneUniforms>.stride, index: 0)
        encoder.setVertexBuffer(buffer, offset: 0, index: 1)
        encoder.drawPrimitives(type: .triangleStrip, vertexStart: 0, vertexCount: 4, instanceCount: count)
        encoder.endEncoding()
    }

    /// Copies the first `count` of `segments`, in eye units, into `buffer` in source pixels, where
    /// the beam pass places them: each end at the eye's centre plus its position, y flipped, times the
    /// eye's radius, and its size times the radius.
    private func copyBeams(_ segments: [Spark], count: Int, into buffer: any MTLBuffer) {
        let centre = geometry.centre
        let radius = geometry.radius
        let destination = buffer.contents().bindMemory(to: Spark.self, capacity: count)
        for index in 0 ..< count {
            let segment = segments[index]
            destination[index] = Spark(
                head: centre + SIMD2(segment.head.x, -segment.head.y) * radius,
                tail: centre + SIMD2(segment.tail.x, -segment.tail.y) * radius,
                size: segment.size * radius,
                brightness: segment.brightness
            )
        }
    }

    /// Encodes one frame of `scene` into `texture`.
    ///
    /// With rays, and the distance field, the light pass and the ray pass go first, into the
    /// half-resolution textures kept for the target's size; with sparks or embers, and the field, the
    /// spark pass follows, into the spark texture kept for it, from a buffer the sparks and the embers
    /// are copied into, at most `ParticleSystem.hardCap` sparks and `EmberSystem.hardCap` embers; with
    /// beams, and the field, the beam pass follows, into the beam texture, from a buffer of their own
    /// the beams' segments are copied into, at most `beamSegmentLimit` of them. The composite pass
    /// clears to opaque black, so a frame without the distance field is black. Returns the command
    /// buffer uncommitted, so the caller can present a drawable and commit; the spark and beam buffers
    /// go back to their pools when the command buffer completes.
    public func encodeFrame(scene: SceneState, into texture: any MTLTexture) throws -> any MTLCommandBuffer {
        let pipeline = try preparePipeline(for: texture.pixelFormat)
        guard let commandBuffer = commandQueue.makeCommandBuffer() else {
            throw RendererError.noCommandBuffer
        }
        commandBuffer.label = "Scene frame"

        var uniforms = SceneUniforms(
            scene: scene,
            geometry: geometry,
            width: texture.width,
            height: texture.height,
            ditherStep: Self.ditherStep(for: texture.pixelFormat)
        )
        let sparkCount = uniforms.sparkStrength > 0 ? min(scene.sparks.count, ParticleSystem.hardCap) : 0
        let emberCount = uniforms.emberStrength > 0 ? min(scene.embers.count, EmberSystem.hardCap) : 0
        let beamCount = uniforms.beamStrength > 0 ? min(scene.beams.count, Self.beamSegmentLimit) : 0
        var sparkBuffer: SparkBufferPool.Buffer?
        var beamBuffer: SparkBufferPool.Buffer?
        do {
            if distanceField != nil, sparkCount > 0 || emberCount > 0 {
                sparkBuffer = try takeSparkBuffer()
            }
            if distanceField != nil, beamCount > 0 {
                beamBuffer = try takeBeamBuffer()
            }
            try encodePasses(
                uniforms: &uniforms,
                sparks: scene.sparks,
                sparkCount: sparkCount,
                embers: scene.embers,
                emberCount: emberCount,
                sparkBuffer: sparkBuffer?.buffer,
                beams: scene.beams,
                beamCount: beamCount,
                beamBuffer: beamBuffer?.buffer,
                pipeline: pipeline,
                into: texture,
                commandBuffer: commandBuffer
            )
        } catch {
            // The command buffer is dropped uncommitted, so no frame reads the buffers.
            if let sparkBuffer {
                sparkBuffers.giveBack(sparkBuffer)
            }
            if let beamBuffer {
                beamBuffers.giveBack(beamBuffer)
            }
            throw error
        }
        if let sparkBuffer {
            let pool = sparkBuffers
            commandBuffer.addCompletedHandler { _ in
                pool.giveBack(sparkBuffer)
            }
        }
        if let beamBuffer {
            let pool = beamBuffers
            commandBuffer.addCompletedHandler { _ in
                pool.giveBack(beamBuffer)
            }
        }
        return commandBuffer
    }

    /// Encodes the passes of one frame into `commandBuffer`: those of the rays, the sparks and the
    /// beams the uniforms ask for, then the composite pass into `texture`. With `sparkBuffer`, the
    /// first `sparkCount` of `sparks` are copied into its start and the first `emberCount` of `embers`
    /// after room for `ParticleSystem.hardCap` sparks, and both are drawn. With `beamBuffer`, the first
    /// `beamCount` of `beams` are copied into it in source pixels, and drawn.
    private func encodePasses(
        uniforms: inout SceneUniforms,
        sparks: [Spark],
        sparkCount: Int,
        embers: [Spark],
        emberCount: Int,
        sparkBuffer: (any MTLBuffer)?,
        beams: [Spark],
        beamCount: Int,
        beamBuffer: (any MTLBuffer)?,
        pipeline: any MTLRenderPipelineState,
        into texture: any MTLTexture,
        commandBuffer: any MTLCommandBuffer
    ) throws {
        var rays: (any MTLTexture)?
        if let distanceField, uniforms.rayStrength > 0, uniforms.rayLength > 0 {
            let targets = try halfResolutionTargets(width: texture.width, height: texture.height)
            try encodeHalfResolutionPass(
                "Light", pipeline: lightPipeline, uniforms: &uniforms,
                source: distanceField, into: targets.light, commandBuffer: commandBuffer
            )
            try encodeHalfResolutionPass(
                "Rays", pipeline: rayPipeline, uniforms: &uniforms,
                source: targets.light, into: targets.rays, commandBuffer: commandBuffer
            )
            rays = targets.rays
        }

        var sparkTexture: (any MTLTexture)?
        if let sparkBuffer {
            let target = try sparkTarget(width: texture.width, height: texture.height)
            if sparkCount > 0 {
                sparks.withUnsafeBytes { bytes in
                    sparkBuffer.contents().copyMemory(
                        from: bytes.baseAddress!, byteCount: sparkCount * MemoryLayout<Spark>.stride
                    )
                }
            }
            if emberCount > 0 {
                embers.withUnsafeBytes { bytes in
                    (sparkBuffer.contents() + Self.emberBufferOffset).copyMemory(
                        from: bytes.baseAddress!, byteCount: emberCount * MemoryLayout<Spark>.stride
                    )
                }
            }
            try encodeSparkPass(
                uniforms: &uniforms, buffer: sparkBuffer, count: sparkCount, emberCount: emberCount,
                into: target, commandBuffer: commandBuffer
            )
            sparkTexture = target
        }

        var beamLight: (any MTLTexture)?
        if let beamBuffer {
            let target = try beamTarget()
            copyBeams(beams, count: beamCount, into: beamBuffer)
            try encodeBeamPass(
                uniforms: &uniforms, buffer: beamBuffer, count: beamCount, into: target, commandBuffer: commandBuffer
            )
            beamLight = target
        }

        let pass = MTLRenderPassDescriptor()
        pass.colorAttachments[0].texture = texture
        pass.colorAttachments[0].loadAction = .clear
        pass.colorAttachments[0].clearColor = MTLClearColor(red: 0, green: 0, blue: 0, alpha: 1)
        pass.colorAttachments[0].storeAction = .store
        guard let encoder = commandBuffer.makeRenderCommandEncoder(descriptor: pass) else {
            throw RendererError.noRenderEncoder
        }
        encoder.label = "Composite"

        if let distanceField {
            encoder.setRenderPipelineState(pipeline)
            encoder.setFragmentBytes(&uniforms, length: MemoryLayout<SceneUniforms>.stride, index: 0)
            encoder.setFragmentTexture(distanceField, index: 0)
            // Without rays, without sparks and embers, or without beams, the shader does not read
            // texture 1, 2 or 3; the field stands in for them, so that every texture the function
            // declares is bound.
            encoder.setFragmentTexture(rays ?? distanceField, index: 1)
            encoder.setFragmentTexture(sparkTexture ?? distanceField, index: 2)
            encoder.setFragmentTexture(beamLight ?? distanceField, index: 3)
            encoder.setFragmentSamplerState(sampler, index: 0)
            // One triangle covering the viewport, generated in the vertex shader.
            encoder.drawPrimitives(type: .triangle, vertexStart: 0, vertexCount: 3)
        }
        encoder.endEncoding()
    }
}
