import EyeCore
import Testing

/// The stored values of `tuning`, by property name, as `Mirror` sees them.
private func storedValues(_ tuning: Tuning) -> [String: Double] {
    var values: [String: Double] = [:]
    for child in Mirror(reflecting: tuning).children {
        if let label = child.label, let value = child.value as? Double {
            values[label] = value
        }
    }
    return values
}

private func parameter(_ key: String) throws -> TuningParameter {
    try #require(Tuning.parameters.first { $0.key == key })
}

/// A tuning with every parameter set by `value`.
private func tuning(_ value: (TuningParameter) -> Double) -> Tuning {
    var tuning = Tuning()
    for parameter in Tuning.parameters {
        tuning[keyPath: parameter.keyPath] = value(parameter)
    }
    return tuning
}

@Test func parametersListEveryStoredValueOnce() {
    // The stored values are the Doubles; the one other stored property holds the switches.
    let children = Mirror(reflecting: Tuning.defaults).children
    let values = children.filter { $0.value is Double }
    let labels = values.compactMap(\.label)
    #expect(children.count == 142)
    #expect(values.count == 141)
    #expect(labels.count == 141)
    #expect(Tuning.parameters.count == 141)

    let keys = Tuning.parameters.map(\.key)
    #expect(Set(keys).count == keys.count)
    #expect(Set(keys) == Set(labels))
    #expect(Set(Tuning.parameters.map { $0.keyPath as AnyKeyPath }).count == Tuning.parameters.count)
}

@Test func parametersAreGroupedTogetherInTheGroupsOrder() {
    var seen: [TuningGroup] = []
    for parameter in Tuning.parameters where seen.last != parameter.group {
        seen.append(parameter.group)
    }
    #expect(seen == TuningGroup.allCases)
    #expect(TuningGroup.allCases.allSatisfy { !$0.title.isEmpty })
}

@Test func eachKeyPathWritesThePropertyItsKeyNames() {
    let defaults = storedValues(Tuning.defaults)
    for parameter in Tuning.parameters {
        let range = parameter.range
        let middle = (range.lowerBound + range.upperBound) / 2
        let value = middle != parameter.defaultValue ? middle : range.lowerBound
        var tuning = Tuning.defaults
        tuning[keyPath: parameter.keyPath] = value

        let changed = storedValues(tuning).filter { defaults[$0.key] != $0.value }
        #expect(changed.count == 1, "\(parameter.key)")
        #expect(changed[parameter.key] == value, "\(parameter.key)")
    }
}

@Test func defaultsLieInsideRangesAndLabelsAreGiven() {
    for parameter in Tuning.parameters {
        #expect(parameter.range.lowerBound < parameter.range.upperBound, "\(parameter.key)")
        #expect(parameter.range.contains(parameter.defaultValue), "\(parameter.key)")
        #expect(!parameter.label.isEmpty, "\(parameter.key)")
    }
}

@Test func defaultsReproduceTheRestPose() {
    var expected = SceneState(
        eyeScale: 0.9,
        colour: SIMD3(0.4, 4.0 / 15.0, 2.0 / 3.0),
        glowColour: SIMD3(0.605, 0.574, 0.972),
        haloStrength: 0.035,
        haloRadius: 0.018,
        hazeStrength: 0.17,
        hazeRadius: 0.10,
        hazeOnset: 0.03,
        hazeReach: 0.15,
        ringWidth: 0.07,
        bulgeRadius: 0.3,
        rayStrength: 0.15,
        rayLength: 0.3,
        rayOnset: 0.03,
        sparkStrength: 1.5,
        emberStrength: 1,
        // The beams' strength is their brightness, and their colour the eye's.
        beamStrength: 2.5,
        beamColour: SIMD3(0.4, 4.0 / 15.0, 2.0 / 3.0)
    )
    // The embers' colour is the eye's, #6644AA, with its brightness 0.75 of the eye's and its hue and
    // saturation kept: every component times 0.75.
    let emberColour = Tuning.defaults.restScene.emberColour
    let expectedEmberColour = SIMD3<Float>(0.3, 0.2, 0.5)
    let difference = emberColour - expectedEmberColour
    #expect((difference * difference).max() <= 1e-12, "\(emberColour)")
    expected.emberColour = emberColour
    #expect(Tuning.defaults.restScene == expected)
    #expect(SceneState.rest == expected)
}

@Test func defaultsReproduceTheComponentsDefaults() {
    // These pin `Tuning` to the components' own defaults until the tuned values are baked at M7.3.
    #expect(Tuning.defaults.particleSettings == ParticleSettings())
    #expect(Tuning.defaults.analysis == FeatureExtractor.Configuration())
}

@Test func theValuesOfThePulseReachTheAnalysis() {
    var tuning = Tuning()
    tuning.bassFullAt = 3
    tuning.bassNoneAt = 20
    tuning.pulseTo = 100
    tuning.beatLookBack = 1
    tuning.beatRiseFrom = 2
    tuning.beatRiseFull = 9
    tuning.beatLeast = 0.5
    tuning.beatGap = 0.75
    let changed = tuning.analysis
    #expect(changed.normalizer.bassFullAt == 3)
    #expect(changed.normalizer.bassNoneAt == 20)
    #expect(changed.spectrum.pulse == 20 ..< 100)
    #expect(changed.hits == HitDetector.Configuration(
        lookBack: 1, riseFrom: 2, riseFull: 9, leastStrength: 0.5, gap: 0.75
    ))
    // The drama's beats have values of their own.
    #expect(changed.dramaOnset == Tuning.defaults.analysis.dramaOnset)

    tuning = Tuning()
    tuning.beatThresholdRatio = 3
    tuning.beatFullFlux = 1
    #expect(tuning.analysis.dramaOnset.thresholdRatio == 3)
    #expect(tuning.analysis.dramaOnset.fullFlux == 1)
    #expect(tuning.analysis.hits == Tuning.defaults.analysis.hits)
}

/// Builds the analysis and the particle system from `tuning`, which traps if a configuration is
/// refused, and checks the values the components rely on.
private func expectValid(_ tuning: Tuning) {
    let analysis = tuning.analysis
    _ = FeatureExtractor(sampleRate: 48_000, configuration: analysis)
    let settings = tuning.particleSettings
    _ = ParticleSystem(seed: 1, settings: settings)

    #expect(settings.speedRange.lowerBound <= settings.speedRange.upperBound)
    #expect(settings.sizeRange.lowerBound <= settings.sizeRange.upperBound)
    #expect(settings.brightnessRange.lowerBound <= settings.brightnessRange.upperBound)
    #expect(analysis.drama.levelFull > analysis.drama.levelStart)

    let spectrum = analysis.spectrum
    #expect(spectrum.bass.lowerBound < spectrum.bass.upperBound)
    #expect(spectrum.bass.upperBound == spectrum.mid.lowerBound)
    #expect(spectrum.mid.lowerBound < spectrum.mid.upperBound)
    #expect(spectrum.mid.upperBound == spectrum.high.lowerBound)
    #expect(spectrum.high.lowerBound < spectrum.high.upperBound)

    _ = tuning.restScene
}

@Test func everyTuningInRangeConvertsWithoutATrap() {
    expectValid(tuning { $0.range.lowerBound })
    expectValid(tuning { $0.range.upperBound })

    var random = SplitMix64(state: 51)
    for _ in 0 ..< 300 {
        expectValid(tuning { parameter in
            let unit = Double(random.next() >> 11) / Double(1 << 53)
            let range = parameter.range
            return range.lowerBound + unit * (range.upperBound - range.lowerBound)
        })
    }
}

@Test func storedValuesOutOfRangeOrNotFiniteConvertWithoutATrap() {
    var tuning = Tuning()
    tuning.dramaLevelFull = 0
    tuning.dramaLevelStart = 2
    tuning.sparkSpeedLow = .nan
    tuning.sparkSizeSmall = 1
    tuning.highTo = -.infinity
    tuning.bassToMid = 1_000_000
    tuning.normalizerWindow = -5
    tuning.beatFullFlux = 0
    tuning.referenceHalfLife = .infinity
    tuning.eyeScale = .nan
    expectValid(tuning)

    let analysis = tuning.analysis
    #expect(analysis.spectrum.high.upperBound == 12000)
    #expect(tuning.particleSettings.speedRange.lowerBound == 0.6)
    #expect(tuning.restScene.eyeScale == 0.9)
}

@Test func subscriptClampsWritesAndIgnoresValuesThatAreNotFinite() throws {
    let eyeScale = try parameter("eyeScale")
    var tuning = Tuning()

    tuning[eyeScale] = 5
    #expect(tuning.eyeScale == 1.2)
    tuning[eyeScale] = -1
    #expect(tuning.eyeScale == 0.3)
    tuning[eyeScale] = 0.5
    #expect(tuning.eyeScale == 0.5)
    #expect(tuning[eyeScale] == 0.5)

    tuning[eyeScale] = .nan
    #expect(tuning.eyeScale == 0.5)
    tuning[eyeScale] = .infinity
    #expect(tuning.eyeScale == 0.5)
    tuning[eyeScale] = -.infinity
    #expect(tuning.eyeScale == 0.5)
}

@Test func clampedIsTheIdentityInRangeAndReplacesValuesThatAreNotFinite() {
    let defaults = Tuning.defaults
    let clamped = defaults.clamped()
    #expect(clamped == defaults)
    for parameter in Tuning.parameters {
        #expect(
            clamped[parameter].bitPattern == defaults[parameter].bitPattern,
            "\(parameter.key)"
        )
    }

    var tuning = Tuning()
    tuning.hazeRadius = .nan
    tuning.silenceThreshold = -.infinity
    tuning.highTo = .infinity
    tuning.rayStrength = 7
    tuning.beatThresholdRatio = 0
    let fixed = tuning.clamped()
    #expect(fixed.hazeRadius == 0.10)
    #expect(fixed.silenceThreshold == -65)
    #expect(fixed.highTo == 12000)
    #expect(fixed.rayStrength == 1)
    #expect(fixed.beatThresholdRatio == 1)
}

// MARK: - Switches

@Test func theEffectsAreInThePanelsOrderWithTheirKeys() {
    #expect(Effect.allCases == [
        .glow, .rays, .sparks, .embers, .colourBand, .beams, .warp, .loudness, .pulse, .highs, .voice, .ceilings,
        .colour,
    ])
    #expect(Effect.allCases.map(\.key) == [
        "glowOn", "raysOn", "sparksOn", "embersOn", "colourBandOn", "beamsOn", "warpOn", "loudnessOn", "pulseOn",
        "highsOn", "voiceOn", "ceilingsOn", "colourOn",
    ])
    // Each group with an effect has the one of its own name, and the groups give them in order.
    #expect(TuningGroup.allCases.compactMap(\.effect) == Effect.allCases)
    for group in TuningGroup.allCases {
        if let effect = group.effect {
            #expect(effect.rawValue == group.rawValue)
        }
    }
    #expect([TuningGroup.eye, .rest, .bands, .normalisation, .beats, .drama].allSatisfy { $0.effect == nil })
}

@Test func everySwitchIsOnInTheDefaults() {
    for effect in Effect.allCases {
        #expect(Tuning.defaults[effect: effect], "\(effect)")
        #expect(Tuning()[effect: effect], "\(effect)")
    }
}

@Test func theSwitchesAreReadAndWrittenThroughTheSubscript() {
    for effect in Effect.allCases {
        var tuning = Tuning.defaults
        tuning[effect: effect] = false
        #expect(!tuning[effect: effect], "\(effect)")
        #expect(tuning != .defaults, "\(effect)")
        for other in Effect.allCases where other != effect {
            #expect(tuning[effect: other], "\(effect), \(other)")
        }
        tuning[effect: effect] = false
        #expect(!tuning[effect: effect], "\(effect)")
        tuning[effect: effect] = true
        #expect(tuning[effect: effect], "\(effect)")
        #expect(tuning == .defaults, "\(effect)")
    }
}

@Test func clampedKeepsTheSwitches() {
    var tuning = Tuning.defaults
    tuning[effect: .glow] = false
    tuning[effect: .pulse] = false
    tuning[effect: .colour] = false
    tuning.rayStrength = 7
    tuning.hazeRadius = .nan
    let clamped = tuning.clamped()
    for effect in Effect.allCases {
        #expect(clamped[effect: effect] == tuning[effect: effect], "\(effect)")
    }
    #expect(clamped.rayStrength == 1)

    var allOff = Tuning.defaults
    for effect in Effect.allCases {
        allOff[effect: effect] = false
    }
    #expect(allOff.clamped() == allOff)
}

/// The switches each parameter needs, as the design lists them; a parameter not here needs none.
private let expectedNeeds: [String: [Effect]] = [
    "sparkStrength": [.sparks], "sparkBirthRadius": [.sparks], "sparkAngularJitter": [.sparks],
    "sparkSpeedLow": [.sparks], "sparkSpeedHigh": [.sparks], "sparkSizeSmall": [.sparks],
    "sparkSizeLarge": [.sparks], "sparkBrightnessLow": [.sparks], "sparkBrightnessHigh": [.sparks],
    "sparkFadeInDistance": [.sparks], "sparkFadeOutStart": [.sparks], "sparkStreakTime": [.sparks],

    "emberShade": [.embers], "emberStrength": [.embers], "emberEmissionIdle": [.embers],
    "emberEmissionGain": [.embers], "emberBrightnessGain": [.embers], "emberMidCurve": [.embers],
    "emberSpeed": [.embers], "emberRise": [.embers], "emberWander": [.embers], "emberWanderRate": [.embers],
    "emberFlickerDepth": [.embers], "emberFlickerRate": [.embers], "emberLifetime": [.embers],
    "emberSize": [.embers],

    "colourBandHue": [.colourBand], "colourBandBrightness": [.colourBand], "colourBandStrength": [.colourBand],
    "colourBandWidth": [.colourBand], "colourBandSpeed": [.colourBand],
    "colourBandTrigger": [.colourBand, .highs], "colourBandInterval": [.colourBand, .highs],

    "beamBrightness": [.beams], "beamWidth": [.beams], "beamTail": [.beams], "beamSpeed": [.beams],
    "beamExitReach": [.beams], "beamSpeedGain": [.beams, .voice], "beamSustainRate": [.beams, .voice],
    "beamSustainLeast": [.beams, .voice], "beamSustainMost": [.beams, .voice],
    "beamAttackThreshold": [.beams, .voice], "beamAttackFull": [.beams, .voice],
    "beamAttackLeast": [.beams, .voice], "beamAttackMost": [.beams, .voice],
    "beamAttackMemory": [.beams, .voice], "beamAttackRelease": [.beams, .voice],
    "beamBurstSpread": [.beams, .voice],

    "ringWidth": [.warp, .pulse], "bulgeRadius": [.warp, .pulse],

    "loudnessCurve": [.loudness], "loudnessSmoothing": [.loudness], "loudnessSettle": [.loudness],
    "flowGain": [.loudness], "wobbleRate": [.warp], "wobbleIdle": [.warp], "wobbleGain": [.loudness, .warp],
    "glowGain": [.loudness, .glow], "rayLengthGain": [.loudness, .rays],

    "bassCurve": [.pulse], "breathSmoothing": [.pulse], "breathGain": [.pulse], "flashDecay": [.pulse],
    "bulgeGain": [.pulse, .warp], "bulgeDecay": [.pulse, .warp], "ringStrength": [.pulse, .warp], "ringStartRadius": [.pulse, .warp],
    "ringSpeed": [.pulse, .warp], "ringLifetime": [.pulse, .warp], "flashGain": [.pulse, .glow],
    "burstCount": [.pulse, .sparks],

    "highCurve": [.highs], "emissionIdle": [.sparks], "emissionGain": [.highs, .sparks],
    "sparkGain": [.highs, .sparks], "shimmerRate": [.rays], "shimmerIdle": [.rays], "shimmerGain": [.highs, .rays],

    "voiceOpenAt": [.voice], "voiceStayAt": [.voice], "voiceHold": [.voice], "voiceWindow": [.voice],

    "dramaWarp": [.ceilings, .warp], "dramaExpansion": [.ceilings], "dramaBand": [.ceilings, .colourBand],

    "hueRange": [.colour], "hueGain": [.colour], "hueSmoothing": [.colour],
    "eyeBrightnessGain": [.colour, .loudness], "eyeSaturationGain": [.colour, .loudness],
    "flashPale": [.colour, .pulse],
]

@Test func everyParameterNeedsTheSwitchesListed() {
    let keys = Set(Tuning.parameters.map(\.key))
    #expect(Set(expectedNeeds.keys).isSubset(of: keys))
    for parameter in Tuning.parameters {
        #expect(parameter.needs == expectedNeeds[parameter.key, default: []], "\(parameter.key)")
    }
    // The rows of the Glow and Rays groups set the static look, so they need no switch.
    for parameter in Tuning.parameters where [.eye, .glow, .rays].contains(parameter.group) {
        #expect(parameter.needs.isEmpty, "\(parameter.key)")
    }
    #expect(Tuning.parameters.filter { !$0.needs.isEmpty }.count == 92)
}

@Test func aParameterIsLiveOnlyWhileEverySwitchItNeedsIsOn() throws {
    for parameter in Tuning.parameters {
        #expect(Tuning.defaults.isLive(parameter), "\(parameter.key)")
    }

    var glowOff = Tuning.defaults
    glowOff[effect: .glow] = false
    #expect(!glowOff.isLive(try parameter("glowGain")))
    #expect(!glowOff.isLive(try parameter("flashGain")))
    #expect(glowOff.isLive(try parameter("haloStrength")))
    #expect(glowOff.isLive(try parameter("flowGain")))

    var warpOff = Tuning.defaults
    warpOff[effect: .warp] = false
    #expect(!warpOff.isLive(try parameter("ringWidth")))
    #expect(!warpOff.isLive(try parameter("wobbleIdle")))
    #expect(!warpOff.isLive(try parameter("dramaWarp")))
    #expect(warpOff.isLive(try parameter("dramaExpansion")))
    #expect(warpOff.isLive(try parameter("flowIdle")))

    // Every parameter is live exactly when each of its needs is on, one switch off at a time.
    for effect in Effect.allCases {
        var tuning = Tuning.defaults
        tuning[effect: effect] = false
        for parameter in Tuning.parameters {
            #expect(tuning.isLive(parameter) == !parameter.needs.contains(effect), "\(effect), \(parameter.key)")
        }
    }
}

// MARK: - Voice

@Test func theVoiceGroupHoldsTheGateAndTheClassifiersWindow() throws {
    let voice = Tuning.parameters.filter { $0.group == .voice }
    #expect(voice.map(\.key) == ["voiceOpenAt", "voiceStayAt", "voiceHold", "voiceWindow"])
    #expect(voice.map(\.label) == ["Gate opens at", "Gate stays open above", "Gate hold", "Classifier window"])
    #expect(voice.map(\.unit) == ["", "", "s", "s"])
    #expect(voice.map(\.range) == [0.05 ... 0.9, 0.02 ... 0.5, 0 ... 5, 0.5 ... 1.0])
    #expect(voice.map(\.defaultValue) == [0.25, 0.10, 2.5, 1.0])
    #expect(voice.allSatisfy { $0.needs == [.voice] })
    #expect(TuningGroup.voice.title == "Voice")
    #expect(TuningGroup.voice.effect == .voice)
    #expect(Effect.voice.key == "voiceOn")
    #expect(Tuning.defaults[effect: .voice])
    // Straight after the Highs, in the groups and in the switches.
    let highsGroup = try #require(TuningGroup.allCases.firstIndex(of: .highs))
    let highsEffect = try #require(Effect.allCases.firstIndex(of: .highs))
    #expect(TuningGroup.allCases.firstIndex(of: .voice) == highsGroup + 1)
    #expect(Effect.allCases.firstIndex(of: .voice) == highsEffect + 1)
}

@Test func theAnalysisCarriesTheVoiceValues() {
    var tuning = Tuning.defaults
    tuning.voiceOpenAt = 0.4
    tuning.voiceStayAt = 0.15
    tuning.voiceHold = 1.25
    tuning.voiceWindow = 0.5
    let analysis = tuning.analysis
    #expect(analysis.voiceGate == VoiceGate.Configuration(openAt: 0.4, stayAt: 0.15, hold: 1.25))
    #expect(analysis.voiceWindow == 0.5)
    #expect(Tuning.defaults.analysis.voiceGate == VoiceGate.Configuration())
    #expect(Tuning.defaults.analysis.voiceWindow == 1.0)

    // The switch is not part of the analysis.
    var off = Tuning.defaults
    off[effect: .voice] = false
    #expect(off.analysis == Tuning.defaults.analysis)
}
