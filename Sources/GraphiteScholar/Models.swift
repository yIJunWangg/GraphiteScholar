import AppKit
import Foundation
import SwiftUI

enum WorkspaceTab: String, CaseIterable, Identifiable {
    case search
    case library
    case figures
    case digitizer
    case access

    var id: String { rawValue }

    var title: String {
        switch self {
        case .search: return "Search"
        case .library: return "Library"
        case .figures: return "Figures"
        case .digitizer: return "Digitizer"
        case .access: return "Access"
        }
    }

    var icon: String {
        switch self {
        case .search: return "magnifyingglass"
        case .library: return "books.vertical"
        case .figures: return "photo.on.rectangle.angled"
        case .digitizer: return "point.3.connected.trianglepath.dotted"
        case .access: return "building.columns"
        }
    }
}

enum SearchProvider: String, CaseIterable, Identifiable, Codable, Sendable {
    case googleScholar = "Google Scholar"
    case semanticScholar = "Semantic Scholar"
    case crossref = "Crossref"
    case arxiv = "arXiv"
    case openAlex = "OpenAlex"
    case unpaywall = "Unpaywall"

    var id: String { rawValue }
}

struct PaperSearchResult: Identifiable, Hashable, Codable, Sendable {
    var id: String
    var title: String
    var authors: [String]
    var year: Int?
    var doi: String?
    var abstract: String?
    var source: SearchProvider
    var paperURL: URL?
    var pdfURL: URL?

    var authorLine: String {
        authors.isEmpty ? "Unknown authors" : authors.prefix(4).joined(separator: ", ")
    }

    var yearText: String {
        year.map(String.init) ?? "n.d."
    }
}

enum PaperOrigin: String, Codable, Sendable {
    case imported
    case downloaded
    case searchResult
}

struct PaperRecord: Identifiable, Hashable, Codable, Sendable {
    var id = UUID()
    var title: String
    var authors: [String]
    var year: Int?
    var doi: String?
    var source: SearchProvider?
    var paperURL: URL?
    var pdfURL: URL?
    var localPDF: URL?
    var origin: PaperOrigin
    var createdAt = Date()
    var extractionStatus: ProcessingStatus = .idle("Not extracted")
}

struct CampusAccessProfile: Identifiable, Hashable, Codable, Sendable {
    var id = UUID()
    var name: String
    var loginURL: URL
    var allowedDomains: [String]
    var lastLoginDate: Date?
}

struct AppSettings: Hashable, Codable, Sendable {
    var serpAPIKey: String = ""
    var campusProfiles: [CampusAccessProfile] = []
}

enum FigureKind: String, CaseIterable, Identifiable, Codable, Sendable {
    case dataChart
    case lineChart
    case scatterPlot
    case barChart
    case microscopyOrImage
    case diagram
    case table
    case equationOrText
    case unknown

    var id: String { rawValue }

    var label: String {
        switch self {
        case .dataChart: return "Data chart"
        case .lineChart: return "Line chart"
        case .scatterPlot: return "Scatter plot"
        case .barChart: return "Bar chart"
        case .microscopyOrImage: return "Microscopy/Image"
        case .diagram: return "Diagram"
        case .table: return "Table"
        case .equationOrText: return "Equation/Text"
        case .unknown: return "Unknown"
        }
    }

    var color: Color {
        switch self {
        case .dataChart: return .cyan
        case .lineChart: return .mint
        case .scatterPlot: return .purple
        case .barChart: return .orange
        case .microscopyOrImage: return .pink
        case .diagram: return .indigo
        case .table: return .brown
        case .equationOrText: return .gray
        case .unknown: return .secondary
        }
    }
}

struct ExtractedFigure: Identifiable, Hashable, Codable, Sendable {
    var id = UUID()
    var paperID: UUID
    var figureLabel: String
    var pageIndex: Int
    var caption: String
    var confidence: Double
    var imageURL: URL
    var sourceBounds: CGRect
    var sourceRegions: [CGRect] = []
    var mergedRegionCount: Int = 1
    var kind: FigureKind = .unknown
    var isManuallyIncluded = false

    var shouldDigitize: Bool {
        kind == .dataChart || kind == .lineChart || kind == .scatterPlot || kind == .barChart || kind == .table || isManuallyIncluded
    }
}

enum DigitizerStep: String, CaseIterable, Identifiable, Codable, Sendable {
    case series = "Series"
    case axes = "Axes"
    case legend = "Legend"
    case preview = "Preview"
    case export = "Export"

    var id: String { rawValue }
}

enum ChartType: String, CaseIterable, Identifiable, Codable, Sendable {
    case xyCurve = "XY Curve"
    case scatter = "Scatter"
    case bar = "Bar"
    case table = "Table"

    var id: String { rawValue }
}

enum AxisScale: String, CaseIterable, Identifiable, Codable, Sendable {
    case linear = "Linear"
    case logarithmic = "Log"

    var id: String { rawValue }
}

struct CalibrationPoint: Identifiable, Hashable, Codable, Sendable {
    var id = UUID()
    var pixel: CGPoint
    var value: Double
}

struct DigitizedPoint: Identifiable, Hashable, Codable, Sendable {
    var id = UUID()
    var pixel: CGPoint
    var x: Double
    var y: Double
}

struct DetectedPoint: Identifiable, Hashable, Codable, Sendable {
    var id = UUID()
    var pixel: CGPoint
    var confidence: Double = 1
}

enum MarkerKind: String, CaseIterable, Identifiable, Codable, Sendable {
    case automatic = "Auto"
    case circle = "Circle"
    case cross = "Cross/Plus"
    case square = "Square"
    case triangle = "Triangle"
    case diamond = "Diamond"
    case star = "Star"
    case curve = "Curve"

    var id: String { rawValue }
}

enum ChartExtractionMode: String, CaseIterable, Identifiable, Codable, Sendable {
    case markerOnly = "Markers only"
    case curveSampling = "Curve sampling"

    var id: String { rawValue }
}

struct DigitizedSeries: Identifiable, Hashable, Codable, Sendable {
    var id = UUID()
    var name: String
    var color: CodableColor
    var markerKind: MarkerKind = .automatic
    var expectedPointCount: Int?
    var detectionConfidence: Double = 0
    var points: [DigitizedPoint] = []
    var isEnabled = true
}

struct DetectedSeries: Identifiable, Hashable, Codable, Sendable {
    var id = UUID()
    var seriesID: UUID?
    var name: String
    var color: CodableColor
    var markerKind: MarkerKind = .automatic
    var expectedPointCount: Int?
    var detectionConfidence: Double = 0
    var points: [DetectedPoint] = []
    var isEnabled = true
}

struct CalibrationQuality: Hashable, Sendable {
    var isUsable: Bool
    var message: String
    var xCoverage: Double
    var yCoverage: Double
}

struct SeriesColorCandidate: Identifiable, Hashable, Sendable {
    var id = UUID()
    var color: CodableColor
    var coverage: Int
    var label: String
}

struct DigitizerProject: Identifiable, Codable, Sendable {
    var id = UUID()
    var figureID: UUID?
    var imageURL: URL?
    var chartType: ChartType = .xyCurve
    var xScale: AxisScale = .linear
    var yScale: AxisScale = .linear
    var xAxisLabel: String?
    var yAxisLabel: String?
    var xCalibration: [CalibrationPoint] = []
    var yCalibration: [CalibrationPoint] = []
    var roi: CGRect?
    var foregroundColor: CodableColor = CodableColor(red: 0.0, green: 0.8, blue: 0.95, alpha: 1)
    var colorDistance: Double = 70
    var detectedSeries: [DetectedSeries] = []
    var extractedPoints: [DigitizedPoint] = []
    var extractedSeries: [DigitizedSeries] = []
    var extractionMode: ChartExtractionMode = .markerOnly
    var step: DigitizerStep = .series
    var legendFallbackName: String = "series_1"
}

struct CodableColor: Hashable, Codable, Sendable {
    var red: Double
    var green: Double
    var blue: Double
    var alpha: Double

    var nsColor: NSColor {
        NSColor(
            calibratedRed: CGFloat(red),
            green: CGFloat(green),
            blue: CGFloat(blue),
            alpha: CGFloat(alpha)
        )
    }

    var swiftUIColor: Color {
        Color(nsColor: nsColor)
    }

    var isLikelyAxisOrTextColor: Bool {
        let maxChannel = max(max(red, green), blue)
        let minChannel = min(min(red, green), blue)
        let brightness = (red + green + blue) / 3
        let saturation = maxChannel - minChannel
        return brightness < 0.34 || saturation < 0.08
    }
}

enum ProcessingStatus: Hashable, Codable, Sendable {
    case idle(String)
    case running(String)
    case success(String)
    case failure(String)

    var message: String {
        switch self {
        case .idle(let message), .running(let message), .success(let message), .failure(let message):
            return message
        }
    }
}
