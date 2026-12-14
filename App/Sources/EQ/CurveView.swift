import SwiftUI

/// The response graph: grid, the correction alone (dashed), the combined
/// curve with its glow and fill, and the selected layer's points. It only
/// draws; the curves come from `CurveModel` (computed off the main thread)
/// and touches go through `CurveGestureSurface` to the model.
struct CurveView: View {
    @ObservedObject var model: AppModel
    @ObservedObject var curve: CurveModel
    /// The point whose long-press menu (Type, Delete) is open.
    @State private var menuIndex: Int?

    var body: some View {
        GeometryReader { proxy in
            let size = proxy.size
            ZStack {
                Canvas { context, size in draw(in: &context, size: size) }
                    // Nothing plays while this output's switch is off.
                    .opacity(model.enabled ? 1 : 0.4)
                CurveGestureSurface(model: model, size: size) { index in menuIndex = index }
            }
        }
        .confirmationDialog(menuTitle, isPresented: menuShown, titleVisibility: .visible) {
            if let index = menuIndex {
                ForEach(FilterType.allCases, id: \.self) { type in
                    Button(EQText.typeName(type)) { model.setType(index, type: type) }
                }
                Button("Delete", role: .destructive) { model.deletePoint(index) }
            }
        }
        .accessibilityElement()
        .accessibilityLabel("EQ curve")
        .accessibilityValue(EQText.filterCount(model.selectedLayerFilters.count))
    }

    private var menuShown: Binding<Bool> {
        Binding(get: { menuIndex != nil }, set: { if !$0 { menuIndex = nil } })
    }

    private var menuTitle: String {
        guard let index = menuIndex, model.selectedLayerFilters.indices.contains(index) else {
            return "Point"
        }
        return EQText.title(model.selectedLayerFilters[index])
    }

    // MARK: - Drawing

    private static let labelHeight: CGFloat = 14
    private static let gridColor = Color.white.opacity(0.07)

    private func draw(in context: inout GraphicsContext, size: CGSize) {
        guard size.width > 0, size.height > 0 else { return }
        drawGrid(in: &context, size: size)
        if let correction = curve.correctionOnly {
            context.stroke(
                path(correction, size: size), with: .color(Theme.secondaryAccent),
                style: StrokeStyle(lineWidth: 1.5, dash: [4, 4]))
        }
        drawCombined(in: &context, size: size)
        drawPoints(in: &context, size: size)
    }

    private func drawGrid(in context: inout GraphicsContext, size: CGSize) {
        var grid = Path()
        for db in [12.0, -12.0] {
            let y = CurveMath.y(forDb: db, height: Double(size.height))
            grid.move(to: CGPoint(x: 0, y: y))
            grid.addLine(to: CGPoint(x: Double(size.width), y: y))
        }
        for freq in CurveMath.gridFrequencies {
            let x = CurveMath.x(forFreq: freq, width: Double(size.width))
            grid.move(to: CGPoint(x: x, y: 0))
            grid.addLine(to: CGPoint(x: x, y: Double(size.height)))
        }
        context.stroke(grid, with: .color(Self.gridColor), lineWidth: 1)

        var zero = Path()
        let zeroY = CurveMath.y(forDb: 0, height: Double(size.height))
        zero.move(to: CGPoint(x: 0, y: zeroY))
        zero.addLine(to: CGPoint(x: Double(size.width), y: zeroY))
        context.stroke(zero, with: .color(Color.white.opacity(0.18)), lineWidth: 1)

        for (freq, label) in zip(CurveMath.gridFrequencies, CurveMath.gridLabels) {
            let x = CurveMath.x(forFreq: freq, width: Double(size.width))
            context.draw(
                Text(label).font(.system(size: 9)).foregroundColor(Color.white.opacity(0.35)),
                at: CGPoint(x: x + 3, y: size.height - 3), anchor: .bottomLeading)
        }
    }

    private func drawCombined(in context: inout GraphicsContext, size: CGSize) {
        let line = path(curve.combined, size: size)

        var fill = line
        fill.addLine(to: CGPoint(x: size.width, y: size.height))
        fill.addLine(to: CGPoint(x: 0, y: size.height))
        fill.closeSubpath()
        context.fill(
            fill,
            with: .linearGradient(
                Gradient(colors: [Theme.accent.opacity(0.45), Theme.accent.opacity(0)]),
                startPoint: .zero, endPoint: CGPoint(x: 0, y: size.height)))

        // The glow: a wider, blurred copy at 40 % opacity under the line.
        context.drawLayer { glow in
            glow.addFilter(.blur(radius: 4))
            glow.opacity = 0.4
            glow.stroke(line, with: Theme.soundShading(width: size.width), lineWidth: 7)
        }
        context.stroke(
            line, with: Theme.soundShading(width: size.width),
            style: StrokeStyle(lineWidth: 2.5, lineCap: .round, lineJoin: .round))
    }

    private func drawPoints(in context: inout GraphicsContext, size: CGSize) {
        for (index, filter) in model.selectedLayerFilters.enumerated() {
            let center = CurveMath.point(of: filter, in: size)
            let selected = index == model.selectedFilterIndex
            let radius: CGFloat = selected ? 8 : 6
            let dot = Path(
                ellipseIn: CGRect(
                    x: center.x - radius, y: center.y - radius, width: radius * 2,
                    height: radius * 2))
            context.fill(dot, with: .color(Color.white.opacity(filter.enabled ? 1 : 0.35)))
            if selected {
                context.stroke(dot, with: .color(Theme.accent), lineWidth: 4)
            }
        }
    }

    private func path(_ db: [Double], size: CGSize) -> Path {
        var path = Path()
        for (index, (freq, value)) in zip(curve.freqs, db).enumerated() {
            let point = CGPoint(
                x: CurveMath.x(forFreq: freq, width: Double(size.width)),
                y: CurveMath.y(forDb: value, height: Double(size.height)))
            if index == 0 { path.move(to: point) } else { path.addLine(to: point) }
        }
        return path
    }
}
