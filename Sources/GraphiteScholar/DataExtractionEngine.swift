import AppKit
import Foundation
import Vision

enum DataExtractionError: LocalizedError {
    case missingImage
    case unreadableImage
    case noData

    var errorDescription: String? {
        switch self {
        case .missingImage: return "Load a figure before exporting data."
        case .unreadableImage: return "The figure image could not be read."
        case .noData: return "No table cells or chart marks were detected."
        }
    }
}

struct FigureDataExtractionEngine: Sendable {
    func extractWorkbook(project: DigitizerProject, figureKind: FigureKind?) throws -> ExcelWorkbook {
        guard let imageURL = project.imageURL else { throw DataExtractionError.missingImage }
        guard let image = NSImage(contentsOf: imageURL),
              let bitmap = image.bitmapForExtraction else {
            throw DataExtractionError.unreadableImage
        }

        let type = resolvedType(project: project, figureKind: figureKind)
        switch type {
        case .table:
            return try tableWorkbook(imageURL: imageURL, bitmap: bitmap)
        case .bar:
            return try barWorkbook(project: project, bitmap: bitmap)
        case .scatter:
            return try scatterWorkbook(project: project, bitmap: bitmap, mode: .scatter)
        case .xyCurve:
            return try scatterWorkbook(project: project, bitmap: bitmap, mode: .curve)
        }
    }

    private func resolvedType(project: DigitizerProject, figureKind: FigureKind?) -> ChartType {
        if figureKind == .table { return .table }
        if figureKind == .barChart { return .bar }
        if figureKind == .scatterPlot { return .scatter }
        if figureKind == .lineChart { return .xyCurve }
        return project.chartType
    }

    private func tableWorkbook(imageURL: URL, bitmap: NSBitmapImageRep) throws -> ExcelWorkbook {
        guard let baseImage = NSImage(contentsOf: imageURL) else { throw DataExtractionError.unreadableImage }
        let tableImage = TableImageRefiner().refinedImage(from: baseImage, bitmap: bitmap) ?? baseImage
        let cells = try OCRTableExtractor().extract(image: tableImage)
        guard !cells.isEmpty else { throw DataExtractionError.noData }
        let grid = TableGridBuilder().build(cells)
        return ExcelWorkbook(sheets: [
            ExcelSheet(name: "table", rows: grid)
        ])
    }

    private func barWorkbook(project: DigitizerProject, bitmap: NSBitmapImageRep) throws -> ExcelWorkbook {
        let bars = BarChartExtractor().extract(project: project, bitmap: bitmap)
        guard !bars.isEmpty else { throw DataExtractionError.noData }
        let xLabel = project.xAxisLabel?.nilIfBlank ?? "x"
        let yLabel = project.yAxisLabel?.nilIfBlank ?? "y"
        let rows = [
            ["bar_index", xLabel, yLabel, "pixel_center_x", "pixel_top_y", "height_px", "width_px"]
        ] + bars.enumerated().map { index, bar in
            [
                "\(index + 1)",
                bar.x.excelString,
                bar.y.excelString,
                bar.pixelCenter.x.excelString,
                bar.pixelTop.y.excelString,
                bar.height.excelString,
                bar.width.excelString
            ]
        }
        return ExcelWorkbook(sheets: [
            ExcelSheet(name: "bar_data", rows: rows)
        ])
    }

    private func scatterWorkbook(project: DigitizerProject, bitmap: NSBitmapImageRep, mode: PointExtractionMode) throws -> ExcelWorkbook {
        let xLabel = project.xAxisLabel?.nilIfBlank ?? "x"
        let yLabel = project.yAxisLabel?.nilIfBlank ?? "y"
        if !project.extractedSeries.isEmpty {
            let enabled = project.extractedSeries.filter(\.isEnabled)
            let points = enabled.flatMap(\.points)
            guard !points.isEmpty else { throw DataExtractionError.noData }
            var rows = [["series", xLabel, yLabel, "pixel_x", "pixel_y"]]
            for dataset in enabled {
                rows.append(contentsOf: dataset.points.map { point in
                    [
                        dataset.name,
                        point.x.excelString,
                        point.y.excelString,
                        point.pixel.x.excelString,
                        point.pixel.y.excelString
                    ]
                })
            }
            let legendRows = [["series", "red", "green", "blue", "marker_kind"]] + enabled.map {
                [
                    $0.name,
                    Int($0.color.red * 255).description,
                    Int($0.color.green * 255).description,
                    Int($0.color.blue * 255).description,
                    $0.markerKind.rawValue
                ]
            }
            return ExcelWorkbook(sheets: [
                ExcelSheet(name: mode == .curve ? "line_data" : "scatter_data", rows: rows),
                ExcelSheet(name: "series", rows: legendRows)
            ])
        }
        let legend = LegendRecognizer().recognize(bitmap: bitmap)
        let series = ChartPointExtractor().extract(project: project, bitmap: bitmap, legend: legend, mode: mode)
        let points = series.flatMap(\.points)
        guard !points.isEmpty else { throw DataExtractionError.noData }

        var rows = [["series", xLabel, yLabel, "pixel_x", "pixel_y"]]
        for dataset in series {
            rows.append(contentsOf: dataset.points.map { point in
                [
                    dataset.name,
                    point.x.excelString,
                    point.y.excelString,
                    point.pixel.x.excelString,
                    point.pixel.y.excelString
                ]
            })
        }
        let legendRows = [["series", "legend_text", "red", "green", "blue"]] + legend.map {
            [
                $0.name,
                $0.name,
                Int($0.color.red * 255).description,
                Int($0.color.green * 255).description,
                Int($0.color.blue * 255).description
            ]
        }
        return ExcelWorkbook(sheets: [
            ExcelSheet(name: mode == .curve ? "line_data" : "scatter_data", rows: rows),
            ExcelSheet(name: "legend", rows: legendRows)
        ])
    }
}

struct ExcelWorkbook: Sendable {
    var sheets: [ExcelSheet]
}

struct ExcelSheet: Sendable {
    var name: String
    var rows: [[String]]
}

enum ExcelWorkbookWriter {
    static func write(_ workbook: ExcelWorkbook, to url: URL) throws {
        try xml(for: workbook).write(to: url, atomically: true, encoding: .utf8)
    }

    private static func xml(for workbook: ExcelWorkbook) -> String {
        let sheets = workbook.sheets.map { sheet in
            let rows = sheet.rows.map { row in
                "<Row>" + row.map { value in
                    "<Cell><Data ss:Type=\"String\">\(escape(value))</Data></Cell>"
                }.joined() + "</Row>"
            }.joined(separator: "\n")
            return """
            <Worksheet ss:Name="\(escape(sheet.name))">
              <Table>
            \(rows)
              </Table>
            </Worksheet>
            """
        }.joined(separator: "\n")

        return """
        <?xml version="1.0"?>
        <?mso-application progid="Excel.Sheet"?>
        <Workbook xmlns="urn:schemas-microsoft-com:office:spreadsheet"
          xmlns:o="urn:schemas-microsoft-com:office:office"
          xmlns:x="urn:schemas-microsoft-com:office:excel"
          xmlns:ss="urn:schemas-microsoft-com:office:spreadsheet"
          xmlns:html="http://www.w3.org/TR/REC-html40">
        \(sheets)
        </Workbook>
        """
    }

    private static func escape(_ text: String) -> String {
        text
            .replacingOccurrences(of: "&", with: "&amp;")
            .replacingOccurrences(of: "<", with: "&lt;")
            .replacingOccurrences(of: ">", with: "&gt;")
            .replacingOccurrences(of: "\"", with: "&quot;")
    }
}

private struct OCRCell: Sendable {
    var text: String
    var bbox: CGRect
}

private struct OCRTableExtractor {
    func extract(image: NSImage) throws -> [OCRCell] {
        guard let cgImage = image.cgImage(forProposedRect: nil, context: nil, hints: nil) else {
            throw DataExtractionError.unreadableImage
        }
        let request = VNRecognizeTextRequest()
        request.recognitionLevel = .accurate
        request.usesLanguageCorrection = false

        let handler = VNImageRequestHandler(cgImage: cgImage, options: [:])
        try handler.perform([request])

        return (request.results ?? []).flatMap { observation -> [OCRCell] in
            guard let text = observation.topCandidates(1).first?.string.nilIfBlank else { return [] }
            let bbox = CGRect(
                x: observation.boundingBox.minX * CGFloat(cgImage.width),
                y: (1 - observation.boundingBox.maxY) * CGFloat(cgImage.height),
                width: observation.boundingBox.width * CGFloat(cgImage.width),
                height: observation.boundingBox.height * CGFloat(cgImage.height)
            )
            return splitCellText(text, bbox: bbox)
        }
    }

    private func splitCellText(_ text: String, bbox: CGRect) -> [OCRCell] {
        let parts = text.components(separatedBy: .whitespaces).filter { !$0.isEmpty }
        guard parts.count > 1 else {
            return [OCRCell(text: text, bbox: bbox)]
        }

        let weights = parts.map { max(1.0, CGFloat($0.count)) }
        let total = weights.reduce(0, +)
        var x = bbox.minX
        return zip(parts, weights).map { part, weight in
            let width = bbox.width * (weight / total)
            defer { x += width }
            return OCRCell(
                text: part,
                bbox: CGRect(x: x, y: bbox.minY, width: width, height: bbox.height)
            )
        }
    }
}

struct TableImageRefiner {
    func refinedImage(from image: NSImage, bitmap: NSBitmapImageRep) -> NSImage? {
        guard let rect = tableBounds(in: bitmap) else { return nil }
        return image.cropped(to: rect)
    }

    private func tableBounds(in bitmap: NSBitmapImageRep) -> CGRect? {
        let width = bitmap.pixelsWide
        let height = bitmap.pixelsHigh
        guard width > 80, height > 80 else { return nil }

        let minRuleLength = max(80, Int(Double(width) * 0.32))
        var rules: [HorizontalRule] = []

        for y in 0..<height {
            var best: ClosedRange<Int>?
            var currentStart: Int?
            for x in 0..<width {
                if isRuleInk(bitmap.colorAt(x: x, y: y)) {
                    if currentStart == nil { currentStart = x }
                } else if let start = currentStart {
                    let range = start...max(start, x - 1)
                    if best == nil || range.count > best!.count {
                        best = range
                    }
                    currentStart = nil
                }
            }
            if let start = currentStart {
                let range = start...max(start, width - 1)
                if best == nil || range.count > best!.count {
                    best = range
                }
            }
            if let best, best.count >= minRuleLength {
                rules.append(HorizontalRule(y: y, xRange: best))
            }
        }

        let groups = grouped(rules)
        guard groups.count >= 2 else { return nil }
        let representativeRules = groups.map { group in group[group.count / 2] }
        let minY = max(0, (groups.first?.first?.y ?? 0) - 18)
        let maxY = min(height - 1, (groups.last?.last?.y ?? height - 1) + 18)
        let minXs = representativeRules.map { $0.xRange.lowerBound }.sorted()
        let maxXs = representativeRules.map { $0.xRange.upperBound }.sorted()
        guard let medianMinX = median(minXs),
              let medianMaxX = median(maxXs),
              medianMaxX - medianMinX > width / 4 else { return nil }

        let minX = max(0, medianMinX - 18)
        let maxX = min(width - 1, medianMaxX + 18)
        return CGRect(x: minX, y: minY, width: maxX - minX + 1, height: maxY - minY + 1)
    }

    private func isRuleInk(_ color: NSColor?) -> Bool {
        guard let color = color?.usingColorSpace(.deviceRGB) else { return false }
        let brightness = (color.redComponent + color.greenComponent + color.blueComponent) / 3
        let saturation = max(color.redComponent, color.greenComponent, color.blueComponent) - min(color.redComponent, color.greenComponent, color.blueComponent)
        return brightness < 0.42 && saturation < 0.18
    }

    private func grouped(_ values: [HorizontalRule]) -> [[HorizontalRule]] {
        var groups: [[HorizontalRule]] = []
        for value in values {
            if let last = groups.last?.last, value.y - last.y <= 2 {
                groups[groups.count - 1].append(value)
            } else {
                groups.append([value])
            }
        }
        return groups
    }

    private func median(_ values: [Int]) -> Int? {
        guard !values.isEmpty else { return nil }
        return values[values.count / 2]
    }

    private struct HorizontalRule {
        var y: Int
        var xRange: ClosedRange<Int>
    }
}

private struct TableGridBuilder {
    func build(_ cells: [OCRCell]) -> [[String]] {
        let usefulCells = cells.filter { cell in
            let text = cell.text.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !text.isEmpty else { return false }
            if text.range(of: #"^\[\d+\]$"#, options: .regularExpression) != nil { return false }
            return true
        }
        let sorted = usefulCells.sorted { lhs, rhs in
            abs(lhs.bbox.midY - rhs.bbox.midY) > 14 ? lhs.bbox.midY < rhs.bbox.midY : lhs.bbox.midX < rhs.bbox.midX
        }
        var rows: [[OCRCell]] = []
        for cell in sorted {
            if let index = rows.firstIndex(where: { row in
                guard let first = row.first else { return false }
                return abs(first.bbox.midY - cell.bbox.midY) < max(14, first.bbox.height * 0.75)
            }) {
                rows[index].append(cell)
            } else {
                rows.append([cell])
            }
        }

        let columnCenters = inferColumnCenters(from: rows)
        return rows.map { row in
            var values = Array(repeating: "", count: max(columnCenters.count, row.count))
            for cell in row.sorted(by: { $0.bbox.midX < $1.bbox.midX }) {
                let column = nearestIndex(to: cell.bbox.midX, in: columnCenters) ?? values.count - 1
                values[column] = values[column].isEmpty ? cell.text : "\(values[column]) \(cell.text)"
            }
            return values
        }
    }

    private func inferColumnCenters(from rows: [[OCRCell]]) -> [CGFloat] {
        let denseRows = rows.sorted { $0.count > $1.count }
        if let best = denseRows.first, best.count >= 4 {
            return uniqueCenters(best.map { $0.bbox.midX }.sorted(), mergeDistance: 24)
        }
        return uniqueCenters(rows.flatMap { $0.map(\.bbox.midX) }.sorted(), mergeDistance: 28)
    }

    private func uniqueCenters(_ centers: [CGFloat], mergeDistance: CGFloat) -> [CGFloat] {
        centers.reduce(into: [CGFloat]()) { result, center in
            if let last = result.last, abs(last - center) < mergeDistance {
                result[result.count - 1] = (last + center) / 2
            } else {
                result.append(center)
            }
        }
    }

    private func nearestIndex(to value: CGFloat, in centers: [CGFloat]) -> Int? {
        centers.enumerated().min(by: { abs($0.element - value) < abs($1.element - value) })?.offset
    }
}

private struct ExtractedBar: Sendable {
    var pixelCenter: CGPoint
    var pixelTop: CGPoint
    var x: Double
    var y: Double
    var height: Double
    var width: Double
}

private struct BarChartExtractor {
    func extract(project: DigitizerProject, bitmap: NSBitmapImageRep) -> [ExtractedBar] {
        let components = ConnectedComponentExtractor().components(
            bitmap: bitmap,
            roi: project.roi,
            targetColor: project.foregroundColor.nsColor,
            tolerance: project.colorDistance
        )

        return components
            .filter { $0.rect.height > 14 && $0.rect.width > 4 && $0.area > 30 }
            .sorted { $0.rect.midX < $1.rect.midX }
            .map { component in
                let top = CGPoint(x: component.rect.midX, y: component.rect.minY)
                let center = CGPoint(x: component.rect.midX, y: component.rect.midY)
                let mapped = (try? DigitizerEngine().map(pixel: top, project: project)) ?? top
                return ExtractedBar(
                    pixelCenter: center,
                    pixelTop: top,
                    x: mapped.x,
                    y: mapped.y,
                    height: component.rect.height,
                    width: component.rect.width
                )
            }
    }
}

private enum PointExtractionMode {
    case scatter
    case curve
}

private struct ExtractedSeries: Sendable {
    var name: String
    var color: CodableColor
    var points: [DigitizedPoint]
}

private struct LegendEntry: Sendable {
    var name: String
    var color: CodableColor
}

private struct LegendRecognizer {
    func recognize(bitmap: NSBitmapImageRep) -> [LegendEntry] {
        guard let cgImage = bitmap.cgImage else { return [] }
        let request = VNRecognizeTextRequest()
        request.recognitionLevel = .fast
        request.usesLanguageCorrection = false
        let handler = VNImageRequestHandler(cgImage: cgImage, options: [:])
        try? handler.perform([request])

        let candidates = (request.results ?? []).compactMap { observation -> LegendEntry? in
            guard observation.boundingBox.minX > 0.45 || observation.boundingBox.maxY > 0.70,
                  let text = observation.topCandidates(1).first?.string.nilIfBlank else { return nil }
            let rect = CGRect(
                x: observation.boundingBox.minX * CGFloat(bitmap.pixelsWide),
                y: (1 - observation.boundingBox.maxY) * CGFloat(bitmap.pixelsHigh),
                width: observation.boundingBox.width * CGFloat(bitmap.pixelsWide),
                height: observation.boundingBox.height * CGFloat(bitmap.pixelsHigh)
            )
            let sample = sampleColor(leftOf: rect, bitmap: bitmap)
            return LegendEntry(name: text, color: sample)
        }

        return Array(candidates.prefix(8))
    }

    private func sampleColor(leftOf rect: CGRect, bitmap: NSBitmapImageRep) -> CodableColor {
        let xStart = max(0, Int(rect.minX) - 34)
        let xEnd = max(0, Int(rect.minX) - 4)
        let yStart = max(0, Int(rect.minY))
        let yEnd = min(bitmap.pixelsHigh - 1, Int(rect.maxY))
        var samples: [(Double, Double, Double)] = []
        for y in yStart...max(yStart, yEnd) {
            for x in xStart...max(xStart, xEnd) {
                guard let color = bitmap.colorAt(x: x, y: y)?.usingColorSpace(.deviceRGB),
                      color.brightness < 0.92 else { continue }
                samples.append((Double(color.redComponent), Double(color.greenComponent), Double(color.blueComponent)))
            }
        }
        guard !samples.isEmpty else {
            return CodableColor(red: 0, green: 0.82, blue: 0.92, alpha: 1)
        }
        let r = samples.map(\.0).reduce(0, +) / Double(samples.count)
        let g = samples.map(\.1).reduce(0, +) / Double(samples.count)
        let b = samples.map(\.2).reduce(0, +) / Double(samples.count)
        return CodableColor(red: r, green: g, blue: b, alpha: 1)
    }
}

private struct ChartPointExtractor {
    func extract(project: DigitizerProject, bitmap: NSBitmapImageRep, legend: [LegendEntry], mode: PointExtractionMode) -> [ExtractedSeries] {
        let entries = legend.isEmpty ? [
            LegendEntry(name: project.legendFallbackName.nilIfBlank ?? "series_1", color: project.foregroundColor)
        ] : legend

        return entries.map { entry in
            let components = ConnectedComponentExtractor().components(
                bitmap: bitmap,
                roi: project.roi,
                targetColor: entry.color.nsColor,
                tolerance: project.colorDistance
            )
            let points: [DigitizedPoint]
            switch mode {
            case .scatter:
                points = scatterPoints(components: components, project: project)
            case .curve:
                points = curvePoints(components: components, project: project)
            }
            return ExtractedSeries(name: entry.name, color: entry.color, points: points)
        }
    }

    private func scatterPoints(components: [PixelComponent], project: DigitizerProject) -> [DigitizedPoint] {
        components
            .filter { $0.area >= 8 && $0.rect.width <= 80 && $0.rect.height <= 80 }
            .map { component in
                let pixel = CGPoint(x: component.rect.midX, y: component.rect.midY)
                let mapped = (try? DigitizerEngine().map(pixel: pixel, project: project)) ?? pixel
                return DigitizedPoint(pixel: pixel, x: mapped.x, y: mapped.y)
            }
    }

    private func curvePoints(components: [PixelComponent], project: DigitizerProject) -> [DigitizedPoint] {
        let pixels = components.flatMap(\.pixels)
        let grouped = Dictionary(grouping: pixels) { Int($0.x / 5) }
        return grouped.keys.sorted().compactMap { key in
            guard let bucket = grouped[key], !bucket.isEmpty else { return nil }
            let x = bucket.map(\.x).reduce(0, +) / CGFloat(bucket.count)
            let y = bucket.map(\.y).sorted()[bucket.count / 2]
            let pixel = CGPoint(x: x, y: y)
            let mapped = (try? DigitizerEngine().map(pixel: pixel, project: project)) ?? pixel
            return DigitizedPoint(pixel: pixel, x: mapped.x, y: mapped.y)
        }
    }
}

private struct PixelComponent: Sendable {
    var rect: CGRect
    var area: Int
    var pixels: [CGPoint]
}

private struct ConnectedComponentExtractor {
    func components(bitmap: NSBitmapImageRep, roi: CGRect?, targetColor: NSColor, tolerance: Double) -> [PixelComponent] {
        let target = targetColor.usingColorSpace(.deviceRGB) ?? .cyan
        let bounds = roi ?? CGRect(x: 0, y: 0, width: bitmap.pixelsWide, height: bitmap.pixelsHigh)
        let minX = max(0, Int(bounds.minX))
        let maxX = min(bitmap.pixelsWide - 1, Int(bounds.maxX))
        let minY = max(0, Int(bounds.minY))
        let maxY = min(bitmap.pixelsHigh - 1, Int(bounds.maxY))
        guard minX <= maxX, minY <= maxY else { return [] }

        var mask = Set<Int>()
        for y in minY...maxY {
            for x in minX...maxX {
                guard let color = bitmap.colorAt(x: x, y: y)?.usingColorSpace(.deviceRGB),
                      color.distance(to: target) <= tolerance else { continue }
                mask.insert(y * bitmap.pixelsWide + x)
            }
        }

        var visited = Set<Int>()
        var output: [PixelComponent] = []
        for seed in mask where !visited.contains(seed) {
            var stack = [seed]
            visited.insert(seed)
            var pixels: [CGPoint] = []
            var minPX = Int.max
            var maxPX = 0
            var minPY = Int.max
            var maxPY = 0

            while let current = stack.popLast() {
                let x = current % bitmap.pixelsWide
                let y = current / bitmap.pixelsWide
                pixels.append(CGPoint(x: x, y: y))
                minPX = min(minPX, x)
                maxPX = max(maxPX, x)
                minPY = min(minPY, y)
                maxPY = max(maxPY, y)

                for neighbor in neighbors(x: x, y: y, width: bitmap.pixelsWide, height: bitmap.pixelsHigh) {
                    guard mask.contains(neighbor), !visited.contains(neighbor) else { continue }
                    visited.insert(neighbor)
                    stack.append(neighbor)
                }
            }

            output.append(PixelComponent(
                rect: CGRect(x: minPX, y: minPY, width: maxPX - minPX + 1, height: maxPY - minPY + 1),
                area: pixels.count,
                pixels: pixels
            ))
        }
        return output
    }

    private func neighbors(x: Int, y: Int, width: Int, height: Int) -> [Int] {
        var result: [Int] = []
        for dy in -1...1 {
            for dx in -1...1 where !(dx == 0 && dy == 0) {
                let nx = x + dx
                let ny = y + dy
                if nx >= 0, ny >= 0, nx < width, ny < height {
                    result.append(ny * width + nx)
                }
            }
        }
        return result
    }
}

private extension NSImage {
    var bitmapForExtraction: NSBitmapImageRep? {
        guard let tiffRepresentation else { return nil }
        return NSBitmapImageRep(data: tiffRepresentation)
    }
}

private extension NSColor {
    var brightness: CGFloat {
        guard let color = usingColorSpace(.deviceRGB) else { return 1 }
        return (color.redComponent + color.greenComponent + color.blueComponent) / 3
    }

    func distance(to other: NSColor) -> Double {
        let dr = Double(redComponent - other.redComponent) * 255
        let dg = Double(greenComponent - other.greenComponent) * 255
        let db = Double(blueComponent - other.blueComponent) * 255
        return sqrt(dr * dr + dg * dg + db * db)
    }
}

private extension Double {
    var excelString: String {
        if isFinite {
            return String(format: "%.8g", self)
        }
        return ""
    }
}

private extension CGFloat {
    var excelString: String { Double(self).excelString }
}
