import Foundation

public struct ParsedCorrection: Equatable {
    public var preampDb: Double
    public var filters: [EQFilter]
}

public enum ParseError: Error, Equatable {
    case tooLarge
    case notText
    case noFilters
    case tooManyFilters(Int)
}

/// Parses the AutoEq / Equalizer APO "ParametricEQ.txt" format:
///
///     Preamp: -6.5 dB
///     Filter 1: ON LSC Fc 105 Hz Gain -2.5 dB Q 0.70
///
/// Lenient by design: a line it cannot read is skipped, never fatal. Only
/// input that is unusable as a whole is rejected.
public enum ParametricEQParser {
    public static let maxBytes = 65536

    public static func parse(_ data: Data) throws -> ParsedCorrection {
        guard data.count <= maxBytes else { throw ParseError.tooLarge }
        guard var text = String(data: data, encoding: .utf8) else { throw ParseError.notText }
        if text.hasPrefix("\u{FEFF}") { text.removeFirst() }

        var preamp = 0.0
        var filters: [EQFilter] = []
        // `split` on Character treats "\r\n" as one newline, so CRLF needs no special case.
        for line in text.split(whereSeparator: \.isNewline) {
            let tokens = line.split(whereSeparator: { $0 == " " || $0 == "\t" }).map(String.init)
            guard let first = tokens.first?.lowercased() else { continue }
            if first == "preamp:" {
                if let value = tokens.dropFirst().first.flatMap(Double.init), value.isFinite {
                    preamp = FilterLimits.clamp(value, to: FilterLimits.preamp)
                }
            } else if first.hasPrefix("filter") {
                if let filter = parseFilter(tokens) { filters.append(filter) }
            }
        }
        guard !filters.isEmpty else { throw ParseError.noFilters }
        guard filters.count <= FilterBudget.limit else {
            throw ParseError.tooManyFilters(filters.count)
        }
        return ParsedCorrection(preampDb: preamp, filters: filters)
    }

    /// `Filter 1: ON PK Fc 100 Hz Gain 2 dB Q 1`. Nil for OFF filters and anything unreadable.
    private static func parseFilter(_ tokens: [String]) -> EQFilter? {
        // Skip "Filter", an optional number and the "N:" label up to the ON/OFF state.
        guard
            let stateIndex = tokens.firstIndex(where: { ["ON", "OFF"].contains($0.uppercased()) }),
            stateIndex + 1 < tokens.count, tokens[stateIndex].uppercased() == "ON",
            let type = filterType(tokens[stateIndex + 1])
        else { return nil }

        var freq: Double?
        var gain = 0.0
        var q = FilterLimits.neutralQ
        var index = stateIndex + 2
        while index + 1 < tokens.count {
            let value = Double(tokens[index + 1])
            switch tokens[index].lowercased() {
            case "fc": freq = value ?? freq
            case "gain": gain = value ?? gain
            case "q": q = value ?? q
            default: break
            }
            index += 1
        }
        guard let freq, freq.isFinite, gain.isFinite, q.isFinite else { return nil }
        return EQFilter(
            type: type,
            freq: FilterLimits.clamp(freq, to: FilterLimits.freq),
            gain: type == .lowPass || type == .highPass
                ? 0 : FilterLimits.clamp(gain, to: FilterLimits.gain),
            q: FilterLimits.clamp(q, to: FilterLimits.q),
            enabled: true)
    }

    private static func filterType(_ token: String) -> FilterType? {
        switch token.uppercased() {
        case "PK", "PEQ": return .peak
        case "LSC", "LS": return .lowShelf
        case "HSC", "HS": return .highShelf
        case "LPQ", "LP": return .lowPass
        case "HPQ", "HP": return .highPass
        default: return nil
        }
    }
}
