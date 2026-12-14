import SwiftUI

/// About: the licence and the credit for the correction data: AutoEq, and
/// every measurement source in the index on this device. Timbre shows other
/// projects' names only as credits and sources, never as its own.
struct AboutView: View {
    static let autoEqURL = URL(string: "https://github.com/jaakkopasanen/AutoEq")!
    @ObservedObject var find: FindModel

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
                        Text("AutoEq's code is under the MIT licence.")
                            .font(.system(size: 13))
                        Link("github.com/jaakkopasanen/AutoEq", destination: Self.autoEqURL)
                            .font(.system(size: 13, weight: .semibold))
                            .foregroundColor(Theme.secondaryAccent)
                        Text("Corrections you import keep their source name.")
                            .font(.system(size: 13))
                        Text(
                            "Measurement data belongs to its sources; Timbre fetches it on request and never redistributes it."
                        )
                        .font(.system(size: 13))
                        Text("Timbre is not affiliated with AutoEq or with any measurement source.")
                            .font(.system(size: 11))
                            .opacity(0.6)
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(12)
                    .timbreCard()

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
                .padding(.horizontal, 14)
                .padding(.vertical, 8)
            }
        }
        // Reads the index already on the device, once per launch; never a request.
        .onAppear { find.loadCredits() }
        .navigationTitle("About")
        .navigationBarTitleDisplayMode(.inline)
    }
}
