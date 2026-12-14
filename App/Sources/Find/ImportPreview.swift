import SwiftUI

/// What was parsed, ready to apply: the correction's curve alone, its filter
/// count and preamp, and the fields stored with it (the rig, for an AutoEq
/// result, is shown but not editable). It only displays; the
/// curve is computed off the main thread by `CurveModel`, like the EQ screen's.
struct ImportPreview: View {
    let parsed: ParsedCorrection
    @Binding var modelName: String
    @Binding var source: String
    let rig: String?
    let applyTitle: String
    let apply: () -> Void

    @StateObject private var curve = CurveModel(executor: DispatchWorkExecutor())

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            PreviewCurve(curve: curve)
                .frame(height: 150)
                .accessibilityElement()
                .accessibilityLabel("Preview of the correction curve")
            Text(summary)
                .font(.system(size: 12, weight: .medium))
                .foregroundColor(Theme.secondaryAccent)
            field(
                "Model name (optional)",
                text: $modelName.limited(to: TextLimits.correctionText))
            field("Source", text: $source.limited(to: TextLimits.correctionText))
            if let rig {
                Text("Measured on \(rig)").font(.system(size: 11)).opacity(0.6)
            }
            Button(action: apply) {
                Text(applyTitle)
                    .font(.system(size: 15, weight: .semibold))
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 12)
                    .background(
                        RoundedRectangle(cornerRadius: 12, style: .continuous).fill(Theme.accent)
                    )
                    .foregroundColor(.white)
            }
            .buttonStyle(.plain)
        }
        .padding(12)
        .timbreCard()
        .onAppear(perform: updateCurve)
        .onChange(of: parsed) { _ in updateCurve() }
    }

    private var summary: String {
        "\(EQText.filterCount(parsed.filters.count)) · preamp \(EQText.gain(parsed.preampDb))"
    }

    private func field(_ title: String, text: Binding<String>) -> some View {
        VStack(alignment: .leading, spacing: 3) {
            Text(title).font(.system(size: 11)).opacity(0.6)
            TextField(title, text: text)
                .textFieldStyle(.plain)
                .disableAutocorrection(true)
                .padding(10)
                .background(
                    RoundedRectangle(cornerRadius: 10, style: .continuous)
                        .fill(Color.white.opacity(0.08)))
        }
    }

    private func updateCurve() {
        curve.update(correction: parsed.filters, sound: [])
    }
}

/// The grid and the correction's dashed line (#b9b0ff, as on the EQ screen).
private struct PreviewCurve: View {
    @ObservedObject var curve: CurveModel

    var body: some View {
        Canvas { context, size in
            guard size.width > 0, size.height > 0 else { return }
            var grid = Path()
            for db in [12.0, 0, -12.0] {
                let y = CurveMath.y(forDb: db, height: Double(size.height))
                grid.move(to: CGPoint(x: 0, y: y))
                grid.addLine(to: CGPoint(x: Double(size.width), y: y))
            }
            for freq in CurveMath.gridFrequencies {
                let x = CurveMath.x(forFreq: freq, width: Double(size.width))
                grid.move(to: CGPoint(x: x, y: 0))
                grid.addLine(to: CGPoint(x: x, y: Double(size.height)))
            }
            context.stroke(grid, with: .color(Color.white.opacity(0.07)), lineWidth: 1)
            for (freq, label) in zip(CurveMath.gridFrequencies, CurveMath.gridLabels) {
                let x = CurveMath.x(forFreq: freq, width: Double(size.width))
                context.draw(
                    Text(label).font(.system(size: 9)).foregroundColor(Color.white.opacity(0.35)),
                    at: CGPoint(x: x + 3, y: size.height - 3), anchor: .bottomLeading)
            }
            guard let db = curve.correctionOnly else { return }
            var line = Path()
            for (index, (freq, value)) in zip(curve.freqs, db).enumerated() {
                let point = CGPoint(
                    x: CurveMath.x(forFreq: freq, width: Double(size.width)),
                    y: CurveMath.y(forDb: value, height: Double(size.height)))
                if index == 0 { line.move(to: point) } else { line.addLine(to: point) }
            }
            context.stroke(
                line, with: .color(Theme.secondaryAccent),
                style: StrokeStyle(lineWidth: 1.5, dash: [4, 4]))
        }
    }
}
