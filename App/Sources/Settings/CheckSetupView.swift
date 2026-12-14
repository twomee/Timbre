import SwiftUI

/// "Check my setup": asks the audio daemons how they are doing and shows the
/// advice. The first visit runs a check; "Check again" runs another.
struct CheckSetupView: View {
    @ObservedObject var model: AppModel
    @ObservedObject var check: CheckSetupModel

    var body: some View {
        ZStack {
            Theme.background.ignoresSafeArea()
            ScrollView {
                VStack(alignment: .leading, spacing: 10) {
                    result
                    Button(action: run) {
                        Text(check.isRunning ? "Checking…" : "Check again")
                            .font(.system(size: 14, weight: .semibold))
                            .frame(maxWidth: .infinity)
                            .padding(12)
                    }
                    .disabled(check.isRunning)
                    .foregroundColor(Theme.accent)
                    .timbreCard()
                    Text(
                        "Asks audiomxd and mediaserverd for their status. Nothing is sent anywhere."
                    )
                    .font(.system(size: 11))
                    .opacity(0.6)
                }
                .padding(.horizontal, 14)
                .padding(.vertical, 8)
            }
        }
        .navigationTitle("Check my setup")
        .navigationBarTitleDisplayMode(.inline)
        .onAppear { if check.state == .idle { run() } }
    }

    @ViewBuilder
    private var result: some View {
        switch check.state {
        case .idle, .running:
            HStack(spacing: 10) {
                ProgressView()
                Text("Asking the audio daemons…").font(.system(size: 13))
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(12)
            .timbreCard()
        case .busy:
            AdviceRow(
                line: AdviceLine(
                    symbol: .info, text: CheckSetupModel.busyText + ". Try again in a moment.")
            )
            .padding(12)
            .timbreCard()
        case .done(let lines):
            VStack(alignment: .leading, spacing: 10) {
                ForEach(Array(lines.enumerated()), id: \.offset) { _, line in
                    AdviceRow(line: line)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(12)
            .timbreCard()
        }
    }

    private func run() {
        let context = model.diagnosticsContext
        Task { await check.run(context: context) }
    }
}

private struct AdviceRow: View {
    let line: AdviceLine

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: 8) {
            Image(systemName: symbol)
                .foregroundColor(color)
                .frame(width: 16)
            Text(line.text)
                .font(.system(size: 13))
                .fixedSize(horizontal: false, vertical: true)
        }
        .accessibilityElement(children: .combine)
    }

    private var symbol: String {
        switch line.symbol {
        case .ok: return "checkmark.circle.fill"
        case .warn: return "exclamationmark.triangle.fill"
        case .info: return "info.circle"
        }
    }

    private var color: Color {
        switch line.symbol {
        case .ok: return Theme.accent
        case .warn: return Theme.warning
        case .info: return Theme.secondaryAccent
        }
    }
}
