import Foundation

/// The tuning as it is saved: a JSON object with one member per value, keyed by the parameter's key.
extension Tuning {
    /// The tuning as a JSON object, one `"key": value` member per line, indented by two spaces, in
    /// the order of `Tuning.parameters`. The values are those of `clamped()`, each written as the
    /// shortest decimal that reads back to the same `Double`.
    ///
    /// With `changesOnly`, only the values that differ from their defaults are written, and a tuning
    /// with none is `{}`. The text ends with a newline.
    public func jsonText(changesOnly: Bool = false) -> String {
        let tuning = clamped()
        let members = Self.parameters.compactMap { parameter -> String? in
            let value = tuning[keyPath: parameter.keyPath]
            if changesOnly && value == parameter.defaultValue {
                return nil
            }
            return "  \"\(parameter.key)\": \(value)"
        }
        guard !members.isEmpty else { return "{}\n" }
        return "{\n" + members.joined(separator: ",\n") + "\n}\n"
    }

    /// The tuning `data` holds, or `nil` if it is not a JSON object.
    ///
    /// It starts from the defaults. Each member whose key is a parameter's key and whose value is a
    /// finite JSON number is written through the subscript, so it is held to the parameter's range;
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
        return tuning
    }
}

/// One member's value in a saved tuning: a number, or anything else, which is ignored.
private enum JSONMember: Decodable {
    case number(Double)
    case other

    /// Never throws: a value that is not a number (a boolean, a string, null, an array or an object),
    /// or a number that does not fit in a `Double`, is `.other`.
    init(from decoder: any Decoder) {
        if let container = try? decoder.singleValueContainer(),
           let value = try? container.decode(Double.self) {
            self = .number(value)
        } else {
            self = .other
        }
    }
}
