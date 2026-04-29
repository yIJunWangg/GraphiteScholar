import Foundation

enum SearchError: LocalizedError {
    case emptyQuery
    case invalidResponse

    var errorDescription: String? {
        switch self {
        case .emptyQuery: return "Enter a title, DOI, arXiv ID, author, or topic."
        case .invalidResponse: return "The search provider returned an unreadable response."
        }
    }
}

struct PaperSearchService {
    var session: URLSession = .shared

    func search(_ query: String, serpAPIKey: String? = nil) async throws -> [PaperSearchResult] {
        let clean = query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !clean.isEmpty else { throw SearchError.emptyQuery }

        async let scholar = googleScholar(clean, apiKey: serpAPIKey)
        async let semantic = semanticScholar(clean)
        async let crossref = crossref(clean)
        async let arxiv = arxiv(clean)
        async let openAlex = openAlex(clean)
        async let unpaywall = unpaywall(clean)

        let scholarResults = (try? await scholar) ?? []
        let batches = await [
            (try? semantic) ?? [],
            (try? crossref) ?? [],
            (try? arxiv) ?? [],
            (try? openAlex) ?? [],
            (try? unpaywall) ?? []
        ]

        return mergeSearchResults(
            scholarResults: scholarResults,
            openResults: batches.flatMap { $0 },
            query: clean
        )
    }

    private func googleScholar(_ query: String, apiKey configuredKey: String?) async throws -> [PaperSearchResult] {
        let apiKey = configuredKey?.nilIfBlank ?? ProcessInfo.processInfo.environment["SERPAPI_API_KEY"]?.nilIfBlank
        guard let apiKey else { return [] }
        let encoded = query.addingPercentEncoding(withAllowedCharacters: .urlQueryAllowed) ?? query
        guard let url = URL(string: "https://serpapi.com/search.json?engine=google_scholar&q=\(encoded)&api_key=\(apiKey)&num=10") else { return [] }
        let data = try await fetch(url)
        let decoded = try JSONDecoder().decode(SerpAPIScholarResponse.self, from: data)
        return (decoded.organicResults ?? [])
            .enumerated()
            .sorted { left, right in
                let leftPosition = left.element.position ?? left.offset + 1
                let rightPosition = right.element.position ?? right.offset + 1
                return leftPosition < rightPosition
            }
            .map { index, item in
                let position = item.position ?? index + 1
                return PaperSearchResult(
                    id: "scholar-\(position)-\(item.title)",
                    title: item.title,
                    authors: item.publicationInfo?.authors?.map(\.name) ?? item.publicationInfo?.summary.map { [$0] } ?? [],
                    year: item.publicationInfo?.summary.flatMap(Self.yearFromScholarSummary),
                    doi: nil,
                    abstract: item.snippet,
                    source: .googleScholar,
                    paperURL: item.link.flatMap(URL.init(string:)),
                    pdfURL: item.resources?.first(where: { $0.fileFormat?.lowercased().contains("pdf") == true })?.link.flatMap(URL.init(string:))
                )
            }
    }

    private func semanticScholar(_ query: String) async throws -> [PaperSearchResult] {
        let encoded = query.addingPercentEncoding(withAllowedCharacters: .urlQueryAllowed) ?? query
        let fields = "title,authors,year,abstract,externalIds,url,openAccessPdf"
        guard let url = URL(string: "https://api.semanticscholar.org/graph/v1/paper/search?query=\(encoded)&limit=8&fields=\(fields)") else { return [] }
        let data = try await fetch(url)
        let decoded = try JSONDecoder().decode(SemanticScholarResponse.self, from: data)
        return decoded.data.map { paper in
            PaperSearchResult(
                id: "semantic-\(paper.paperId)",
                title: paper.title,
                authors: paper.authors.map(\.name),
                year: paper.year,
                doi: paper.externalIds?.doi,
                abstract: paper.abstract,
                source: .semanticScholar,
                paperURL: paper.url.flatMap(URL.init(string:)),
                pdfURL: paper.openAccessPdf?.url.flatMap(URL.init(string:))
            )
        }
    }

    private func crossref(_ query: String) async throws -> [PaperSearchResult] {
        let encoded = query.addingPercentEncoding(withAllowedCharacters: .urlQueryAllowed) ?? query
        let path = looksLikeDOI(query) ? "works/\(encoded)" : "works?query.bibliographic=\(encoded)&rows=8"
        guard let url = URL(string: "https://api.crossref.org/\(path)") else { return [] }
        let data = try await fetch(url)
        if looksLikeDOI(query) {
            let decoded = try JSONDecoder().decode(CrossrefSingleResponse.self, from: data)
            return [decoded.message.toResult(idPrefix: "crossref")]
        }
        let decoded = try JSONDecoder().decode(CrossrefListResponse.self, from: data)
        return decoded.message.items.map { $0.toResult(idPrefix: "crossref") }
    }

    private func arxiv(_ query: String) async throws -> [PaperSearchResult] {
        let encoded = query.addingPercentEncoding(withAllowedCharacters: .urlQueryAllowed) ?? query
        guard let titleURL = URL(string: "https://export.arxiv.org/api/query?search_query=ti:%22\(encoded)%22&start=0&max_results=8"),
              let allURL = URL(string: "https://export.arxiv.org/api/query?search_query=all:\(encoded)&start=0&max_results=8") else { return [] }
        let parser = ArxivParser()
        let titleResults = (try? await fetch(titleURL)).map { parser.parse($0) } ?? []
        if titleResults.contains(where: { normalizedTitle($0.title) == normalizedTitle(query) }) {
            return titleResults
        }
        let allResults = try await fetch(allURL)
        return dedupe(titleResults + parser.parse(allResults), query: query)
    }

    private func openAlex(_ query: String) async throws -> [PaperSearchResult] {
        let encoded = query.addingPercentEncoding(withAllowedCharacters: .urlQueryAllowed) ?? query
        guard let url = URL(string: "https://api.openalex.org/works?search=\(encoded)&per-page=8") else { return [] }
        let data = try await fetch(url)
        let decoded = try JSONDecoder().decode(OpenAlexResponse.self, from: data)
        return decoded.results.map { work in
            PaperSearchResult(
                id: "openalex-\(work.id ?? UUID().uuidString)",
                title: work.displayName ?? "Untitled",
                authors: work.authorships?.compactMap { $0.author?.displayName } ?? [],
                year: work.publicationYear,
                doi: work.doi?.replacingOccurrences(of: "https://doi.org/", with: ""),
                abstract: nil,
                source: .openAlex,
                paperURL: work.id.flatMap(URL.init(string:)),
                pdfURL: work.openAccess?.oaUrl.flatMap(URL.init(string:))
            )
        }
    }

    private func unpaywall(_ query: String) async throws -> [PaperSearchResult] {
        guard looksLikeDOI(query) else { return [] }
        let encoded = query.addingPercentEncoding(withAllowedCharacters: .urlQueryAllowed) ?? query
        guard let url = URL(string: "https://api.unpaywall.org/v2/\(encoded)?email=graphite-scholar@example.com") else { return [] }
        let data = try await fetch(url)
        let decoded = try JSONDecoder().decode(UnpaywallResponse.self, from: data)
        return [
            PaperSearchResult(
                id: "unpaywall-\(decoded.doi)",
                title: decoded.title ?? decoded.doi,
                authors: decoded.zAuthors?.map { author in
                    [author.givenName, author.familyName].compactMap { $0 }.joined(separator: " ")
                } ?? [],
                year: decoded.year,
                doi: decoded.doi,
                abstract: nil,
                source: .unpaywall,
                paperURL: decoded.doiUrl.flatMap(URL.init(string:)),
                pdfURL: decoded.bestOaLocation?.urlForPdf.flatMap(URL.init(string:))
            )
        ]
    }

    private func fetch(_ url: URL) async throws -> Data {
        var request = URLRequest(url: url)
        request.timeoutInterval = 18
        request.setValue("GraphiteScholar/0.1 (research workflow prototype)", forHTTPHeaderField: "User-Agent")
        let (data, response) = try await session.data(for: request)
        guard let http = response as? HTTPURLResponse, 200..<300 ~= http.statusCode else {
            throw SearchError.invalidResponse
        }
        return data
    }

    func mergeSearchResults(scholarResults: [PaperSearchResult], openResults: [PaperSearchResult], query: String) -> [PaperSearchResult] {
        let normalizedOpenResults = dedupe(openResults, query: query)
        guard !scholarResults.isEmpty else { return normalizedOpenResults }

        var usedOpenResultIDs = Set<String>()
        var seenResultKeys = Set<String>()
        var output: [PaperSearchResult] = []

        for scholarResult in scholarResults where !scholarResult.title.isEmpty {
            let scholarKey = resultKey(scholarResult)
            guard seenResultKeys.insert(scholarKey).inserted else { continue }

            var enrichedResult = scholarResult
            for match in metadataMatches(for: scholarResult, in: normalizedOpenResults, excluding: usedOpenResultIDs) {
                usedOpenResultIDs.insert(match.id)
                enrichedResult = enrich(enrichedResult, with: match)
            }
            output.append(enrichedResult)
        }

        for result in normalizedOpenResults where !usedOpenResultIDs.contains(result.id) {
            let key = resultKey(result)
            if seenResultKeys.insert(key).inserted {
                output.append(result)
            }
        }

        return output
    }

    private func dedupe(_ results: [PaperSearchResult], query: String, scholarResults: [PaperSearchResult] = []) -> [PaperSearchResult] {
        let scholarOrder = Dictionary(uniqueKeysWithValues: scholarResults.enumerated().map { index, result in
            (normalizedTitle(result.title), index)
        })
        var seen = Set<String>()
        var output: [PaperSearchResult] = []
        for result in results where !result.title.isEmpty {
            let key = (result.doi ?? result.title).lowercased()
            if seen.insert(key).inserted {
                output.append(result)
            }
        }
        return output.sorted {
            let leftScholar = scholarOrder[normalizedTitle($0.title)]
            let rightScholar = scholarOrder[normalizedTitle($1.title)]
            if let leftScholar, let rightScholar {
                return leftScholar < rightScholar
            }
            if leftScholar != nil { return true }
            if rightScholar != nil { return false }
            let left = relevanceScore($0, query: query)
            let right = relevanceScore($1, query: query)
            if left == right {
                return ($0.year ?? 0, $0.title) > ($1.year ?? 0, $1.title)
            }
            return left > right
        }
    }

    private static func yearFromScholarSummary(_ summary: String) -> Int? {
        summary
            .split(separator: " ")
            .compactMap { token -> Int? in
                let clean = token.trimmingCharacters(in: CharacterSet.decimalDigits.inverted)
                guard clean.count == 4 else { return nil }
                return Int(clean)
            }
            .first
    }
}

func normalizedTitle(_ value: String) -> String {
    value
        .lowercased()
        .replacingOccurrences(of: #"[^a-z0-9]+"#, with: " ", options: .regularExpression)
        .collapsedWhitespace
}

private func relevanceScore(_ result: PaperSearchResult, query: String) -> Double {
    let normalizedQuery = normalizedTitle(query)
    let normalizedResult = normalizedTitle(result.title)
    guard !normalizedQuery.isEmpty, !normalizedResult.isEmpty else { return 0 }

    let queryTokens = normalizedQuery.split(separator: " ").map(String.init)
    let resultTokens = Set(normalizedResult.split(separator: " ").map(String.init))
    let matched = queryTokens.filter { resultTokens.contains($0) }.count
    let coverage = Double(matched) / Double(max(1, queryTokens.count))
    var score = coverage * 100

    if normalizedResult == normalizedQuery {
        score += 500
    } else if normalizedResult.contains(normalizedQuery) {
        score += 250
    }
    if queryTokens.count >= 3, normalizedResult.contains(queryTokens.joined(separator: " ")) {
        score += 120
    }
    if let year = result.year, query.contains(String(year)) {
        score += 40
    }
    if result.authors.contains(where: { normalizedTitle($0).split(separator: " ").contains(where: { queryTokens.contains(String($0)) }) }) {
        score += 25
    }
    if result.source == .semanticScholar || result.source == .arxiv {
        score += 8
    }
    score += Double(result.year ?? 0) / 10_000.0
    return score
}

private func metadataMatches(for target: PaperSearchResult, in candidates: [PaperSearchResult], excluding usedIDs: Set<String>) -> [PaperSearchResult] {
    candidates
        .filter { !usedIDs.contains($0.id) && metadataMatches(target, $0) }
        .sorted { metadataCompletenessScore($0) > metadataCompletenessScore($1) }
}

private func metadataMatches(_ lhs: PaperSearchResult, _ rhs: PaperSearchResult) -> Bool {
    if let leftDOI = normalizedDOI(lhs.doi), let rightDOI = normalizedDOI(rhs.doi), leftDOI == rightDOI {
        return true
    }
    return normalizedTitle(lhs.title) == normalizedTitle(rhs.title)
}

private func enrich(_ base: PaperSearchResult, with metadata: PaperSearchResult) -> PaperSearchResult {
    let enrichedAbstract: String?
    let enrichedPDFURL: URL?
    if base.source == .googleScholar {
        enrichedAbstract = metadata.abstract?.nilIfBlank ?? base.abstract?.nilIfBlank
        // Google Scholar "resources" often point to publisher mirrors that reject
        // direct app downloads. Prefer open metadata providers when they expose a
        // stable OA PDF, and keep the Scholar resource as a fallback.
        enrichedPDFURL = metadata.pdfURL ?? base.pdfURL
    } else {
        enrichedAbstract = base.abstract?.nilIfBlank ?? metadata.abstract?.nilIfBlank
        enrichedPDFURL = base.pdfURL ?? metadata.pdfURL
    }

    return PaperSearchResult(
        id: base.id,
        title: base.title,
        authors: base.authors.isEmpty ? metadata.authors : base.authors,
        year: base.year ?? metadata.year,
        doi: base.doi?.nilIfBlank ?? metadata.doi?.nilIfBlank,
        abstract: enrichedAbstract,
        source: base.source,
        paperURL: base.paperURL ?? metadata.paperURL,
        pdfURL: enrichedPDFURL
    )
}

private func resultKey(_ result: PaperSearchResult) -> String {
    if let doi = normalizedDOI(result.doi) {
        return "doi:\(doi)"
    }
    return "title:\(normalizedTitle(result.title))"
}

private func normalizedDOI(_ value: String?) -> String? {
    guard let value else { return nil }
    return value
        .trimmingCharacters(in: .whitespacesAndNewlines)
        .replacingOccurrences(of: "https://doi.org/", with: "", options: [.caseInsensitive])
        .lowercased()
        .nilIfBlank
}

private func metadataCompletenessScore(_ result: PaperSearchResult) -> Int {
    var score = 0
    if result.doi?.nilIfBlank != nil { score += 8 }
    if result.pdfURL != nil { score += 6 }
    if result.abstract?.nilIfBlank != nil { score += 4 }
    if result.paperURL != nil { score += 2 }
    if !result.authors.isEmpty { score += 1 }
    if result.year != nil { score += 1 }
    return score
}

func looksLikeDOI(_ value: String) -> Bool {
    value.range(of: #"10\.\d{4,9}/[-._;()/:A-Z0-9]+"#, options: [.regularExpression, .caseInsensitive]) != nil
}

private struct SemanticScholarResponse: Decodable {
    var data: [SemanticPaper]
}

private struct SerpAPIScholarResponse: Decodable {
    var organicResults: [SerpAPIScholarResult]?

    enum CodingKeys: String, CodingKey {
        case organicResults = "organic_results"
    }
}

private struct SerpAPIScholarResult: Decodable {
    var position: Int?
    var title: String
    var link: String?
    var snippet: String?
    var publicationInfo: SerpAPIPublicationInfo?
    var resources: [SerpAPIResource]?

    enum CodingKeys: String, CodingKey {
        case position, title, link, snippet, resources
        case publicationInfo = "publication_info"
    }
}

private struct SerpAPIPublicationInfo: Decodable {
    var summary: String?
    var authors: [SerpAPIAuthor]?
}

private struct SerpAPIAuthor: Decodable {
    var name: String
}

private struct SerpAPIResource: Decodable {
    var title: String?
    var fileFormat: String?
    var link: String?

    enum CodingKeys: String, CodingKey {
        case title, link
        case fileFormat = "file_format"
    }
}

private struct SemanticPaper: Decodable {
    var paperId: String
    var title: String
    var authors: [SemanticAuthor]
    var year: Int?
    var abstract: String?
    var externalIds: SemanticExternalIds?
    var url: String?
    var openAccessPdf: SemanticOpenPDF?
}

private struct SemanticAuthor: Decodable {
    var name: String
}

private struct SemanticExternalIds: Decodable {
    var doi: String?

    enum CodingKeys: String, CodingKey {
        case doi = "DOI"
    }
}

private struct SemanticOpenPDF: Decodable {
    var url: String?
}

private struct CrossrefListResponse: Decodable {
    var message: CrossrefMessage
}

private struct CrossrefSingleResponse: Decodable {
    var message: CrossrefWork
}

private struct CrossrefMessage: Decodable {
    var items: [CrossrefWork]
}

private struct CrossrefWork: Decodable {
    var DOI: String?
    var title: [String]?
    var author: [CrossrefAuthor]?
    var issued: CrossrefDate?
    var URL: String?
    var link: [CrossrefLink]?

    func toResult(idPrefix: String) -> PaperSearchResult {
        PaperSearchResult(
            id: "\(idPrefix)-\(DOI ?? title?.first ?? UUID().uuidString)",
            title: title?.first ?? "Untitled",
            authors: author?.map { [$0.given, $0.family].compactMap { $0 }.joined(separator: " ") } ?? [],
            year: issued?.dateParts.first?.first,
            doi: DOI,
            abstract: nil,
            source: .crossref,
            paperURL: URL.flatMap(Foundation.URL.init(string:)),
            pdfURL: link?.first(where: { $0.contentType?.contains("pdf") == true })?.URL.flatMap(Foundation.URL.init(string:))
        )
    }
}

private struct CrossrefAuthor: Decodable {
    var given: String?
    var family: String?
}

private struct CrossrefDate: Decodable {
    var dateParts: [[Int]]

    enum CodingKeys: String, CodingKey {
        case dateParts = "date-parts"
    }
}

private struct CrossrefLink: Decodable {
    var URL: String?
    var contentType: String?

    enum CodingKeys: String, CodingKey {
        case URL
        case contentType = "content-type"
    }
}

private struct OpenAlexResponse: Decodable {
    var results: [OpenAlexWork]
}

private struct OpenAlexWork: Decodable {
    var id: String?
    var displayName: String?
    var publicationYear: Int?
    var doi: String?
    var authorships: [OpenAlexAuthorship]?
    var openAccess: OpenAlexOpenAccess?

    enum CodingKeys: String, CodingKey {
        case id
        case displayName = "display_name"
        case publicationYear = "publication_year"
        case doi
        case authorships
        case openAccess = "open_access"
    }
}

private struct OpenAlexAuthorship: Decodable {
    var author: OpenAlexAuthor?
}

private struct OpenAlexAuthor: Decodable {
    var displayName: String?

    enum CodingKeys: String, CodingKey {
        case displayName = "display_name"
    }
}

private struct OpenAlexOpenAccess: Decodable {
    var oaUrl: String?

    enum CodingKeys: String, CodingKey {
        case oaUrl = "oa_url"
    }
}

private struct UnpaywallResponse: Decodable {
    var doi: String
    var doiUrl: String?
    var title: String?
    var year: Int?
    var zAuthors: [UnpaywallAuthor]?
    var bestOaLocation: UnpaywallLocation?

    enum CodingKeys: String, CodingKey {
        case doi
        case doiUrl = "doi_url"
        case title
        case year
        case zAuthors = "z_authors"
        case bestOaLocation = "best_oa_location"
    }
}

private struct UnpaywallAuthor: Decodable {
    var givenName: String?
    var familyName: String?

    enum CodingKeys: String, CodingKey {
        case givenName = "given"
        case familyName = "family"
    }
}

private struct UnpaywallLocation: Decodable {
    var urlForPdf: String?

    enum CodingKeys: String, CodingKey {
        case urlForPdf = "url_for_pdf"
    }
}

private final class ArxivParser: NSObject, XMLParserDelegate {
    private var results: [PaperSearchResult] = []
    private var current = ""
    private var inEntry = false
    private var title = ""
    private var summary = ""
    private var authors: [String] = []
    private var authorName = ""
    private var year: Int?
    private var entryID = ""
    private var pdfURL: URL?

    func parse(_ data: Data) -> [PaperSearchResult] {
        let parser = XMLParser(data: data)
        parser.delegate = self
        parser.parse()
        return results
    }

    func parser(_ parser: XMLParser, didStartElement elementName: String, namespaceURI: String?, qualifiedName qName: String?, attributes attributeDict: [String: String] = [:]) {
        current = elementName
        if elementName == "entry" {
            inEntry = true
            title = ""
            summary = ""
            authors = []
            authorName = ""
            year = nil
            entryID = ""
            pdfURL = nil
        }
        if inEntry, elementName == "link", attributeDict["title"] == "pdf" {
            pdfURL = attributeDict["href"].flatMap(URL.init(string:))
        }
    }

    func parser(_ parser: XMLParser, foundCharacters string: String) {
        guard inEntry else { return }
        switch current {
        case "title": title += string
        case "summary": summary += string
        case "name": authorName += string
        case "published":
            if year == nil {
                year = Int(String(string.prefix(4)))
            }
        case "id": entryID += string
        default: break
        }
    }

    func parser(_ parser: XMLParser, didEndElement elementName: String, namespaceURI: String?, qualifiedName qName: String?) {
        if elementName == "author" {
            let clean = authorName.collapsedWhitespace
            if !clean.isEmpty { authors.append(clean) }
            authorName = ""
        }
        if elementName == "entry" {
            let id = entryID.collapsedWhitespace
            results.append(
                PaperSearchResult(
                    id: "arxiv-\(id)",
                    title: title.collapsedWhitespace,
                    authors: authors,
                    year: year,
                    doi: nil,
                    abstract: summary.collapsedWhitespace,
                    source: .arxiv,
                    paperURL: URL(string: id),
                    pdfURL: pdfURL
                )
            )
            inEntry = false
        }
        current = ""
    }
}

extension String {
    var collapsedWhitespace: String {
        components(separatedBy: .whitespacesAndNewlines)
            .filter { !$0.isEmpty }
            .joined(separator: " ")
    }
}
