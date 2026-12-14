import SwiftUI

/// About: the licence and the credit for the correction data. Timbre shows
/// other projects' names only as credits and sources, never as its own.
struct AboutView: View {
    static let autoEqURL = URL(string: "https://github.com/jaakkopasanen/AutoEq")!

    private var version: String {
        Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? ""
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
                        Text("Corrections come from the AutoEq project by Jaakko Pasanen.")
                            .font(.system(size: 13))
                        Link("github.com/jaakkopasanen/AutoEq", destination: Self.autoEqURL)
                            .font(.system(size: 13, weight: .semibold))
                            .foregroundColor(Theme.secondaryAccent)
                        Text("Corrections you import keep their source name.")
                            .font(.system(size: 13))
                        Text("Timbre is not affiliated with AutoEq or with any measurement source.")
                            .font(.system(size: 11))
                            .opacity(0.6)
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(12)
                    .timbreCard()
                }
                .padding(.horizontal, 14)
                .padding(.vertical, 8)
            }
        }
        .navigationTitle("About")
        .navigationBarTitleDisplayMode(.inline)
    }
}
