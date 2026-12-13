import Foundation

#if canImport(GEQCore)
    import GEQCore
#endif

/// Runs the C engine to get the curve that will actually play: the same
/// `geq_profile_resolve` the publisher uses, then the configured chain's response.
public enum EngineBridge {
    public static let sampleRate = 48000.0

    /// dB response at each of `freqs`. Correction and Sound are merged exactly as
    /// the publisher does (if they exceed 24 filters the Sound layer is dropped).
    public static func responseDb(
        correction: [EQFilter], correctionPreamp: Double, sound: [EQFilter], autoPreamp: Bool,
        manualPreamp: Double, at freqs: [Double]
    ) -> [Double] {
        guard
            var chain = configuredChain(
                correction: correction, correctionPreamp: correctionPreamp, sound: sound,
                autoPreamp: autoPreamp, manualPreamp: manualPreamp)
        else { return freqs.map { _ in 0 } }
        return freqs.map { geq_chain_response_db(&chain, $0) }
    }

    /// The shape the filters give, without the preamp: the response of the
    /// chain that will play, less its output gain, which only sets the level.
    /// This is what the EQ screen draws, so a filter's dot sits on the curve
    /// at its own gain whatever the preamp setting. The daemons' gain cap is
    /// applied first; it lowers the preamp before it scales any gain, so the
    /// shape changes only when the cap has to scale gains (or disables a
    /// config it cannot cap, drawn flat).
    public static func shapeDb(correction: [EQFilter], sound: [EQFilter], at freqs: [Double])
        -> [Double]
    {
        guard
            var chain = configuredChain(
                correction: correction, correctionPreamp: 0, sound: sound, autoPreamp: false,
                manualPreamp: 0)
        else { return freqs.map { _ in 0 } }
        let levelDb = chain.output_gain > 0 ? 20 * log10(chain.output_gain) : 0
        return freqs.map { geq_chain_response_db(&chain, $0) - levelDb }
    }

    /// The chain the daemons would build at 48 kHz; nil when the capped config is disabled.
    private static func configuredChain(
        correction: [EQFilter], correctionPreamp: Double, sound: [EQFilter], autoPreamp: Bool,
        manualPreamp: Double
    ) -> geq_chain? {
        // An empty or all-disabled correction is ignored with its preamp (docs/STORE.md).
        var correctionSet = filterSet(correction)
        let hasCorrection = correctionSet.count > 0
        correctionSet.preamp_db = correctionPreamp
        let soundSet = filterSet(sound)

        var config = geq_config()
        withUnsafePointer(to: correctionSet) { correctionPointer in
            withUnsafePointer(to: soundSet) { soundPointer in
                var input = geq_profile_input()
                input.enabled = 1
                input.profile_enabled = 1
                input.auto_preamp = autoPreamp ? 1 : 0
                input.manual_preamp_db = manualPreamp
                input.target = GEQ_TARGET_AUTO
                input.process_audiomxd = 1
                input.process_mediaserverd = 1
                input.correction = hasCorrection ? correctionPointer : nil
                input.sound = soundPointer
                _ = geq_profile_resolve(&input, &config)
            }
        }

        // The daemons cap the merged peak + preamp on what they receive; do the same so
        // what is drawn is what plays. A config that cannot be capped is disabled.
        _ = geq_config_limit_gain(&config, GEQ_MAX_PEAK_GAIN_DB)
        guard config.enabled != 0 else { return nil }

        var chain = geq_chain()
        geq_chain_reset(&chain)
        geq_chain_configure(&chain, &config.eq, sampleRate)
        return chain
    }

    /// `count` frequencies spaced evenly on a log axis from 20 Hz to 20 kHz.
    public static func logFrequencies(count: Int) -> [Double] {
        guard count > 0 else { return [] }
        guard count > 1 else { return [CurveMath.minFreq] }
        let ratio = CurveMath.maxFreq / CurveMath.minFreq
        return (0..<count).map { CurveMath.minFreq * pow(ratio, Double($0) / Double(count - 1)) }
    }

    /// The enabled filters as a C filter set (at most `GEQ_MAX_FILTERS`; extra ones are cut off).
    private static func filterSet(_ filters: [EQFilter]) -> geq_filter_set {
        var set = geq_filter_set()
        let active = filters.filter(\.enabled).prefix(Int(GEQ_MAX_FILTERS))
        set.count = Int32(active.count)
        withUnsafeMutableBytes(of: &set.filters) { raw in
            let slots = raw.bindMemory(to: geq_filter.self)
            for (index, filter) in active.enumerated() {
                slots[index] = geq_filter(
                    type: filter.type.cType, freq_hz: filter.freq, gain_db: filter.gain, q: filter.q
                )
            }
        }
        return set
    }
}

extension FilterType {
    fileprivate var cType: geq_filter_type {
        switch self {
        case .peak: return GEQ_FILTER_PEAK
        case .lowShelf: return GEQ_FILTER_LOW_SHELF
        case .highShelf: return GEQ_FILTER_HIGH_SHELF
        case .lowPass: return GEQ_FILTER_LOW_PASS
        case .highPass: return GEQ_FILTER_HIGH_PASS
        }
    }
}
