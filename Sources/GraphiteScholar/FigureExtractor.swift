import AppKit
import Foundation
import PDFKit
import Vision

struct FigureExtractor {
    var classifier: FigureClassifying = HybridFigureClassifier()
    var layoutAnalyzer = HybridLayoutAnalyzer()

    func extract(from paper: PaperRecord) throws -> [ExtractedFigure] {
        guard let pdfURL = paper.localPDF, let document = PDFDocument(url: pdfURL) else { return [] }
        let folder = try figureFolder(for: paper)
        var output: [ExtractedFigure] = []

        for pageIndex in 0..<document.pageCount {
            try autoreleasepool {
                guard let page = document.page(at: pageIndex) else { return }
                guard let image = render(page: page, scale: 2.0) else { return }
                let pageImageURL = try saveTemporaryPageImage(image, pageIndex: pageIndex)
                defer { try? FileManager.default.removeItem(at: pageImageURL) }

                guard let layout = layoutAnalyzer.analyze(pageImageURL: pageImageURL, pageIndex: pageIndex) else {
                    return
                }

                let linkedLayout = linkNearbyCaptions(in: layout)
                let regions = mergeNearbyRegions(linkedLayout.regions)
                    .filter { region in
                        region.isExtractableFigure &&
                        region.rejectedReason == nil &&
                        !looksLikeReferenceOrBodyText(region, layout: linkedLayout)
                    }
                    .sorted { $0.bbox.minY == $1.bbox.minY ? $0.bbox.minX < $1.bbox.minX : $0.bbox.minY < $1.bbox.minY }

                for (regionIndex, region) in regions.enumerated() {
                    let labelPrefix = region.kind == .table ? "Table" : "Figure"
                    let label = "\(labelPrefix) p\(pageIndex + 1)-\(regionIndex + 1)"
                    guard let cropped = image.cropped(to: region.bbox) else { continue }
                    let finalImage = refinedTableImageIfNeeded(cropped, region: region)
                    let backend = region.backend.nilIfBlank ?? region.sourceBackend.nilIfBlank ?? linkedLayout.backend
                    let fallbackCaption = region.isCaptionLinked
                        ? "Target detection: \(backend), score \(Int(region.score * 100))%, caption region linked"
                        : "Target detection: \(backend), score \(Int(region.score * 100))%"
                    let subfigures = SubfigureSplitter().split(finalImage)
                    for (subIndex, subfigure) in subfigures.enumerated() {
                        let suffix = subfigures.count > 1 ? String(UnicodeScalar(97 + subIndex)!) : ""
                        let subLabel = "\(label)\(suffix)"
                        let url = try save(
                            image: subfigure.image,
                            to: folder,
                            name: "\(subLabel.fileSafe)-detected.png"
                        )
                        let subBounds = CGRect(
                            x: region.bbox.minX + subfigure.rect.minX,
                            y: region.bbox.minY + subfigure.rect.minY,
                            width: subfigure.rect.width,
                            height: subfigure.rect.height
                        )
                        var figure = ExtractedFigure(
                            paperID: paper.id,
                            figureLabel: subLabel,
                            pageIndex: pageIndex,
                            caption: region.caption.nilIfBlank ?? fallbackCaption,
                            confidence: region.score,
                            imageURL: url,
                            sourceBounds: subBounds,
                            sourceRegions: subfigures.count > 1 ? [subBounds] : region.sourceRegions,
                            mergedRegionCount: region.mergedRegionCount
                        )
                        figure.kind = region.kind == .table ? .table : classifier.classify(imageURL: url, caption: figure.caption)
                        output.append(figure)
                    }
                }
            }
        }

        return output
    }

    private func linkNearbyCaptions(in layout: PageLayoutResult) -> PageLayoutResult {
        let captions = layout.regions.filter { $0.kind == .caption }
        guard !captions.isEmpty else { return layout }

        var regions = layout.regions
        for index in regions.indices where regions[index].isExtractableFigure {
            guard let caption = nearestCaption(to: regions[index], captions: captions) else { continue }
            if regions[index].caption.nilIfBlank == nil {
                regions[index].caption = "\(regions[index].label) caption region linked"
            }
            regions[index].isCaptionLinked = true
            if regions[index].sourceRegions.isEmpty {
                regions[index].sourceRegions = [regions[index].bbox]
            }
            if !regions[index].sourceRegions.contains(caption.bbox) {
                regions[index].sourceRegions.append(caption.bbox)
            }
            regions[index].mergedRegionCount = max(1, regions[index].sourceRegions.count)
        }

        return PageLayoutResult(backend: layout.backend, regions: regions).normalized(defaultBackend: layout.backend)
    }

    private func nearestCaption(to region: PageLayoutRegion, captions: [PageLayoutRegion]) -> PageLayoutRegion? {
        captions
            .map { caption -> (PageLayoutRegion, CGFloat) in
                let horizontalOverlap = max(0, min(region.bbox.maxX, caption.bbox.maxX) - max(region.bbox.minX, caption.bbox.minX))
                let overlapRatio = horizontalOverlap / max(1, min(region.bbox.width, caption.bbox.width))
                let verticalGap = min(abs(caption.bbox.minY - region.bbox.maxY), abs(region.bbox.minY - caption.bbox.maxY))
                let centerDrift = abs(caption.bbox.midX - region.bbox.midX) / max(1, region.bbox.width)
                let penalty = verticalGap + centerDrift * 80 + (overlapRatio < 0.25 ? 400 : 0)
                return (caption, penalty)
            }
            .filter { candidate in
                let caption = candidate.0
                let horizontalOverlap = max(0, min(region.bbox.maxX, caption.bbox.maxX) - max(region.bbox.minX, caption.bbox.minX))
                let overlapRatio = horizontalOverlap / max(1, min(region.bbox.width, caption.bbox.width))
                let verticalGap = min(abs(caption.bbox.minY - region.bbox.maxY), abs(region.bbox.minY - caption.bbox.maxY))
                return overlapRatio > 0.25 && verticalGap < 160
            }
            .min { $0.1 < $1.1 }?
            .0
    }

    private func mergeNearbyRegions(_ regions: [PageLayoutRegion]) -> [PageLayoutRegion] {
        var tables = regions.filter { $0.kind == .table }.map(TableCluster.init)
        var figures = regions.filter { $0.kind == .figure }.map(TableCluster.init)
        let nonVisual = regions.filter { $0.kind != .table && $0.kind != .figure }
        var didMerge = true

        while didMerge {
            didMerge = false
            outer: for i in tables.indices {
                for j in tables.indices where i != j {
                    if tables[i].shouldMerge(with: tables[j]) {
                        tables[i].merge(tables[j])
                        tables.remove(at: j)
                        didMerge = true
                        break outer
                    }
                }
            }
        }

        didMerge = true
        while didMerge {
            didMerge = false
            outer: for i in figures.indices {
                for j in figures.indices where i != j {
                    if figures[i].shouldMerge(with: figures[j]) {
                        figures[i].merge(figures[j])
                        figures.remove(at: j)
                        didMerge = true
                        break outer
                    }
                }
            }
        }

        return nonVisual + tables.map(\.region) + figures.map(\.region)
    }

    private func looksLikeReferenceOrBodyText(_ region: PageLayoutRegion, layout: PageLayoutResult) -> Bool {
        let lowerCaption = region.caption.lowercased()
        if lowerCaption.contains("reference") || lowerCaption.contains("bibliography") { return true }
        let regionArea = max(1, region.bbox.width * region.bbox.height)
        let overlappingTextArea = layout.regions
            .filter { $0.kind == .text || $0.kind == .list || $0.kind == .footer || $0.kind == .header }
            .map { $0.bbox.intersection(region.bbox) }
            .filter { !$0.isNull }
            .map { $0.width * $0.height }
            .reduce(0, +)
        return overlappingTextArea / regionArea > 0.35
    }

    private struct TableCluster {
        var region: PageLayoutRegion

        init(_ region: PageLayoutRegion) {
            var copy = region
            if copy.sourceRegions.isEmpty {
                copy.sourceRegions = [copy.bbox]
            }
            copy.mergedRegionCount = max(1, copy.sourceRegions.count)
            self.region = copy
        }

        func shouldMerge(with other: TableCluster) -> Bool {
            let a = region.bbox
            let b = other.region.bbox
            let horizontalOverlap = max(0, min(a.maxX, b.maxX) - max(a.minX, b.minX))
            let verticalOverlap = max(0, min(a.maxY, b.maxY) - max(a.minY, b.minY))
            let minWidth = max(1, min(a.width, b.width))
            let minHeight = max(1, min(a.height, b.height))
            let xGap = max(0, max(a.minX, b.minX) - min(a.maxX, b.maxX))
            let yGap = max(0, max(a.minY, b.minY) - min(a.maxY, b.maxY))

            let stackedRows = horizontalOverlap / minWidth > 0.45 && yGap < max(42, minHeight * 0.55)
            let adjacentColumns = verticalOverlap / minHeight > 0.45 && xGap < max(42, minWidth * 0.35)
            let nearlyTouching = xGap < 24 && yGap < 24
            return stackedRows || adjacentColumns || nearlyTouching
        }

        mutating func merge(_ other: TableCluster) {
            let boxes = region.sourceRegions + other.region.sourceRegions
            region.sourceRegions = boxes
            region.mergedRegionCount = boxes.count
            region.bbox = boxes.unionRect
            region.score = max(region.score, other.region.score)
        }
    }

    private func refinedTableImageIfNeeded(_ image: NSImage, region: PageLayoutRegion) -> NSImage {
        guard region.kind == .table,
              let tiff = image.tiffRepresentation,
              let bitmap = NSBitmapImageRep(data: tiff),
              let refined = TableImageRefiner().refinedImage(from: image, bitmap: bitmap) else {
            return image
        }
        return refined
    }

    private func figureFolder(for paper: PaperRecord) throws -> URL {
        let base = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first ?? FileManager.default.temporaryDirectory
        let folder = base.appendingPathComponent("GraphiteScholar/Figures/\(paper.id.uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        return folder
    }

    private func render(page: PDFPage, scale: CGFloat) -> NSImage? {
        let bounds = page.bounds(for: .mediaBox)
        let pixelSize = CGSize(width: bounds.width * scale, height: bounds.height * scale)
        let image = NSImage(size: pixelSize)
        image.lockFocus()
        guard let context = NSGraphicsContext.current?.cgContext else {
            image.unlockFocus()
            return nil
        }
        NSColor.white.setFill()
        context.fill(CGRect(origin: .zero, size: pixelSize))
        context.saveGState()
        context.scaleBy(x: scale, y: scale)
        page.draw(with: .mediaBox, to: context)
        context.restoreGState()
        image.unlockFocus()
        return image
    }

    private func saveTemporaryPageImage(_ image: NSImage, pageIndex: Int) throws -> URL {
        let url = FileManager.default.temporaryDirectory
            .appendingPathComponent("graphite-scholar-page-\(pageIndex + 1)-\(UUID().uuidString).png")
        guard let data = image.pngData else { throw CocoaError(.fileWriteUnknown) }
        try data.write(to: url)
        return url
    }

    private func save(image: NSImage, to folder: URL, name: String) throws -> URL {
        let url = PaperIO.uniqueURL(in: folder, name: name)
        guard let data = image.pngData else { throw CocoaError(.fileWriteUnknown) }
        try data.write(to: url)
        return url
    }
}

private struct SubfigureCrop {
    var image: NSImage
    var rect: CGRect
}

private struct SubfigureSplitter {
    func split(_ image: NSImage) -> [SubfigureCrop] {
        guard let bitmap = image.bitmapForAnalysis else {
            return [SubfigureCrop(image: image, rect: CGRect(origin: .zero, size: image.size))]
        }
        let bounds = CGRect(x: 0, y: 0, width: bitmap.pixelsWide, height: bitmap.pixelsHigh)
        let horizontal = splitRanges(
            length: bitmap.pixelsHigh,
            orthogonal: bitmap.pixelsWide,
            densityAt: { y in rowInkDensity(bitmap: bitmap, y: y) }
        )
        if horizontal.count >= 2 {
            return crops(from: horizontal.map {
                CGRect(x: 0, y: $0.lowerBound, width: bitmap.pixelsWide, height: $0.count)
            }, image: image, bounds: bounds)
        }

        let vertical = splitRanges(
            length: bitmap.pixelsWide,
            orthogonal: bitmap.pixelsHigh,
            densityAt: { x in columnInkDensity(bitmap: bitmap, x: x) }
        )
        if vertical.count >= 2 {
            return crops(from: vertical.map {
                CGRect(x: $0.lowerBound, y: 0, width: $0.count, height: bitmap.pixelsHigh)
            }, image: image, bounds: bounds)
        }
        return [SubfigureCrop(image: image, rect: bounds)]
    }

    private func splitRanges(length: Int, orthogonal: Int, densityAt: (Int) -> Double) -> [Range<Int>] {
        guard length > 260, orthogonal > 160 else { return [] }
        let densities = (0..<length).map(densityAt)
        let contentThreshold = 0.012
        var content = densities.map { $0 > contentThreshold }
        let bridge = max(5, length / 100)
        for index in content.indices where !content[index] {
            let left = max(0, index - bridge)
            let right = min(content.count - 1, index + bridge)
            if content[left...right].contains(true), densities[index] > contentThreshold * 0.42 {
                content[index] = true
            }
        }

        var ranges: [Range<Int>] = []
        var start: Int?
        for index in content.indices {
            if content[index], start == nil { start = index }
            if (!content[index] || index == content.count - 1), let rangeStart = start {
                let end = content[index] ? index + 1 : index
                if end - rangeStart > length / 5 {
                    ranges.append(rangeStart..<end)
                }
                start = nil
            }
        }
        guard ranges.count >= 2 else { return [] }
        let expanded = ranges.map { range in
            max(0, range.lowerBound - length / 80)..<min(length, range.upperBound + length / 80)
        }
        return Array(expanded.prefix(3))
    }

    private func crops(from rects: [CGRect], image: NSImage, bounds: CGRect) -> [SubfigureCrop] {
        let valid = rects
            .map { $0.integral.intersection(bounds) }
            .filter { !$0.isNull && $0.width > bounds.width * 0.45 && $0.height > bounds.height * 0.22 }
        guard valid.count >= 2 else {
            return [SubfigureCrop(image: image, rect: bounds)]
        }
        return valid.compactMap { rect in
            image.cropped(to: rect).map { SubfigureCrop(image: $0, rect: rect) }
        }
    }

    private func rowInkDensity(bitmap: NSBitmapImageRep, y: Int) -> Double {
        let step = max(1, bitmap.pixelsWide / 520)
        var ink = 0
        var total = 0
        for x in stride(from: 0, to: bitmap.pixelsWide, by: step) {
            total += 1
            if isInk(bitmap: bitmap, x: x, y: y) { ink += 1 }
        }
        return Double(ink) / Double(max(1, total))
    }

    private func columnInkDensity(bitmap: NSBitmapImageRep, x: Int) -> Double {
        let step = max(1, bitmap.pixelsHigh / 520)
        var ink = 0
        var total = 0
        for y in stride(from: 0, to: bitmap.pixelsHigh, by: step) {
            total += 1
            if isInk(bitmap: bitmap, x: x, y: y) { ink += 1 }
        }
        return Double(ink) / Double(max(1, total))
    }

    private func isInk(bitmap: NSBitmapImageRep, x: Int, y: Int) -> Bool {
        guard let color = bitmap.colorAt(x: x, y: y)?.usingColorSpace(.deviceRGB) else { return false }
        let maxChannel = max(color.redComponent, max(color.greenComponent, color.blueComponent))
        let minChannel = min(color.redComponent, min(color.greenComponent, color.blueComponent))
        return color.brightness < 0.88 || maxChannel - minChannel > 0.16
    }
}

struct DetectedCaption: Hashable, Sendable {
    var label: String
    var text: String
    var confidence: Double
}

protocol FigureClassifying: Sendable {
    func classify(imageURL: URL, caption: String) -> FigureKind
}

protocol FigureClassifierBackend: Sendable {
    var name: String { get }
    func classify(imageURL: URL, caption: String) -> FigureKind?
}

struct HybridFigureClassifier: FigureClassifying {
    private let backends: [FigureClassifierBackend] = [
        CaptionFigureClassifierBackend(),
        VisualChartClassifierBackend(),
        RuleFigureClassifierBackend()
    ]

    func classify(imageURL: URL, caption: String) -> FigureKind {
        for backend in backends {
            if let kind = backend.classify(imageURL: imageURL, caption: caption), kind != .unknown {
                return kind
            }
        }
        return .unknown
    }
}

struct CaptionFigureClassifierBackend: FigureClassifierBackend {
    let name = "Caption classifier"

    func classify(imageURL: URL, caption: String) -> FigureKind? {
        RuleBasedFigureClassifier().classify(imageURL: imageURL, caption: caption)
    }
}

struct RuleFigureClassifierBackend: FigureClassifierBackend {
    let name = "Rule fallback"

    func classify(imageURL: URL, caption: String) -> FigureKind? {
        guard let image = NSImage(contentsOf: imageURL),
              let bitmap = NSBitmapImageRep(data: image.tiffRepresentation ?? Data()) else {
            return .unknown
        }
        let aspect = Double(bitmap.pixelsWide) / Double(max(1, bitmap.pixelsHigh))
        if aspect > 2.4 || aspect < 0.35 { return .diagram }
        return .unknown
    }
}

struct VisualChartClassifierBackend: FigureClassifierBackend {
    let name = "Visual chart classifier"

    func classify(imageURL: URL, caption: String) -> FigureKind? {
        guard let image = NSImage(contentsOf: imageURL),
              let bitmap = NSBitmapImageRep(data: image.tiffRepresentation ?? Data()) else {
            return nil
        }
        let darkLines = axisLineScore(bitmap: bitmap)
        let colored = coloredPixelRatio(bitmap: bitmap)
        let textRatio = recognizedTextRatio(image: image)
        if textRatio > 0.42, colored < 0.01 { return .equationOrText }
        if darkLines > 0.16, colored > 0.003 {
            if hasBarLikeBlocks(bitmap: bitmap) { return .barChart }
            if hasSparseColoredComponents(bitmap: bitmap) { return .scatterPlot }
            return .lineChart
        }
        if textRatio > 0.24 { return .diagram }
        return nil
    }

    private func axisLineScore(bitmap: NSBitmapImageRep) -> Double {
        let step = max(1, min(bitmap.pixelsWide, bitmap.pixelsHigh) / 260)
        var dark = 0
        var total = 0
        for y in stride(from: 0, to: bitmap.pixelsHigh, by: step) {
            var rowDark = 0
            for x in stride(from: 0, to: bitmap.pixelsWide, by: step) {
                total += 1
                if let color = bitmap.colorAt(x: x, y: y)?.usingColorSpace(.deviceRGB),
                   color.brightness < 0.28 {
                    dark += 1
                    rowDark += 1
                }
            }
            if Double(rowDark) / Double(max(1, bitmap.pixelsWide / step)) > 0.32 {
                dark += rowDark * 2
            }
        }
        return Double(dark) / Double(max(1, total))
    }

    private func coloredPixelRatio(bitmap: NSBitmapImageRep) -> Double {
        let step = max(1, min(bitmap.pixelsWide, bitmap.pixelsHigh) / 300)
        var colored = 0
        var total = 0
        for y in stride(from: 0, to: bitmap.pixelsHigh, by: step) {
            for x in stride(from: 0, to: bitmap.pixelsWide, by: step) {
                total += 1
                guard let color = bitmap.colorAt(x: x, y: y)?.usingColorSpace(.deviceRGB) else { continue }
                let maxChannel = max(color.redComponent, max(color.greenComponent, color.blueComponent))
                let minChannel = min(color.redComponent, min(color.greenComponent, color.blueComponent))
                if maxChannel - minChannel > 0.18, color.brightness < 0.92 {
                    colored += 1
                }
            }
        }
        return Double(colored) / Double(max(1, total))
    }

    private func hasBarLikeBlocks(bitmap: NSBitmapImageRep) -> Bool {
        coloredPixelRatio(bitmap: bitmap) > 0.08
    }

    private func hasSparseColoredComponents(bitmap: NSBitmapImageRep) -> Bool {
        coloredPixelRatio(bitmap: bitmap) < 0.035
    }

    private func recognizedTextRatio(image: NSImage) -> Double {
        guard let cgImage = image.cgImage(forProposedRect: nil, context: nil, hints: nil) else { return 0 }
        let request = VNRecognizeTextRequest()
        request.recognitionLevel = .fast
        request.usesLanguageCorrection = false
        try? VNImageRequestHandler(cgImage: cgImage, options: [:]).perform([request])
        let textArea = (request.results ?? []).map { $0.boundingBox.width * $0.boundingBox.height }.reduce(0, +)
        return Double(textArea)
    }
}

struct RuleBasedFigureClassifier: FigureClassifying {
    func classify(imageURL: URL, caption: String) -> FigureKind {
        let lower = caption.lowercased()
        if lower.contains("western blot") || lower.contains("microscopy") || lower.contains("image") || lower.contains("staining") {
            return .microscopyOrImage
        }
        if lower.contains("schema") || lower.contains("workflow") || lower.contains("architecture") || lower.contains("diagram") {
            return .diagram
        }
        if lower.contains("table") {
            return .table
        }
        if lower.contains("bar") || lower.contains("column") {
            return .barChart
        }
        if lower.contains("scatter") || lower.contains("point") {
            return .scatterPlot
        }
        if lower.contains("line") || lower.contains("curve") {
            return .lineChart
        }
        if lower.contains("equation") {
            return .equationOrText
        }
        if lower.contains("plot") || lower.contains("curve") || lower.contains("bar") || lower.contains("scatter") || lower.contains("mean") || lower.contains("error bar") || lower.contains("axis") {
            return .dataChart
        }
        return .unknown
    }
}

extension String {
    var fileSafe: String {
        replacingOccurrences(of: #"[/\\:?%*|"<>]"#, with: "-", options: .regularExpression)
            .replacingOccurrences(of: " ", with: "-")
    }
}

extension NSImage {
    var bitmapForAnalysis: NSBitmapImageRep? {
        guard let tiffRepresentation else { return nil }
        return NSBitmapImageRep(data: tiffRepresentation)
    }

    var pngData: Data? {
        guard let tiffRepresentation,
              let bitmap = NSBitmapImageRep(data: tiffRepresentation) else { return nil }
        return bitmap.representation(using: .png, properties: [:])
    }
}

private extension NSColor {
    var brightness: CGFloat {
        guard let color = usingColorSpace(.deviceRGB) else { return 1 }
        return (color.redComponent + color.greenComponent + color.blueComponent) / 3
    }
}
