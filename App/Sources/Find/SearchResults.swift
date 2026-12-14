import SwiftUI

/// AutoEq search at the top of Find: the field, what the index can offer
/// right now, and the results. It only displays `FindModel`; loading the
/// index is triggered by opening the tab (RootView), never from here, so a
/// rebuild of this view can never cause a request.
struct AutoEqSearchSection: View {
    @ObservedObject var find: FindModel

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            SearchField(text: $find.query)
            stateMessage
            if let status = find.downloadStatus {
                StatusLine(status: status) { find.clearPreview() }
            }
            if !find.results.isEmpty {
                VStack(spacing: 0) {
                    ForEach(find.results, id: \.self) { entry in
                        SearchResultRow(
                            entry: entry, isDownloading: find.downloading == entry,
                            select: { find.select(entry) }, cancel: find.cancelDownload)
                        if entry != find.results.last {
                            Divider().opacity(0.25).padding(.leading, 12)
                        }
                    }
                }
                .timbreCard()
            } else if showsNoMatches {
                // The field stays above, so the query can be edited.
                VStack(alignment: .leading, spacing: 2) {
                    Text("No AutoEq match for “\(find.query)”")
                    Text("Try the headphones' model name.")
                }
                .font(.system(size: 12))
                .opacity(0.6)
            }
        }
    }

    private var showsNoMatches: Bool {
        find.state == .ready && !find.query.trimmingCharacters(in: .whitespaces).isEmpty
            && find.resultsQuery == find.query
    }

    @ViewBuilder
    private var stateMessage: some View {
        switch find.state {
        case .idle, .ready:
            EmptyView()
        case .loading:
            HStack(spacing: 8) {
                ProgressView()
                Text("Loading AutoEq's index…").font(.system(size: 12)).opacity(0.7)
            }
        case .needsConnection:
            retryRow("Search needs a connection once.")
        case .failed(let message):
            retryRow(message)
        }
    }

    private func retryRow(_ message: String) -> some View {
        HStack(alignment: .firstTextBaseline) {
            Text(message).font(.system(size: 12)).opacity(0.75)
            Spacer(minLength: 8)
            Button("Try again") { find.retry() }
                .font(.system(size: 12, weight: .semibold))
                .foregroundColor(Theme.secondaryAccent)
        }
    }
}

/// The search field: a magnifier, the text and a clear button.
private struct SearchField: View {
    @Binding var text: String

    var body: some View {
        HStack(spacing: 8) {
            Image(systemName: "magnifyingglass").opacity(0.6)
            TextField("Search AutoEq headphones", text: $text)
                .textFieldStyle(.plain)
                .disableAutocorrection(true)
                .textInputAutocapitalization(.never)
                .submitLabel(.search)
            if !text.isEmpty {
                Button {
                    text = ""
                } label: {
                    Image(systemName: "xmark.circle.fill").opacity(0.5)
                }
                .buttonStyle(.plain)
                .accessibilityLabel("Clear search")
            }
        }
        .font(.system(size: 15))
        .padding(12)
        .timbreCard()
    }
}

/// One model: its name, then "<source> · <rig>". A tap downloads it; while
/// it downloads, a spinner and a cancel button replace the chevron.
private struct SearchResultRow: View {
    let entry: AutoEqEntry
    let isDownloading: Bool
    let select: () -> Void
    let cancel: () -> Void

    var body: some View {
        HStack(spacing: 10) {
            Button(action: select) {
                HStack {
                    VStack(alignment: .leading, spacing: 2) {
                        Text(entry.name)
                            .font(.system(size: 14, weight: .semibold))
                            .lineLimit(2)
                        Text(FindModel.detail(for: entry))
                            .font(.system(size: 11))
                            .opacity(0.6)
                            .lineLimit(1)
                    }
                    Spacer(minLength: 0)
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .disabled(isDownloading)
            if isDownloading {
                ProgressView()
                Button(action: cancel) {
                    Image(systemName: "xmark").font(.system(size: 12, weight: .semibold))
                }
                .buttonStyle(.plain)
                .accessibilityLabel("Cancel download")
            } else {
                Image(systemName: "chevron.right")
                    .font(.system(size: 11, weight: .semibold))
                    .opacity(0.4)
            }
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 10)
    }
}
