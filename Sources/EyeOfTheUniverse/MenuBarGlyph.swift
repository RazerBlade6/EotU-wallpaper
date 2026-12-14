import AppKit

/// The menu bar icon: a simplified silhouette of the emblem (P11), drawn in code as a template
/// image, so the system colours it for a light or dark menu bar and dims it when asked.
///
/// The emblem itself is far too fine for 18 points, so the glyph keeps only what reads at that size:
/// the core with its hole, and the ten longest spikes at the emblem's own angles and lengths.
enum MenuBarGlyph {
    /// The image's size in points.
    static let size = CGSize(width: 18, height: 18)

    /// One spike: its direction in degrees, anticlockwise from the right, and its length from the
    /// eye's centre in stencil pixels, both measured on the artwork.
    struct Spike: Equatable, Sendable {
        var angle: CGFloat
        var length: CGFloat
    }

    /// The emblem's ten longest spikes.
    static let spikes: [Spike] = [
        Spike(angle: 46.8, length: 926),
        Spike(angle: 1.1, length: 919),
        Spike(angle: -26.2, length: 734),
        Spike(angle: -65.4, length: 783),
        Spike(angle: -90.6, length: 547),
        Spike(angle: -136.9, length: 720),
        Spike(angle: -179.2, length: 741),
        Spike(angle: 136.9, length: 590),
        Spike(angle: 92.0, length: 633),
        Spike(angle: 64.0, length: 506),
    ]

    /// The core's radius and the hole's, as shares of the longest spike. Both are larger than on the
    /// artwork, where they would be a dot at this size.
    static let coreRadius: CGFloat = 0.36
    static let holeRadius: CGFloat = 0.17
    /// Half the width of a spike where it leaves the core, as a share of the longest spike.
    static let spikeHalfWidth: CGFloat = 0.085

    /// The glyph as a template image.
    static func image() -> NSImage {
        let image = NSImage(size: size, flipped: false) { rect in
            guard let context = NSGraphicsContext.current?.cgContext else { return false }
            context.addPath(path(in: rect))
            context.setFillColor(NSColor.black.cgColor)
            context.fillPath(using: .winding)
            return true
        }
        image.isTemplate = true
        return image
    }

    /// The spikes' tips around the eye's centre at the origin, in units of the longest spike.
    static var tips: [CGPoint] {
        let longest = spikes.map(\.length).max() ?? 1
        return spikes.map { spike in
            let radians = spike.angle * .pi / 180
            let reach = spike.length / longest
            return CGPoint(x: cos(radians) * reach, y: sin(radians) * reach)
        }
    }

    /// Where the eye's centre falls in `rect` and how many points the longest spike spans. The
    /// glyph's bounding box is fitted into the rectangle and centred in it: the eye's centre is not
    /// the middle of the emblem.
    static func layout(in rect: CGRect) -> (centre: CGPoint, scale: CGFloat) {
        let tips = tips
        let xs = tips.map(\.x) + [-coreRadius, coreRadius]
        let ys = tips.map(\.y) + [-coreRadius, coreRadius]
        let minX = xs.min() ?? -1, maxX = xs.max() ?? 1
        let minY = ys.min() ?? -1, maxY = ys.max() ?? 1
        let scale = min(rect.width / (maxX - minX), rect.height / (maxY - minY))
        let centre = CGPoint(
            x: rect.midX - (minX + maxX) / 2 * scale,
            y: rect.midY - (minY + maxY) / 2 * scale
        )
        return (centre, scale)
    }

    /// The glyph's outline fitted into `rect`, with y up, to be filled with the winding rule.
    static func path(in rect: CGRect) -> CGPath {
        let tips = tips
        let (centre, scale) = layout(in: rect)
        func point(_ x: CGFloat, _ y: CGFloat) -> CGPoint {
            CGPoint(x: centre.x + x * scale, y: centre.y + y * scale)
        }

        // Every part goes anticlockwise and the hole clockwise, so the winding rule fills the core
        // and the spikes as one shape, overlaps included, and leaves the hole open.
        let glyph = CGMutablePath()
        glyph.addArc(
            center: centre, radius: coreRadius * scale, startAngle: 0, endAngle: 2 * .pi, clockwise: false
        )
        glyph.closeSubpath()
        for (spike, tip) in zip(spikes, tips) {
            let radians = spike.angle * .pi / 180
            // The base sits inside the core, across the spike's direction.
            let baseX = cos(radians) * coreRadius * 0.8, baseY = sin(radians) * coreRadius * 0.8
            let acrossX = -sin(radians) * spikeHalfWidth, acrossY = cos(radians) * spikeHalfWidth
            glyph.move(to: point(baseX - acrossX, baseY - acrossY))
            glyph.addLine(to: point(tip.x, tip.y))
            glyph.addLine(to: point(baseX + acrossX, baseY + acrossY))
            glyph.closeSubpath()
        }
        glyph.addArc(
            center: centre, radius: holeRadius * scale, startAngle: 2 * .pi, endAngle: 0, clockwise: true
        )
        glyph.closeSubpath()
        return glyph
    }
}
