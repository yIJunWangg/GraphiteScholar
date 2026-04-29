import SwiftUI
import UniformTypeIdentifiers

struct LibraryView: View {
    @EnvironmentObject private var store: ScholarStore
    @State private var isTargeted = false

    var body: some View {
        VStack(alignment: .leading, spacing: 18) {
            HStack {
                VStack(alignment: .leading, spacing: 6) {
                    Text("Library")
                        .font(.system(size: 34, weight: .bold, design: .rounded))
                    Text("Imported and open-access PDFs ready for figure extraction.")
                        .foregroundStyle(.secondary)
                }
                Spacer()
                Button {
                    LayoutDiagnostics.revealLog()
                } label: {
                    Label("Layout Log", systemImage: "doc.text.magnifyingglass")
                }
                Button {
                    store.importPDFs()
                } label: {
                    Label("Import PDF", systemImage: "doc.badge.plus")
                }
            }

            if store.papers.isEmpty {
                dropZone
            } else {
                ScrollView {
                    LazyVStack(spacing: 12) {
                        ForEach(store.papers) { paper in
                            PaperRow(paper: paper)
                        }
                    }
                }
                .onDrop(of: [.fileURL], isTargeted: $isTargeted) { providers in
                    handleDrop(providers)
                }
            }
        }
    }

    private var dropZone: some View {
        VStack(spacing: 16) {
                Image(systemName: "doc.viewfinder")
                .font(.system(size: 54, weight: .semibold))
                .foregroundStyle(GraphiteTheme.cyan)
            Text("Drop research PDFs here")
                .font(.title2.weight(.semibold))
            Text("Graphite Scholar will run target detection and extract only detected figure images.")
                .foregroundStyle(.secondary)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(GraphiteTheme.cyan.opacity(isTargeted ? 0.12 : 0.05), in: RoundedRectangle(cornerRadius: 8))
        .overlay(
            RoundedRectangle(cornerRadius: 8)
                .strokeBorder(GraphiteTheme.cyan.opacity(isTargeted ? 0.6 : 0.26), style: StrokeStyle(lineWidth: 1.5, dash: [8, 7]))
        )
        .onDrop(of: [.fileURL], isTargeted: $isTargeted) { providers in
            handleDrop(providers)
        }
    }

    private func handleDrop(_ providers: [NSItemProvider]) -> Bool {
        for provider in providers {
            provider.loadItem(forTypeIdentifier: UTType.fileURL.identifier, options: nil) { item, _ in
                guard let data = item as? Data,
                      let url = URL(dataRepresentation: data, relativeTo: nil),
                      let record = PaperIO.makeRecord(from: url) else { return }
                Task { @MainActor in
                    store.papers.insert(record, at: 0)
                    store.extractFigures(for: record)
                }
            }
        }
        return true
    }
}

private struct PaperRow: View {
    @EnvironmentObject private var store: ScholarStore
    var paper: PaperRecord

    var body: some View {
        HStack(spacing: 14) {
            RoundedRectangle(cornerRadius: 8)
                .fill(GraphiteTheme.graphite)
                .frame(width: 58, height: 72)
                .overlay(
                    Image(systemName: "doc.text.magnifyingglass")
                        .font(.title2)
                        .foregroundStyle(GraphiteTheme.cyan)
                )

            VStack(alignment: .leading, spacing: 6) {
                Text(paper.title)
                    .font(.headline)
                    .lineLimit(2)
                Text(metadata)
                    .font(.caption)
                    .foregroundStyle(.secondary)
                StatusBadge(status: paper.extractionStatus)
            }

            Spacer()

            if let localPDF = paper.localPDF {
                let imageCount = store.figures.filter { $0.paperID == paper.id }.count
                if imageCount > 0 {
                    Button {
                        store.selectedTab = .figures
                    } label: {
                        Label("\(imageCount) Images", systemImage: "photo.stack")
                    }
                }
                Button {
                    PaperIO.reveal(localPDF)
                } label: {
                    Image(systemName: "folder")
                }
                Button {
                    store.extractFigures(for: paper)
                } label: {
                    Label("Extract", systemImage: "wand.and.stars")
                }
                .buttonStyle(.borderedProminent)
                .tint(GraphiteTheme.graphite2)
            } else if paper.pdfURL != nil {
                Text("Saved metadata")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            } else {
                Text("No open PDF")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
        }
        .padding(14)
        .background(.white.opacity(0.72), in: RoundedRectangle(cornerRadius: 8))
        .overlay(
            RoundedRectangle(cornerRadius: 8)
                .strokeBorder(.black.opacity(0.07))
        )
    }

    private var metadata: String {
        [
            paper.source?.rawValue,
            paper.year.map(String.init),
            paper.doi
        ]
        .compactMap { $0 }
        .joined(separator: " · ")
    }
}
