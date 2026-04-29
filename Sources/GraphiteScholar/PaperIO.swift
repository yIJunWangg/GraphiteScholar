import AppKit
import Foundation
import PDFKit
import UniformTypeIdentifiers

enum PaperIO {
    @MainActor
    static func choosePDFs() -> [URL] {
        let panel = NSOpenPanel()
        panel.title = "Import research PDFs"
        panel.allowsMultipleSelection = true
        panel.canChooseDirectories = false
        panel.allowedContentTypes = [.pdf]
        return panel.runModal() == .OK ? panel.urls : []
    }

    @MainActor
    static func chooseOutputFolder() -> URL? {
        let panel = NSOpenPanel()
        panel.title = "Choose export folder"
        panel.allowsMultipleSelection = false
        panel.canChooseFiles = false
        panel.canChooseDirectories = true
        return panel.runModal() == .OK ? panel.url : nil
    }

    @MainActor
    static func reveal(_ url: URL) {
        NSWorkspace.shared.activateFileViewerSelecting([url])
    }

    static func makeRecord(from url: URL) -> PaperRecord? {
        guard url.pathExtension.lowercased() == "pdf" else { return nil }
        let document = PDFDocument(url: url)
        let title = document?.documentAttributes?[PDFDocumentAttribute.titleAttribute] as? String
        return PaperRecord(
            title: title?.nilIfBlank ?? url.deletingPathExtension().lastPathComponent,
            authors: [],
            year: nil,
            doi: nil,
            source: nil,
            paperURL: nil,
            pdfURL: nil,
            localPDF: url,
            origin: .imported
        )
    }

    static func downloadPDF(from url: URL, title: String, cookies: [HTTPCookie] = []) async throws -> URL {
        var request = URLRequest(url: url)
        request.timeoutInterval = 30
        request.setValue("GraphiteScholar/0.1 (macOS research workflow app)", forHTTPHeaderField: "User-Agent")
        request.setValue("application/pdf,*/*;q=0.8", forHTTPHeaderField: "Accept")
        if !cookies.isEmpty {
            let headers = HTTPCookie.requestHeaderFields(with: cookies)
            headers.forEach { request.setValue($0.value, forHTTPHeaderField: $0.key) }
        }
        let (tempURL, response) = try await URLSession.shared.download(for: request)
        guard let http = response as? HTTPURLResponse, 200..<300 ~= http.statusCode else {
            let code = (response as? HTTPURLResponse)?.statusCode ?? -1
            throw PaperIOError.downloadRejected(code)
        }
        guard try isPDFFile(tempURL) else {
            throw PaperIOError.notPDF
        }
        let downloads = FileManager.default.urls(for: .downloadsDirectory, in: .userDomainMask).first
        let folder = downloads ?? FileManager.default.temporaryDirectory
        let cleanTitle = title.replacingOccurrences(of: #"[/\\:?%*|"<>]"#, with: "-", options: .regularExpression)
        let destination = uniqueURL(in: folder, name: "\(cleanTitle.nilIfBlank ?? "GraphiteScholar-Paper").pdf")
        try FileManager.default.moveItem(at: tempURL, to: destination)
        return destination
    }

    static func uniqueURL(in folder: URL, name: String) -> URL {
        let candidate = folder.appendingPathComponent(name)
        guard FileManager.default.fileExists(atPath: candidate.path) else { return candidate }
        let ext = candidate.pathExtension
        let base = candidate.deletingPathExtension().lastPathComponent
        var index = 2
        while true {
            let newName = ext.isEmpty ? "\(base)-\(index)" : "\(base)-\(index).\(ext)"
            let url = folder.appendingPathComponent(newName)
            if !FileManager.default.fileExists(atPath: url.path) {
                return url
            }
            index += 1
        }
    }

    private static func isPDFFile(_ url: URL) throws -> Bool {
        let handle = try FileHandle(forReadingFrom: url)
        defer { try? handle.close() }
        let data = try handle.read(upToCount: 5) ?? Data()
        return String(data: data, encoding: .ascii) == "%PDF-"
    }
}

enum PaperIOError: LocalizedError {
    case downloadRejected(Int)
    case notPDF

    var errorDescription: String? {
        switch self {
        case .downloadRejected(let code):
            return code > 0
                ? "The PDF server rejected the download (HTTP \(code)). Try another open-access source or import the PDF manually."
                : "The PDF server rejected the download."
        case .notPDF:
            return "The downloaded file was not a valid PDF. The provider may have returned an HTML page instead."
        }
    }
}

extension String {
    var nilIfBlank: String? {
        let trimmed = trimmingCharacters(in: .whitespacesAndNewlines)
        return trimmed.isEmpty ? nil : trimmed
    }
}
