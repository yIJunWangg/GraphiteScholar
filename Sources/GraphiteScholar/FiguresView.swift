import SwiftUI

struct FiguresView: View {
    @EnvironmentObject private var store: ScholarStore
    @State private var previewFigure: ExtractedFigure?

    var body: some View {
        VStack(alignment: .leading, spacing: 18) {
            HStack {
                VStack(alignment: .leading, spacing: 6) {
                    Text("Figures")
                        .font(.system(size: 34, weight: .bold, design: .rounded))
                    Text("Classified figure candidates. Data charts flow into the digitizer queue.")
                        .foregroundStyle(.secondary)
                }
                Spacer()
            }

            if store.figures.isEmpty {
                EmptyStateView(
                    title: "No figures extracted yet",
                    systemImage: "photo.on.rectangle.angled",
                    message: "Import a PDF in Library and run figure extraction."
                )
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                ScrollView {
                    LazyVGrid(columns: [GridItem(.adaptive(minimum: 310), spacing: 14)], spacing: 14) {
                        ForEach(store.figures) { figure in
                            FigureCard(figure: figure) {
                                previewFigure = figure
                            }
                        }
                    }
                }
            }
        }
        .sheet(item: $previewFigure) { figure in
            FigurePreviewSheet(figure: figure)
                .environmentObject(store)
        }
    }
}

private struct FigureCard: View {
    @EnvironmentObject private var store: ScholarStore
    var figure: ExtractedFigure
    var preview: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            ZStack(alignment: .topLeading) {
                ThumbnailImage(url: figure.imageURL, maxPixelSize: 520)
                    .frame(maxWidth: .infinity)
                    .frame(height: 190)
                    .background(.white)
                    .clipShape(RoundedRectangle(cornerRadius: 8))
                    .onTapGesture(perform: preview)

                Text(figure.figureLabel)
                    .font(.caption.weight(.bold))
                    .padding(.horizontal, 9)
                    .padding(.vertical, 5)
                    .background(.black.opacity(0.72), in: Capsule())
                    .foregroundStyle(.white)
                    .padding(8)
            }

            HStack {
                Menu {
                    ForEach(FigureKind.allCases) { kind in
                        Button(kind.label) {
                            store.overrideFigure(figure, kind: kind)
                        }
                    }
                } label: {
                    Label(figure.kind.label, systemImage: "tag")
                        .foregroundStyle(figure.kind.color)
                }

                Spacer()
                Toggle("Digitize", isOn: inclusionBinding)
                    .toggleStyle(.switch)
                    .font(.caption)
            }

            Text(figure.caption)
                .font(.caption)
                .foregroundStyle(.secondary)
                .lineLimit(4)

            HStack {
                Text(metadataLine)
                    .font(.caption2)
                    .foregroundStyle(.secondary)
                Spacer()
                Button {
                    preview()
                } label: {
                    Label("View", systemImage: "eye")
                }
                Button {
                    PaperIO.reveal(figure.imageURL)
                } label: {
                    Image(systemName: "folder")
                }
                if figure.kind == .table {
                    Button {
                        store.loadInDigitizer(figure)
                        store.exportTableToExcel()
                    } label: {
                        Label("Excel", systemImage: "tablecells.badge.ellipsis")
                    }
                }
                Button {
                    store.loadInDigitizer(figure)
                } label: {
                    Label("Open", systemImage: "point.3.connected.trianglepath.dotted")
                }
            }
        }
        .padding(12)
        .background(.white.opacity(0.74), in: RoundedRectangle(cornerRadius: 8))
        .overlay(
            RoundedRectangle(cornerRadius: 8)
                .strokeBorder(figure.shouldDigitize ? GraphiteTheme.cyan.opacity(0.45) : .black.opacity(0.07))
        )
    }

    private var inclusionBinding: Binding<Bool> {
        Binding(
            get: { figure.shouldDigitize },
            set: { _ in store.toggleDigitizerInclusion(figure) }
        )
    }

    private var metadataLine: String {
        var parts = ["Page \(figure.pageIndex + 1)", "\(Int(figure.confidence * 100))%"]
        if figure.mergedRegionCount > 1 {
            parts.append("Merged from \(figure.mergedRegionCount) regions")
        }
        return parts.joined(separator: " · ")
    }
}

private struct FigurePreviewSheet: View {
    @Environment(\.dismiss) private var dismiss
    @EnvironmentObject private var store: ScholarStore
    var figure: ExtractedFigure

    var body: some View {
        VStack(spacing: 0) {
            HStack {
                VStack(alignment: .leading, spacing: 4) {
                    Text(figure.figureLabel)
                        .font(.headline)
                    Text("Page \(figure.pageIndex + 1) · \(figure.caption)")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .lineLimit(2)
                }
                Spacer()
                Button {
                    PaperIO.reveal(figure.imageURL)
                } label: {
                    Label("Reveal", systemImage: "folder")
                }
                Button {
                    store.loadInDigitizer(figure)
                    dismiss()
                } label: {
                    Label("Digitize", systemImage: "point.3.connected.trianglepath.dotted")
                }
                Button {
                    dismiss()
                } label: {
                    Image(systemName: "xmark")
                }
            }
            .padding(14)

            Divider()

            if let image = NSImage(contentsOf: figure.imageURL) {
                ScrollView([.horizontal, .vertical]) {
                    Image(nsImage: image)
                        .resizable()
                        .scaledToFit()
                        .frame(minWidth: 520, minHeight: 360)
                        .padding(18)
                }
                .background(Color(nsColor: .textBackgroundColor))
            } else {
                EmptyStateView(
                    title: "Image unavailable",
                    systemImage: "photo",
                    message: figure.imageURL.path
                )
                .frame(width: 680, height: 460)
            }
        }
        .frame(minWidth: 760, minHeight: 560)
    }
}
