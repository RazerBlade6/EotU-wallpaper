import Foundation

/// A synthetic track for `--test-signal`: a 32-second loop at 48 kHz mono, 120 beats a minute, that
/// exercises everything the analysis reports: silence, a quiet passage, beats, all three bands and
/// a loud passage.
///
/// It is a pure function of the sample position, so it is the same on every run and in chunks of
/// any size. The arithmetic is in `Double`, rounded to `Float` only at the end.
public enum TestSignal {
    public static let sampleRate = 48000.0
    /// Samples in one loop: 32 s.
    public static let period = 1_536_000

    /// Samples in one second. The sections are tested on the integer position, so every boundary
    /// falls on an exact sample.
    private static let second = 48000
    /// Samples in one beat at 120 beats a minute, and in half of one.
    private static let beatLength = 24000
    private static let halfBeatLength = 12000

    /// The pad: an A major chord, a third of its amplitude to each note.
    private static let padNotes = (220.0, 277.0, 330.0)
    private static let quietPad = 0.03
    private static let groovePad = 0.04
    private static let loudPad = 0.3

    /// The kick: a decaying low sine on every beat.
    private static let kickFrequency = 60.0
    private static let kickDecay = 0.08
    private static let softKick = 0.15
    private static let loudKick = 0.45

    /// The sustained bass note of the loud passage.
    private static let bassFrequency = 110.0
    private static let bassAmplitude = 0.12

    /// The hat: three decaying high sines, a third of its amplitude to each.
    private static let hatPartials = (6000.0, 7350.0, 9100.0)
    private static let hatDecay = 0.03
    private static let softHat = 0.015
    private static let grooveHat = 0.03
    private static let loudHat = 0.06

    /// The sample at `index`; any index, negative included, wraps into the loop.
    public static func sample(at index: Int) -> Float {
        let m = ((index % period) + period) % period
        // Silence 0–4 s, and again from 31 s once the pad has faded out.
        if m < 4 * second || m >= 31 * second { return 0 }
        let t = Double(m) / sampleRate
        let twoPi = 2 * Double.pi

        // The pad fades in over 4–6 s, is quiet through the intro and the groove, loud from 20 s,
        // and fades out over 28–31 s.
        let padAmp: Double
        if m < 6 * second { padAmp = quietPad * (t - 4) / 2 }
        else if m < 12 * second { padAmp = quietPad }
        else if m < 20 * second { padAmp = groovePad }
        else if m < 28 * second { padAmp = loudPad }
        else { padAmp = loudPad * (31 - t) / 3 }
        var x = padAmp / 3 * (sin(twoPi * padNotes.0 * t) + sin(twoPi * padNotes.1 * t) + sin(twoPi * padNotes.2 * t))

        let u = Double(m % beatLength) / sampleRate        // since the beat began
        let h = Double(m % halfBeatLength) / sampleRate    // since the half-beat began
        let offBeat = m % beatLength >= halfBeatLength

        // Groove 12–20 s and loud 20–28 s: a kick on every beat, stronger in the loud passage.
        if m >= 12 * second && m < 28 * second {
            let a = m < 20 * second ? softKick : loudKick
            x += a * exp(-u / kickDecay) * sin(twoPi * kickFrequency * u)
        }
        // Loud 20–28 s: a sustained bass note.
        if m >= 20 * second && m < 28 * second {
            x += bassAmplitude * sin(twoPi * bassFrequency * t)
        }

        // Hats: soft on the off-beats from 8 s, louder on the off-beats in the groove, and loud
        // twice a beat in the loud passage.
        var hatAmp = 0.0
        if m >= 8 * second && m < 12 * second { if offBeat { hatAmp = softHat } }
        else if m >= 12 * second && m < 20 * second { if offBeat { hatAmp = grooveHat } }
        else if m >= 20 * second && m < 28 * second { hatAmp = loudHat }
        if hatAmp > 0 {
            x += hatAmp / 3 * exp(-h / hatDecay)
                * (sin(twoPi * hatPartials.0 * h) + sin(twoPi * hatPartials.1 * h) + sin(twoPi * hatPartials.2 * h))
        }
        return Float(x)
    }

    /// Fills `buffer` with the samples from `index` on.
    public static func render(from index: Int, into buffer: UnsafeMutableBufferPointer<Float>) {
        // Wrapped once here and stepped through the loop, so no position can overflow.
        var m = ((index % period) + period) % period
        for offset in buffer.indices {
            buffer[offset] = sample(at: m)
            m += 1
            if m == period { m = 0 }
        }
    }
}
