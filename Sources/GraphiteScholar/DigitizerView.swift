import AppKit
import SwiftUI

struct DigitizerView: View {
    @EnvironmentObject private var store: ScholarStore
    @State private var activeAxis: AxisKind = .x
    @State private var calibrationValue = ""
    @State private var roiStart: CGPoint?

    var body: some View {
        VStack(alignment: .leading, spacing: 18) {
            HStack {
                VStack(alignment: .leading, spacing: 6) {
                    Text("Digitizer")
                        .font(.system(size: 34, weight: .bold, design: .rounded))
                    Text(headerSubtitle)
                        .foregroundStyle(.secondary)
                }
                Spacer()
                StatusBadge(status: store.digitizerStatus)
            }

            HStack(alignment: .top, spacing: 16) {
                DigitizerCanvas(activeAxis: $activeAxis, calibrationValue: $calibrationValue, roiStart: $roiStart)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                inspector
                    .frame(width: 330)
            }
            .frame(maxHeight: .infinity)
        }
    }

    private var inspector: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 14) {
                queuePanel
                if store.digitizerProject.chartType == .table {
                    tableExtractionPanel
                } else if store.isChartDigitizerMode {
                    guidedChartPanel
                } else {
                    calibrationPanel
                    extractionPanel
                    dataPanel
                }
            }
        }
        .frame(maxHeight: .infinity)
    }

    private var queuePanel: some View {
            Panel(title: "Queue", icon: "tray.full") {
                if store.digitizerFigures.isEmpty {
                    Text("No data-chart figures yet.")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                } else {
                    ForEach(store.digitizerFigures.prefix(5)) { figure in
                        Button {
                            store.loadInDigitizer(figure)
                        } label: {
                            HStack {
                                VStack(alignment: .leading, spacing: 3) {
                                    Text(figure.figureLabel)
                                        .font(.callout.weight(.semibold))
                                    Text(figure.kind.label)
                                        .font(.caption)
                                        .foregroundStyle(.secondary)
                                }
                                Spacer()
                                Image(systemName: "chevron.right")
                                    .foregroundStyle(.secondary)
                            }
                        }
                        .buttonStyle(.plain)
                    }
                }
            }
    }

    private var guidedChartPanel: some View {
        VStack(alignment: .leading, spacing: 14) {
            stepStrip
            currentGuidedStep
        }
    }

    private var stepStrip: some View {
        Panel(title: "Workflow", icon: "list.number") {
            ForEach(DigitizerStep.allCases.filter { $0 != .export || !store.digitizerProject.extractedPoints.isEmpty }) { step in
                Button {
                    store.goToDigitizerStep(step)
                } label: {
                    HStack {
                        Image(systemName: stepIcon(step))
                            .foregroundStyle(store.digitizerProject.step == step ? GraphiteTheme.cyan : .secondary)
                            .frame(width: 22)
                        Text(step.rawValue)
                            .font(.callout.weight(store.digitizerProject.step == step ? .semibold : .regular))
                        Spacer()
                        if isStepComplete(step) {
                            Image(systemName: "checkmark.circle.fill")
                                .foregroundStyle(.green)
                        }
                    }
                    .padding(.vertical, 4)
                }
                .buttonStyle(.plain)
                .disabled(!canOpenStep(step))
            }
        }
    }

    @ViewBuilder
    private var currentGuidedStep: some View {
        switch store.digitizerProject.step {
        case .series:
            seriesStepPanel
        case .axes:
            axesStepPanel
        case .legend:
            legendStepPanel
        case .preview:
            previewStepPanel
        case .export:
            exportStepPanel
        }
    }

    private var seriesStepPanel: some View {
        Panel(title: "1. Series", icon: "eyedropper") {
            Text("Choose the actual line or point series for this figure. Graphite Scholar scans the image for candidate colors, and you can also click directly on any curve or marker.")
                .font(.callout)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
            ColorPicker("Series color", selection: colorBinding, supportsOpacity: false)
            if !store.seriesCandidates.isEmpty {
                VStack(alignment: .leading, spacing: 8) {
                    Text("Detected colors")
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(.secondary)
                    LazyVGrid(columns: [GridItem(.adaptive(minimum: 94), spacing: 8)], spacing: 8) {
                        ForEach(store.seriesCandidates) { candidate in
                            Button {
                                store.setSeriesColor(candidate.color)
                            } label: {
                                HStack(spacing: 6) {
                                    Circle()
                                        .fill(candidate.color.swiftUIColor)
                                        .frame(width: 13, height: 13)
                                    Text(candidate.label)
                                        .lineLimit(1)
                                }
                                .frame(maxWidth: .infinity)
                            }
                            .buttonStyle(.bordered)
                        }
                    }
                }
            }
            Picker("Extraction", selection: $store.digitizerProject.extractionMode) {
                ForEach(ChartExtractionMode.allCases) { mode in
                    Text(mode.rawValue).tag(mode)
                }
            }
            Text(store.digitizerProject.extractionMode == .markerOnly ? "Only marker centers will be extracted; connecting lines are ignored." : "Curve sampling follows colored line pixels.")
                .font(.caption)
                .foregroundStyle(.secondary)
            Slider(value: $store.digitizerProject.colorDistance, in: 10...180) {
                Text("Color distance")
            }
            Text("Distance: \(Int(store.digitizerProject.colorDistance))")
                .font(.caption)
                .foregroundStyle(.secondary)
            Button {
                store.confirmSeriesColor()
            } label: {
                Label("Next: Calibrate Axes", systemImage: "arrow.right")
                    .frame(maxWidth: .infinity)
            }
            .buttonStyle(.borderedProminent)
            .tint(GraphiteTheme.cyan)
        }
    }

    private var axesStepPanel: some View {
        Panel(title: "2. Axes", icon: "scope") {
            Text(store.guidedCalibrationInstruction)
                .font(.callout)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
            HStack {
                Text(store.guidedCalibrationStepLabel)
                    .font(.headline)
                    .foregroundStyle(GraphiteTheme.cyan)
                    .frame(width: 42, alignment: .leading)
                TextField("Tick value", text: $calibrationValue)
                    .textFieldStyle(.roundedBorder)
            }
            Picker("X scale", selection: $store.digitizerProject.xScale) {
                ForEach(AxisScale.allCases) { scale in
                    Text(scale.rawValue).tag(scale)
                }
            }
            Picker("Y scale", selection: $store.digitizerProject.yScale) {
                ForEach(AxisScale.allCases) { scale in
                    Text(scale.rawValue).tag(scale)
                }
            }
            Text("X points: \(store.digitizerProject.xCalibration.count)/2 · Y points: \(store.digitizerProject.yCalibration.count)/2")
                .font(.caption)
                .foregroundStyle(store.hasAxisCalibration ? .green : .secondary)
            TextField("X axis label", text: Binding(
                get: { store.digitizerProject.xAxisLabel ?? "" },
                set: { store.digitizerProject.xAxisLabel = $0.nilIfBlank }
            ))
            .textFieldStyle(.roundedBorder)
            TextField("Y axis label", text: Binding(
                get: { store.digitizerProject.yAxisLabel ?? "" },
                set: { store.digitizerProject.yAxisLabel = $0.nilIfBlank }
            ))
            .textFieldStyle(.roundedBorder)
            if store.hasAxisCalibration {
                Text(store.calibrationQuality.message)
                    .font(.caption)
                    .foregroundStyle(store.calibrationQuality.isUsable ? .green : .red)
                Button {
                    store.goToDigitizerStep(.legend)
                } label: {
                    Label("Next: Legend", systemImage: "arrow.right")
                        .frame(maxWidth: .infinity)
                }
                .buttonStyle(.borderedProminent)
                .tint(GraphiteTheme.cyan)
                .disabled(!store.calibrationQuality.isUsable)
            }
        }
    }

    private var legendStepPanel: some View {
        Panel(title: "3. Legend", icon: "text.viewfinder") {
            Text("Review the detected series. Rename them if legend OCR missed the labels, and disable colors that are not data series.")
                .font(.callout)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
            if store.digitizerProject.extractedSeries.isEmpty {
                TextField("Series name", text: $store.digitizerProject.legendFallbackName)
                    .textFieldStyle(.roundedBorder)
                HStack {
                    Circle()
                        .fill(store.digitizerProject.foregroundColor.swiftUIColor)
                        .frame(width: 14, height: 14)
                    Text("Selected series color")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
            } else {
                VStack(spacing: 8) {
                    ForEach(store.digitizerProject.extractedSeries) { series in
                        SeriesEditorRow(series: series)
                    }
                }
            }
            Button {
                store.continueWithLegendFallback()
            } label: {
                Label("Preview This Series", systemImage: "arrow.right")
                    .frame(maxWidth: .infinity)
            }
            .buttonStyle(.borderedProminent)
            .tint(GraphiteTheme.graphite2)
        }
    }

    private var previewStepPanel: some View {
        Panel(title: "4. Preview", icon: "wand.and.stars") {
            Text(store.hasUsableAxisCalibration ? "Run extraction to preview detected points on the image." : "Preview can keep pixel points on the image; complete axis calibration to map values.")
                .font(.callout)
                .foregroundStyle(.secondary)
            Text("Option-click the chart to add a missed point to the active series.")
                .font(.caption)
                .foregroundStyle(.secondary)
            Button {
                store.extractDigitizedPoints()
            } label: {
                Label("Preview Extraction", systemImage: "sparkles")
                    .frame(maxWidth: .infinity)
            }
            .buttonStyle(.borderedProminent)
            .tint(GraphiteTheme.cyan)

            if store.hasDetectedDigitizerPixels {
                editablePreviewPanel
                if store.hasUsableAxisCalibration {
                    Button {
                        store.goToDigitizerStep(.export)
                    } label: {
                        Label("Continue to Export", systemImage: "arrow.right")
                            .frame(maxWidth: .infinity)
                    }
                    .buttonStyle(.borderedProminent)
                    .tint(GraphiteTheme.graphite2)
                }
            }
        }
    }

    private var exportStepPanel: some View {
        Panel(title: "5. Export", icon: "square.and.arrow.down") {
            Text("\(store.digitizerProject.extractedPoints.count) points ready")
                .font(.headline)
            HStack {
                TextField("X column", text: Binding(
                    get: { store.digitizerProject.xAxisLabel ?? "x" },
                    set: { store.digitizerProject.xAxisLabel = $0.nilIfBlank }
                ))
                TextField("Y column", text: Binding(
                    get: { store.digitizerProject.yAxisLabel ?? "y" },
                    set: { store.digitizerProject.yAxisLabel = $0.nilIfBlank }
                ))
            }
            .textFieldStyle(.roundedBorder)
            if !store.digitizerProject.extractedSeries.isEmpty {
                ForEach(store.digitizerProject.extractedSeries.filter(\.isEnabled)) { series in
                    HStack {
                        Circle()
                            .fill(series.color.swiftUIColor)
                            .frame(width: 10, height: 10)
                        Text(series.name)
                        Spacer()
                        Text("\(series.points.count)")
                            .foregroundStyle(.secondary)
                    }
                    .font(.caption)
                }
            }
            if !store.digitizerProject.extractedPoints.isEmpty {
                Button {
                    store.goToDigitizerStep(.preview)
                } label: {
                    Label("Edit Preview Points", systemImage: "pencil")
                        .frame(maxWidth: .infinity)
                }
                .buttonStyle(.bordered)
            }
            HStack {
                Button {
                    store.exportExcelData()
                } label: {
                    Label("Excel", systemImage: "tablecells.badge.ellipsis")
                }
                .buttonStyle(.borderedProminent)
                .tint(GraphiteTheme.cyan)
                .disabled(store.digitizerProject.extractedPoints.isEmpty || !store.hasUsableAxisCalibration)

                Button {
                    store.exportCSV()
                } label: {
                    Label("CSV", systemImage: "square.and.arrow.down")
                }
                .disabled(store.digitizerProject.extractedPoints.isEmpty || !store.hasUsableAxisCalibration)
            }
        }
    }

    private var editablePreviewPanel: some View {
        VStack(alignment: .leading, spacing: 10) {
            let previewCount = store.hasUsableAxisCalibration
                ? store.digitizerProject.extractedPoints.count
                : store.digitizerProject.detectedSeries.flatMap(\.points).count
            HStack {
                Text("\(previewCount) points detected")
                    .font(.headline)
                Spacer()
                Button {
                    store.clearDigitizedPoints()
                } label: {
                    Label("Clear", systemImage: "trash")
                }
            }
            if store.hasUsableAxisCalibration {
                Text("Edit wrong values or delete noisy points before exporting.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                ScrollView {
                    LazyVStack(alignment: .leading, spacing: 8) {
                        if store.digitizerProject.extractedSeries.isEmpty {
                            ForEach(store.digitizerProject.extractedPoints.prefix(80)) { point in
                                EditablePointRow(point: point)
                            }
                        } else {
                            ForEach(store.digitizerProject.extractedSeries.filter(\.isEnabled)) { series in
                                VStack(alignment: .leading, spacing: 5) {
                                    HStack {
                                        Circle()
                                            .fill(series.color.swiftUIColor)
                                            .frame(width: 10, height: 10)
                                        Text("\(series.name) · \(series.points.count) points")
                                            .font(.caption.weight(.semibold))
                                    }
                                    ForEach(series.points.prefix(30)) { point in
                                        EditablePointRow(point: point)
                                    }
                                }
                            }
                        }
                    }
                }
                .frame(height: 220)
            } else {
                let detectedCount = store.digitizerProject.detectedSeries.flatMap(\.points).count
                VStack(alignment: .leading, spacing: 8) {
                    Label("Waiting for axis calibration", systemImage: "scope")
                        .font(.callout.weight(.semibold))
                    Text("Detected pixel points are preserved on the chart. Add two X calibration points and two Y calibration points to map and edit numeric values.")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                    Text("\(detectedCount) pixel points detected")
                        .font(.caption.weight(.semibold))
                    if !store.digitizerProject.detectedSeries.isEmpty {
                        ForEach(store.digitizerProject.detectedSeries.filter(\.isEnabled)) { series in
                            HStack {
                                Circle()
                                    .fill(series.color.swiftUIColor)
                                    .frame(width: 10, height: 10)
                                Text("\(series.name) · \(series.points.count) pixel points")
                                    .font(.caption.weight(.semibold))
                            }
                        }
                    }
                }
                .padding(10)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(.black.opacity(0.035), in: RoundedRectangle(cornerRadius: 8))
            }
        }
    }

    private var calibrationPanel: some View {
            Panel(title: "Calibration", icon: "scope") {
                Picker("Chart", selection: $store.digitizerProject.chartType) {
                    ForEach(ChartType.allCases) { type in
                        Text(type.rawValue).tag(type)
                    }
                }
                Picker("Active axis", selection: $activeAxis) {
                    Text("X axis").tag(AxisKind.x)
                    Text("Y axis").tag(AxisKind.y)
                }
                TextField("Value for next point", text: $calibrationValue)
                    .textFieldStyle(.roundedBorder)
                Picker("X scale", selection: $store.digitizerProject.xScale) {
                    ForEach(AxisScale.allCases) { scale in
                        Text(scale.rawValue).tag(scale)
                    }
                }
                Picker("Y scale", selection: $store.digitizerProject.yScale) {
                    ForEach(AxisScale.allCases) { scale in
                        Text(scale.rawValue).tag(scale)
                    }
                }
                Text("X points: \(store.digitizerProject.xCalibration.count)/2 · Y points: \(store.digitizerProject.yCalibration.count)/2")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
    }

    private var extractionPanel: some View {
            Panel(title: "Extraction", icon: "eyedropper") {
                ColorPicker("Foreground", selection: colorBinding, supportsOpacity: false)
                Slider(value: $store.digitizerProject.colorDistance, in: 10...180) {
                    Text("Color distance")
                }
                Text("Distance: \(Int(store.digitizerProject.colorDistance))")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                HStack {
                    Button {
                        store.extractDigitizedPoints()
                    } label: {
                        Label("Extract", systemImage: "wand.and.stars")
                    }
                    .buttonStyle(.borderedProminent)
                    .tint(GraphiteTheme.graphite2)
                    Button {
                        store.digitizerProject.extractedPoints = []
                    } label: {
                        Image(systemName: "trash")
                    }
                }
                Button {
                    store.exportExcelData()
                } label: {
                    Label("Export Excel", systemImage: "tablecells.badge.ellipsis")
                }
                .buttonStyle(.borderedProminent)
                .tint(GraphiteTheme.cyan)
            }
    }

    private var tableExtractionPanel: some View {
        VStack(alignment: .leading, spacing: 14) {
            Panel(title: "Table OCR", icon: "tablecells") {
                Text("The whole detected table image will be cropped to the table region, OCR-recognized, rebuilt into rows and columns, and saved as an Excel file.")
                    .font(.callout)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)

                Button {
                    store.exportTableToExcel()
                } label: {
                    Label("Extract Table to Excel", systemImage: "square.and.arrow.down")
                        .frame(maxWidth: .infinity)
                }
                .buttonStyle(.borderedProminent)
                .tint(GraphiteTheme.cyan)
                .controlSize(.large)
            }
        }
    }

    private var dataPanel: some View {
            Panel(title: "Data", icon: "tablecells") {
                HStack {
                    Text("\(store.digitizerProject.extractedPoints.count) points")
                        .font(.headline)
                    Spacer()
                    Button {
                        store.exportCSV()
                    } label: {
                        Label("CSV", systemImage: "square.and.arrow.down")
                    }
                    .disabled(store.digitizerProject.extractedPoints.isEmpty || !store.hasUsableAxisCalibration)
                    Button {
                        store.saveProject()
                    } label: {
                        Image(systemName: "externaldrive")
                    }
                }

                ScrollView {
                    LazyVStack(alignment: .leading, spacing: 4) {
                        ForEach(store.digitizerProject.extractedPoints.prefix(80)) { point in
                            Text(String(format: "%.4f, %.4f", point.x, point.y))
                                .font(.system(.caption, design: .monospaced))
                        }
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                }
                .frame(height: 220)
            }
    }

    private var colorBinding: Binding<Color> {
        Binding(
            get: { store.digitizerProject.foregroundColor.swiftUIColor },
            set: { newColor in
                let ns = NSColor(newColor).usingColorSpace(.deviceRGB) ?? .cyan
                let color = CodableColor(
                    red: Double(ns.redComponent),
                    green: Double(ns.greenComponent),
                    blue: Double(ns.blueComponent),
                    alpha: Double(ns.alphaComponent)
                )
                if store.isChartDigitizerMode, store.digitizerProject.step == .series {
                    store.setSeriesColor(color)
                } else {
                    store.digitizerProject.foregroundColor = color
                }
            }
        )
    }

    private var headerSubtitle: String {
        if store.digitizerProject.chartType == .table {
            return "Extract the detected table directly to Excel."
        }
        if store.isChartDigitizerMode {
            switch store.digitizerProject.step {
            case .series: return "Click a line/point color to choose which series to extract."
            case .axes: return "Map image pixels to real chart values using axis ticks."
            case .legend: return "Name the selected series before preview."
            case .preview: return "Preview and edit extracted points before export."
            case .export: return "Export the extracted data."
            }
        }
        return "Calibrate axes, mark an ROI, sample chart colors, and export data."
    }

    private func stepIcon(_ step: DigitizerStep) -> String {
        switch step {
        case .series: return "eyedropper"
        case .axes: return "scope"
        case .legend: return "text.viewfinder"
        case .preview: return "sparkles"
        case .export: return "square.and.arrow.down"
        }
    }

    private func isStepComplete(_ step: DigitizerStep) -> Bool {
        switch step {
        case .series: return store.digitizerProject.step != .series
        case .axes: return store.hasAxisCalibration
        case .legend: return store.digitizerProject.step == .preview || store.digitizerProject.step == .export
        case .preview: return store.hasDetectedDigitizerPixels
        case .export: return false
        }
    }

    private func canOpenStep(_ step: DigitizerStep) -> Bool {
        switch step {
        case .series, .axes:
            return true
        case .legend:
            return store.hasAxisCalibration
        case .preview:
            return true
        case .export:
            return !store.digitizerProject.extractedPoints.isEmpty && store.hasUsableAxisCalibration
        }
    }
}

private struct DigitizerCanvas: View {
    @EnvironmentObject private var store: ScholarStore
    @Binding var activeAxis: AxisKind
    @Binding var calibrationValue: String
    @Binding var roiStart: CGPoint?

    var body: some View {
        GeometryReader { geometry in
            ZStack {
                RoundedRectangle(cornerRadius: 8)
                    .fill(.white.opacity(0.7))

                if let url = store.digitizerProject.imageURL,
                   let image = NSImage(contentsOf: url) {
                    let bitmapSize = image.bitmapPixelSize
                    let transform = ImageTransform(imageSize: bitmapSize, container: geometry.size)
                    Image(nsImage: image)
                        .resizable()
                        .aspectRatio(bitmapSize, contentMode: .fit)
                        .frame(width: geometry.size.width, height: geometry.size.height)
                    overlay(transform: transform)
                    Color.clear
                        .contentShape(Rectangle())
                        .gesture(clickGesture(image: image, transform: transform))
                } else {
                    EmptyStateView(
                        title: "Load a data chart",
                        systemImage: "chart.xyaxis.line",
                        message: "Open a classified data chart from Figures or the digitizer queue."
                    )
                }
            }
        }
        .frame(minWidth: 430, maxWidth: .infinity, maxHeight: .infinity)
        .frame(minHeight: 560)
        .background(.white.opacity(0.55), in: RoundedRectangle(cornerRadius: 8))
        .overlay(
            RoundedRectangle(cornerRadius: 8)
                .strokeBorder(.black.opacity(0.08))
        )
    }

    private func overlay(transform: ImageTransform) -> some View {
        let enabledSeries = store.digitizerProject.extractedSeries.filter(\.isEnabled)
        let seriesPoints = enabledSeries.flatMap(\.points)
        let detectedSeries = store.digitizerProject.detectedSeries.filter(\.isEnabled)
        return ZStack(alignment: .topLeading) {
            if let roi = store.digitizerProject.roi {
                Rectangle()
                    .stroke(GraphiteTheme.lime, style: StrokeStyle(lineWidth: 2, dash: [6, 4]))
                    .frame(width: roi.width * transform.scale, height: roi.height * transform.scale)
                    .offset(x: transform.xOffset + roi.minX * transform.scale, y: transform.yOffset + roi.minY * transform.scale)
            }

            ForEach(Array(store.digitizerProject.xCalibration.enumerated()), id: \.element.id) { index, point in
                marker(point.pixel, color: GraphiteTheme.cyan, label: "X\(index + 1)=\(point.value.compactLabel)", transform: transform)
            }
            ForEach(Array(store.digitizerProject.yCalibration.enumerated()), id: \.element.id) { index, point in
                marker(point.pixel, color: GraphiteTheme.coral, label: "Y\(index + 1)=\(point.value.compactLabel)", transform: transform)
            }
            if !seriesPoints.isEmpty {
                ForEach(enabledSeries) { series in
                    ForEach(Array(series.points.prefix(500).enumerated()), id: \.element.id) { index, point in
                        extractedMarker(point, color: series.color.swiftUIColor, label: "\(index + 1)", transform: transform)
                    }
                }
            } else if !detectedSeries.isEmpty {
                ForEach(detectedSeries) { series in
                    ForEach(Array(series.points.prefix(500).enumerated()), id: \.element.id) { index, point in
                        detectedMarker(point, color: series.color.swiftUIColor, label: "\(index + 1)", transform: transform)
                    }
                }
            } else {
                ForEach(Array(store.digitizerProject.extractedPoints.prefix(500).enumerated()), id: \.element.id) { index, point in
                    extractedMarker(point, color: GraphiteTheme.lime, label: "\(index + 1)", transform: transform)
                }
            }
        }
        .frame(width: transform.container.width, height: transform.container.height, alignment: .topLeading)
    }

    private func detectedMarker(_ point: DetectedPoint, color: Color, label: String, transform: ImageTransform) -> some View {
        extractedMarker(DigitizedPoint(id: point.id, pixel: point.pixel, x: 0, y: 0), color: color, label: label, transform: transform)
    }

    private func extractedMarker(_ point: DigitizedPoint, color: Color, label: String, transform: ImageTransform) -> some View {
        ZStack {
            Circle()
                .fill(.white.opacity(0.96))
                .frame(width: 22, height: 22)
            Circle()
                .stroke(.black.opacity(0.82), lineWidth: 1.4)
                .frame(width: 22, height: 22)
            Circle()
                .stroke(color, lineWidth: 3.2)
                .frame(width: 15, height: 15)
            Text(label)
                .font(.system(size: 8, weight: .bold, design: .rounded))
                .foregroundStyle(.black.opacity(0.72))
                .minimumScaleFactor(0.6)
        }
        .shadow(color: .white.opacity(0.9), radius: 2)
        .offset(x: transform.xOffset + point.pixel.x * transform.scale - 11, y: transform.yOffset + point.pixel.y * transform.scale - 11)
    }

    private func marker(_ pixel: CGPoint, color: Color, label: String, transform: ImageTransform) -> some View {
        HStack(spacing: 3) {
            Circle()
                .stroke(color, lineWidth: 2)
                .frame(width: 18, height: 18)
            Text(label)
                .font(.caption2.weight(.bold))
                .foregroundStyle(color)
                .lineLimit(1)
                .minimumScaleFactor(0.65)
        }
        .padding(.horizontal, 5)
        .padding(.vertical, 3)
        .background(.white.opacity(0.92), in: Capsule())
        .overlay(Capsule().strokeBorder(color.opacity(0.62), lineWidth: 1))
        .shadow(color: .black.opacity(0.12), radius: 2, y: 1)
        .offset(x: transform.xOffset + pixel.x * transform.scale - 9, y: transform.yOffset + pixel.y * transform.scale - 12)
    }

    private func clickGesture(image: NSImage, transform: ImageTransform) -> some Gesture {
        DragGesture(minimumDistance: 0)
            .onEnded { value in
                let pixel = transform.pixel(from: value.location)
                guard transform.contains(pixel: pixel) else { return }

                if NSEvent.modifierFlags.contains(.shift) {
                    if let start = roiStart {
                        store.digitizerProject.roi = CGRect(
                            x: min(start.x, pixel.x),
                            y: min(start.y, pixel.y),
                            width: abs(start.x - pixel.x),
                            height: abs(start.y - pixel.y)
                        )
                        roiStart = nil
                    } else {
                        roiStart = pixel
                    }
                    return
                }

                if NSEvent.modifierFlags.contains(.option), store.isChartDigitizerMode {
                    store.addManualDigitizedPoint(pixel: pixel)
                    return
                }

                if store.isChartDigitizerMode, store.digitizerProject.step == .series,
                   let color = sampleColor(from: image, at: pixel) {
                    store.setSeriesColor(color)
                    return
                }

                if store.isChartDigitizerMode, store.digitizerProject.step == .axes {
                    if store.addGuidedCalibrationPoint(pixel: pixel, valueText: calibrationValue) {
                        calibrationValue = ""
                    }
                    return
                }

                if store.isChartDigitizerMode {
                    store.rejectCalibrationClickOutsideAxesStep()
                    return
                }

                guard let value = Double(calibrationValue) else { return }
                store.addCalibrationPoint(axis: activeAxis, pixel: pixel, value: value)
            }
    }

    private func sampleColor(from image: NSImage, at point: CGPoint) -> CodableColor? {
        guard let tiff = image.tiffRepresentation,
              let bitmap = NSBitmapImageRep(data: tiff) else { return nil }
        let x = min(max(0, Int(point.x)), bitmap.pixelsWide - 1)
        let y = min(max(0, Int(point.y)), bitmap.pixelsHigh - 1)
        var samples: [CodableColor] = []
        for yy in max(0, y - 3)...min(bitmap.pixelsHigh - 1, y + 3) {
            for xx in max(0, x - 3)...min(bitmap.pixelsWide - 1, x + 3) {
                guard let color = bitmap.colorAt(x: xx, y: yy)?.usingColorSpace(.deviceRGB) else { continue }
                let sampled = CodableColor(
                    red: Double(color.redComponent),
                    green: Double(color.greenComponent),
                    blue: Double(color.blueComponent),
                    alpha: 1
                )
                if !sampled.isLikelyAxisOrTextColor {
                    samples.append(sampled)
                }
            }
        }
        if !samples.isEmpty {
            let r = samples.map(\.red).reduce(0, +) / Double(samples.count)
            let g = samples.map(\.green).reduce(0, +) / Double(samples.count)
            let b = samples.map(\.blue).reduce(0, +) / Double(samples.count)
            return CodableColor(red: r, green: g, blue: b, alpha: 1)
        }
        guard let color = bitmap.colorAt(x: x, y: y)?.usingColorSpace(.deviceRGB) else { return nil }
        return CodableColor(
            red: Double(color.redComponent),
            green: Double(color.greenComponent),
            blue: Double(color.blueComponent),
            alpha: 1
        )
    }
}

private struct SeriesEditorRow: View {
    @EnvironmentObject private var store: ScholarStore
    var series: DigitizedSeries
    @State private var name = ""
    @State private var color = Color.cyan
    @State private var markerKind: MarkerKind = .automatic
    @State private var expectedCount = ""
    @State private var isEnabled = true

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack {
                Toggle("", isOn: Binding(
                    get: { isEnabled },
                    set: { newValue in
                        isEnabled = newValue
                        store.updateSeries(series, isEnabled: newValue)
                    }
                ))
                .toggleStyle(.checkbox)
                ColorPicker("", selection: Binding(
                    get: { color },
                    set: { newValue in
                        color = newValue
                        let ns = NSColor(newValue).usingColorSpace(.deviceRGB) ?? .cyan
                        store.updateSeries(series, color: CodableColor(
                            red: Double(ns.redComponent),
                            green: Double(ns.greenComponent),
                            blue: Double(ns.blueComponent),
                            alpha: 1
                        ))
                    }
                ), supportsOpacity: false)
                .labelsHidden()
                TextField("Series name", text: Binding(
                    get: { name },
                    set: { newValue in
                        name = newValue
                        store.updateSeries(series, name: newValue)
                    }
                ))
                .textFieldStyle(.roundedBorder)
            }
            Picker("Marker", selection: Binding(
                get: { markerKind },
                set: { newValue in
                    markerKind = newValue
                    store.updateSeries(series, markerKind: newValue)
                }
            )) {
                ForEach(MarkerKind.allCases) { kind in
                    Text(kind.rawValue).tag(kind)
                }
            }
            .font(.caption)
            TextField("Expected points (optional)", text: Binding(
                get: { expectedCount },
                set: { newValue in
                    expectedCount = newValue
                    store.updateSeries(series, expectedPointCount: Int(newValue.trimmingCharacters(in: .whitespacesAndNewlines)))
                }
            ))
            .textFieldStyle(.roundedBorder)
            .font(.caption)
        }
        .padding(8)
        .background(.black.opacity(0.035), in: RoundedRectangle(cornerRadius: 8))
        .onAppear {
            name = series.name
            color = series.color.swiftUIColor
            markerKind = series.markerKind
            expectedCount = series.expectedPointCount.map(String.init) ?? ""
            isEnabled = series.isEnabled
        }
    }
}

private struct EditablePointRow: View {
    @EnvironmentObject private var store: ScholarStore
    var point: DigitizedPoint
    @State private var xText: String = ""
    @State private var yText: String = ""

    var body: some View {
        HStack(spacing: 6) {
            TextField("x", text: $xText, onCommit: commit)
                .textFieldStyle(.roundedBorder)
                .font(.system(.caption, design: .monospaced))
            TextField("y", text: $yText, onCommit: commit)
                .textFieldStyle(.roundedBorder)
                .font(.system(.caption, design: .monospaced))
            Button {
                commit()
            } label: {
                Image(systemName: "checkmark")
            }
            .buttonStyle(.borderless)
            .foregroundStyle(GraphiteTheme.cyan)
            Button {
                store.deleteDigitizedPoint(point)
            } label: {
                Image(systemName: "xmark")
            }
            .buttonStyle(.borderless)
            .foregroundStyle(.secondary)
        }
        .onAppear {
            xText = String(format: "%.4f", point.x)
            yText = String(format: "%.4f", point.y)
        }
        .onChange(of: point.x) { newValue in
            xText = String(format: "%.4f", newValue)
        }
        .onChange(of: point.y) { newValue in
            yText = String(format: "%.4f", newValue)
        }
    }

    private func commit() {
        store.updateDigitizedPoint(point, xText: xText, yText: yText)
    }
}

private extension NSImage {
    var bitmapPixelSize: CGSize {
        guard let tiffRepresentation,
              let bitmap = NSBitmapImageRep(data: tiffRepresentation) else {
            return size
        }
        return CGSize(width: bitmap.pixelsWide, height: bitmap.pixelsHigh)
    }
}

struct ImageTransform {
    var imageSize: CGSize
    var container: CGSize

    var scale: CGFloat {
        min(container.width / max(imageSize.width, 1), container.height / max(imageSize.height, 1))
    }

    var displayedSize: CGSize {
        CGSize(width: imageSize.width * scale, height: imageSize.height * scale)
    }

    var displayedRect: CGRect {
        CGRect(origin: CGPoint(x: xOffset, y: yOffset), size: displayedSize)
    }

    var xOffset: CGFloat {
        (container.width - displayedSize.width) / 2
    }

    var yOffset: CGFloat {
        (container.height - displayedSize.height) / 2
    }

    func pixel(from location: CGPoint) -> CGPoint {
        CGPoint(x: (location.x - xOffset) / scale, y: (location.y - yOffset) / scale)
    }

    func location(from pixel: CGPoint) -> CGPoint {
        CGPoint(x: xOffset + pixel.x * scale, y: yOffset + pixel.y * scale)
    }

    func contains(pixel: CGPoint) -> Bool {
        pixel.x >= 0 && pixel.y >= 0 && pixel.x < imageSize.width && pixel.y < imageSize.height
    }
}

private extension Double {
    var compactLabel: String {
        if rounded() == self {
            return Int(self).description
        }
        return String(format: "%.3g", self)
    }
}
