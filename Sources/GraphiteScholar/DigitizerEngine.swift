import AppKit
import Foundation
import Vision

enum DigitizerError: LocalizedError {
    case missingImage
    case incompleteCalibration
    case unreadableImage
    case noDataMarks
    case poorCalibration(String)

    var errorDescription: String? {
        switch self {
        case .missingImage: return "Load a data figure before extraction."
        case .incompleteCalibration: return "Add two X calibration points and two Y calibration points."
        case .unreadableImage: return "The selected figure image could not be sampled."
        case .noDataMarks: return "No marker points were detected. Try increasing Color distance, selecting the line color again, or switching to Curve sampling."
        case .poorCalibration(let message): return message
        }
    }
}

struct DigitizerEngine {
    func axisLabels(for imageURL: URL) -> (x: String?, y: String?) {
        guard let image = NSImage(contentsOf: imageURL),
              let bitmap = image.bitmap,
              let cgImage = bitmap.cgImage else { return (nil, nil) }

        let request = VNRecognizeTextRequest()
        request.recognitionLevel = .accurate
        request.usesLanguageCorrection = false
        try? VNImageRequestHandler(cgImage: cgImage, options: [:]).perform([request])

        let observations = (request.results ?? []).compactMap { observation -> (text: String, rect: CGRect)? in
            guard let text = observation.topCandidates(1).first?.string.nilIfBlank else { return nil }
            let rect = CGRect(
                x: observation.boundingBox.minX * CGFloat(bitmap.pixelsWide),
                y: (1 - observation.boundingBox.maxY) * CGFloat(bitmap.pixelsHigh),
                width: observation.boundingBox.width * CGFloat(bitmap.pixelsWide),
                height: observation.boundingBox.height * CGFloat(bitmap.pixelsHigh)
            )
            let cleaned = cleanAxisLabel(text)
            guard cleaned != nil else { return nil }
            return (cleaned!, rect)
        }

        let width = CGFloat(bitmap.pixelsWide)
        let height = CGFloat(bitmap.pixelsHigh)
        let xCandidates = observations
            .filter { item in
                item.rect.midY > height * 0.62 &&
                    item.rect.midX > width * 0.18 &&
                    item.rect.midX < width * 0.88 &&
                    item.text.count <= 60
            }
            .sorted { lhs, rhs in
                let lhsScore = abs(lhs.rect.midX - width * 0.52) + abs(lhs.rect.midY - height * 0.84)
                let rhsScore = abs(rhs.rect.midX - width * 0.52) + abs(rhs.rect.midY - height * 0.84)
                return lhsScore < rhsScore
            }

        let yCandidates = observations
            .filter { item in
                item.rect.midX < width * 0.28 &&
                    item.rect.midY > height * 0.12 &&
                    item.rect.midY < height * 0.85 &&
                    item.text.count <= 60
            }
            .sorted { lhs, rhs in
                let lhsScore = abs(lhs.rect.midX - width * 0.10) + abs(lhs.rect.midY - height * 0.48)
                let rhsScore = abs(rhs.rect.midX - width * 0.10) + abs(rhs.rect.midY - height * 0.48)
                return lhsScore < rhsScore
            }

        return (xCandidates.first?.text, yCandidates.first?.text)
    }

    func calibrationQuality(project: DigitizerProject) -> CalibrationQuality {
        guard project.xCalibration.count >= 2, project.yCalibration.count >= 2 else {
            return CalibrationQuality(isUsable: false, message: "Add two X calibration points and two Y calibration points.", xCoverage: 0, yCoverage: 0)
        }
        if project.xScale == .logarithmic, project.xCalibration.contains(where: { $0.value <= 0 }) {
            return CalibrationQuality(isUsable: false, message: "Log X calibration values must be greater than zero.", xCoverage: 0, yCoverage: 0)
        }
        if project.yScale == .logarithmic, project.yCalibration.contains(where: { $0.value <= 0 }) {
            return CalibrationQuality(isUsable: false, message: "Log Y calibration values must be greater than zero.", xCoverage: 0, yCoverage: 0)
        }
        let xVector = project.xCalibration[1].pixel - project.xCalibration[0].pixel
        let yVector = project.yCalibration[1].pixel - project.yCalibration[0].pixel
        if xVector.length < 4 {
            return CalibrationQuality(isUsable: false, message: "X calibration points are too close. Choose two different ticks or endpoints on the x-axis.", xCoverage: 0, yCoverage: 0)
        }
        if yVector.length < 4 {
            return CalibrationQuality(isUsable: false, message: "Y calibration points are too close. Choose two different ticks or endpoints on the y-axis.", xCoverage: 0, yCoverage: 0)
        }
        if abs(xVector.cross(yVector)) < max(16, xVector.length * yVector.length * 0.08) {
            return CalibrationQuality(isUsable: false, message: "The two calibrated axes look nearly parallel. Choose points on the x-axis and y-axis separately.", xCoverage: 0, yCoverage: 0)
        }
        let plot = estimatedPlotArea(project: project)
        let xDistance = xVector.length
        let yDistance = yVector.length
        let xCoverage = Double(xDistance / max(1, plot.width))
        let yCoverage = Double(yDistance / max(1, plot.height))
        if xCoverage < 0.25 {
            return CalibrationQuality(isUsable: false, message: "X calibration points are too close. Choose left and right ticks near the ends of the x-axis.", xCoverage: xCoverage, yCoverage: yCoverage)
        }
        if yCoverage < 0.25 {
            return CalibrationQuality(isUsable: false, message: "Y calibration points are too close. Choose lower and upper ticks near the ends of the y-axis.", xCoverage: xCoverage, yCoverage: yCoverage)
        }
        return CalibrationQuality(isUsable: true, message: "Calibration looks usable.", xCoverage: xCoverage, yCoverage: yCoverage)
    }

    func seriesColorCandidates(for imageURL: URL, limit: Int = 6) -> [SeriesColorCandidate] {
        guard let image = NSImage(contentsOf: imageURL), let bitmap = image.bitmap else { return [] }
        var buckets: [String: (red: Double, green: Double, blue: Double, count: Int)] = [:]
        let strideSize = max(1, min(bitmap.pixelsWide, bitmap.pixelsHigh) / 420)

        for y in stride(from: 0, to: bitmap.pixelsHigh, by: strideSize) {
            for x in stride(from: 0, to: bitmap.pixelsWide, by: strideSize) {
                guard let color = bitmap.colorAt(x: x, y: y)?.usingColorSpace(.deviceRGB) else { continue }
                let candidate = CodableColor(
                    red: Double(color.redComponent),
                    green: Double(color.greenComponent),
                    blue: Double(color.blueComponent),
                    alpha: 1
                )
                let brightness = (candidate.red + candidate.green + candidate.blue) / 3
                let saturation = max(max(candidate.red, candidate.green), candidate.blue) - min(min(candidate.red, candidate.green), candidate.blue)
                guard brightness > 0.12, brightness < 0.90, saturation > 0.16, !candidate.isLikelyAxisOrTextColor else { continue }

                let qr = Int((candidate.red * 255) / 32)
                let qg = Int((candidate.green * 255) / 32)
                let qb = Int((candidate.blue * 255) / 32)
                let key = "\(qr)-\(qg)-\(qb)"
                var bucket = buckets[key] ?? (0, 0, 0, 0)
                bucket.red += candidate.red
                bucket.green += candidate.green
                bucket.blue += candidate.blue
                bucket.count += 1
                buckets[key] = bucket
            }
        }

        let rawCandidates = buckets.values
            .filter { $0.count >= 10 }
            .sorted { $0.count > $1.count }
            .compactMap { bucket -> SeriesColorCandidate? in
                guard bucket.count > 0 else { return nil }
                let color = CodableColor(
                    red: bucket.red / Double(bucket.count),
                    green: bucket.green / Double(bucket.count),
                    blue: bucket.blue / Double(bucket.count),
                    alpha: 1
                )
                guard !color.isLikelyAxisOrTextColor else { return nil }
                return SeriesColorCandidate(color: color, coverage: bucket.count, label: color.readableName)
            }

        var merged: [SeriesColorCandidate] = []
        for candidate in rawCandidates {
            let ns = candidate.color.nsColor.usingColorSpace(.deviceRGB) ?? .cyan
            let isDuplicate = merged.contains { existing in
                let other = existing.color.nsColor.usingColorSpace(.deviceRGB) ?? .cyan
                return ns.distance(to: other) < 96 || existing.label == candidate.label
            }
            if !isDuplicate {
                merged.append(candidate)
            }
            if merged.count >= limit { break }
        }
        return merged
    }

    func legendSeriesCandidates(for imageURL: URL, fallbackColors: [SeriesColorCandidate]) -> [DigitizedSeries] {
        guard let image = NSImage(contentsOf: imageURL),
              let bitmap = image.bitmap,
              let cgImage = bitmap.cgImage else { return [] }
        let request = VNRecognizeTextRequest()
        request.recognitionLevel = .accurate
        request.usesLanguageCorrection = false
        let handler = VNImageRequestHandler(cgImage: cgImage, options: [:])
        try? handler.perform([request])

        var output: [DigitizedSeries] = []
        for observation in request.results ?? [] {
            guard observation.boundingBox.minX > 0.35,
                  observation.boundingBox.maxY > 0.45,
                  let rawText = observation.topCandidates(1).first?.string.nilIfBlank else { continue }
            let text = rawText
                .replacingOccurrences(of: #"\s*\[[^\]]+\]"#, with: "", options: .regularExpression)
                .trimmingCharacters(in: .whitespacesAndNewlines)
            guard !text.isEmpty, text.count <= 40 else { continue }
            let rect = CGRect(
                x: observation.boundingBox.minX * CGFloat(bitmap.pixelsWide),
                y: observation.boundingBox.minY * CGFloat(bitmap.pixelsHigh),
                width: observation.boundingBox.width * CGFloat(bitmap.pixelsWide),
                height: observation.boundingBox.height * CGFloat(bitmap.pixelsHigh)
            )
            let sampled = sampleLegendColor(leftOf: rect, bitmap: bitmap)
            let color = closestColor(to: sampled, fallbackColors: fallbackColors) ?? sampled
            guard !color.isLikelyAxisOrTextColor else { continue }
            if output.contains(where: { $0.name.caseInsensitiveCompare(text) == .orderedSame }) { continue }
            output.append(DigitizedSeries(name: text, color: color))
            if output.count >= 6 { break }
        }
        return output
    }

    func map(pixel: CGPoint, project: DigitizerProject) throws -> CGPoint {
        guard project.xCalibration.count >= 2, project.yCalibration.count >= 2 else {
            throw DigitizerError.incompleteCalibration
        }
        let quality = calibrationQuality(project: project)
        guard quality.isUsable else {
            throw DigitizerError.poorCalibration(quality.message)
        }
        if let mapped = mapUsingCalibratedAxes(pixel: pixel, project: project) {
            return mapped
        }
        let x = mapAxis(pixelValue: pixel.x, calibration: project.xCalibration, coordinate: \.x, scale: project.xScale)
        let y = mapAxis(pixelValue: pixel.y, calibration: project.yCalibration, coordinate: \.y, scale: project.yScale)
        return CGPoint(x: x, y: y)
    }

    func autoExtractSeries(project: DigitizerProject) throws -> [DigitizedSeries] {
        try mapDetectedSeries(detectSeriesPixels(project: project), project: project)
    }

    func detectSeriesPixels(project: DigitizerProject) throws -> [DetectedSeries] {
        guard let imageURL = project.imageURL else { throw DigitizerError.missingImage }
        guard let image = NSImage(contentsOf: imageURL), let bitmap = image.bitmap else {
            throw DigitizerError.unreadableImage
        }

        let plotArea = PlotAreaDetector().detect(project: project, bitmap: bitmap)
        let legendArea = LegendBoxDetector().detect(bitmap: bitmap)
        let definitions = enabledSeriesDefinitions(from: project)
        let output = definitions.map { definition in
            var series = DetectedSeries(
                id: definition.id,
                seriesID: definition.id,
                name: definition.name,
                color: definition.color,
                markerKind: definition.markerKind,
                expectedPointCount: definition.expectedPointCount,
                detectionConfidence: definition.detectionConfidence,
                points: [],
                isEnabled: definition.isEnabled
            )
            switch project.extractionMode {
            case .markerOnly:
                series.points = MarkerOnlyExtractor().extract(
                    project: project,
                    bitmap: bitmap,
                    series: definition,
                    plotArea: plotArea,
                    exclusionAreas: legendArea.map { [$0] } ?? []
                )
            case .curveSampling:
                series.points = extractCurvePixels(project: project, bitmap: bitmap, color: definition.color)
            }
            return series
        }
        if output.flatMap(\.points).isEmpty {
            throw DigitizerError.noDataMarks
        }
        return output
    }

    func mapDetectedSeries(_ detectedSeries: [DetectedSeries], project: DigitizerProject) throws -> [DigitizedSeries] {
        return try detectedSeries.map { detected in
            var points = try detected.points.map { point in
                let mapped = try map(pixel: point.pixel, project: project)
                return DigitizedPoint(id: point.id, pixel: point.pixel, x: mapped.x, y: mapped.y)
            }
            points.sort { $0.x == $1.x ? $0.y < $1.y : $0.x < $1.x }
            return DigitizedSeries(
                id: detected.seriesID ?? detected.id,
                name: detected.name,
                color: detected.color,
                markerKind: detected.markerKind,
                expectedPointCount: detected.expectedPointCount,
                detectionConfidence: detected.detectionConfidence,
                points: points,
                isEnabled: detected.isEnabled
            )
        }
    }

    func autoExtract(project: DigitizerProject) throws -> [DigitizedPoint] {
        try autoExtractSeries(project: project).flatMap(\.points)
    }

    func csv(for series: [DigitizedSeries], xLabel: String = "x", yLabel: String = "y") -> String {
        let xHeader = csvEscaped(xLabel.nilIfBlank ?? "x")
        let yHeader = csvEscaped(yLabel.nilIfBlank ?? "y")
        let rows = series
            .filter(\.isEnabled)
            .flatMap { dataset in
                dataset.points.sorted { $0.x == $1.x ? $0.y < $1.y : $0.x < $1.x }
                    .map { "\(csvEscaped(dataset.name)),\($0.x),\($0.y),\($0.pixel.x),\($0.pixel.y)" }
            }
        return (["series,\(xHeader),\(yHeader),pixel_x,pixel_y"] + rows).joined(separator: "\n")
    }

    private func extractCurvePixels(project: DigitizerProject, bitmap: NSBitmapImageRep, color: CodableColor) -> [DetectedPoint] {
        let roi = project.roi ?? CGRect(origin: .zero, size: CGSize(width: bitmap.pixelsWide, height: bitmap.pixelsHigh))
        let target = color.nsColor.usingColorSpace(.deviceRGB) ?? .cyan
        let step = project.chartType == .scatter ? 3 : 2
        var points: [DetectedPoint] = []

        let minX = max(0, Int(roi.minX))
        let maxX = min(bitmap.pixelsWide - 1, Int(roi.maxX))
        let minY = max(0, Int(roi.minY))
        let maxY = min(bitmap.pixelsHigh - 1, Int(roi.maxY))

        for displayY in stride(from: minY, through: maxY, by: step) {
            let sampleY = bitmap.sampleY(forDisplayY: displayY)
            for x in stride(from: minX, through: maxX, by: step) {
                guard let sampled = bitmap.colorAt(x: x, y: sampleY)?.usingColorSpace(.deviceRGB) else { continue }
                if sampled.distance(to: target) <= project.colorDistance {
                    let displayPixel = CGPoint(x: CGFloat(x), y: CGFloat(displayY))
                    points.append(DetectedPoint(pixel: displayPixel))
                }
            }
        }

        return thin(points)
    }

    private func estimatedPlotArea(project: DigitizerProject) -> CGRect {
        let xs = (project.xCalibration + project.yCalibration).map(\.pixel.x)
        let ys = (project.xCalibration + project.yCalibration).map(\.pixel.y)
        guard let minX = xs.min(), let maxX = xs.max(), let minY = ys.min(), let maxY = ys.max() else {
            return CGRect(x: 0, y: 0, width: 1, height: 1)
        }
        return CGRect(x: minX, y: minY, width: max(1, maxX - minX), height: max(1, maxY - minY)).insetBy(dx: -80, dy: -80)
    }

    func csv(for points: [DigitizedPoint], xLabel: String = "x", yLabel: String = "y") -> String {
        let xHeader = csvEscaped(xLabel.nilIfBlank ?? "x")
        let yHeader = csvEscaped(yLabel.nilIfBlank ?? "y")
        let rows = points.sorted { $0.x == $1.x ? $0.y < $1.y : $0.x < $1.x }
            .map { "\($0.x),\($0.y)" }
        return (["\(xHeader),\(yHeader)"] + rows).joined(separator: "\n")
    }

    private func cleanAxisLabel(_ text: String) -> String? {
        let cleaned = text
            .replacingOccurrences(of: #"\s+"#, with: " ", options: .regularExpression)
            .trimmingCharacters(in: .whitespacesAndNewlines)
        guard cleaned.count >= 2, cleaned.count <= 70 else { return nil }
        let lower = cleaned.lowercased()
        let reject = ["swin", "van", "pvt", "deit", "focal", "convnext", "figure", "table"]
        if reject.contains(where: { lower == $0 || lower.hasPrefix("\($0) [") }) { return nil }
        let digitRatio = Double(cleaned.filter(\.isNumber).count) / Double(max(1, cleaned.count))
        guard digitRatio < 0.65 else { return nil }
        return cleaned
    }

    private func csvEscaped(_ value: String) -> String {
        if value.contains(",") || value.contains("\"") || value.contains("\n") {
            return "\"\(value.replacingOccurrences(of: "\"", with: "\"\""))\""
        }
        return value
    }

    private func enabledSeriesDefinitions(from project: DigitizerProject) -> [DigitizedSeries] {
        let enabled = project.extractedSeries.filter(\.isEnabled)
        if !enabled.isEmpty { return enabled.map { series in
            var copy = series
            copy.points = []
            return copy
        } }
        return [
            DigitizedSeries(name: project.legendFallbackName.nilIfBlank ?? "series_1", color: project.foregroundColor)
        ]
    }

    private func sampleLegendColor(leftOf rect: CGRect, bitmap: NSBitmapImageRep) -> CodableColor {
        let xStart = max(0, Int(rect.minX) - 52)
        let xEnd = max(0, Int(rect.minX) - 4)
        let yStart = max(0, Int(rect.minY) - 8)
        let yEnd = min(bitmap.pixelsHigh - 1, Int(rect.maxY) + 8)
        var samples: [CodableColor] = []
        guard xStart <= xEnd, yStart <= yEnd else {
            return CodableColor(red: 0, green: 0.82, blue: 0.92, alpha: 1)
        }
        for y in yStart...yEnd {
            for x in xStart...xEnd {
                guard let color = bitmap.colorAt(x: x, y: y)?.usingColorSpace(.deviceRGB) else { continue }
                let sample = CodableColor(
                    red: Double(color.redComponent),
                    green: Double(color.greenComponent),
                    blue: Double(color.blueComponent),
                    alpha: 1
                )
                if !sample.isLikelyAxisOrTextColor, color.brightness < 0.94 {
                    samples.append(sample)
                }
            }
        }
        guard !samples.isEmpty else {
            return CodableColor(red: 0, green: 0.82, blue: 0.92, alpha: 1)
        }
        let r = samples.map(\.red).reduce(0, +) / Double(samples.count)
        let g = samples.map(\.green).reduce(0, +) / Double(samples.count)
        let b = samples.map(\.blue).reduce(0, +) / Double(samples.count)
        return CodableColor(red: r, green: g, blue: b, alpha: 1)
    }

    private func closestColor(to color: CodableColor, fallbackColors: [SeriesColorCandidate]) -> CodableColor? {
        let target = color.nsColor.usingColorSpace(.deviceRGB) ?? .cyan
        return fallbackColors
            .map { candidate -> (SeriesColorCandidate, Double) in
                let other = candidate.color.nsColor.usingColorSpace(.deviceRGB) ?? .cyan
                return (candidate, target.distance(to: other))
            }
            .filter { $0.1 < 120 }
            .sorted { $0.1 < $1.1 }
            .first?.0.color
    }

    private func mapAxis(pixelValue: CGFloat, calibration: [CalibrationPoint], coordinate: KeyPath<CGPoint, CGFloat>, scale: AxisScale) -> Double {
        let a = calibration[0]
        let b = calibration[1]
        let aPixel = a.pixel[keyPath: coordinate]
        let bPixel = b.pixel[keyPath: coordinate]
        let denom = Double(bPixel - aPixel)
        let rawPixel = Double(pixelValue - aPixel)
        let t = denom == 0 ? 0 : rawPixel / denom
        switch scale {
        case .linear:
            return a.value + t * (b.value - a.value)
        case .logarithmic:
            let start = log10(max(a.value, .leastNonzeroMagnitude))
            let end = log10(max(b.value, .leastNonzeroMagnitude))
            return pow(10, start + t * (end - start))
        }
    }

    private func mapUsingCalibratedAxes(pixel: CGPoint, project: DigitizerProject) -> CGPoint? {
        let x0 = project.xCalibration[0]
        let x1 = project.xCalibration[1]
        let y0 = project.yCalibration[0]
        let y1 = project.yCalibration[1]
        let xAxis = x1.pixel - x0.pixel
        let yAxis = y1.pixel - y0.pixel
        let denom = xAxis.cross(yAxis)
        guard abs(denom) > 0.0001 else { return nil }

        func coefficients(for point: CGPoint) -> CGPoint {
            let v = point - x0.pixel
            return CGPoint(
                x: v.cross(yAxis) / denom,
                y: xAxis.cross(v) / denom
            )
        }

        let x0Coeff = coefficients(for: x0.pixel).x
        let x1Coeff = coefficients(for: x1.pixel).x
        let y0Coeff = coefficients(for: y0.pixel).y
        let y1Coeff = coefficients(for: y1.pixel).y
        let pixelCoeff = coefficients(for: pixel)

        return CGPoint(
            x: mapAxisValue(
                t: normalizedT(value: pixelCoeff.x, start: x0Coeff, end: x1Coeff),
                start: x0.value,
                end: x1.value,
                scale: project.xScale
            ),
            y: mapAxisValue(
                t: normalizedT(value: pixelCoeff.y, start: y0Coeff, end: y1Coeff),
                start: y0.value,
                end: y1.value,
                scale: project.yScale
            )
        )
    }

    private func normalizedT(value: CGFloat, start: CGFloat, end: CGFloat) -> Double {
        let denom = Double(end - start)
        guard abs(denom) > .leastNonzeroMagnitude else { return 0 }
        return Double(value - start) / denom
    }

    private func mapAxisValue(t: Double, start: Double, end: Double, scale: AxisScale) -> Double {
        switch scale {
        case .linear:
            return start + t * (end - start)
        case .logarithmic:
            let logStart = log10(max(start, .leastNonzeroMagnitude))
            let logEnd = log10(max(end, .leastNonzeroMagnitude))
            return pow(10, logStart + t * (logEnd - logStart))
        }
    }

    private func thin(_ points: [DetectedPoint]) -> [DetectedPoint] {
        var buckets: [String: DetectedPoint] = [:]
        for point in points {
            let key = "\(Int(point.pixel.x / 5))-\(Int(point.pixel.y / 5))"
            buckets[key] = point
        }
        return Array(buckets.values)
    }
}

private struct PlotAreaDetector {
    func detect(project: DigitizerProject, bitmap: NSBitmapImageRep) -> CGRect {
        if let roi = project.roi { return roi }
        return CGRect(x: 0, y: 0, width: bitmap.pixelsWide, height: bitmap.pixelsHigh)
    }

    private func detectRightAxis(bitmap: NSBitmapImageRep, y: Int, defaultValue: CGFloat) -> CGFloat {
        let displayY = min(max(0, y), bitmap.pixelsHigh - 1)
        let sampleY = bitmap.sampleY(forDisplayY: displayY)
        var lastDark: Int?
        for x in 0..<bitmap.pixelsWide {
            if isDark(bitmap: bitmap, x: x, sampleY: sampleY) {
                lastDark = x
            }
        }
        return CGFloat(lastDark ?? Int(defaultValue))
    }

    private func detectTopAxis(bitmap: NSBitmapImageRep, x: Int, defaultValue: CGFloat) -> CGFloat {
        let displayX = min(max(0, x), bitmap.pixelsWide - 1)
        var firstDark: Int?
        for displayY in 0..<bitmap.pixelsHigh {
            let sampleY = bitmap.sampleY(forDisplayY: displayY)
            if isDark(bitmap: bitmap, x: displayX, sampleY: sampleY) {
                firstDark = displayY
                break
            }
        }
        return CGFloat(firstDark ?? Int(defaultValue))
    }

    private func isDark(bitmap: NSBitmapImageRep, x: Int, sampleY: Int) -> Bool {
        guard let color = bitmap.colorAt(x: x, y: sampleY)?.usingColorSpace(.deviceRGB) else { return false }
        return color.brightness < 0.33
    }

    private func median(_ values: [CGFloat]) -> CGFloat {
        guard !values.isEmpty else { return 0 }
        let sorted = values.sorted()
        return sorted[sorted.count / 2]
    }
}

private struct LegendBoxDetector {
    func detect(bitmap: NSBitmapImageRep) -> CGRect? {
        guard let cgImage = bitmap.cgImage else { return nil }
        let request = VNRecognizeTextRequest()
        request.recognitionLevel = .fast
        request.usesLanguageCorrection = false
        try? VNImageRequestHandler(cgImage: cgImage, options: [:]).perform([request])
        let boxes = (request.results ?? [])
            .filter { $0.boundingBox.minX > 0.35 && $0.boundingBox.maxY > 0.45 }
            .map {
                CGRect(
                    x: $0.boundingBox.minX * CGFloat(bitmap.pixelsWide) - 90,
                    y: (1 - $0.boundingBox.maxY) * CGFloat(bitmap.pixelsHigh) - 24,
                    width: $0.boundingBox.width * CGFloat(bitmap.pixelsWide) + 110,
                    height: $0.boundingBox.height * CGFloat(bitmap.pixelsHigh) + 48
                )
            }
        guard !boxes.isEmpty else { return nil }
        return boxes.unionRect.insetBy(dx: -12, dy: -12)
    }
}

private struct MarkerOnlyExtractor {
    private struct DensitySample {
        var point: CGPoint
        var density: Int
    }

    func extract(project: DigitizerProject, bitmap: NSBitmapImageRep, series: DigitizedSeries, plotArea: CGRect, exclusionAreas: [CGRect]) -> [DetectedPoint] {
        let target = series.color.nsColor.usingColorSpace(.deviceRGB) ?? .cyan
        let imageBounds = CGRect(x: 0, y: 0, width: bitmap.pixelsWide, height: bitmap.pixelsHigh)
        let plotBounds = plotArea.intersection(imageBounds)
        let radius = max(4, min(bitmap.pixelsWide, bitmap.pixelsHigh) / 150)
        let scanBounds = plotBounds.insetBy(dx: -CGFloat(radius), dy: -CGFloat(radius)).intersection(imageBounds)
        let minX = max(0, Int(scanBounds.minX))
        let maxX = min(bitmap.pixelsWide - 1, Int(ceil(scanBounds.maxX)))
        let minDisplayY = max(0, Int(scanBounds.minY))
        let maxDisplayY = min(bitmap.pixelsHigh - 1, Int(ceil(scanBounds.maxY)))
        guard minX <= maxX, minDisplayY <= maxDisplayY else { return [] }

        let shapeLoose = series.markerKind == .triangle || series.markerKind == .square || series.markerKind == .diamond || series.markerKind == .star
        let minDensePixels = max(5, Int(Double(radius * radius) * (shapeLoose ? 0.18 : 0.24)))
        var samples: [DensitySample] = []
        let step = 2

        for displayY in stride(from: minDisplayY, through: maxDisplayY, by: step) {
            let sampleY = bitmap.sampleY(forDisplayY: displayY)
            for x in stride(from: minX, through: maxX, by: step) {
                let point = CGPoint(x: x, y: displayY)
                guard !exclusionAreas.contains(where: { $0.contains(point) }) else { continue }
                guard isColorMatch(bitmap: bitmap, x: x, sampleY: sampleY, target: target, tolerance: project.colorDistance) else { continue }
                let density = localColorDensity(bitmap: bitmap, centerX: x, centerDisplayY: displayY, radius: radius, target: target, tolerance: project.colorDistance)
                let outerDensity = localColorDensity(bitmap: bitmap, centerX: x, centerDisplayY: displayY, radius: radius * 2, target: target, tolerance: project.colorDistance)
                let compactness = Double(density) / Double(max(1, outerDensity))
                let compactThreshold = shapeLoose ? 0.24 : 0.34
                let edgeThreshold = shapeLoose ? 0.17 : 0.24
                if density >= minDensePixels && (compactness > compactThreshold || isNearPlotEdge(point, plotBounds: plotBounds, radius: radius) && compactness > edgeThreshold) {
                    samples.append(DensitySample(point: CGPoint(x: x, y: displayY), density: density))
                }
            }
        }

        let peakFraction = series.markerKind == .cross || shapeLoose ? 0.86 : 0.93
        let peakThreshold = max(minDensePixels, percentile(samples.map(\.density), fraction: peakFraction))
        let peaks = nonMaximumSuppression(
            samples.filter { $0.density >= peakThreshold },
            radius: CGFloat(max(radius * 7, 26))
        )

        let peakPoints = peaks.compactMap { sample -> DetectedPoint? in
            let pixel = refineCenter(near: sample.point, bitmap: bitmap, radius: radius, target: target, tolerance: project.colorDistance)
            guard scanBounds.insetBy(dx: -0.5, dy: -0.5).contains(pixel), !exclusionAreas.contains(where: { $0.contains(pixel) }) else { return nil }
            return DetectedPoint(pixel: pixel)
        }

        let endpointPoints = endpointCandidates(
            project: project,
            bitmap: bitmap,
            bounds: scanBounds,
            exclusionAreas: exclusionAreas,
            radius: radius,
            target: target,
            tolerance: project.colorDistance
        )
        let recoveredCount = (peakPoints + endpointPoints)
            .filterDuplicateX(markerKind: series.markerKind, expectedPointCount: series.expectedPointCount)
            .count
        let needsEdgeRecovery = series.expectedPointCount.map { recoveredCount < $0 } ?? (recoveredCount < 8 || shapeLoose)
        let edgePoints = needsEdgeRecovery ? edgeOccludedMarkerCandidates(
            project: project,
            bitmap: bitmap,
            bounds: scanBounds,
            plotBounds: plotBounds,
            exclusionAreas: exclusionAreas,
            radius: radius,
            target: target,
            tolerance: project.colorDistance
        ) : []

        let lineEndpointPoints = lineSupportedEndpointCandidates(
            project: project,
            bitmap: bitmap,
            bounds: scanBounds,
            exclusionAreas: exclusionAreas,
            radius: radius,
            target: target,
            tolerance: project.colorDistance
        )

        return (peakPoints + endpointPoints + edgePoints + lineEndpointPoints)
        .filterDuplicateX(markerKind: series.markerKind, expectedPointCount: series.expectedPointCount)
        .limited(to: series.expectedPointCount)
        .sorted { $0.pixel.x == $1.pixel.x ? $0.pixel.y < $1.pixel.y : $0.pixel.x < $1.pixel.x }
    }

    private func isNearPlotEdge(_ point: CGPoint, plotBounds: CGRect, radius: Int) -> Bool {
        let margin = CGFloat(radius * 3)
        return point.x <= plotBounds.minX + margin ||
            point.x >= plotBounds.maxX - margin ||
            point.y <= plotBounds.minY + margin ||
            point.y >= plotBounds.maxY - margin
    }

    private func isColorMatch(bitmap: NSBitmapImageRep, x: Int, sampleY: Int, target: NSColor, tolerance: Double) -> Bool {
        guard let color = bitmap.colorAt(x: x, y: sampleY)?.usingColorSpace(.deviceRGB) else { return false }
        return color.distance(to: target) <= tolerance
    }

    private func localColorDensity(bitmap: NSBitmapImageRep, centerX: Int, centerDisplayY: Int, radius: Int, target: NSColor, tolerance: Double) -> Int {
        var count = 0
        let minX = max(0, centerX - radius)
        let maxX = min(bitmap.pixelsWide - 1, centerX + radius)
        let minY = max(0, centerDisplayY - radius)
        let maxY = min(bitmap.pixelsHigh - 1, centerDisplayY + radius)
        for displayY in minY...maxY {
            let sampleY = bitmap.sampleY(forDisplayY: displayY)
            for x in minX...maxX {
                if isColorMatch(bitmap: bitmap, x: x, sampleY: sampleY, target: target, tolerance: tolerance) {
                    count += 1
                }
            }
        }
        return count
    }

    private func percentile(_ values: [Int], fraction: Double) -> Int {
        guard !values.isEmpty else { return 0 }
        let sorted = values.sorted()
        let index = min(sorted.count - 1, max(0, Int(Double(sorted.count - 1) * fraction)))
        return sorted[index]
    }

    private func nonMaximumSuppression(_ samples: [DensitySample], radius: CGFloat) -> [DensitySample] {
        var kept: [DensitySample] = []
        for sample in samples.sorted(by: { $0.density > $1.density }) {
            let overlaps = kept.contains { existing in
                hypot(existing.point.x - sample.point.x, existing.point.y - sample.point.y) < radius
            }
            if !overlaps {
                kept.append(sample)
            }
        }
        return kept
    }

    private func refineCenter(near point: CGPoint, bitmap: NSBitmapImageRep, radius: Int, target: NSColor, tolerance: Double) -> CGPoint {
        let cx = Int(point.x)
        let cy = Int(point.y)
        let minX = max(0, cx - radius * 2)
        let maxX = min(bitmap.pixelsWide - 1, cx + radius * 2)
        let minY = max(0, cy - radius * 2)
        let maxY = min(bitmap.pixelsHigh - 1, cy + radius * 2)
        var pixels: [CGPoint] = []
        for displayY in minY...maxY {
            let sampleY = bitmap.sampleY(forDisplayY: displayY)
            for x in minX...maxX where isColorMatch(bitmap: bitmap, x: x, sampleY: sampleY, target: target, tolerance: tolerance) {
                pixels.append(CGPoint(x: x, y: displayY))
            }
        }
        guard !pixels.isEmpty else { return point }
        let x = pixels.map(\.x).reduce(0, +) / CGFloat(pixels.count)
        let y = pixels.map(\.y).reduce(0, +) / CGFloat(pixels.count)
        return CGPoint(x: x, y: y)
    }

    private func endpointCandidates(
        project: DigitizerProject,
        bitmap: NSBitmapImageRep,
        bounds: CGRect,
        exclusionAreas: [CGRect],
        radius: Int,
        target: NSColor,
        tolerance: Double
    ) -> [DetectedPoint] {
        let minX = max(0, Int(bounds.minX))
        let maxX = min(bitmap.pixelsWide - 1, Int(bounds.maxX))
        let minY = max(0, Int(bounds.minY))
        let maxY = min(bitmap.pixelsHigh - 1, Int(bounds.maxY))
        guard minX <= maxX, minY <= maxY else { return [] }

        var leftX: Int?
        var rightX: Int?
        for displayY in minY...maxY {
            let sampleY = bitmap.sampleY(forDisplayY: displayY)
            for x in minX...maxX {
                let point = CGPoint(x: x, y: displayY)
                guard !exclusionAreas.contains(where: { $0.contains(point) }) else { continue }
                guard isColorMatch(bitmap: bitmap, x: x, sampleY: sampleY, target: target, tolerance: tolerance) else { continue }
                leftX = min(leftX ?? x, x)
                rightX = max(rightX ?? x, x)
            }
        }

        let window = max(radius * 5, 18)
        return [leftX, rightX].compactMap { optionalX -> DetectedPoint? in
            guard let edgeX = optionalX else { return nil }
            let xRange: ClosedRange<Int>
            if edgeX == leftX {
                xRange = max(minX, edgeX)...min(maxX, edgeX + window)
            } else {
                xRange = max(minX, edgeX - window)...min(maxX, edgeX)
            }
            var pixels: [CGPoint] = []
            for displayY in minY...maxY {
                let sampleY = bitmap.sampleY(forDisplayY: displayY)
                for x in xRange {
                    let point = CGPoint(x: x, y: displayY)
                    guard !exclusionAreas.contains(where: { $0.contains(point) }) else { continue }
                    if isColorMatch(bitmap: bitmap, x: x, sampleY: sampleY, target: target, tolerance: tolerance) {
                        pixels.append(point)
                    }
                }
            }
            guard pixels.count >= max(4, radius) else { return nil }
            let pixel = centroid(of: pixels)
            guard bounds.contains(pixel), !exclusionAreas.contains(where: { $0.contains(pixel) }) else { return nil }
            return DetectedPoint(pixel: pixel)
        }
    }

    private func lineSupportedEndpointCandidates(
        project: DigitizerProject,
        bitmap: NSBitmapImageRep,
        bounds: CGRect,
        exclusionAreas: [CGRect],
        radius: Int,
        target: NSColor,
        tolerance: Double
    ) -> [DetectedPoint] {
        let minX = max(0, Int(bounds.minX))
        let maxX = min(bitmap.pixelsWide - 1, Int(bounds.maxX))
        let minY = max(0, Int(bounds.minY))
        let maxY = min(bitmap.pixelsHigh - 1, Int(bounds.maxY))
        guard minX <= maxX, minY <= maxY else { return [] }

        var matched: [CGPoint] = []
        let step = 2
        for displayY in stride(from: minY, through: maxY, by: step) {
            let sampleY = bitmap.sampleY(forDisplayY: displayY)
            for x in stride(from: minX, through: maxX, by: step) {
                let point = CGPoint(x: x, y: displayY)
                guard !exclusionAreas.contains(where: { $0.contains(point) }),
                      isColorMatch(bitmap: bitmap, x: x, sampleY: sampleY, target: target, tolerance: tolerance) else { continue }
                matched.append(point)
            }
        }
        guard matched.count > max(12, radius * 3) else { return [] }

        let left = matched.min { $0.x < $1.x }
        let right = matched.max { $0.x < $1.x }
        return [left, right].compactMap { candidate -> DetectedPoint? in
            guard let candidate else { return nil }
            let pixels = localMatchedPixels(
                bitmap: bitmap,
                centerX: Int(candidate.x),
                centerDisplayY: Int(candidate.y),
                radius: max(radius * 3, 12),
                target: target,
                tolerance: tolerance,
                exclusionAreas: exclusionAreas
            )
            guard pixels.count >= max(4, radius) else { return nil }
            let pixel = centroid(of: pixels)
            guard bounds.contains(pixel) else { return nil }
            return DetectedPoint(pixel: pixel, confidence: 0.72)
        }
    }

    private func edgeOccludedMarkerCandidates(
        project: DigitizerProject,
        bitmap: NSBitmapImageRep,
        bounds: CGRect,
        plotBounds: CGRect,
        exclusionAreas: [CGRect],
        radius: Int,
        target: NSColor,
        tolerance: Double
    ) -> [DetectedPoint] {
        let minX = max(0, Int(bounds.minX))
        let maxX = min(bitmap.pixelsWide - 1, Int(bounds.maxX))
        let minY = max(0, Int(bounds.minY))
        let maxY = min(bitmap.pixelsHigh - 1, Int(bounds.maxY))
        guard minX <= maxX, minY <= maxY else { return [] }

        let edgeMargin = CGFloat(max(radius * 6, 20))
        let windowRadius = max(radius * 3, 10)
        let minPixels = max(8, radius * 2)
        let maxExtent = CGFloat(max(radius * 7, 28))
        var samples: [DensitySample] = []

        for displayY in stride(from: minY, through: maxY, by: 2) {
            let sampleY = bitmap.sampleY(forDisplayY: displayY)
            for x in stride(from: minX, through: maxX, by: 2) {
                let point = CGPoint(x: x, y: displayY)
                guard isNearPlotEdge(point, plotBounds: plotBounds, radius: radius),
                      point.x <= plotBounds.minX + edgeMargin || point.y <= plotBounds.minY + edgeMargin,
                      !exclusionAreas.contains(where: { $0.contains(point) }),
                      isColorMatch(bitmap: bitmap, x: x, sampleY: sampleY, target: target, tolerance: tolerance) else { continue }

                let pixels = localMatchedPixels(
                    bitmap: bitmap,
                    centerX: x,
                    centerDisplayY: displayY,
                    radius: windowRadius,
                    target: target,
                    tolerance: tolerance,
                    exclusionAreas: exclusionAreas
                )
                guard pixels.count >= minPixels else { continue }
                let box = pixels.boundingBox
                let extent = max(box.width, box.height)
                let balance = min(box.width, box.height) / max(1, extent)
                guard extent <= maxExtent, balance >= 0.42 else { continue }
                samples.append(DensitySample(point: centroid(of: pixels), density: pixels.count))
            }
        }

        return nonMaximumSuppression(samples, radius: CGFloat(max(radius * 5, 18))).compactMap { sample in
            let pixel = refineCenter(near: sample.point, bitmap: bitmap, radius: radius, target: target, tolerance: tolerance)
            guard bounds.insetBy(dx: -0.5, dy: -0.5).contains(pixel),
                  !exclusionAreas.contains(where: { $0.contains(pixel) }) else { return nil }
            return DetectedPoint(pixel: pixel)
        }
    }

    private func localMatchedPixels(
        bitmap: NSBitmapImageRep,
        centerX: Int,
        centerDisplayY: Int,
        radius: Int,
        target: NSColor,
        tolerance: Double,
        exclusionAreas: [CGRect]
    ) -> [CGPoint] {
        let minX = max(0, centerX - radius)
        let maxX = min(bitmap.pixelsWide - 1, centerX + radius)
        let minY = max(0, centerDisplayY - radius)
        let maxY = min(bitmap.pixelsHigh - 1, centerDisplayY + radius)
        var pixels: [CGPoint] = []
        for displayY in minY...maxY {
            let sampleY = bitmap.sampleY(forDisplayY: displayY)
            for x in minX...maxX {
                let point = CGPoint(x: x, y: displayY)
                guard !exclusionAreas.contains(where: { $0.contains(point) }) else { continue }
                if isColorMatch(bitmap: bitmap, x: x, sampleY: sampleY, target: target, tolerance: tolerance) {
                    pixels.append(point)
                }
            }
        }
        return pixels
    }

    private func centroid(of pixels: [CGPoint]) -> CGPoint {
        CGPoint(
            x: pixels.map(\.x).reduce(0, +) / CGFloat(pixels.count),
            y: pixels.map(\.y).reduce(0, +) / CGFloat(pixels.count)
        )
    }
}

private extension Array where Element == DetectedPoint {
    func filterDuplicateX(markerKind: MarkerKind, expectedPointCount: Int? = nil) -> [DetectedPoint] {
        guard count > 2 else { return self }
        let sortedPoints = sorted { $0.pixel.x == $1.pixel.x ? $0.pixel.y < $1.pixel.y : $0.pixel.x < $1.pixel.x }
        let xValues = sortedPoints.map(\.pixel.x)
        let span = Swift.max(1, (xValues.max() ?? 0) - (xValues.min() ?? 0))
        let bucketWidth: CGFloat
        if let expectedPointCount, expectedPointCount > 1 {
            let expectedSpacing = span / CGFloat(expectedPointCount - 1)
            bucketWidth = Swift.max(span * 0.025, expectedSpacing * 0.35)
        } else {
            bucketWidth = span * 0.045
        }
        let grouped = Dictionary(grouping: sortedPoints) { point in
            Int((point.pixel.x - (xValues.min() ?? 0)) / bucketWidth)
        }
        return grouped.keys.sorted().compactMap { key in
            guard let bucket = grouped[key], !bucket.isEmpty else { return nil }
            if markerKind == .cross {
                return bucket.sorted { abs($0.pixel.y) > abs($1.pixel.y) }.first
            }
            return bucket.sorted { $0.pixel.y > $1.pixel.y }.first
        }
    }

    func limited(to expectedCount: Int?) -> [DetectedPoint] {
        guard let expectedCount, expectedCount > 0, count > expectedCount else { return self }
        let sortedByX = sorted { $0.pixel.x < $1.pixel.x }
        if sortedByX.count <= expectedCount { return sortedByX }
        let step = Double(sortedByX.count - 1) / Double(Swift.max(1, expectedCount - 1))
        var output: [DetectedPoint] = []
        for index in 0..<expectedCount {
            let rawIndex = Int(round(Double(index) * step))
            let boundedIndex = Swift.min(sortedByX.count - 1, rawIndex)
            output.append(sortedByX[boundedIndex])
        }
        return output
    }
}

private extension Array where Element == CGPoint {
    var boundingBox: CGRect {
        guard let minX = map(\.x).min(), let maxX = map(\.x).max(),
              let minY = map(\.y).min(), let maxY = map(\.y).max() else {
            return .zero
        }
        return CGRect(x: minX, y: minY, width: Swift.max(1, maxX - minX), height: Swift.max(1, maxY - minY))
    }
}

private extension NSImage {
    var bitmap: NSBitmapImageRep? {
        guard let tiffRepresentation else { return nil }
        return NSBitmapImageRep(data: tiffRepresentation)
    }
}

private extension NSBitmapImageRep {
    func sampleY(forDisplayY displayY: Int) -> Int {
        // NSBitmapImageRep.colorAt(x:y:) uses the same top-left pixel coordinates
        // as the digitizer canvas and stored calibration points.
        min(max(0, displayY), pixelsHigh - 1)
    }

}

private extension CGPoint {
    static func - (lhs: CGPoint, rhs: CGPoint) -> CGPoint {
        CGPoint(x: lhs.x - rhs.x, y: lhs.y - rhs.y)
    }

    var length: CGFloat {
        hypot(x, y)
    }

    func cross(_ other: CGPoint) -> CGFloat {
        x * other.y - y * other.x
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

private extension CodableColor {
    var readableName: String {
        if red > 0.55, green < 0.42, blue < 0.42 { return "Red" }
        if blue > 0.52, red < 0.45 { return "Blue" }
        if green > 0.42, red < 0.55, blue < 0.50 { return "Green" }
        if red > 0.60, green > 0.32, blue < 0.30 { return "Orange" }
        if red > 0.45, blue > 0.45, green < 0.45 { return "Purple" }
        return "Series"
    }
}
