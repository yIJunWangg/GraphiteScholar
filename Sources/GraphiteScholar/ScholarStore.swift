import AppKit
import Foundation
import SwiftUI

@MainActor
final class ScholarStore: ObservableObject {
    @Published var hasEnteredWorkspace = false
    @Published var selectedTab: WorkspaceTab = .search
    @Published var query = ""
    @Published var searchStatus: ProcessingStatus = .idle("Ready")
    @Published var searchResults: [PaperSearchResult] = []
    @Published var papers: [PaperRecord] = []
    @Published var figures: [ExtractedFigure] = []
    @Published var selectedFigureID: UUID?
    @Published var digitizerProject = DigitizerProject()
    @Published var digitizerStatus: ProcessingStatus = .idle("Calibrate axes, then extract data")
    @Published var seriesCandidates: [SeriesColorCandidate] = []
    @Published var appSettings: AppSettings
    @Published var campusAccessURL: URL?
    @Published var campusAccessTitle: String = ""

    private let searchService = PaperSearchService()
    private let extractor = FigureExtractor()
    private let digitizer = DigitizerEngine()
    private let dataExtractor = FigureDataExtractionEngine()

    init() {
        appSettings = Self.loadSettings()
    }

    var selectedFigure: ExtractedFigure? {
        figures.first { $0.id == selectedFigureID }
    }

    var digitizerFigures: [ExtractedFigure] {
        figures.filter(\.shouldDigitize)
    }

    var isChartDigitizerMode: Bool {
        digitizerProject.chartType == .xyCurve || digitizerProject.chartType == .scatter
    }

    var hasAxisCalibration: Bool {
        digitizerProject.xCalibration.count >= 2 && digitizerProject.yCalibration.count >= 2
    }

    var hasUsableAxisCalibration: Bool {
        hasAxisCalibration && calibrationQuality.isUsable
    }

    var hasDetectedDigitizerPixels: Bool {
        !digitizerProject.detectedSeries.isEmpty ||
            !digitizerProject.extractedPoints.isEmpty ||
            digitizerProject.extractedSeries.contains { !$0.points.isEmpty }
    }

    var calibrationQuality: CalibrationQuality {
        digitizer.calibrationQuality(project: digitizerProject)
    }

    var guidedCalibrationAxis: AxisKind? {
        if digitizerProject.xCalibration.count < 2 { return .x }
        if digitizerProject.yCalibration.count < 2 { return .y }
        return nil
    }

    var guidedCalibrationStepLabel: String {
        if digitizerProject.xCalibration.count < 2 {
            return "X\(digitizerProject.xCalibration.count + 1)"
        }
        if digitizerProject.yCalibration.count < 2 {
            return "Y\(digitizerProject.yCalibration.count + 1)"
        }
        return "Done"
    }

    var guidedCalibrationInstruction: String {
        switch guidedCalibrationAxis {
        case .x:
            return digitizerProject.xCalibration.isEmpty
                ? "Enter the left/low X tick value, then click that tick near the left side of the x-axis."
                : "Enter a right/high X tick value, then click a far tick near the right side of the x-axis."
        case .y:
            return digitizerProject.yCalibration.isEmpty
                ? "Enter the lower Y tick value, then click that tick near the bottom of the y-axis."
                : "Enter an upper Y tick value, then click a far tick near the top of the y-axis."
        case nil:
            return "Axes calibrated. Continue to Legend."
        }
    }

    func performSearch() {
        let serpKey = effectiveSerpAPIKey
        let scholarEnabled = serpKey != nil
        searchStatus = .running(scholarEnabled ? "Searching Google Scholar order and enriching metadata..." : "Google Scholar ranking is not configured. Searching open metadata sources...")
        Task {
            do {
                let results = try await searchService.search(query, serpAPIKey: serpKey)
                searchResults = results
                let hasScholarResults = results.contains { $0.source == .googleScholar }
                searchStatus = .success(hasScholarResults ? "Scholar-ranked \(results.count) results" : "Found \(results.count) open-source results")
            } catch {
                searchStatus = .failure(error.localizedDescription)
            }
        }
    }

    func addToLibrary(_ result: PaperSearchResult) {
        let record = PaperRecord(
            title: result.title,
            authors: result.authors,
            year: result.year,
            doi: result.doi,
            source: result.source,
            paperURL: result.paperURL,
            pdfURL: result.pdfURL,
            localPDF: nil,
            origin: .searchResult
        )
        papers.insert(record, at: 0)
        selectedTab = .library
    }

    func download(_ result: PaperSearchResult) {
        guard let pdfURL = result.pdfURL else {
            startCampusAccess(for: result)
            return
        }
        searchStatus = .running("Downloading open-access PDF...")
        Task {
            do {
                let local = try await PaperIO.downloadPDF(from: pdfURL, title: result.title)
                var record = PaperRecord(
                    title: result.title,
                    authors: result.authors,
                    year: result.year,
                    doi: result.doi,
                    source: result.source,
                    paperURL: result.paperURL,
                    pdfURL: result.pdfURL,
                    localPDF: local,
                    origin: .downloaded
                )
                record.extractionStatus = .idle("PDF ready")
                papers.insert(record, at: 0)
                searchStatus = .success("Downloaded \(local.lastPathComponent)")
                selectedTab = .library
                extractFigures(for: record)
            } catch {
                await MainActor.run {
                    self.searchStatus = .failure("\(error.localizedDescription) Use Campus Access to try an authorized publisher session.")
                    self.startCampusAccess(for: result)
                }
            }
        }
    }

    func saveSerpAPIKey(_ key: String) {
        appSettings.serpAPIKey = key.trimmingCharacters(in: .whitespacesAndNewlines)
        saveSettings()
        searchStatus = .idle(appSettings.serpAPIKey.isEmpty ? "Scholar ranking key cleared" : "Scholar ranking key saved")
    }

    func addCampusProfile(name: String, loginURLText: String, allowedDomainsText: String) {
        guard let loginURL = URL(string: loginURLText.trimmingCharacters(in: .whitespacesAndNewlines)),
              let host = loginURL.host?.nilIfBlank else {
            searchStatus = .failure("Enter a valid campus login URL.")
            return
        }
        let domains = allowedDomainsText
            .split(separator: ",")
            .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
            .filter { !$0.isEmpty }
        let profile = CampusAccessProfile(
            name: name.nilIfBlank ?? host,
            loginURL: loginURL,
            allowedDomains: domains.isEmpty ? [host] : domains,
            lastLoginDate: nil
        )
        appSettings.campusProfiles.append(profile)
        saveSettings()
    }

    func removeCampusProfile(_ profile: CampusAccessProfile) {
        appSettings.campusProfiles.removeAll { $0.id == profile.id }
        saveSettings()
    }

    func markCampusLoginUsed(for url: URL) {
        guard let host = url.host else { return }
        for index in appSettings.campusProfiles.indices where appSettings.campusProfiles[index].allowedDomains.contains(where: { host.hasSuffix($0) }) {
            appSettings.campusProfiles[index].lastLoginDate = Date()
        }
        saveSettings()
    }

    func startCampusAccess(for result: PaperSearchResult) {
        campusAccessURL = result.paperURL ?? result.pdfURL
        campusAccessTitle = result.title
        selectedTab = .access
    }

    func startCampusAccess(url: URL?, title: String = "Campus PDF") {
        campusAccessURL = url
        campusAccessTitle = title
        selectedTab = .access
    }

    func importCampusDownloadedPDF(_ url: URL, title: String) {
        var record = PaperRecord(
            title: title.nilIfBlank ?? url.deletingPathExtension().lastPathComponent,
            authors: [],
            year: nil,
            doi: nil,
            source: nil,
            paperURL: campusAccessURL,
            pdfURL: url,
            localPDF: url,
            origin: .downloaded
        )
        record.extractionStatus = .idle("PDF ready")
        papers.insert(record, at: 0)
        selectedTab = .library
        searchStatus = .success("Downloaded \(url.lastPathComponent) via Campus Access")
        extractFigures(for: record)
    }

    func importPDFs() {
        let urls = PaperIO.choosePDFs()
        let records = urls.compactMap(PaperIO.makeRecord)
        papers.insert(contentsOf: records, at: 0)
        if !records.isEmpty {
            selectedTab = .library
            records.forEach { extractFigures(for: $0) }
        }
    }

    func extractFigures(for paper: PaperRecord) {
        guard let index = papers.firstIndex(where: { $0.id == paper.id }) else { return }
        papers[index].extractionStatus = .running("Running target detection on PDF pages...")
        let extractor = self.extractor
        Task.detached(priority: .userInitiated) {
            do {
                let extracted = try extractor.extract(from: paper)
                await MainActor.run {
                    guard let currentIndex = self.papers.firstIndex(where: { $0.id == paper.id }) else { return }
                    self.figures.removeAll { $0.paperID == paper.id }
                    self.figures.append(contentsOf: extracted)
                    self.papers[currentIndex].extractionStatus = .success("Extracted \(extracted.count) detected images")
                    self.selectedTab = .figures
                }
            } catch {
                await MainActor.run {
                    guard let currentIndex = self.papers.firstIndex(where: { $0.id == paper.id }) else { return }
                    self.papers[currentIndex].extractionStatus = .failure(error.localizedDescription)
                }
            }
        }
    }

    func overrideFigure(_ figure: ExtractedFigure, kind: FigureKind) {
        guard let index = figures.firstIndex(where: { $0.id == figure.id }) else { return }
        figures[index].kind = kind
    }

    func toggleDigitizerInclusion(_ figure: ExtractedFigure) {
        guard let index = figures.firstIndex(where: { $0.id == figure.id }) else { return }
        figures[index].isManuallyIncluded.toggle()
    }

    func loadInDigitizer(_ figure: ExtractedFigure) {
        selectedFigureID = figure.id
        digitizerProject.figureID = figure.id
        digitizerProject.imageURL = figure.imageURL
        digitizerProject.chartType = chartType(for: figure.kind)
        digitizerProject.xCalibration = []
        digitizerProject.yCalibration = []
        digitizerProject.xAxisLabel = nil
        digitizerProject.yAxisLabel = nil
        digitizerProject.roi = nil
        digitizerProject.detectedSeries = []
        digitizerProject.extractedPoints = []
        digitizerProject.extractedSeries = []
        digitizerProject.extractionMode = figure.kind == .lineChart || figure.kind == .dataChart || figure.kind == .scatterPlot ? .markerOnly : digitizerProject.extractionMode
        digitizerProject.step = figure.kind == .table ? .export : .series
        seriesCandidates = []
        selectedTab = .digitizer
        digitizerStatus = figure.kind == .table ? .idle("Table ready for direct Excel extraction") : .idle("Loaded \(figure.figureLabel)")
        if isChartDigitizerMode {
            detectSeriesCandidates(for: figure.imageURL)
            detectAxisLabels(for: figure.imageURL)
        }
    }

    private func chartType(for kind: FigureKind) -> ChartType {
        switch kind {
        case .table:
            return .table
        case .barChart:
            return .bar
        case .scatterPlot:
            return .scatter
        case .lineChart, .dataChart:
            return .xyCurve
        case .microscopyOrImage, .diagram, .equationOrText, .unknown:
            return digitizerProject.chartType
        }
    }

    func addCalibrationPoint(axis: AxisKind, pixel: CGPoint, value: Double) {
        let point = CalibrationPoint(pixel: pixel, value: value)
        switch axis {
        case .x:
            if digitizerProject.xCalibration.count >= 2 {
                digitizerProject.xCalibration.removeFirst()
            }
            digitizerProject.xCalibration.append(point)
        case .y:
            if digitizerProject.yCalibration.count >= 2 {
                digitizerProject.yCalibration.removeFirst()
            }
            digitizerProject.yCalibration.append(point)
        }
        if hasAxisCalibration, isChartDigitizerMode {
            let quality = calibrationQuality
            guard quality.isUsable else {
                digitizerStatus = .failure(quality.message)
                return
            }
            remapDetectedPixelsAfterCalibrationChange()
            digitizerProject.step = .legend
            digitizerStatus = .idle("Axes calibrated. Continue with legend or preview.")
        } else if hasDetectedDigitizerPixels {
            digitizerStatus = .idle("Calibration changed. Detected pixels are preserved; add the remaining axis points to map values.")
        }
    }

    private func remapDetectedPixelsAfterCalibrationChange() {
        ensureDetectedSeriesFromExtractedPoints()
        guard !digitizerProject.detectedSeries.isEmpty else { return }
        guard hasAxisCalibration else {
            digitizerProject.extractedPoints = []
            for index in digitizerProject.extractedSeries.indices {
                digitizerProject.extractedSeries[index].points = []
            }
            return
        }
        let quality = calibrationQuality
        guard quality.isUsable else {
            digitizerStatus = .failure(quality.message)
            return
        }

        do {
            let mapped = try digitizer.mapDetectedSeries(digitizerProject.detectedSeries, project: digitizerProject)
            digitizerProject.extractedSeries = mapped
            digitizerProject.extractedPoints = mapped.flatMap(\.points)
        } catch {
            digitizerProject.extractedPoints = []
            for index in digitizerProject.extractedSeries.indices {
                digitizerProject.extractedSeries[index].points = []
            }
            digitizerStatus = .failure(error.localizedDescription)
        }
    }

    private func ensureDetectedSeriesFromExtractedPoints() {
        guard digitizerProject.detectedSeries.isEmpty else { return }
        if digitizerProject.extractedSeries.contains(where: { !$0.points.isEmpty }) {
            digitizerProject.detectedSeries = digitizerProject.extractedSeries.map { series in
                DetectedSeries(
                    id: series.id,
                    name: series.name,
                    color: series.color,
                    markerKind: series.markerKind,
                    expectedPointCount: series.expectedPointCount,
                    detectionConfidence: series.detectionConfidence,
                    points: series.points.map { DetectedPoint(id: $0.id, pixel: $0.pixel) },
                    isEnabled: series.isEnabled
                )
            }
        } else if !digitizerProject.extractedPoints.isEmpty {
            digitizerProject.detectedSeries = [
                DetectedSeries(
                    name: digitizerProject.legendFallbackName.nilIfBlank ?? "series_1",
                    color: digitizerProject.foregroundColor,
                    points: digitizerProject.extractedPoints.map { DetectedPoint(id: $0.id, pixel: $0.pixel) }
                )
            ]
        }
    }

    private func resetGuidedCalibration() {
        digitizerProject.xCalibration = []
        digitizerProject.yCalibration = []
        digitizerProject.step = .axes
        if hasDetectedDigitizerPixels {
            digitizerStatus = .idle("Recalibrate axes. Existing detected pixels are preserved and will be remapped.")
        } else {
            digitizerStatus = .idle(guidedCalibrationInstruction)
        }
    }

    func addGuidedCalibrationPoint(pixel: CGPoint, valueText: String) -> Bool {
        guard let value = Double(valueText.trimmingCharacters(in: .whitespacesAndNewlines)) else {
            digitizerStatus = .failure("Enter the tick value before clicking the chart.")
            return false
        }
        guard let axis = guidedCalibrationAxis else {
            digitizerProject.step = .legend
            digitizerStatus = .idle("Axes calibrated. Continue with legend or preview.")
            return true
        }

        addCalibrationPoint(axis: axis, pixel: pixel, value: value)
        if hasAxisCalibration {
            let quality = calibrationQuality
            guard quality.isUsable else {
                digitizerStatus = .failure(quality.message)
                return true
            }
            digitizerProject.step = .legend
            digitizerStatus = .idle("Axes calibrated. Continue with legend or preview.")
        } else {
            digitizerStatus = .idle("\(guidedCalibrationStepLabel) saved. \(guidedCalibrationInstruction)")
        }
        return true
    }

    func goToDigitizerStep(_ step: DigitizerStep) {
        if isChartDigitizerMode, step == .axes, hasAxisCalibration {
            resetGuidedCalibration()
            return
        }
        digitizerProject.step = step
        if isChartDigitizerMode, step == .axes {
            digitizerStatus = .idle(guidedCalibrationInstruction)
        }
    }

    func rejectCalibrationClickOutsideAxesStep() {
        digitizerStatus = .failure("Open the Axes step to recalibrate. Existing detected points will be remapped after calibration.")
    }

    func confirmSeriesColor() {
        digitizerProject.step = .axes
        digitizerStatus = .idle(guidedCalibrationInstruction)
    }

    func setSeriesColor(_ color: CodableColor) {
        if color.isLikelyAxisOrTextColor {
            digitizerStatus = .failure("That color looks like an axis or text. Pick a colored line or marker instead.")
        } else {
            digitizerProject.foregroundColor = color
            if let index = digitizerProject.extractedSeries.firstIndex(where: { $0.isEnabled }) {
                digitizerProject.extractedSeries[index].color = color
            }
            digitizerStatus = .idle("Series color selected. Continue to axis calibration.")
        }
    }

    func detectSeriesCandidates(for imageURL: URL) {
        let engine = digitizer
        let projectImageURL = imageURL
        Task.detached(priority: .userInitiated) {
            let candidates = engine.seriesColorCandidates(for: imageURL)
            let legendSeries = engine.legendSeriesCandidates(for: projectImageURL, fallbackColors: candidates)
            await MainActor.run {
                self.seriesCandidates = candidates
                if let first = candidates.first {
                    self.digitizerProject.foregroundColor = first.color
                    let colorSeries = candidates.prefix(5).enumerated().map { index, candidate in
                        DigitizedSeries(
                            name: candidate.label == "Series" ? "series_\(index + 1)" : candidate.label,
                            color: candidate.color,
                            markerKind: .automatic,
                            points: [],
                            isEnabled: true
                        )
                    }
                    self.digitizerProject.extractedSeries = legendSeries.count >= 2 ? legendSeries : colorSeries
                    self.digitizerStatus = .idle("Detected \(candidates.count) possible series colors. Choose one, or click a line in the image.")
                } else {
                    self.digitizerProject.extractedSeries = [
                        DigitizedSeries(name: self.digitizerProject.legendFallbackName, color: self.digitizerProject.foregroundColor)
                    ]
                    self.digitizerStatus = .idle("No colored series found automatically. Click a line or point in the image.")
                }
            }
        }
    }

    func updateSeries(_ series: DigitizedSeries, name: String? = nil, color: CodableColor? = nil, markerKind: MarkerKind? = nil, expectedPointCount: Int? = nil, isEnabled: Bool? = nil) {
        guard let index = digitizerProject.extractedSeries.firstIndex(where: { $0.id == series.id }) else { return }
        if let name {
            digitizerProject.extractedSeries[index].name = name.nilIfBlank ?? series.name
        }
        if let color {
            digitizerProject.extractedSeries[index].color = color
        }
        if let markerKind {
            digitizerProject.extractedSeries[index].markerKind = markerKind
        }
        if expectedPointCount != nil {
            digitizerProject.extractedSeries[index].expectedPointCount = expectedPointCount
        }
        if let isEnabled {
            digitizerProject.extractedSeries[index].isEnabled = isEnabled
        }
        if color != nil || markerKind != nil || expectedPointCount != nil || isEnabled != nil {
            digitizerProject.detectedSeries = []
            digitizerProject.extractedPoints = []
            digitizerProject.extractedSeries.indices.forEach { digitizerProject.extractedSeries[$0].points = [] }
            digitizerStatus = .idle("Series settings changed. Run Preview Extraction again.")
        }
    }

    func updateDigitizedPoint(_ point: DigitizedPoint, xText: String, yText: String) {
        guard let index = digitizerProject.extractedPoints.firstIndex(where: { $0.id == point.id }) else { return }
        let trimmedX = xText.trimmingCharacters(in: .whitespacesAndNewlines)
        let trimmedY = yText.trimmingCharacters(in: .whitespacesAndNewlines)
        if let x = Double(trimmedX), let y = Double(trimmedY) {
            digitizerProject.extractedPoints[index].x = x
            digitizerProject.extractedPoints[index].y = y
            for seriesIndex in digitizerProject.extractedSeries.indices {
                if let pointIndex = digitizerProject.extractedSeries[seriesIndex].points.firstIndex(where: { $0.id == point.id }) {
                    digitizerProject.extractedSeries[seriesIndex].points[pointIndex].x = x
                    digitizerProject.extractedSeries[seriesIndex].points[pointIndex].y = y
                }
            }
            digitizerStatus = .idle("Point edited.")
        }
    }

    func addManualDigitizedPoint(pixel: CGPoint) {
        ensureDetectedSeriesFromExtractedPoints()
        let point = DetectedPoint(pixel: pixel)
        if let index = digitizerProject.detectedSeries.firstIndex(where: { $0.isEnabled }) {
            digitizerProject.detectedSeries[index].points.append(point)
            digitizerProject.detectedSeries[index].points.sort { $0.pixel.x == $1.pixel.x ? $0.pixel.y < $1.pixel.y : $0.pixel.x < $1.pixel.x }
        } else {
            digitizerProject.detectedSeries = [
                DetectedSeries(
                    name: digitizerProject.legendFallbackName.nilIfBlank ?? "series_1",
                    color: digitizerProject.foregroundColor,
                    points: [point]
                )
            ]
        }
        remapDetectedPixelsAfterCalibrationChange()
        digitizerProject.step = .preview
        if hasUsableAxisCalibration {
            digitizerStatus = .success("Added manual point")
        } else {
            digitizerStatus = .success("Added manual pixel point. Complete axis calibration to map its value.")
        }
    }

    func deleteDigitizedPoint(_ point: DigitizedPoint) {
        digitizerProject.extractedPoints.removeAll { $0.id == point.id }
        for index in digitizerProject.detectedSeries.indices {
            digitizerProject.detectedSeries[index].points.removeAll { $0.id == point.id }
        }
        for index in digitizerProject.extractedSeries.indices {
            digitizerProject.extractedSeries[index].points.removeAll { $0.id == point.id }
        }
        digitizerStatus = .idle("Point removed. \(digitizerProject.extractedPoints.count) points remain.")
    }

    func clearDigitizedPoints() {
        digitizerProject.detectedSeries = []
        digitizerProject.extractedPoints = []
        for index in digitizerProject.extractedSeries.indices {
            digitizerProject.extractedSeries[index].points = []
        }
        digitizerStatus = .idle("Preview cleared. Run extraction again after adjusting the series color or threshold.")
    }

    func continueWithLegendFallback() {
        digitizerProject.step = .preview
        digitizerStatus = .idle("Legend fallback active. Preview will extract a single series.")
    }

    func extractDigitizedPoints() {
        digitizerStatus = .running("Extracting colored data marks...")
        let engine = digitizer
        let project = digitizerProject
        Task.detached(priority: .userInitiated) {
            do {
                let detected = try engine.detectSeriesPixels(project: project)
                await MainActor.run {
                    self.digitizerProject.detectedSeries = detected
                    self.remapDetectedPixelsAfterCalibrationChange()
                    if self.isChartDigitizerMode {
                        self.digitizerProject.step = .preview
                    }
                    let pointCount = detected.flatMap(\.points).count
                    self.digitizerStatus = self.hasUsableAxisCalibration
                        ? .success("Extracted \(pointCount) points")
                        : .success("Detected \(pointCount) pixel points. Complete axis calibration to map values.")
                }
            } catch {
                await MainActor.run {
                    self.digitizerStatus = .failure(error.localizedDescription)
                }
            }
        }
    }

    func exportCSV() {
        guard !digitizerProject.extractedPoints.isEmpty else { return }
        guard let folder = PaperIO.chooseOutputFolder() else { return }
        let xLabel = digitizerProject.xAxisLabel?.nilIfBlank ?? "x"
        let yLabel = digitizerProject.yAxisLabel?.nilIfBlank ?? "y"
        let csv = digitizerProject.extractedSeries.isEmpty
            ? digitizer.csv(for: digitizerProject.extractedPoints, xLabel: xLabel, yLabel: yLabel)
            : digitizer.csv(for: digitizerProject.extractedSeries, xLabel: xLabel, yLabel: yLabel)
        let url = PaperIO.uniqueURL(in: folder, name: "graphite-scholar-data.csv")
        do {
            try csv.write(to: url, atomically: true, encoding: String.Encoding.utf8)
            digitizerStatus = .success("Exported \(url.lastPathComponent)")
            PaperIO.reveal(url)
        } catch {
            digitizerStatus = .failure(error.localizedDescription)
        }
    }

    func exportExcelData() {
        guard digitizerProject.imageURL != nil else {
            digitizerStatus = .failure("Load a figure before exporting Excel data.")
            return
        }
        guard let folder = PaperIO.chooseOutputFolder() else { return }
        let project = digitizerProject
        let figureKind = selectedFigure?.kind
        let extractor = dataExtractor
        let basename = Self.excelBaseName(for: project.chartType, kind: figureKind)
        digitizerStatus = .running("Extracting typed data to Excel...")

        Task.detached(priority: .userInitiated) {
            do {
                let workbook = try extractor.extractWorkbook(project: project, figureKind: figureKind)
                let url = PaperIO.uniqueURL(in: folder, name: "\(basename).xls")
                try ExcelWorkbookWriter.write(workbook, to: url)
                await MainActor.run {
                    self.digitizerStatus = .success("Exported \(url.lastPathComponent)")
                    PaperIO.reveal(url)
                }
            } catch {
                await MainActor.run {
                    self.digitizerStatus = .failure(error.localizedDescription)
                }
            }
        }
    }

    func exportTableToExcel() {
        guard digitizerProject.imageURL != nil else {
            digitizerStatus = .failure("Load a table image before exporting Excel.")
            return
        }
        let project = digitizerProject
        let extractor = dataExtractor
        let folder = FileManager.default.urls(for: .downloadsDirectory, in: .userDomainMask).first ?? FileManager.default.temporaryDirectory
        digitizerStatus = .running("Recognizing table and writing Excel...")

        Task.detached(priority: .userInitiated) {
            do {
                let workbook = try extractor.extractWorkbook(project: project, figureKind: .table)
                let url = PaperIO.uniqueURL(in: folder, name: "graphite-scholar-table.xls")
                try ExcelWorkbookWriter.write(workbook, to: url)
                await MainActor.run {
                    self.digitizerStatus = .success("Exported \(url.lastPathComponent)")
                    PaperIO.reveal(url)
                }
            } catch {
                await MainActor.run {
                    self.digitizerStatus = .failure(error.localizedDescription)
                }
            }
        }
    }

    private static func excelBaseName(for chartType: ChartType, kind: FigureKind?) -> String {
        if kind == .table || chartType == .table { return "graphite-scholar-table" }
        if kind == .barChart || chartType == .bar { return "graphite-scholar-bar-data" }
        if kind == .scatterPlot || chartType == .scatter { return "graphite-scholar-scatter-data" }
        return "graphite-scholar-line-data"
    }

    func saveProject() {
        guard let folder = PaperIO.chooseOutputFolder() else { return }
        let url = PaperIO.uniqueURL(in: folder, name: "graphite-scholar-project.json")
        do {
            let data = try JSONEncoder.pretty.encode(digitizerProject)
            try data.write(to: url)
            digitizerStatus = .success("Saved project")
        } catch {
            digitizerStatus = .failure(error.localizedDescription)
        }
    }

    private var effectiveSerpAPIKey: String? {
        appSettings.serpAPIKey.nilIfBlank ?? ProcessInfo.processInfo.environment["SERPAPI_API_KEY"]?.nilIfBlank
    }

    private func detectAxisLabels(for imageURL: URL) {
        let engine = digitizer
        Task.detached(priority: .utility) {
            let labels = engine.axisLabels(for: imageURL)
            await MainActor.run {
                if self.digitizerProject.imageURL == imageURL {
                    if self.digitizerProject.xAxisLabel?.nilIfBlank == nil {
                        self.digitizerProject.xAxisLabel = labels.x
                    }
                    if self.digitizerProject.yAxisLabel?.nilIfBlank == nil {
                        self.digitizerProject.yAxisLabel = labels.y
                    }
                }
            }
        }
    }

    private static var settingsURL: URL {
        let base = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first ?? FileManager.default.temporaryDirectory
        return base.appendingPathComponent("GraphiteScholar/settings.json")
    }

    private static func loadSettings() -> AppSettings {
        do {
            let data = try Data(contentsOf: settingsURL)
            return try JSONDecoder().decode(AppSettings.self, from: data)
        } catch {
            return AppSettings()
        }
    }

    private func saveSettings() {
        do {
            let url = Self.settingsURL
            try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
            let data = try JSONEncoder.pretty.encode(appSettings)
            try data.write(to: url)
        } catch {
            searchStatus = .failure("Failed to save settings: \(error.localizedDescription)")
        }
    }
}

enum AxisKind: Hashable {
    case x
    case y
}

extension JSONEncoder {
    static var pretty: JSONEncoder {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        return encoder
    }
}
