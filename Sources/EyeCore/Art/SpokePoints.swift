/// Points on the eye's spokes, where the embers are born.
///
/// A point is the centre of a covered pixel of the stencil, one whose coverage is at least
/// `coverageThreshold`, that lies further than the geometry's `rimRadius` from its centre: beyond the
/// eye's core, where the spokes run on alone. The points are taken in row order, the image's top row
/// first, and thinned evenly to at most `limit`, so the same mask always gives the same points.
///
/// Each point is in eye units: relative to the geometry's centre, divided by its `radius`, with x to
/// the right and y up. Multiplying a point by the scene's eye scale gives it in scene units, where the
/// renderer draws that pixel's centre: `scene_to_source` in `Scene.metal` maps scene position p to
/// source pixel `centre + (p.x, -p.y) / unitsPerSourcePixel`, and `unitsPerSourcePixel` is the eye
/// scale over the radius.
public enum SpokePoints {
    /// The most points `points(in:geometry:)` returns.
    public static let limit = 2048

    /// The least coverage a pixel must have to give a point: half covered, or more.
    public static let coverageThreshold: UInt8 = 128

    /// The points on the spokes of `mask`, laid out as `geometry`, in eye units: at most `limit` of
    /// them, and none if the mask has no covered pixel beyond the rim or the geometry's radius is not
    /// above 0.
    ///
    /// With more than `limit` candidates, the k-th point kept is the candidate at `k * n / limit`, in
    /// whole numbers, with n the number of candidates, so the points kept are spread evenly through
    /// the row order.
    public static func points(in mask: AlphaMask, geometry: ArtGeometry) -> [SIMD2<Float>] {
        let radius = geometry.radius
        guard radius > 0, radius.isFinite else { return [] }
        let centre = geometry.centre
        let rimSquared = geometry.rimRadius * geometry.rimRadius
        var candidates: [SIMD2<Float>] = []
        for y in 0 ..< mask.height {
            let row = y * mask.width
            for x in 0 ..< mask.width where mask.coverage[row + x] >= coverageThreshold {
                let offset = SIMD2(Float(x) + 0.5, Float(y) + 0.5) - centre
                guard (offset * offset).sum() > rimSquared else { continue }
                candidates.append(SIMD2(offset.x / radius, -offset.y / radius))
            }
        }
        let count = candidates.count
        guard count > limit else { return candidates }
        return (0 ..< limit).map { candidates[$0 * count / limit] }
    }
}
