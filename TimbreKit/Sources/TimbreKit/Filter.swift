import CoreFoundation
import Foundation

/// The filter kinds the engine supports. Raw values are the AutoEq / store spellings.
public enum FilterType: String, CaseIterable, Codable {
    case peak = "PK"
    case lowShelf = "LSC"
    case highShelf = "HSC"
    case lowPass = "LP"
    case highPass = "HP"
}

/// The value ranges of a filter. Mirror `Shared/geq_dsp.h`; docs/STORE.md is the contract.
public enum FilterLimits {
    public static let freq: ClosedRange<Double> = 20...20000
    public static let gain: ClosedRange<Double> = -24...24
    public static let q: ClosedRange<Double> = 0.1...10
    public static let preamp: ClosedRange<Double> = -25.5...25.5
    public static let neutralQ = 0.7071

    static func clamp(_ value: Double, to range: ClosedRange<Double>) -> Double {
        min(max(value, range.lowerBound), range.upperBound)
    }
}

/// One parametric filter, as stored in a preset or a correction.
public struct EQFilter: Equatable, Codable {
    public var type: FilterType
    public var freq: Double
    public var gain: Double
    public var q: Double
    public var enabled: Bool

    public init(type: FilterType, freq: Double, gain: Double, q: Double, enabled: Bool = true) {
        self.type = type
        self.freq = freq
        self.gain = gain
        self.q = q
        self.enabled = enabled
    }

    /// Decodes a filter dict with the rules of docs/STORE.md ("Filter dict"):
    /// `type` and `freq` are required, `gain` defaults to 0, `q` to 0.7071,
    /// `enabled` to true; values are clamped. A wrong-typed or non-finite field
    /// gives nil. A disabled filter is kept (with `enabled == false`) so an
    /// editor can show it; the engine skips it.
    public init?(dict: [String: Any]) {
        guard let typeString = dict["type"] as? String, let type = FilterType(rawValue: typeString),
            case .value(let freq) = Field(dict["freq"]),
            let gain = Field(dict["gain"]).optionalValue,
            let q = Field(dict["q"]).optionalValue
        else { return nil }

        var enabled = true
        if let raw = dict["enabled"] {
            guard let number = raw as? NSNumber, CFGetTypeID(number) == CFBooleanGetTypeID() else {
                return nil
            }
            enabled = number.boolValue
        }
        self.init(
            type: type,
            freq: FilterLimits.clamp(freq, to: FilterLimits.freq),
            gain: FilterLimits.clamp(gain ?? 0, to: FilterLimits.gain),
            q: FilterLimits.clamp(q ?? FilterLimits.neutralQ, to: FilterLimits.q),
            enabled: enabled)
    }

    private enum CodingKeys: String, CodingKey {
        case type, freq, gain, q, enabled
    }

    /// Decodes like `init?(dict:)`: values are clamped and non-finite numbers are rejected.
    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        let values = try [
            container.decode(Double.self, forKey: .freq),
            container.decode(Double.self, forKey: .gain),
            container.decode(Double.self, forKey: .q),
        ]
        guard values.allSatisfy(\.isFinite) else {
            throw DecodingError.dataCorrupted(
                .init(codingPath: decoder.codingPath, debugDescription: "non-finite filter value"))
        }
        self.init(
            type: try container.decode(FilterType.self, forKey: .type),
            freq: FilterLimits.clamp(values[0], to: FilterLimits.freq),
            gain: FilterLimits.clamp(values[1], to: FilterLimits.gain),
            q: FilterLimits.clamp(values[2], to: FilterLimits.q),
            enabled: try container.decode(Bool.self, forKey: .enabled))
    }

    public var dict: [String: Any] {
        ["type": type.rawValue, "freq": freq, "gain": gain, "q": q, "enabled": enabled]
    }

    /// A numeric dict field: absent, present but unusable, or a finite number.
    private enum Field {
        case missing
        case invalid
        case value(Double)

        init(_ raw: Any?) {
            guard let raw else {
                self = .missing
                return
            }
            if let number = raw as? NSNumber, number.doubleValue.isFinite {
                self = .value(number.doubleValue)
            } else {
                self = .invalid
            }
        }

        /// `.some(nil)` for a missing field, `.some(value)` for a number, `nil` for an invalid one.
        var optionalValue: Double?? {
            switch self {
            case .missing: return .some(nil)
            case .value(let value): return .some(value)
            case .invalid: return nil
            }
        }
    }
}
