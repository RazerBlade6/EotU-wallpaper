import Foundation

/// How the voice launches the beams. The defaults are the beams' look. All are tuning values:
/// `Tuning.beamLaunchSettings` makes the settings from a tuning, and `Tuning.defaults` gives these
/// defaults.
///
/// The voice and the jumps in it are from 0 to 1, as `AudioFeatures.voice` is.
public struct BeamLaunchSettings: Sendable, Equatable {
    /// How many groups of beams the sustain launches a second at full voice. The rate is this times
    /// the voice.
    public var sustainRate: Float
    /// The fewest beams in a group the sustain launches, rounded to a whole number.
    public var sustainLeast: Float
    /// The most beams in a group the sustain launches, rounded to a whole number.
    public var sustainMost: Float
    /// The jump in the voice, above its trail, at or above which an attack begins.
    public var attackThreshold: Float
    /// The jump at or above which an attack launches `attackMost` beams.
    public var attackFull: Float
    /// How many beams an attack at the threshold launches.
    public var attackLeast: Float
    /// How many beams an attack at or beyond the full jump launches.
    public var attackMost: Float
    /// The time constant, in seconds, with which the voice's trail rises towards the voice. A rise
    /// much slower than this is no jump.
    public var attackMemory: Float
    /// The time constant, in seconds, with which the voice's trail falls towards the voice, so that a
    /// dip between syllables is no new attack while a pause between lines is. 0 drops it to the voice
    /// at once.
    public var attackRelease: Float
    /// How long, in seconds, an attack lasts: its size follows the largest jump over it, and its
    /// beams are released evenly over it. 0 is all in the step it begins.
    public var burstSpread: Float

    public init(
        sustainRate: Float = 1.5,
        sustainLeast: Float = 1,
        sustainMost: Float = 3,
        attackThreshold: Float = 0.2,
        attackFull: Float = 0.6,
        attackLeast: Float = 4,
        attackMost: Float = 14,
        attackMemory: Float = 0.5,
        attackRelease: Float = 1,
        burstSpread: Float = 0.2
    ) {
        self.sustainRate = sustainRate
        self.sustainLeast = sustainLeast
        self.sustainMost = sustainMost
        self.attackThreshold = attackThreshold
        self.attackFull = attackFull
        self.attackLeast = attackLeast
        self.attackMost = attackMost
        self.attackMemory = attackMemory
        self.attackRelease = attackRelease
        self.burstSpread = burstSpread
    }
}

/// Turns the voice, step by step, into the beams to launch: a burst at each vocal attack, the start
/// of a line or a jump in the singing, and a steady sustain of small groups while the voice goes on.
///
/// The voice's trail follows the voice: when the voice is above it, the trail rises towards the voice
/// with the time constant `attackMemory`, and when the voice is below it, the trail falls towards the
/// voice with the time constant `attackRelease`, or drops to it at once if that is 0. The jump is how
/// far the voice is above the trail, as it was before the step. An attack begins when the launcher is
/// armed and the jump reaches the threshold; the launcher is then disarmed, and armed again once the
/// jump has fallen below half the threshold, so a voice held after a jump gives one attack. A rise
/// slower than the memory keeps the trail close and gives none, and so does a return after a dip much
/// shorter than the release, the trail having barely fallen; after a pause of a few releases the
/// trail is near the voice's floor again, and the return is an attack.
///
/// An attack's size is `attackSize(forJump:)` of the largest jump since it began, for `burstSpread`
/// seconds from its beginning, at least the step in which it began, so that a rise still growing
/// gets the beams its full height earns. Its beams are not launched in one frame: those owed, the
/// size less those released, are released evenly over what is left of the spread, and whatever is
/// still owed when the attack closes, at the spread's end or at the beginning of the next attack, is
/// released at once.
///
/// Alongside, while the voice is above 0, the sustain launches groups at `sustainRate` times the
/// voice a second, the share of a group not yet launched carried from step to step and dropped when
/// the voice returns to 0. Each group is a whole number of beams drawn uniformly from the least to
/// the most, inclusive. The random values come from a `SeededGenerator`, so the same seed and the
/// same calls give the same launches, on every machine. The settings are read at every step.
public struct BeamLauncher: Sendable, Equatable {
    /// The most groups the sustain launches in one step: more could not be drawn, there being no
    /// more room for beams than `BeamSystem.hardCap`.
    public static let groupLimit = BeamSystem.hardCap

    /// How the voice launches the beams.
    public var settings: BeamLaunchSettings

    /// The voice's trail, from 0 to 1.
    public private(set) var trail: Float = 0
    /// Whether the next jump that reaches the threshold begins an attack.
    public private(set) var isArmed = true
    /// Whether an attack is open: its size still follows the jump and its beams are still released.
    public var isAttacking: Bool { attack != nil }

    /// An open attack.
    private struct Attack: Sendable, Equatable {
        /// The largest jump since the attack began.
        var largestJump: Float
        /// How many of its beams have been released.
        var released: Int
        /// How many of its beams were due by the end of the last step, not rounded: the release runs
        /// evenly towards the size.
        var due: Float
        /// How long is left of the spread, in seconds.
        var remaining: Float
    }

    private var attack: Attack?
    private var generator: SeededGenerator
    /// The share of a sustain group not yet launched, carried from step to step so that the rate is
    /// kept however short the steps are.
    private var pending: Float = 0

    /// A launcher with no trail, armed, drawing from a generator seeded with `seed`.
    public init(seed: UInt64, settings: BeamLaunchSettings = BeamLaunchSettings()) {
        self.settings = settings
        generator = SeededGenerator(seed: seed)
    }

    /// Drops the trail to 0, arms the launcher, closes any attack without releasing what it still
    /// owes, and drops the share of a sustain group not yet launched. The generator is left as it is.
    public mutating func reset() {
        trail = 0
        isArmed = true
        attack = nil
        pending = 0
    }

    /// How many beams an attack whose largest jump is `jump` launches: `attackLeast` at the
    /// threshold, `attackMost` at or beyond the full jump, and in proportion between, rounded. If the
    /// full jump is not above the threshold, every attack launches `attackMost`. Never below 0.
    public func attackSize(forJump jump: Float) -> Int {
        let settings = settings
        let threshold = settings.attackThreshold
        let full = settings.attackFull
        let t: Float = full > threshold ? min(max((jump - threshold) / (full - threshold), 0), 1) : 1
        return Self.wholeCount(settings.attackLeast + (settings.attackMost - settings.attackLeast) * t)
    }

    /// Moves the launcher on by `step` seconds with `voice` the voice of this step, and returns how
    /// many beams to launch in it: those the attack releases and those of the sustain's groups.
    ///
    /// A `step` that is not a number above 0 changes nothing and launches none. The voice is held
    /// between 0 and 1, and a voice that is not finite counts as 0.
    public mutating func update(voice: Float, by step: Float) -> Int {
        guard step.isFinite, step > 0 else { return 0 }
        let voice = voice.isFinite ? min(max(voice, 0), 1) : 0
        let settings = settings
        let threshold = settings.attackThreshold

        // The jump is taken against the trail as it was, so that a step in the voice is seen whole.
        let jump = max(voice - trail, 0)
        if voice < trail {
            if settings.attackRelease > 0, settings.attackRelease.isFinite {
                trail += (voice - trail) * (1 - exp(-step / settings.attackRelease))
            } else {
                trail = voice
            }
        } else if settings.attackMemory > 0, settings.attackMemory.isFinite {
            trail += (voice - trail) * (1 - exp(-step / settings.attackMemory))
        } else {
            trail = voice
        }
        trail = min(max(trail, 0), 1)

        var launched = 0
        if !isArmed, jump < 0.5 * threshold {
            isArmed = true
        }
        if isArmed, jump >= threshold {
            isArmed = false
            // An attack still open closes, releasing what it still owes.
            if let open = attack {
                launched += max(attackSize(forJump: open.largestJump) - open.released, 0)
            }
            let spread = settings.burstSpread.isFinite ? max(settings.burstSpread, 0) : 0
            attack = Attack(largestJump: jump, released: 0, due: 0, remaining: spread)
        }

        if var open = attack {
            open.largestJump = max(open.largestJump, jump)
            let size = attackSize(forJump: open.largestJump)
            if !(step < open.remaining) {
                // The spread ends in this step: the rest at once.
                launched += max(size - open.released, 0)
                attack = nil
            } else {
                open.due = min(open.due + (Float(size) - open.due) * (step / open.remaining), Float(size))
                let release = max(min(Int(open.due.rounded(.down)), size) - open.released, 0)
                open.released += release
                open.remaining -= step
                launched += release
                attack = open
            }
        }

        // The sustain: groups at the sustain rate times the voice, while there is a voice.
        if voice > 0 {
            let rate = settings.sustainRate.isFinite ? max(settings.sustainRate, 0) : 0
            pending += rate * voice * step
            let whole = pending.rounded(.down)
            pending -= whole
            // Only an overflow can leave the remainder without a value; start again from none.
            if !pending.isFinite {
                pending = 0
            }
            let groups = whole < Float(Self.groupLimit) ? Int(whole) : Self.groupLimit
            for _ in 0 ..< max(groups, 0) {
                launched += groupSize()
            }
        } else {
            pending = 0
        }
        return launched
    }

    /// The size of one sustain group, drawn uniformly from the least to the most, both rounded,
    /// inclusive; if the least is above the most they are swapped. One value is drawn whatever the
    /// bounds.
    private mutating func groupSize() -> Int {
        let a = Self.wholeCount(settings.sustainLeast)
        let b = Self.wholeCount(settings.sustainMost)
        let least = min(a, b)
        let span = UInt64(max(a, b) - least + 1)
        // The top 32 bits times the span, over 2^32: an offset below the span, as even as can be.
        let offset = Int(((generator.next() >> 32) * span) >> 32)
        return least + offset
    }

    /// `value` rounded to a whole number, held between 0 and 1000; a value that is not finite is 0.
    private static func wholeCount(_ value: Float) -> Int {
        guard value.isFinite else { return 0 }
        return Int(min(max(value.rounded(), 0), 1000))
    }
}
