import AppKit
import Foundation
import Vision

enum LayoutRegionKind: String, Codable, Sendable {
    case text = "Text"
    case title = "Title"
    case list = "List"
    case table = "Table"
    case figure = "Figure"
    case caption = "Caption"
    case formula = "Formula"
    case header = "Header"
    case footer = "Footer"
    case unknown = "Unknown"

    var figureKind: FigureKind {
        switch self {
        case .table: return .table
        case .text, .title, .list, .caption, .formula, .header, .footer: return .equationOrText
        case .figure, .unknown: return .unknown
        }
    }
}

struct PageLayoutRegion: Hashable, Codable, Sendable {
    var kind: LayoutRegionKind
    var score: Double
    var bbox: CGRect
    var backend: String = ""
    var sourceRegions: [CGRect] = []
    var mergedRegionCount: Int = 1
    var caption: String = ""
    var sourceBackend: String = ""
    var isCaptionLinked: Bool = false
    var rejectedReason: String?

    var label: String { kind.rawValue }

    var isExtractableFigure: Bool {
        kind == .figure || kind == .table
    }

    init(
        kind: LayoutRegionKind,
        score: Double,
        bbox: CGRect,
        backend: String = "",
        sourceRegions: [CGRect] = [],
        mergedRegionCount: Int = 1,
        caption: String = "",
        sourceBackend: String = "",
        isCaptionLinked: Bool = false,
        rejectedReason: String? = nil
    ) {
        self.kind = kind
        self.score = score
        self.bbox = bbox
        self.backend = backend.nilIfBlank ?? sourceBackend
        self.sourceRegions = sourceRegions
        self.mergedRegionCount = mergedRegionCount
        self.caption = caption
        self.sourceBackend = sourceBackend.nilIfBlank ?? backend
        self.isCaptionLinked = isCaptionLinked
        self.rejectedReason = rejectedReason
    }

    enum CodingKeys: String, CodingKey {
        case kind
        case label
        case score
        case bbox
        case backend
        case sourceRegions
        case mergedRegionCount
        case caption
        case sourceBackend
        case isCaptionLinked
        case rejectedReason
    }

    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        let decodedKind = try container.decodeIfPresent(LayoutRegionKind.self, forKey: .kind)
        let decodedLabel = try container.decodeIfPresent(LayoutRegionKind.self, forKey: .label)
        kind = decodedKind ?? decodedLabel ?? .unknown
        score = try container.decodeIfPresent(Double.self, forKey: .score) ?? 0
        bbox = try container.decode(FlexibleCGRect.self, forKey: .bbox).rect
        let decodedBackend = try container.decodeIfPresent(String.self, forKey: .backend) ?? ""
        let decodedSourceBackend = try container.decodeIfPresent(String.self, forKey: .sourceBackend) ?? ""
        backend = decodedBackend.nilIfBlank ?? decodedSourceBackend
        sourceBackend = decodedSourceBackend.nilIfBlank ?? decodedBackend
        sourceRegions = try container.decodeIfPresent([CGRect].self, forKey: .sourceRegions) ?? []
        mergedRegionCount = try container.decodeIfPresent(Int.self, forKey: .mergedRegionCount) ?? max(1, sourceRegions.count)
        caption = try container.decodeIfPresent(String.self, forKey: .caption) ?? ""
        isCaptionLinked = try container.decodeIfPresent(Bool.self, forKey: .isCaptionLinked) ?? false
        rejectedReason = try container.decodeIfPresent(String.self, forKey: .rejectedReason)
    }

    func encode(to encoder: Encoder) throws {
        var container = encoder.container(keyedBy: CodingKeys.self)
        try container.encode(kind, forKey: .kind)
        try container.encode(label, forKey: .label)
        try container.encode(score, forKey: .score)
        try container.encode(bbox, forKey: .bbox)
        try container.encode(backend, forKey: .backend)
        try container.encode(sourceRegions, forKey: .sourceRegions)
        try container.encode(mergedRegionCount, forKey: .mergedRegionCount)
        try container.encode(caption, forKey: .caption)
        try container.encode(sourceBackend, forKey: .sourceBackend)
        try container.encode(isCaptionLinked, forKey: .isCaptionLinked)
        try container.encodeIfPresent(rejectedReason, forKey: .rejectedReason)
    }
}

private struct FlexibleCGRect: Decodable {
    var rect: CGRect

    enum CodingKeys: String, CodingKey {
        case x
        case y
        case width
        case height
        case origin
        case size
    }

    enum PointKeys: String, CodingKey {
        case x
        case y
    }

    enum SizeKeys: String, CodingKey {
        case width
        case height
    }

    init(from decoder: Decoder) throws {
        if var unkeyed = try? decoder.unkeyedContainer() {
            let x = try unkeyed.decode(CGFloat.self)
            let y = try unkeyed.decode(CGFloat.self)
            let width = try unkeyed.decode(CGFloat.self)
            let height = try unkeyed.decode(CGFloat.self)
            rect = CGRect(x: x, y: y, width: width, height: height)
            return
        }

        let container = try decoder.container(keyedBy: CodingKeys.self)
        if let x = try container.decodeIfPresent(CGFloat.self, forKey: .x),
           let y = try container.decodeIfPresent(CGFloat.self, forKey: .y),
           let width = try container.decodeIfPresent(CGFloat.self, forKey: .width),
           let height = try container.decodeIfPresent(CGFloat.self, forKey: .height) {
            rect = CGRect(x: x, y: y, width: width, height: height)
            return
        }

        let origin = try container.nestedContainer(keyedBy: PointKeys.self, forKey: .origin)
        let size = try container.nestedContainer(keyedBy: SizeKeys.self, forKey: .size)
        rect = CGRect(
            x: try origin.decode(CGFloat.self, forKey: .x),
            y: try origin.decode(CGFloat.self, forKey: .y),
            width: try size.decode(CGFloat.self, forKey: .width),
            height: try size.decode(CGFloat.self, forKey: .height)
        )
    }
}

struct ExtractionCandidate: Hashable, Codable, Sendable {
    var kind: LayoutRegionKind
    var bbox: CGRect
    var caption: String
    var pageIndex: Int
    var sourceBackend: String
    var confidence: Double
    var isCaptionLinked: Bool
    var rejectedReason: String?
}

struct PageLayoutResult: Codable, Sendable {
    var backend: String
    var regions: [PageLayoutRegion]

    func normalized(defaultBackend: String? = nil) -> PageLayoutResult {
        let resolvedBackend = backend.nilIfBlank ?? defaultBackend ?? ""
        let normalizedRegions = regions.map { region in
            var copy = region
            if copy.backend.nilIfBlank == nil {
                copy.backend = copy.sourceBackend.nilIfBlank ?? resolvedBackend
            }
            if copy.sourceBackend.nilIfBlank == nil {
                copy.sourceBackend = copy.backend.nilIfBlank ?? resolvedBackend
            }
            if copy.sourceRegions.isEmpty, copy.isExtractableFigure {
                copy.sourceRegions = [copy.bbox]
            }
            copy.mergedRegionCount = max(1, copy.mergedRegionCount)
            return copy
        }
        return PageLayoutResult(backend: resolvedBackend, regions: normalizedRegions)
    }
}

protocol PageLayoutAnalyzing: Sendable {
    var name: String { get }
    func analyze(pageImageURL: URL, pageIndex: Int) throws -> PageLayoutResult
}

struct HybridLayoutAnalyzer: Sendable {
    private let analyzers: [PageLayoutAnalyzing]

    init(analyzers: [PageLayoutAnalyzing] = [
        DocLayoutYOLOLayoutAnalyzer(),
        PDFFigures2LayoutAnalyzer(),
        PubLayNetLayoutAnalyzer(),
        VisionTargetLayoutAnalyzer()
    ]) {
        self.analyzers = analyzers
    }

    func analyze(pageImageURL: URL, pageIndex: Int) -> PageLayoutResult? {
        LayoutDiagnostics.append("Starting layout analysis for page \(pageIndex + 1): \(pageImageURL.path)")
        for analyzer in analyzers {
            do {
                let result = try analyzer.analyze(pageImageURL: pageImageURL, pageIndex: pageIndex)
                if result.regions.contains(where: \.isExtractableFigure) {
                    let normalized = result.normalized(defaultBackend: analyzer.name)
                    let extractableCount = normalized.regions.filter(\.isExtractableFigure).count
                    LayoutDiagnostics.append("Using \(analyzer.name) on page \(pageIndex + 1): backend=\(normalized.backend), extractable=\(extractableCount), totalRegions=\(normalized.regions.count)")
                    return normalized
                }
                let message = "GraphiteScholar layout analyzer \(analyzer.name) returned no extractable figure/table regions on page \(pageIndex + 1). Backend: \(result.backend), totalRegions=\(result.regions.count)"
                NSLog(message)
                LayoutDiagnostics.append(message)
            } catch {
                let message = "GraphiteScholar layout analyzer \(analyzer.name) failed on page \(pageIndex + 1): \(error.localizedDescription)"
                NSLog(message)
                LayoutDiagnostics.append(message)
            }
        }
        LayoutDiagnostics.append("No layout analyzer produced extractable regions for page \(pageIndex + 1).")
        return nil
    }
}

struct DocLayoutYOLOLayoutAnalyzer: PageLayoutAnalyzing {
    let name = "DocLayout-YOLO"

    func analyze(pageImageURL: URL, pageIndex: Int) throws -> PageLayoutResult {
        let script = configuredScriptURL()
        guard FileManager.default.fileExists(atPath: script.path) else {
            throw LayoutAnalyzerError.missingBackend("DocLayout-YOLO script not found at \(script.path)")
        }
        let output = FileManager.default.temporaryDirectory
            .appendingPathComponent("graphite-layout-\(UUID().uuidString).json")
        defer { try? FileManager.default.removeItem(at: output) }

        try runProcess(
            executable: "/usr/bin/env",
            arguments: [configuredPython(), script.path, pageImageURL.path, output.path]
        )

        let data = try Data(contentsOf: output)
        let decoded = try JSONDecoder.layout.decode(PageLayoutResult.self, from: data)
        return decoded.normalized(defaultBackend: name)
    }

    private func configuredScriptURL() -> URL {
        if let path = ProcessInfo.processInfo.environment["GRAPHITE_DOCLAYOUT_SCRIPT"], !path.isEmpty {
            return URL(fileURLWithPath: path)
        }
        if let bundled = Bundle.main.resourceURL?
            .appendingPathComponent("Scripts/layout_detect_doclayout.py"),
           FileManager.default.fileExists(atPath: bundled.path) {
            return bundled
        }
        if let found = findUp(relativePath: "scripts/layout_detect_doclayout.py") {
            return found
        }
        return URL(fileURLWithPath: FileManager.default.currentDirectoryPath)
            .appendingPathComponent("scripts/layout_detect_doclayout.py")
    }

    private func configuredPython() -> String {
        if let path = ProcessInfo.processInfo.environment["GRAPHITE_DOCLAYOUT_PYTHON"], !path.isEmpty {
            return path
        }
        if let bundled = Bundle.main.resourceURL?
            .appendingPathComponent("PythonEnv/bin/python"),
           FileManager.default.fileExists(atPath: bundled.path) {
            return bundled.path
        }
        if let found = findUp(relativePath: ".venv-doclayout/bin/python") {
            return found.path
        }
        return "python3"
    }
}

struct VisionTargetLayoutAnalyzer: PageLayoutAnalyzing {
    let name = "Vision target detection fallback"

    func analyze(pageImageURL: URL, pageIndex: Int) throws -> PageLayoutResult {
        guard let image = NSImage(contentsOf: pageImageURL),
              let cgImage = image.cgImage(forProposedRect: nil, context: nil, hints: nil) else {
            throw LayoutAnalyzerError.missingBackend("Unable to read rendered PDF page for Vision target detection.")
        }

        let request = VNDetectRectanglesRequest()
        request.minimumConfidence = 0.35
        request.minimumAspectRatio = 0.18
        request.maximumObservations = 12
        request.quadratureTolerance = 35

        let handler = VNImageRequestHandler(cgImage: cgImage, options: [:])
        try handler.perform([request])

        let regions = (request.results ?? [])
            .map { observation in
                PageLayoutRegion(
                    kind: .figure,
                    score: Double(observation.confidence),
                    bbox: Self.pixelRect(from: observation.boundingBox, width: cgImage.width, height: cgImage.height),
                    backend: name,
                    sourceBackend: name
                )
            }
            .filter { $0.bbox.width > 80 && $0.bbox.height > 80 }

        return PageLayoutResult(backend: name, regions: regions).normalized(defaultBackend: name)
    }

    private static func pixelRect(from normalized: CGRect, width: Int, height: Int) -> CGRect {
        CGRect(
            x: normalized.minX * CGFloat(width),
            y: (1 - normalized.maxY) * CGFloat(height),
            width: normalized.width * CGFloat(width),
            height: normalized.height * CGFloat(height)
        )
    }
}

struct PubLayNetLayoutAnalyzer: PageLayoutAnalyzing {
    let name = "PubLayNet/LayoutParser"

    func analyze(pageImageURL: URL, pageIndex: Int) throws -> PageLayoutResult {
        let script = configuredScriptURL()
        guard FileManager.default.fileExists(atPath: script.path) else {
            throw LayoutAnalyzerError.missingBackend("PubLayNet script not found at \(script.path)")
        }

        let output = FileManager.default.temporaryDirectory
            .appendingPathComponent("graphite-publaynet-\(UUID().uuidString).json")
        defer { try? FileManager.default.removeItem(at: output) }

        try runProcess(
            executable: "/usr/bin/env",
            arguments: ["python3", script.path, pageImageURL.path, output.path]
        )

        let data = try Data(contentsOf: output)
        let decoded = try JSONDecoder.layout.decode(PageLayoutResult.self, from: data)
        return decoded.normalized(defaultBackend: name)
    }

    private func configuredScriptURL() -> URL {
        if let path = ProcessInfo.processInfo.environment["GRAPHITE_PUBLAYNET_SCRIPT"], !path.isEmpty {
            return URL(fileURLWithPath: path)
        }
        if let bundled = Bundle.main.resourceURL?
            .appendingPathComponent("Scripts/publaynet_layout.py"),
           FileManager.default.fileExists(atPath: bundled.path) {
            return bundled
        }
        return URL(fileURLWithPath: FileManager.default.currentDirectoryPath)
            .appendingPathComponent("scripts/publaynet_layout.py")
    }
}

struct PDFFigures2LayoutAnalyzer: PageLayoutAnalyzing {
    let name = "pdffigures2"

    func analyze(pageImageURL: URL, pageIndex: Int) throws -> PageLayoutResult {
        guard let jsonPath = ProcessInfo.processInfo.environment["GRAPHITE_PDFFIGURES2_JSON"], !jsonPath.isEmpty else {
            throw LayoutAnalyzerError.missingBackend("Set GRAPHITE_PDFFIGURES2_JSON to a pdffigures2 output JSON file.")
        }
        let data = try Data(contentsOf: URL(fileURLWithPath: jsonPath))
        let records = try JSONDecoder.layout.decode([PDFFigures2Record].self, from: data)
        let regions = records
            .filter { $0.page == pageIndex }
            .map { record in
                PageLayoutRegion(
                    kind: record.figureType.lowercased().contains("table") ? .table : .figure,
                    score: 0.86,
                    bbox: record.regionBoundary.asRect,
                    backend: name,
                    sourceBackend: name
                )
            }
        return PageLayoutResult(backend: name, regions: regions).normalized(defaultBackend: name)
    }
}

enum LayoutAnalyzerError: LocalizedError {
    case missingBackend(String)
    case processFailed(String)

    var errorDescription: String? {
        switch self {
        case .missingBackend(let message), .processFailed(let message):
            return message
        }
    }
}

private struct PDFFigures2Record: Decodable {
    var page: Int
    var figureType: String
    var regionBoundary: PDFFigures2Boundary
}

private struct PDFFigures2Boundary: Decodable {
    var x1: Double
    var y1: Double
    var x2: Double
    var y2: Double

    var asRect: CGRect {
        CGRect(x: x1, y: y1, width: x2 - x1, height: y2 - y1)
    }
}

private func runProcess(executable: String, arguments: [String]) throws {
    LayoutDiagnostics.append("Running process: \(executable) \(arguments.joined(separator: " "))")
    let process = Process()
    process.executableURL = URL(fileURLWithPath: executable)
    process.arguments = arguments

    let errorPipe = Pipe()
    let outputPipe = Pipe()
    process.standardError = errorPipe
    process.standardOutput = outputPipe
    try process.run()
    process.waitUntilExit()
    let stderr = String(data: errorPipe.fileHandleForReading.readDataToEndOfFile(), encoding: .utf8)?.nilIfBlank
    let stdout = String(data: outputPipe.fileHandleForReading.readDataToEndOfFile(), encoding: .utf8)?.nilIfBlank
    if let stdout {
        LayoutDiagnostics.append("Process stdout: \(stdout)")
    }
    if let stderr {
        LayoutDiagnostics.append("Process stderr: \(stderr)")
    }

    guard process.terminationStatus == 0 else {
        let message = stderr ?? "External layout analyzer failed."
        throw LayoutAnalyzerError.processFailed(message)
    }
}

enum LayoutDiagnostics {
    static var logURL: URL {
        let base = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first ?? FileManager.default.temporaryDirectory
        return base.appendingPathComponent("GraphiteScholar/Logs/layout.log")
    }

    static func append(_ message: String) {
        let formatter = ISO8601DateFormatter()
        formatter.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        let line = "[\(formatter.string(from: Date()))] \(message)\n"
        do {
            let url = logURL
            try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
            if FileManager.default.fileExists(atPath: url.path),
               let handle = try? FileHandle(forWritingTo: url) {
                defer { try? handle.close() }
                try handle.seekToEnd()
                if let data = line.data(using: .utf8) {
                    try handle.write(contentsOf: data)
                }
            } else {
                try line.write(to: url, atomically: true, encoding: .utf8)
            }
        } catch {
            NSLog("GraphiteScholar failed to write layout log: \(error.localizedDescription)")
        }
    }

    @MainActor
    static func revealLog() {
        append("Layout log opened from UI.")
        PaperIO.reveal(logURL)
    }
}

private func findUp(relativePath: String) -> URL? {
    var roots = [
        URL(fileURLWithPath: FileManager.default.currentDirectoryPath, isDirectory: true)
    ]
    if let executable = ProcessInfo.processInfo.arguments.first {
        roots.append(URL(fileURLWithPath: executable).deletingLastPathComponent())
    }

    for root in roots {
        var current = root.standardizedFileURL
        while true {
            let candidate = current.appendingPathComponent(relativePath)
            if FileManager.default.fileExists(atPath: candidate.path) {
                return candidate
            }
            let parent = current.deletingLastPathComponent()
            if parent.path == current.path {
                break
            }
            current = parent
        }
    }
    return nil
}

extension JSONDecoder {
    static var layout: JSONDecoder {
        let decoder = JSONDecoder()
        decoder.nonConformingFloatDecodingStrategy = .throw
        return decoder
    }
}

extension NSImage {
    func cropped(to rect: CGRect) -> NSImage? {
        guard let source = cgImage(forProposedRect: nil, context: nil, hints: nil) else { return nil }
        let bounded = rect.integral.intersection(CGRect(x: 0, y: 0, width: source.width, height: source.height))
        guard !bounded.isNull, bounded.width > 4, bounded.height > 4,
              let cropped = source.cropping(to: bounded) else { return nil }
        let image = NSImage(cgImage: cropped, size: bounded.size)
        return image
    }
}

extension Array where Element == CGRect {
    var unionRect: CGRect {
        guard let first else { return .zero }
        return dropFirst().reduce(first) { $0.union($1) }
    }
}
