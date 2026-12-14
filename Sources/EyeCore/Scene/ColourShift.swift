extension SIMD3 where Scalar == Double {
    /// This colour with its hue turned by `degrees`, its saturation multiplied by `saturationFactor`
    /// and its brightness by `brightnessFactor`, as a colour picker shows them.
    ///
    /// The colour's components are its red, green and blue, each from 0 to 1. Its brightness is the
    /// largest component; its saturation is the largest less the smallest, over the largest, or 0
    /// for black; and its hue is the usual angle of the six sectors, in degrees, 0 for a grey. The
    /// hue is wrapped into 0 to 360 degrees, and the saturation and the brightness are each held
    /// between 0 and 1, before the colour is made again. For a colour within 0 to 1, every component
    /// of the result is within 0 to 1.
    ///
    /// With `degrees` 0 and both factors 1 the colour is returned unchanged, bit for bit.
    func shifted(hueBy degrees: Double, saturationBy saturationFactor: Double, brightnessBy brightnessFactor: Double)
        -> SIMD3<Double>
    {
        if degrees == 0, saturationFactor == 1, brightnessFactor == 1 {
            return self
        }

        let red = x
        let green = y
        let blue = z
        let largest = Swift.max(red, green, blue)
        let smallest = Swift.min(red, green, blue)
        let spread = largest - smallest

        var hue: Double
        if spread <= 0 {
            hue = 0
        } else if largest == red {
            hue = 60 * ((green - blue) / spread)
        } else if largest == green {
            hue = 60 * ((blue - red) / spread + 2)
        } else {
            hue = 60 * ((red - green) / spread + 4)
        }
        let saturation = largest > 0 ? spread / largest : 0

        hue = (hue + degrees).truncatingRemainder(dividingBy: 360)
        if hue < 0 {
            hue += 360
        }
        // A tiny negative remainder plus 360 can round up to 360; that is 0 on the circle.
        if !(hue < 360) {
            hue = 0
        }
        let newSaturation = Swift.min(Swift.max(saturation * saturationFactor, 0), 1)
        let newBrightness = Swift.min(Swift.max(largest * brightnessFactor, 0), 1)

        // Back from hue, saturation and brightness: the chroma, the middle component's share of it
        // and the smallest component.
        let chroma = newBrightness * newSaturation
        let sector = hue / 60
        let middle = chroma * (1 - abs(sector.truncatingRemainder(dividingBy: 2) - 1))
        let floor = newBrightness - chroma

        let unshifted: SIMD3<Double>
        switch Int(sector) {
        case 0: unshifted = SIMD3(chroma, middle, 0)
        case 1: unshifted = SIMD3(middle, chroma, 0)
        case 2: unshifted = SIMD3(0, chroma, middle)
        case 3: unshifted = SIMD3(0, middle, chroma)
        case 4: unshifted = SIMD3(middle, 0, chroma)
        default: unshifted = SIMD3(chroma, 0, middle)
        }
        let result = unshifted + SIMD3(repeating: floor)
        return result.clamped(lowerBound: SIMD3(repeating: 0), upperBound: SIMD3(repeating: 1))
    }
}
