import EyeCore
import Foundation
import Testing

/// A tuning with every value at a seeded random place within its range.
private func randomTuning(seed: UInt64) -> Tuning {
    var random = SplitMix64(state: seed)
    var tuning = Tuning()
    for parameter in Tuning.parameters {
        let unit = Double(random.next() >> 11) / Double(1 << 53)
        let range = parameter.range
        tuning[parameter] = range.lowerBound + unit * (range.upperBound - range.lowerBound)
    }
    return tuning
}

/// `text` parsed as a JSON object, or `nil`.
private func object(_ text: String) -> [String: Any]? {
    (try? JSONSerialization.jsonObject(with: Data(text.utf8))) as? [String: Any]
}

private func parameter(_ key: String) throws -> TuningParameter {
    try #require(Tuning.parameters.first { $0.key == key })
}

@Test func theTuningSurvivesARoundTripThroughJSON() {
    for seed in UInt64(1) ... 20 {
        let tuning = randomTuning(seed: seed)
        #expect(Tuning.decoding(Data(tuning.jsonText().utf8)) == tuning)
        #expect(Tuning.decoding(Data(tuning.jsonText(changesOnly: true).utf8)) == tuning)
    }
}

@Test func changesOnlyWritesOnlyTheChangedValues() throws {
    #expect(Tuning.defaults.jsonText(changesOnly: true) == "{}\n")

    var tuning = Tuning.defaults
    tuning.eyeScale = 1.2
    let members = try #require(object(tuning.jsonText(changesOnly: true)))
    #expect(members.count == 1)
    #expect((members["eyeScale"] as? NSNumber)?.doubleValue == 1.2)
}

@Test func theFullTextHasEveryKeyInTheParametersOrder() throws {
    let text = Tuning.defaults.jsonText()
    let members = try #require(object(text))
    #expect(members.count == 135)
    #expect(Set(members.keys) == Set(Tuning.parameters.map(\.key) + Effect.allCases.map(\.key)))

    var searchFrom = text.startIndex
    for key in Tuning.parameters.map(\.key) + Effect.allCases.map(\.key) {
        let found = try #require(text.range(of: "\"\(key)\":", range: searchFrom ..< text.endIndex))
        searchFrom = found.upperBound
    }
    #expect(text.hasSuffix("}\n"))
}

@Test func decodingIgnoresWhatIsNotANumberForAKnownKey() throws {
    let eyeScale = try parameter("eyeScale")
    let flowGain = try parameter("flowGain")
    let hueRange = try parameter("hueRange")
    let ringSpeed = try parameter("ringSpeed")

    let json = """
        {
          "unknownKey": 0.5,
          "eyeScale": "1.1",
          "flowGain": true,
          "hueRange": null,
          "ringSpeed": [1]
        }
        """
    #expect(Tuning.decoding(Data(json.utf8)) == .defaults)
    let decoded = try #require(Tuning.decoding(Data(json.utf8)))
    #expect(decoded[eyeScale] == eyeScale.defaultValue)
    #expect(decoded[flowGain] == flowGain.defaultValue)
    #expect(decoded[hueRange] == hueRange.defaultValue)
    #expect(decoded[ringSpeed] == ringSpeed.defaultValue)
}

@Test func decodingHoldsValuesToTheirRanges() throws {
    let eyeScale = try parameter("eyeScale")
    let ringSpeed = try parameter("ringSpeed")
    let decoded = try #require(Tuning.decoding(Data(#"{"eyeScale": 50, "ringSpeed": -3}"#.utf8)))
    #expect(decoded.eyeScale == eyeScale.range.upperBound)
    #expect(decoded.ringSpeed == ringSpeed.range.lowerBound)
}

@Test func decodingWhatIsNotAJSONObjectGivesNil() {
    #expect(Tuning.decoding(Data("not json".utf8)) == nil)
    #expect(Tuning.decoding(Data("[1, 2]".utf8)) == nil)
    #expect(Tuning.decoding(Data("{}".utf8)) == .defaults)
}

// MARK: - Switches

/// `tuning` with the switches of `effects` off.
private func switchedOff(_ effects: [Effect], in tuning: Tuning = .defaults) -> Tuning {
    var tuning = tuning
    for effect in effects {
        tuning[effect: effect] = false
    }
    return tuning
}

@Test func theSwitchesSurviveARoundTripThroughJSON() {
    var random = SplitMix64(state: 77)
    for seed in UInt64(1) ... 20 {
        let off = Effect.allCases.filter { _ in random.next() & 1 == 0 }
        let tuning = switchedOff(off, in: randomTuning(seed: seed))
        #expect(Tuning.decoding(Data(tuning.jsonText().utf8)) == tuning)
        #expect(Tuning.decoding(Data(tuning.jsonText(changesOnly: true).utf8)) == tuning)
    }
    let allOff = switchedOff(Effect.allCases)
    #expect(Tuning.decoding(Data(allOff.jsonText().utf8)) == allOff)
    #expect(Tuning.decoding(Data(allOff.jsonText(changesOnly: true).utf8)) == allOff)
}

@Test func changesOnlyWritesOnlyTheSwitchesThatAreOff() throws {
    let tuning = switchedOff([.glow, .colour])
    let text = tuning.jsonText(changesOnly: true)
    #expect(text == "{\n  \"glowOn\": false,\n  \"colourOn\": false\n}\n")
    let members = try #require(object(text))
    #expect(members.count == 2)
    #expect(members["glowOn"] as? Bool == false)
    #expect(members["colourOn"] as? Bool == false)

    var mixed = switchedOff([.sparks])
    mixed.eyeScale = 1.2
    #expect(mixed.jsonText(changesOnly: true) == "{\n  \"eyeScale\": 1.2,\n  \"sparksOn\": false\n}\n")
}

@Test func theFullTextListsEverySwitchAfterTheValues() throws {
    let text = Tuning.defaults.jsonText()
    #expect(text.hasSuffix(
        "  \"glowOn\": true,\n  \"raysOn\": true,\n  \"sparksOn\": true,\n  \"embersOn\": true,\n"
            + "  \"colourBandOn\": true,\n  \"beamsOn\": true,\n  \"warpOn\": true,\n  \"loudnessOn\": true,\n"
            + "  \"pulseOn\": true,\n  \"highsOn\": true,\n  \"voiceOn\": true,\n  \"ceilingsOn\": true,\n"
            + "  \"colourOn\": true\n}\n"
    ))
    let members = try #require(object(text))
    for effect in Effect.allCases {
        #expect(members[effect.key] as? Bool == true, "\(effect)")
    }

    let off = try #require(object(switchedOff([.rays, .highs]).jsonText()))
    #expect(off.count == 135)
    for effect in Effect.allCases {
        #expect(off[effect.key] as? Bool == ![.rays, .highs].contains(effect), "\(effect)")
    }
}

@Test func decodingSetsTheSwitchesFromBooleans() throws {
    let json = #"{"glowOn": false, "raysOn": true, "pulseOn": false, "eyeScale": 1.1}"#
    let decoded = try #require(Tuning.decoding(Data(json.utf8)))
    var expected = switchedOff([.glow, .pulse])
    expected.eyeScale = 1.1
    #expect(decoded == expected)
}

@Test func decodingIgnoresWhatIsNotABooleanForASwitch() throws {
    let json = """
        {
          "glowOn": 0,
          "raysOn": 1,
          "sparksOn": "false",
          "warpOn": null,
          "loudnessOn": [false],
          "pulseOn": {"on": false},
          "highsOn": 0.0,
          "eyeScale": false,
          "flowGain": true
        }
        """
    #expect(Tuning.decoding(Data(json.utf8)) == .defaults)
}
