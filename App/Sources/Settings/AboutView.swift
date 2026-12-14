import SwiftUI

/// About: the licence and the credit for the correction data: AutoEq, and
/// every measurement source in the index on this device. Timbre shows other
/// projects' names only as credits and sources, never as its own.
struct AboutView: View {
    static let autoEqURL = URL(string: "https://github.com/jaakkopasanen/AutoEq")!
    @ObservedObject var find: FindModel

    /// Where corrections come from, true for the build: the AUTOEQ_SEARCH=0
    /// build cannot fetch anything, so it only names pasting and importing.
    private static let source =
        BuildFeatures.autoEqSearch
        ? "Corrections come from the AutoEq project by Jaakko Pasanen."
        : "Corrections are pasted or imported, usually from the AutoEq project by Jaakko Pasanen."
    private static let dataUse =
        BuildFeatures.autoEqSearch
        ? "Measurement data belongs to its sources; Timbre fetches it on request and never redistributes it."
        : "Measurement data belongs to its sources. This build never fetches it: you paste or import each correction, and Timbre never redistributes it."

    private var version: String {
        PackageVersion.current() ?? ""
    }

    var body: some View {
        ZStack {
            Theme.background.ignoresSafeArea()
            ScrollView {
                VStack(alignment: .leading, spacing: 10) {
                    VStack(alignment: .leading, spacing: 4) {
                        Text("Timbre").font(.system(size: 20, weight: .bold))
                        if !version.isEmpty {
                            Text("Version \(version)").font(.system(size: 12)).opacity(0.6)
                        }
                        Text("A system-wide equalizer. Free software under the MIT licence.")
                            .font(.system(size: 13))
                            .padding(.top, 4)
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(12)
                    .timbreCard()

                    SectionLabel("Headphone corrections")
                    VStack(alignment: .leading, spacing: 6) {
                        Text(Self.source)
                            .font(.system(size: 13))
                        Text("AutoEq's code is under the MIT licence.")
                            .font(.system(size: 13))
                        Link("github.com/jaakkopasanen/AutoEq", destination: Self.autoEqURL)
                            .font(.system(size: 13, weight: .semibold))
                            .foregroundColor(Theme.secondaryAccent)
                        Text("Corrections you import keep their source name.")
                            .font(.system(size: 13))
                        Text(Self.dataUse)
                            .font(.system(size: 13))
                        Text("Timbre is not affiliated with AutoEq or with any measurement source.")
                            .font(.system(size: 11))
                            .opacity(0.6)
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(12)
                    .timbreCard()

                    if BuildFeatures.autoEqSearch {
                        sourcesSection
                    }
                }
                .padding(.horizontal, 14)
                .padding(.vertical, 8)
            }
        }
        // Reads the index already on the device, once per launch; never a request.
        .onAppear { find.loadCredits() }
        .navigationTitle("About")
        .navigationBarTitleDisplayMode(.inline)
    }

    /// Every source in the cached index; a build without search has none.
    @ViewBuilder private var sourcesSection: some View {
        SectionLabel("Measurement sources")
        VStack(alignment: .leading, spacing: 4) {
            if find.sourcesForCredits.isEmpty {
                Text(
                    "The sources are listed here once AutoEq search has loaded its index."
                )
                .font(.system(size: 12))
                .opacity(0.6)
            } else {
                ForEach(find.sourcesForCredits, id: \.self) { source in
                    Text(source).font(.system(size: 13))
                }
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(12)
        .timbreCard()
    }
}
