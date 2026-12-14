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
    #expect(members.count == 90)
    #expect(Set(members.keys) == Set(Tuning.parameters.map(\.key)))

    var searchFrom = text.startIndex
    for parameter in Tuning.parameters {
        let found = try #require(text.range(of: "\"\(parameter.key)\":", range: searchFrom ..< text.endIndex))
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
