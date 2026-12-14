import SwiftUI

/// The Settings tab: the master switch, the preamp, AutoEq search, the
/// new-headphones offer (with its permission card), "Check my setup",
/// Advanced and About.
struct SettingsView: View {
    @ObservedObject var model: AppModel
    @ObservedObject var check: CheckSetupModel
    @ObservedObject var find: FindModel
    @ObservedObject var permission: NotificationPermissionModel

    var body: some View {
        NavigationView {
            ZStack {
                Theme.background.ignoresSafeArea()
                ScrollView {
                    VStack(alignment: .leading, spacing: 10) {
                        MasterSwitchCard(model: model)
                        SectionLabel("Preamp")
                        PreampCard(model: model)
                        if BuildFeatures.autoEqSearch {
                            SectionLabel("Find")
                            AutoEqSearchCard(find: find)
                            NewDeviceOfferCard(model: model, permission: permission)
                        }
                        SectionLabel("Help")
                        LinkCard(title: "Check my setup", systemImage: "stethoscope") {
                            CheckSetupView(model: model, check: check)
                        }
                        SectionLabel("Advanced")
                        AdvancedCard(model: model)
                        LinkCard(title: "About Timbre", systemImage: "info.circle") {
                            AboutView(find: find)
                        }
                        .padding(.top, 6)
                        if let status = model.status {
                            StatusLine(status: status) { model.status = nil }
                        }
                    }
                    .padding(.horizontal, 14)
                    .padding(.vertical, 8)
                }
            }
            .navigationTitle("Settings")
        }
        .navigationViewStyle(.stack)
    }
}

/// The master switch (`enabled`): off bypasses every output. The same switch
/// is on the app icon as a quick action, for when the app won't open.
private struct MasterSwitchCard: View {
    @ObservedObject var model: AppModel

    var body: some View {
        Toggle(isOn: Binding(get: { model.globals.enabled }, set: model.setMasterEnabled)) {
            VStack(alignment: .leading, spacing: 2) {
                Text("Timbre EQ").font(.system(size: 14, weight: .semibold))
                Text(
                    "Off passes every output through untouched. Also on the app icon: "
                        + "touch and hold it."
                )
                .font(.system(size: 11))
                .opacity(0.65)
                if model.output.isCallRoute {
                    // Stored now, published when the call ends.
                    Text(EQText.callNotice)
                        .font(.system(size: 11))
                        .foregroundColor(Theme.secondaryAccent)
                }
            }
        }
        .tint(Theme.accent)
        .padding(12)
        .timbreCard()
    }
}

/// "AutoEq search": app-local, on by default. Off hides the search field and
/// makes no request; importing still works.
private struct AutoEqSearchCard: View {
    @ObservedObject var find: FindModel

    var body: some View {
        Toggle(isOn: Binding(get: { find.searchEnabled }, set: find.setSearchEnabled)) {
            VStack(alignment: .leading, spacing: 2) {
                Text("AutoEq search").font(.system(size: 14, weight: .semibold))
                Text(
                    "Looks up corrections on AutoEq's GitHub. Nothing is sent but the file names."
                )
                .font(.system(size: 11))
                .opacity(0.65)
            }
        }
        .tint(Theme.accent)
        .padding(12)
        .timbreCard()
    }
}

/// "Offer a correction for new headphones" (the shared global SpringBoard
/// reads), and under it, while iOS has no answer yet, the non-modal permission
/// card. The system alert is only ever shown from a tap here: the card's
/// Allow, or turning the switch on.
private struct NewDeviceOfferCard: View {
    @ObservedObject var model: AppModel
    @ObservedObject var permission: NotificationPermissionModel

    private var offerEnabled: Bool { model.globals.offerCorrectionForNewDevices }

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            Toggle(isOn: Binding(get: { offerEnabled }, set: setOffer)) {
                VStack(alignment: .leading, spacing: 2) {
                    Text("Offer a correction for new headphones")
                        .font(.system(size: 14, weight: .semibold))
                    Text(
                        "The first time new USB or Bluetooth headphones connect, Timbre sends a "
                            + "notification offering to look up a correction."
                    )
                    .font(.system(size: 11))
                    .opacity(0.65)
                }
            }
            .tint(Theme.accent)
            if permission.showsCard(offerEnabled: offerEnabled) {
                permissionCard
            } else if permission.showsDeniedNote(offerEnabled: offerEnabled) {
                Text("Notifications are off for Timbre. Turn them on in iOS Settings to be asked.")
                    .font(.system(size: 11))
                    .foregroundColor(Theme.secondaryAccent)
            }
        }
        .padding(12)
        .timbreCard()
    }

    private var permissionCard: some View {
        VStack(alignment: .leading, spacing: 8) {
            Label("Get notified when new headphones connect", systemImage: "bell.badge")
                .font(.system(size: 13, weight: .semibold))
            HStack(spacing: 10) {
                Button("Allow") { Task { await permission.allow() } }
                    .buttonStyle(.borderedProminent)
                    .tint(Theme.accent)
                Button("Not now", action: permission.notNow)
                    .buttonStyle(.bordered)
            }
            .font(.system(size: 13, weight: .semibold))
        }
        .padding(10)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(
            RoundedRectangle(cornerRadius: 12, style: .continuous)
                .fill(Theme.accent.opacity(0.14)))
    }

    private func setOffer(_ on: Bool) {
        model.setOfferCorrectionForNewDevices(on)
        Task { await permission.offerSettingChanged(model.globals.offerCorrectionForNewDevices) }
    }
}

/// Auto preamp, and with it off the manual preamp slider (-24...+6 dB, 0.1 dB steps).
private struct PreampCard: View {
    @ObservedObject var model: AppModel

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Toggle(isOn: Binding(get: { model.globals.autoPreamp }, set: model.setAutoPreamp)) {
                VStack(alignment: .leading, spacing: 2) {
                    Text("Auto preamp").font(.system(size: 14, weight: .semibold))
                    Text("Lowers the volume by the curve's highest boost, so it never clips.")
                        .font(.system(size: 11))
                        .opacity(0.65)
                }
            }
            .tint(Theme.accent)
            if !model.globals.autoPreamp {
                HStack {
                    Text("Preamp").font(.system(size: 13))
                    Spacer()
                    Text(EQText.gain(model.globals.preamp))
                        .font(.system(size: 13, weight: .semibold).monospacedDigit())
                        .foregroundColor(Theme.secondaryAccent)
                }
                Slider(
                    value: Binding(
                        get: { model.globals.preamp },
                        set: { model.setPreamp($0, phase: .changed) }),
                    in: GlobalSettings.preampRange, step: 0.1,
                    label: { Text("Preamp") },
                    minimumValueLabel: { Text("−24").font(.system(size: 10)).opacity(0.6) },
                    maximumValueLabel: { Text("+6").font(.system(size: 10)).opacity(0.6) },
                    onEditingChanged: { editing in
                        // The release is published at once, never one throttle step behind.
                        if !editing { model.setPreamp(model.globals.preamp, phase: .ended) }
                    }
                )
                .tint(Theme.accent)
            }
        }
        .padding(12)
        .timbreCard()
    }
}

/// Target and the daemon switches: for diagnosing an unusual setup.
private struct AdvancedCard: View {
    @ObservedObject var model: AppModel

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("Where Timbre processes audio")
                .font(.system(size: 13, weight: .semibold))
            Picker(
                "Target",
                selection: Binding(get: { model.globals.target }, set: model.setTarget)
            ) {
                ForEach(ProcessingTarget.allCases, id: \.self) { target in
                    Text(target.title).tag(target)
                }
            }
            .pickerStyle(.segmented)
            Text("Auto suits almost everyone. All may process audio twice.")
                .font(.system(size: 11))
                .opacity(0.65)
            Divider().opacity(0.3)
            switchRow("audiomxd", isOn: model.globals.audiomxd) {
                model.setDaemon(.audiomxd, on: $0)
            }
            switchRow("mediaserverd", isOn: model.globals.mediaserverd) {
                model.setDaemon(.mediaserverd, on: $0)
            }
            switchRow("Verbose logging", isOn: model.globals.verbose, set: model.setVerbose)
        }
        .padding(12)
        .timbreCard()
    }

    private func switchRow(_ title: String, isOn: Bool, set: @escaping (Bool) -> Void)
        -> some View
    {
        Toggle(title, isOn: Binding(get: { isOn }, set: set))
            .font(.system(size: 13))
            .tint(Theme.accent)
    }
}

/// A card that opens another page.
private struct LinkCard<Destination: View>: View {
    let title: String
    let systemImage: String
    @ViewBuilder let destination: () -> Destination

    var body: some View {
        NavigationLink(destination: destination()) {
            HStack(spacing: 10) {
                Image(systemName: systemImage)
                    .foregroundColor(Theme.secondaryAccent)
                    .frame(width: 22)
                Text(title).font(.system(size: 14, weight: .semibold))
                Spacer()
                Image(systemName: "chevron.right")
                    .font(.system(size: 11, weight: .semibold))
                    .opacity(0.4)
            }
            .padding(12)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .timbreCard()
    }
}
