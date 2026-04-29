import SwiftUI

struct SearchView: View {
    @EnvironmentObject private var store: ScholarStore
    @State private var serpAPIKey = ""

    var body: some View {
        VStack(alignment: .leading, spacing: 18) {
            header
            searchBar
            scholarConfig
            ScrollView {
                LazyVStack(spacing: 12) {
                    ForEach(store.searchResults) { result in
                        SearchResultRow(result: result)
                    }
                }
            }
        }
    }

    private var header: some View {
        HStack {
            VStack(alignment: .leading, spacing: 6) {
                Text("Paper Search")
                    .font(.system(size: 34, weight: .bold, design: .rounded))
                Text("Title, DOI, arXiv ID, author, or topic across compliant academic sources.")
                    .foregroundStyle(.secondary)
            }
            Spacer()
            StatusBadge(status: store.searchStatus)
        }
    }

    private var searchBar: some View {
        HStack(spacing: 10) {
            TextField("Search title or DOI...", text: $store.query)
                .textFieldStyle(.roundedBorder)
                .font(.title3)
                .onSubmit { store.performSearch() }
            Button {
                store.performSearch()
            } label: {
                Label("Search", systemImage: "magnifyingglass")
            }
            .buttonStyle(.borderedProminent)
            .tint(GraphiteTheme.graphite2)
            Button {
                store.importPDFs()
            } label: {
                Label("Import PDF", systemImage: "doc.badge.plus")
            }
        }
        .padding(14)
        .background(.white.opacity(0.68), in: RoundedRectangle(cornerRadius: 8))
        .onAppear {
            serpAPIKey = store.appSettings.serpAPIKey
        }
    }

    private var scholarConfig: some View {
        DisclosureGroup {
            VStack(alignment: .leading, spacing: 10) {
                SecureField("SerpAPI key for Google Scholar ranking", text: $serpAPIKey)
                    .textFieldStyle(.roundedBorder)
                HStack {
                    Button {
                        store.saveSerpAPIKey(serpAPIKey)
                    } label: {
                        Label("Save Scholar Key", systemImage: "key")
                    }
                    Button {
                        store.startCampusAccess(url: nil, title: "Campus Access")
                    } label: {
                        Label("Campus Access", systemImage: "building.columns")
                    }
                    Spacer()
                }
                Text("Scholar ranking uses SerpAPI when configured. Open metadata sources remain available without a key.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
            .padding(.top, 8)
        } label: {
            Label(store.appSettings.serpAPIKey.nilIfBlank == nil ? "Scholar ranking not configured" : "Scholar ranking configured", systemImage: "safari")
                .font(.callout.weight(.semibold))
        }
        .padding(14)
        .background(.white.opacity(0.62), in: RoundedRectangle(cornerRadius: 8))
    }
}

private struct SearchResultRow: View {
    @EnvironmentObject private var store: ScholarStore
    var result: PaperSearchResult

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(alignment: .top) {
                VStack(alignment: .leading, spacing: 6) {
                    HStack {
                        Text(result.source.rawValue)
                            .font(.caption.weight(.bold))
                            .foregroundStyle(GraphiteTheme.cyan)
                        if result.source == .googleScholar {
                            Text("Scholar-ranked")
                                .font(.caption.weight(.semibold))
                                .foregroundStyle(.green)
                        }
                        if result.pdfURL != nil {
                            Text("PDF available")
                                .font(.caption.weight(.semibold))
                                .foregroundStyle(.orange)
                        }
                        Text(result.yearText)
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                    Text(result.title)
                        .font(.headline)
                    Text(result.authorLine)
                        .font(.callout)
                        .foregroundStyle(.secondary)
                }
                Spacer()
                VStack(alignment: .trailing, spacing: 8) {
                    if result.pdfURL != nil {
                        Button {
                            store.download(result)
                        } label: {
                            Label("PDF", systemImage: "arrow.down.doc")
                        }
                    } else {
                        Button {
                            store.startCampusAccess(for: result)
                        } label: {
                            Label("Campus", systemImage: "building.columns")
                        }
                    }
                    Button {
                        store.addToLibrary(result)
                    } label: {
                        Label("Save", systemImage: "plus")
                    }
                    if let url = scholarURL {
                        Link(destination: url) {
                            Label("Scholar", systemImage: "safari")
                        }
                    }
                }
            }

            if let abstract = result.abstract?.nilIfBlank {
                Text(abstract)
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .lineLimit(3)
            }
        }
        .padding(16)
        .background(.white.opacity(0.72), in: RoundedRectangle(cornerRadius: 8))
        .overlay(
            RoundedRectangle(cornerRadius: 8)
                .strokeBorder(.black.opacity(0.07))
        )
    }

    private var scholarURL: URL? {
        let encoded = result.title.addingPercentEncoding(withAllowedCharacters: .urlQueryAllowed) ?? result.title
        return URL(string: "https://scholar.google.com/scholar?q=\(encoded)")
    }
}
