#if canImport(XCTest)
import AppKit
import XCTest
@testable import GraphiteScholar

final class GraphiteScholarTests: XCTestCase {
    private func result(
        id: String,
        title: String,
        source: SearchProvider,
        authors: [String] = [],
        year: Int? = nil,
        doi: String? = nil,
        abstract: String? = nil,
        paperURL: URL? = nil,
        pdfURL: URL? = nil
    ) -> PaperSearchResult {
        PaperSearchResult(
            id: id,
            title: title,
            authors: authors,
            year: year,
            doi: doi,
            abstract: abstract,
            source: source,
            paperURL: paperURL,
            pdfURL: pdfURL
        )
    }

    func testDOIDetection() {
        XCTAssertTrue(looksLikeDOI("10.1038/s41586-020-2649-2"))
        XCTAssertFalse(looksLikeDOI("attention is all you need"))
    }

    func testGoogleScholarProviderIsDistinct() {
        XCTAssertEqual(SearchProvider.googleScholar.rawValue, "Google Scholar")
        XCTAssertNotEqual(SearchProvider.googleScholar, .semanticScholar)
    }

    func testScholarResultsKeepScholarOrderAndUseOpenSourcesAsMetadata() throws {
        let service = PaperSearchService()
        let scholarResults = [
            result(
                id: "scholar-1-beta",
                title: "Beta Paper",
                source: .googleScholar,
                authors: ["Scholar Author"],
                year: 2020,
                paperURL: URL(string: "https://scholar.example/beta")
            ),
            result(
                id: "scholar-2-alpha",
                title: "Alpha Paper",
                source: .googleScholar,
                abstract: "Scholar snippet"
            )
        ]
        let openResults = [
            result(
                id: "semantic-alpha",
                title: "Alpha Paper",
                source: .semanticScholar,
                authors: ["Semantic Author"],
                year: 2019,
                doi: "10.1000/alpha",
                abstract: "Semantic abstract",
                pdfURL: URL(string: "https://papers.example/alpha.pdf")
            ),
            result(
                id: "crossref-beta",
                title: "Beta Paper",
                source: .crossref,
                doi: "10.1000/beta",
                abstract: "Crossref abstract",
                pdfURL: URL(string: "https://papers.example/beta.pdf")
            ),
            result(
                id: "arxiv-gamma",
                title: "Gamma Paper",
                source: .arxiv,
                abstract: "Open-only abstract"
            )
        ]

        let merged = service.mergeSearchResults(
            scholarResults: scholarResults,
            openResults: openResults,
            query: "paper"
        )

        XCTAssertEqual(merged.map(\.title), ["Beta Paper", "Alpha Paper", "Gamma Paper"])
        XCTAssertEqual(merged[0].source, .googleScholar)
        XCTAssertEqual(merged[0].authors, ["Scholar Author"])
        XCTAssertEqual(merged[0].doi, "10.1000/beta")
        XCTAssertEqual(merged[0].pdfURL, URL(string: "https://papers.example/beta.pdf"))
        XCTAssertEqual(merged[1].source, .googleScholar)
        XCTAssertEqual(merged[1].abstract, "Semantic abstract")
        XCTAssertEqual(merged[1].doi, "10.1000/alpha")
        XCTAssertEqual(merged[1].pdfURL, URL(string: "https://papers.example/alpha.pdf"))
        XCTAssertEqual(merged[2].source, .arxiv)
    }

    func testScholarResultPrefersOpenAccessPDFOverScholarResource() {
        let service = PaperSearchService()
        let merged = service.mergeSearchResults(
            scholarResults: [
                result(
                    id: "scholar-1",
                    title: "Attention Is All You Need",
                    source: .googleScholar,
                    pdfURL: URL(string: "https://publisher.example/blocked.pdf")
                )
            ],
            openResults: [
                result(
                    id: "arxiv-1706.03762",
                    title: "Attention Is All You Need",
                    source: .arxiv,
                    pdfURL: URL(string: "https://arxiv.org/pdf/1706.03762")
                )
            ],
            query: "attention is all you need"
        )

        XCTAssertEqual(merged.first?.source, .googleScholar)
        XCTAssertEqual(merged.first?.pdfURL, URL(string: "https://arxiv.org/pdf/1706.03762"))
    }

    func testOpenSourceRankingIsUsedWhenScholarIsUnavailable() {
        let service = PaperSearchService()
        let merged = service.mergeSearchResults(
            scholarResults: [],
            openResults: [
                result(id: "old", title: "Unrelated Result", source: .crossref, year: 2026),
                result(id: "exact", title: "Attention Is All You Need", source: .semanticScholar, year: 2017)
            ],
            query: "Attention Is All You Need"
        )

        XCTAssertEqual(merged.first?.id, "exact")
    }

    func testRuleBasedClassifierFindsDataCharts() {
        let classifier = RuleBasedFigureClassifier()
        let kind = classifier.classify(
            imageURL: URL(fileURLWithPath: "/tmp/example.png"),
            caption: "Fig. 2. Scatter plot of measured values with error bars."
        )
        XCTAssertEqual(kind, .dataChart)
    }

    func testDigitizerLinearCalibration() throws {
        let engine = DigitizerEngine()
        var project = DigitizerProject()
        project.xCalibration = [
            CalibrationPoint(pixel: CGPoint(x: 10, y: 100), value: 0),
            CalibrationPoint(pixel: CGPoint(x: 110, y: 100), value: 10)
        ]
        project.yCalibration = [
            CalibrationPoint(pixel: CGPoint(x: 10, y: 100), value: 0),
            CalibrationPoint(pixel: CGPoint(x: 10, y: 0), value: 100)
        ]

        let mapped = try engine.map(pixel: CGPoint(x: 60, y: 50), project: project)
        XCTAssertEqual(mapped.x, 5, accuracy: 0.0001)
        XCTAssertEqual(mapped.y, 50, accuracy: 0.0001)
    }

    func testDigitizerLogCalibration() throws {
        let engine = DigitizerEngine()
        var project = DigitizerProject()
        project.xScale = .logarithmic
        project.xCalibration = [
            CalibrationPoint(pixel: CGPoint(x: 0, y: 0), value: 1),
            CalibrationPoint(pixel: CGPoint(x: 100, y: 0), value: 100)
        ]
        project.yCalibration = [
            CalibrationPoint(pixel: CGPoint(x: 0, y: 100), value: 0),
            CalibrationPoint(pixel: CGPoint(x: 0, y: 0), value: 100)
        ]

        let mapped = try engine.map(pixel: CGPoint(x: 50, y: 50), project: project)
        XCTAssertEqual(mapped.x, 10, accuracy: 0.0001)
    }

    func testDigitizerMapsSkewedAxesFromAxisTicks() throws {
        let engine = DigitizerEngine()
        var project = DigitizerProject()
        let origin = CGPoint(x: 100, y: 200)
        let xVector = CGPoint(x: 120, y: 30)
        let yVector = CGPoint(x: -40, y: -100)

        project.xCalibration = [
            CalibrationPoint(pixel: point(origin, plus: xVector, times: 0.2), value: 2),
            CalibrationPoint(pixel: point(origin, plus: xVector, times: 1.0), value: 10)
        ]
        project.yCalibration = [
            CalibrationPoint(pixel: point(origin, plus: yVector, times: 0.1), value: 2),
            CalibrationPoint(pixel: point(origin, plus: yVector, times: 0.9), value: 18)
        ]

        let pixel = point(point(origin, plus: xVector, times: 0.55), plus: yVector, times: 0.35)
        let mapped = try engine.map(pixel: pixel, project: project)

        XCTAssertEqual(mapped.x, 5.5, accuracy: 0.0001)
        XCTAssertEqual(mapped.y, 7, accuracy: 0.0001)
    }

    func testDigitizerSamplesMarkerUsingTopLeftImageY() throws {
        let imageURL = try makeMarkerImage(width: 100, height: 100, markerCenter: CGPoint(x: 50, y: 20))
        defer { try? FileManager.default.removeItem(at: imageURL) }

        let engine = DigitizerEngine()
        var project = DigitizerProject()
        project.imageURL = imageURL
        project.chartType = .scatter
        project.extractionMode = .markerOnly
        project.roi = CGRect(x: 0, y: 0, width: 100, height: 100)
        project.colorDistance = 35
        project.foregroundColor = CodableColor(red: 1, green: 0, blue: 0, alpha: 1)
        project.extractedSeries = [
            DigitizedSeries(
                name: "red",
                color: CodableColor(red: 1, green: 0, blue: 0, alpha: 1),
                markerKind: .automatic,
                expectedPointCount: 1
            )
        ]
        project.xCalibration = [
            CalibrationPoint(pixel: CGPoint(x: 10, y: 90), value: 0),
            CalibrationPoint(pixel: CGPoint(x: 90, y: 90), value: 10)
        ]
        project.yCalibration = [
            CalibrationPoint(pixel: CGPoint(x: 10, y: 90), value: 0),
            CalibrationPoint(pixel: CGPoint(x: 10, y: 10), value: 10)
        ]

        let point = try XCTUnwrap(engine.autoExtractSeries(project: project).first?.points.first)
        XCTAssertEqual(point.pixel.x, 50, accuracy: 3)
        XCTAssertEqual(point.pixel.y, 20, accuracy: 3)
        XCTAssertLessThan(point.pixel.y, 35)
    }

    func testMarkerOnlyKeepsLowerRightEndpointOnPlotBoundary() throws {
        let markerCenters = [
            CGPoint(x: 30, y: 70),
            CGPoint(x: 70, y: 58),
            CGPoint(x: 110, y: 92),
            CGPoint(x: 150, y: 132),
            CGPoint(x: 180, y: 180)
        ]
        let imageURL = try makeMarkerLineImage(width: 220, height: 220, markerCenters: markerCenters)
        defer { try? FileManager.default.removeItem(at: imageURL) }

        let engine = DigitizerEngine()
        var project = DigitizerProject()
        project.imageURL = imageURL
        project.chartType = .scatter
        project.extractionMode = .markerOnly
        project.roi = CGRect(x: 20, y: 20, width: 160, height: 160)
        project.colorDistance = 35
        project.foregroundColor = CodableColor(red: 1, green: 0, blue: 0, alpha: 1)
        project.extractedSeries = [
            DigitizedSeries(
                name: "VAN",
                color: CodableColor(red: 1, green: 0, blue: 0, alpha: 1),
                markerKind: .automatic,
                expectedPointCount: markerCenters.count
            )
        ]
        project.xCalibration = [
            CalibrationPoint(pixel: CGPoint(x: 20, y: 180), value: 0),
            CalibrationPoint(pixel: CGPoint(x: 180, y: 180), value: 10)
        ]
        project.yCalibration = [
            CalibrationPoint(pixel: CGPoint(x: 20, y: 180), value: 0),
            CalibrationPoint(pixel: CGPoint(x: 20, y: 20), value: 10)
        ]

        let points = try engine.autoExtractSeries(project: project).first?.points ?? []

        XCTAssertEqual(points.count, markerCenters.count)
        XCTAssertEqual(points.last?.pixel.x ?? 0, 180, accuracy: 5)
        XCTAssertEqual(points.last?.pixel.y ?? 0, 180, accuracy: 5)
    }

    func testMarkerOnlyRecoversUpperLeftMarkerPartlyCoveredByAxes() throws {
        let markerCenters = [
            CGPoint(x: 22, y: 22),
            CGPoint(x: 60, y: 50),
            CGPoint(x: 98, y: 78),
            CGPoint(x: 136, y: 106),
            CGPoint(x: 174, y: 134)
        ]
        let imageURL = try makeMarkerLineImage(
            width: 220,
            height: 220,
            markerCenters: markerCenters,
            axes: CGRect(x: 20, y: 20, width: 160, height: 160)
        )
        defer { try? FileManager.default.removeItem(at: imageURL) }

        let engine = DigitizerEngine()
        var project = DigitizerProject()
        project.imageURL = imageURL
        project.chartType = .scatter
        project.extractionMode = .markerOnly
        project.roi = CGRect(x: 20, y: 20, width: 160, height: 160)
        project.colorDistance = 35
        project.foregroundColor = CodableColor(red: 1, green: 0, blue: 0, alpha: 1)
        project.extractedSeries = [
            DigitizedSeries(
                name: "VAN",
                color: CodableColor(red: 1, green: 0, blue: 0, alpha: 1),
                markerKind: .automatic,
                expectedPointCount: markerCenters.count
            )
        ]
        project.xCalibration = [
            CalibrationPoint(pixel: CGPoint(x: 20, y: 180), value: 0),
            CalibrationPoint(pixel: CGPoint(x: 180, y: 180), value: 10)
        ]
        project.yCalibration = [
            CalibrationPoint(pixel: CGPoint(x: 20, y: 180), value: 0),
            CalibrationPoint(pixel: CGPoint(x: 20, y: 20), value: 10)
        ]

        let points = try engine.autoExtractSeries(project: project).first?.points ?? []

        XCTAssertEqual(points.count, markerCenters.count)
        XCTAssertEqual(points.first?.pixel.x ?? 0, 22, accuracy: 6)
        XCTAssertEqual(points.first?.pixel.y ?? 0, 22, accuracy: 6)
    }

    func testDetectSeriesPixelsIsStableAcrossDifferentAxisCalibrations() throws {
        let markerCenters = [
            CGPoint(x: 22, y: 22),
            CGPoint(x: 60, y: 50),
            CGPoint(x: 98, y: 78),
            CGPoint(x: 136, y: 106),
            CGPoint(x: 174, y: 134)
        ]
        let imageURL = try makeMarkerLineImage(
            width: 220,
            height: 220,
            markerCenters: markerCenters,
            axes: CGRect(x: 20, y: 20, width: 160, height: 160)
        )
        defer { try? FileManager.default.removeItem(at: imageURL) }

        let engine = DigitizerEngine()
        let firstProject = makeDetectionProject(
            imageURL: imageURL,
            expectedPointCount: markerCenters.count,
            xCalibration: [
                CalibrationPoint(pixel: CGPoint(x: 20, y: 180), value: 0),
                CalibrationPoint(pixel: CGPoint(x: 180, y: 180), value: 10)
            ],
            yCalibration: [
                CalibrationPoint(pixel: CGPoint(x: 20, y: 180), value: 0),
                CalibrationPoint(pixel: CGPoint(x: 20, y: 20), value: 10)
            ]
        )
        let secondProject = makeDetectionProject(
            imageURL: imageURL,
            expectedPointCount: markerCenters.count,
            xCalibration: [
                CalibrationPoint(pixel: CGPoint(x: 20, y: 180), value: 0),
                CalibrationPoint(pixel: CGPoint(x: 140, y: 180), value: 10)
            ],
            yCalibration: [
                CalibrationPoint(pixel: CGPoint(x: 20, y: 180), value: 0),
                CalibrationPoint(pixel: CGPoint(x: 20, y: 60), value: 10)
            ]
        )

        let firstDetection = try engine.detectSeriesPixels(project: firstProject)
        let secondDetection = try engine.detectSeriesPixels(project: secondProject)

        XCTAssertEqual(detectedPointCount(firstDetection), markerCenters.count)
        XCTAssertEqual(detectedPointCount(secondDetection), markerCenters.count)
        XCTAssertEqual(pixelSignature(firstDetection), pixelSignature(secondDetection))
    }

    func testMappingValuesChangeButDetectedPixelsDoNotWhenCalibrationChanges() throws {
        let markerCenters = [
            CGPoint(x: 30, y: 170),
            CGPoint(x: 70, y: 130),
            CGPoint(x: 110, y: 90)
        ]
        let imageURL = try makeMarkerLineImage(
            width: 180,
            height: 180,
            markerCenters: markerCenters,
            axes: CGRect(x: 20, y: 20, width: 140, height: 140)
        )
        defer { try? FileManager.default.removeItem(at: imageURL) }

        let engine = DigitizerEngine()
        let detectionProject = makeDetectionProject(
            imageURL: imageURL,
            expectedPointCount: markerCenters.count,
            xCalibration: [],
            yCalibration: []
        )
        let detected = try engine.detectSeriesPixels(project: detectionProject)
        let originalPixels = pixelSignature(detected)

        let compactCalibration = makeDetectionProject(
            imageURL: imageURL,
            expectedPointCount: markerCenters.count,
            xCalibration: [
                CalibrationPoint(pixel: CGPoint(x: 20, y: 160), value: 0),
                CalibrationPoint(pixel: CGPoint(x: 160, y: 160), value: 100)
            ],
            yCalibration: [
                CalibrationPoint(pixel: CGPoint(x: 20, y: 160), value: 0),
                CalibrationPoint(pixel: CGPoint(x: 20, y: 20), value: 100)
            ]
        )
        let expandedCalibration = makeDetectionProject(
            imageURL: imageURL,
            expectedPointCount: markerCenters.count,
            xCalibration: [
                CalibrationPoint(pixel: CGPoint(x: 20, y: 160), value: 0),
                CalibrationPoint(pixel: CGPoint(x: 160, y: 160), value: 200)
            ],
            yCalibration: [
                CalibrationPoint(pixel: CGPoint(x: 20, y: 160), value: 0),
                CalibrationPoint(pixel: CGPoint(x: 20, y: 20), value: 50)
            ]
        )

        let compactMapped = try engine.mapDetectedSeries(detected, project: compactCalibration)
        let expandedMapped = try engine.mapDetectedSeries(detected, project: expandedCalibration)

        XCTAssertEqual(originalPixels, pixelSignature(detected))
        XCTAssertEqual(pixelSignature(compactMapped), originalPixels)
        XCTAssertEqual(pixelSignature(expandedMapped), originalPixels)
        XCTAssertNotEqual(valueSignature(compactMapped), valueSignature(expandedMapped))
        XCTAssertEqual(compactMapped.flatMap(\.points).count, markerCenters.count)
        XCTAssertEqual(expandedMapped.flatMap(\.points).count, markerCenters.count)
    }

    func testDetectSeriesPixelsWorksWithIncompleteAxisCalibration() throws {
        let markerCenters = [
            CGPoint(x: 40, y: 40),
            CGPoint(x: 80, y: 70),
            CGPoint(x: 120, y: 100)
        ]
        let imageURL = try makeMarkerLineImage(
            width: 180,
            height: 180,
            markerCenters: markerCenters,
            axes: CGRect(x: 20, y: 20, width: 140, height: 140)
        )
        defer { try? FileManager.default.removeItem(at: imageURL) }

        let engine = DigitizerEngine()
        let project = makeDetectionProject(
            imageURL: imageURL,
            expectedPointCount: markerCenters.count,
            xCalibration: [
                CalibrationPoint(pixel: CGPoint(x: 20, y: 160), value: 0)
            ],
            yCalibration: []
        )

        let detected = try engine.detectSeriesPixels(project: project)

        XCTAssertEqual(detectedPointCount(detected), markerCenters.count)
        XCTAssertEqual(pixelSignature(detected).count, markerCenters.count)
    }

    func testManualPixelCandidateCanBeRemappedWithoutRedetection() throws {
        let imageURL = try makeMarkerLineImage(
            width: 120,
            height: 120,
            markerCenters: [CGPoint(x: 60, y: 60)],
            axes: CGRect(x: 20, y: 20, width: 80, height: 80)
        )
        defer { try? FileManager.default.removeItem(at: imageURL) }

        let engine = DigitizerEngine()
        let project = makeDetectionProject(
            imageURL: imageURL,
            expectedPointCount: 1,
            xCalibration: [],
            yCalibration: []
        )
        let detected = try engine.detectSeriesPixels(project: project)

        let firstCalibration = makeDetectionProject(
            imageURL: imageURL,
            expectedPointCount: 1,
            xCalibration: [
                CalibrationPoint(pixel: CGPoint(x: 20, y: 100), value: 0),
                CalibrationPoint(pixel: CGPoint(x: 100, y: 100), value: 10)
            ],
            yCalibration: [
                CalibrationPoint(pixel: CGPoint(x: 20, y: 100), value: 0),
                CalibrationPoint(pixel: CGPoint(x: 20, y: 20), value: 10)
            ]
        )
        let secondCalibration = makeDetectionProject(
            imageURL: imageURL,
            expectedPointCount: 1,
            xCalibration: [
                CalibrationPoint(pixel: CGPoint(x: 20, y: 100), value: 0),
                CalibrationPoint(pixel: CGPoint(x: 100, y: 100), value: 20)
            ],
            yCalibration: [
                CalibrationPoint(pixel: CGPoint(x: 20, y: 100), value: 0),
                CalibrationPoint(pixel: CGPoint(x: 20, y: 20), value: 5)
            ]
        )

        let firstMapped = try engine.mapDetectedSeries(detected, project: firstCalibration)
        let secondMapped = try engine.mapDetectedSeries(detected, project: secondCalibration)

        XCTAssertEqual(pixelSignature(firstMapped), pixelSignature(secondMapped))
        XCTAssertNotEqual(valueSignature(firstMapped), valueSignature(secondMapped))
    }

    @MainActor
    func testReturningToAxesResetsCalibrationButPreservesDetectedPixels() {
        let store = ScholarStore()
        store.digitizerProject.chartType = .xyCurve
        store.digitizerProject.step = .preview
        store.digitizerProject.xCalibration = [
            CalibrationPoint(pixel: CGPoint(x: 0, y: 100), value: 0),
            CalibrationPoint(pixel: CGPoint(x: 100, y: 100), value: 10)
        ]
        store.digitizerProject.yCalibration = [
            CalibrationPoint(pixel: CGPoint(x: 0, y: 100), value: 0),
            CalibrationPoint(pixel: CGPoint(x: 0, y: 0), value: 10)
        ]
        let point = DigitizedPoint(pixel: CGPoint(x: 50, y: 50), x: 5, y: 5)
        store.digitizerProject.extractedPoints = [point]
        store.digitizerProject.extractedSeries = [
            DigitizedSeries(
                name: "series_1",
                color: CodableColor(red: 0, green: 0.8, blue: 0.95, alpha: 1),
                points: [point]
            )
        ]

        store.goToDigitizerStep(.axes)

        XCTAssertEqual(store.digitizerProject.step, .axes)
        XCTAssertTrue(store.digitizerProject.xCalibration.isEmpty)
        XCTAssertTrue(store.digitizerProject.yCalibration.isEmpty)
        XCTAssertFalse(store.digitizerProject.extractedPoints.isEmpty)
        XCTAssertFalse(store.digitizerProject.extractedSeries.allSatisfy(\.points.isEmpty))
        XCTAssertEqual(store.guidedCalibrationAxis, .x)
    }

    func testCSVUsesAxisLabelsWhenPresent() {
        let engine = DigitizerEngine()
        let series = [
            DigitizedSeries(
                name: "VAN",
                color: CodableColor(red: 1, green: 0, blue: 0, alpha: 1),
                points: [
                    DigitizedPoint(pixel: CGPoint(x: 10, y: 20), x: 1.5, y: 84.2)
                ]
            )
        ]

        let csv = engine.csv(for: series, xLabel: "Model Parameters (M)", yLabel: "Top-1 Accuracy(%)")

        XCTAssertTrue(csv.hasPrefix("series,Model Parameters (M),Top-1 Accuracy(%),pixel_x,pixel_y"))
        XCTAssertTrue(csv.contains("VAN,1.5,84.2,10.0,20.0"))
    }

    func testImageTransformRoundTripsVerticalLetterbox() {
        let transform = ImageTransform(
            imageSize: CGSize(width: 1_000, height: 500),
            container: CGSize(width: 400, height: 400)
        )

        XCTAssertEqual(transform.scale, 0.4, accuracy: 0.0001)
        XCTAssertEqual(transform.displayedRect.minX, 0, accuracy: 0.0001)
        XCTAssertEqual(transform.displayedRect.minY, 100, accuracy: 0.0001)
        XCTAssertEqual(transform.displayedRect.width, 400, accuracy: 0.0001)
        XCTAssertEqual(transform.displayedRect.height, 200, accuracy: 0.0001)

        let location = transform.location(from: CGPoint(x: 500, y: 250))
        XCTAssertEqual(location.x, 200, accuracy: 0.0001)
        XCTAssertEqual(location.y, 200, accuracy: 0.0001)

        let pixel = transform.pixel(from: location)
        XCTAssertEqual(pixel.x, 500, accuracy: 0.0001)
        XCTAssertEqual(pixel.y, 250, accuracy: 0.0001)
    }

    func testImageTransformRoundTripsHorizontalLetterbox() {
        let transform = ImageTransform(
            imageSize: CGSize(width: 500, height: 1_000),
            container: CGSize(width: 400, height: 400)
        )

        XCTAssertEqual(transform.scale, 0.4, accuracy: 0.0001)
        XCTAssertEqual(transform.displayedRect.minX, 100, accuracy: 0.0001)
        XCTAssertEqual(transform.displayedRect.minY, 0, accuracy: 0.0001)
        XCTAssertEqual(transform.displayedRect.width, 200, accuracy: 0.0001)
        XCTAssertEqual(transform.displayedRect.height, 400, accuracy: 0.0001)

        let location = transform.location(from: CGPoint(x: 250, y: 500))
        XCTAssertEqual(location.x, 200, accuracy: 0.0001)
        XCTAssertEqual(location.y, 200, accuracy: 0.0001)

        let pixel = transform.pixel(from: location)
        XCTAssertEqual(pixel.x, 250, accuracy: 0.0001)
        XCTAssertEqual(pixel.y, 500, accuracy: 0.0001)
    }

    private func point(_ start: CGPoint, plus vector: CGPoint, times factor: CGFloat) -> CGPoint {
        CGPoint(x: start.x + vector.x * factor, y: start.y + vector.y * factor)
    }

    private func makeDetectionProject(
        imageURL: URL,
        expectedPointCount: Int,
        xCalibration: [CalibrationPoint],
        yCalibration: [CalibrationPoint]
    ) -> DigitizerProject {
        var project = DigitizerProject()
        project.imageURL = imageURL
        project.chartType = .scatter
        project.extractionMode = .markerOnly
        project.roi = nil
        project.colorDistance = 35
        project.foregroundColor = CodableColor(red: 1, green: 0, blue: 0, alpha: 1)
        project.extractedSeries = [
            DigitizedSeries(
                name: "VAN",
                color: CodableColor(red: 1, green: 0, blue: 0, alpha: 1),
                markerKind: .automatic,
                expectedPointCount: expectedPointCount
            )
        ]
        project.xCalibration = xCalibration
        project.yCalibration = yCalibration
        return project
    }

    private func detectedPointCount(_ series: [DetectedSeries]) -> Int {
        series.flatMap(\.points).count
    }

    private func pixelSignature(_ series: [DetectedSeries]) -> [String] {
        series
            .sorted { $0.name < $1.name }
            .flatMap { detectedSeries in
                detectedSeries.points
                    .map(\.pixel)
                    .sorted { $0.x == $1.x ? $0.y < $1.y : $0.x < $1.x }
                    .map { "\(detectedSeries.name):\(Int(round($0.x))):\(Int(round($0.y)))" }
            }
    }

    private func pixelSignature(_ series: [DigitizedSeries]) -> [String] {
        series
            .sorted { $0.name < $1.name }
            .flatMap { digitizedSeries in
                digitizedSeries.points
                    .map(\.pixel)
                    .sorted { $0.x == $1.x ? $0.y < $1.y : $0.x < $1.x }
                    .map { "\(digitizedSeries.name):\(Int(round($0.x))):\(Int(round($0.y)))" }
            }
    }

    private func valueSignature(_ series: [DigitizedSeries]) -> [String] {
        series
            .sorted { $0.name < $1.name }
            .flatMap { digitizedSeries in
                digitizedSeries.points
                    .sorted { $0.pixel.x == $1.pixel.x ? $0.pixel.y < $1.pixel.y : $0.pixel.x < $1.pixel.x }
                    .map { "\(digitizedSeries.name):\(String(format: "%.3f", $0.x)):\(String(format: "%.3f", $0.y))" }
            }
    }

    private func makeMarkerImage(width: Int, height: Int, markerCenter: CGPoint) throws -> URL {
        let bitmap = try XCTUnwrap(NSBitmapImageRep(
            bitmapDataPlanes: nil,
            pixelsWide: width,
            pixelsHigh: height,
            bitsPerSample: 8,
            samplesPerPixel: 4,
            hasAlpha: true,
            isPlanar: false,
            colorSpaceName: .calibratedRGB,
            bytesPerRow: 0,
            bitsPerPixel: 0
        ))
        for y in 0..<height {
            for x in 0..<width {
                bitmap.setColor(.white, atX: x, y: y)
            }
        }
        let markerColor = NSColor(calibratedRed: 1, green: 0, blue: 0, alpha: 1)
        for y in 0..<height {
            for x in 0..<width where hypot(CGFloat(x) - markerCenter.x, CGFloat(y) - markerCenter.y) <= 5 {
                bitmap.setColor(markerColor, atX: x, y: y)
            }
        }
        let data = try XCTUnwrap(bitmap.representation(using: .png, properties: [:]))
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("digitizer-marker-\(UUID().uuidString).png")
        try data.write(to: url)
        return url
    }

    private func makeMarkerLineImage(width: Int, height: Int, markerCenters: [CGPoint], axes: CGRect? = nil) throws -> URL {
        let bitmap = try XCTUnwrap(NSBitmapImageRep(
            bitmapDataPlanes: nil,
            pixelsWide: width,
            pixelsHigh: height,
            bitsPerSample: 8,
            samplesPerPixel: 4,
            hasAlpha: true,
            isPlanar: false,
            colorSpaceName: .calibratedRGB,
            bytesPerRow: 0,
            bitsPerPixel: 0
        ))
        for y in 0..<height {
            for x in 0..<width {
                bitmap.setColor(.white, atX: x, y: y)
            }
        }

        let markerColor = NSColor(calibratedRed: 1, green: 0, blue: 0, alpha: 1)
        for y in 0..<height {
            for x in 0..<width {
                let pixel = CGPoint(x: x, y: y)
                let onLine = zip(markerCenters, markerCenters.dropFirst()).contains { pair in
                    let (start, end) = pair
                    distance(from: pixel, toSegmentFrom: start, to: end) <= 1.5
                }
                let onMarker = markerCenters.contains { center in
                    hypot(CGFloat(x) - center.x, CGFloat(y) - center.y) <= 5
                }
                if onLine || onMarker {
                    bitmap.setColor(markerColor, atX: x, y: y)
                }
            }
        }

        if let axes {
            let axisColor = NSColor(calibratedWhite: 0, alpha: 1)
            let left = Int(axes.minX)
            let right = Int(axes.maxX)
            let top = Int(axes.minY)
            let bottom = Int(axes.maxY)
            for y in top...bottom {
                for dx in -1...1 where left + dx >= 0 && left + dx < width {
                    bitmap.setColor(axisColor, atX: left + dx, y: y)
                }
            }
            for x in left...right {
                for dy in -1...1 where top + dy >= 0 && top + dy < height {
                    bitmap.setColor(axisColor, atX: x, y: top + dy)
                }
            }
        }

        let data = try XCTUnwrap(bitmap.representation(using: .png, properties: [:]))
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("digitizer-marker-line-\(UUID().uuidString).png")
        try data.write(to: url)
        return url
    }

    private func distance(from point: CGPoint, toSegmentFrom start: CGPoint, to end: CGPoint) -> CGFloat {
        let segment = end - start
        let lengthSquared = segment.x * segment.x + segment.y * segment.y
        guard lengthSquared > 0 else { return hypot(point.x - start.x, point.y - start.y) }
        let rawT = ((point.x - start.x) * segment.x + (point.y - start.y) * segment.y) / lengthSquared
        let t = min(1, max(0, rawT))
        let projection = CGPoint(x: start.x + segment.x * t, y: start.y + segment.y * t)
        return hypot(point.x - projection.x, point.y - projection.y)
    }
}
#endif

#if canImport(Testing)
import Foundation
import Testing
@testable import GraphiteScholar

struct GraphiteScholarSearchTests {
    private func result(
        id: String,
        title: String,
        source: SearchProvider,
        authors: [String] = [],
        year: Int? = nil,
        doi: String? = nil,
        abstract: String? = nil,
        paperURL: URL? = nil,
        pdfURL: URL? = nil
    ) -> PaperSearchResult {
        PaperSearchResult(
            id: id,
            title: title,
            authors: authors,
            year: year,
            doi: doi,
            abstract: abstract,
            source: source,
            paperURL: paperURL,
            pdfURL: pdfURL
        )
    }

    @Test func googleScholarProviderIsDistinct() {
        #expect(SearchProvider.googleScholar.rawValue == "Google Scholar")
        #expect(SearchProvider.googleScholar != .semanticScholar)
    }

    @Test func scholarResultsKeepScholarOrderAndUseOpenSourcesAsMetadata() {
        let service = PaperSearchService()
        let scholarResults = [
            result(
                id: "scholar-1-beta",
                title: "Beta Paper",
                source: .googleScholar,
                authors: ["Scholar Author"],
                year: 2020,
                paperURL: URL(string: "https://scholar.example/beta")
            ),
            result(
                id: "scholar-2-alpha",
                title: "Alpha Paper",
                source: .googleScholar,
                abstract: "Scholar snippet"
            )
        ]
        let openResults = [
            result(
                id: "semantic-alpha",
                title: "Alpha Paper",
                source: .semanticScholar,
                authors: ["Semantic Author"],
                year: 2019,
                doi: "10.1000/alpha",
                abstract: "Semantic abstract",
                pdfURL: URL(string: "https://papers.example/alpha.pdf")
            ),
            result(
                id: "crossref-beta",
                title: "Beta Paper",
                source: .crossref,
                doi: "10.1000/beta",
                abstract: "Crossref abstract",
                pdfURL: URL(string: "https://papers.example/beta.pdf")
            ),
            result(
                id: "arxiv-gamma",
                title: "Gamma Paper",
                source: .arxiv,
                abstract: "Open-only abstract"
            )
        ]

        let merged = service.mergeSearchResults(
            scholarResults: scholarResults,
            openResults: openResults,
            query: "paper"
        )

        #expect(merged.map(\.title) == ["Beta Paper", "Alpha Paper", "Gamma Paper"])
        #expect(merged[0].source == .googleScholar)
        #expect(merged[0].authors == ["Scholar Author"])
        #expect(merged[0].doi == "10.1000/beta")
        #expect(merged[0].pdfURL == URL(string: "https://papers.example/beta.pdf"))
        #expect(merged[1].source == .googleScholar)
        #expect(merged[1].abstract == "Semantic abstract")
        #expect(merged[1].doi == "10.1000/alpha")
        #expect(merged[1].pdfURL == URL(string: "https://papers.example/alpha.pdf"))
        #expect(merged[2].source == .arxiv)
    }

    @Test func openSourceRankingIsUsedWhenScholarIsUnavailable() {
        let service = PaperSearchService()
        let merged = service.mergeSearchResults(
            scholarResults: [],
            openResults: [
                result(id: "old", title: "Unrelated Result", source: .crossref, year: 2026),
                result(id: "exact", title: "Attention Is All You Need", source: .semanticScholar, year: 2017)
            ],
            query: "Attention Is All You Need"
        )

        #expect(merged.first?.id == "exact")
    }
}
#endif
