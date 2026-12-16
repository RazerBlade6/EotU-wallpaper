import Foundation

/// The tuning as it is saved: a JSON object with one member per value, keyed by the parameter's key,
/// and one per switch, keyed by the effect's key.
extension Tuning {
    /// The tuning as a JSON object, one `"key": value` member per line, indented by two spaces, in
    /// the order of `Tuning.parameters`, followed by one `"key": true` or `"key": false` member per
    /// switch, in the order of `Effect.allCases`. The values are those of `clamped()`, each written
    /// as the shortest decimal that reads back to the same `Double`.
    ///
    /// With `changesOnly`, only the values that differ from their defaults and the switches that are
    /// off are written, and a tuning with none is `{}`. The text ends with a newline.
    public func jsonText(changesOnly: Bool = false) -> String {
        let tuning = clamped()
        let values = Self.parameters.compactMap { parameter -> String? in
            let value = tuning[keyPath: parameter.keyPath]
            if changesOnly && value == parameter.defaultValue {
                return nil
            }
            return "  \"\(parameter.key)\": \(value)"
        }
        let switches = Effect.allCases.compactMap { effect -> String? in
            let isOn = tuning[effect: effect]
            if changesOnly && isOn == Tuning.defaults[effect: effect] {
                return nil
            }
            return "  \"\(effect.key)\": \(isOn)"
        }
        let members = values + switches
        guard !members.isEmpty else { return "{}\n" }
        return "{\n" + members.joined(separator: ",\n") + "\n}\n"
    }

    /// The tuning `data` holds, or `nil` if it is not a JSON object.
    ///
    /// It starts from the defaults. Each member whose key is a parameter's key and whose value is a
    /// finite JSON number is written through the subscript, so it is held to the parameter's range;
    /// each member whose key is a switch's key and whose value is a JSON boolean sets that switch;
    /// every other member is ignored.
    public static func decoding(_ data: Data) -> Tuning? {
        guard let members = try? JSONDecoder().decode([String: JSONMember].self, from: data) else {
            return nil
        }
        var tuning = Tuning.defaults
        for parameter in parameters {
            if case let .number(value) = members[parameter.key], value.isFinite {
                tuning[parameter] = value
            }
        }
        for effect in Effect.allCases {
            if case let .boolean(isOn) = members[effect.key] {
                tuning[effect: effect] = isOn
            }
        }
        return tuning
    }
}

/// One member's value in a saved tuning: a number, a boolean, or anything else, which is ignored.
private enum JSONMember: Decodable {
    case number(Double)
    case boolean(Bool)
    case other

    /// Never throws: a value that is neither a number nor a boolean (a string, null, an array or an
    /// object), or a number that does not fit in a `Double`, is `.other`. A boolean is never read
    /// as a number, nor a number as a boolean.
    init(from decoder: any Decoder) {
        guard let container = try? decoder.singleValueContainer() else {
            self = .other
            return
        }
        if let value = try? container.decode(Bool.self) {
            self = .boolean(value)
        } else if let value = try? container.decode(Double.self) {
            self = .number(value)
        } else {
            self = .other
        }
    }
}
