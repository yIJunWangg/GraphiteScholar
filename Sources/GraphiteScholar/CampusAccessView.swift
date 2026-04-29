import SwiftUI
import WebKit

struct CampusAccessView: View {
    @EnvironmentObject private var store: ScholarStore
    @State private var profileName = ""
    @State private var loginURL = ""
    @State private var allowedDomains = ""
    @State private var currentURLText = ""
    @State private var loadURL: URL?
    @State private var detectedPDFURL: URL?

    var body: some View {
        VStack(alignment: .leading, spacing: 18) {
            header
            HStack(alignment: .top, spacing: 16) {
                controls
                    .frame(width: 340)
                CampusAccessWebView(
                    url: loadURL,
                    title: store.campusAccessTitle.nilIfBlank ?? "Campus PDF",
                    profiles: store.appSettings.campusProfiles,
                    onPDFDownloaded: { url, sourceURL in
                        store.markCampusLoginUsed(for: sourceURL)
                        store.importCampusDownloadedPDF(url, title: store.campusAccessTitle)
                    },
                    onPDFCandidate: { url in
                        detectedPDFURL = url
                    }
                )
                .background(.white, in: RoundedRectangle(cornerRadius: 8))
                .overlay(RoundedRectangle(cornerRadius: 8).strokeBorder(.black.opacity(0.08)))
            }
        }
        .onAppear {
            let start = store.campusAccessURL ?? store.appSettings.campusProfiles.first?.loginURL
            loadURL = start
            currentURLText = start?.absoluteString ?? ""
        }
    }

    private var header: some View {
        HStack {
            VStack(alignment: .leading, spacing: 6) {
                Text("Campus Access")
                    .font(.system(size: 34, weight: .bold, design: .rounded))
                Text("Use your authorized school or publisher session to retrieve PDFs that are not open access.")
                    .foregroundStyle(.secondary)
            }
            Spacer()
            StatusBadge(status: store.searchStatus)
        }
    }

    private var controls: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 14) {
                Panel(title: "Open Page", icon: "safari") {
                    TextField("Publisher or campus URL", text: $currentURLText)
                        .textFieldStyle(.roundedBorder)
                    Button {
                        loadURL = URL(string: currentURLText.trimmingCharacters(in: .whitespacesAndNewlines))
                    } label: {
                        Label("Open", systemImage: "arrow.right")
                            .frame(maxWidth: .infinity)
                    }
                    .buttonStyle(.borderedProminent)
                    .tint(GraphiteTheme.cyan)
                    if let detectedPDFURL {
                        Button {
                            loadURL = detectedPDFURL
                        } label: {
                            Label("Open Detected PDF", systemImage: "doc.richtext")
                                .frame(maxWidth: .infinity)
                        }
                        .buttonStyle(.bordered)
                    }
                }

                Panel(title: "Profiles", icon: "building.columns") {
                    if store.appSettings.campusProfiles.isEmpty {
                        Text("Add your school login page or library proxy. Passwords are never stored.")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    } else {
                        ForEach(store.appSettings.campusProfiles) { profile in
                            HStack {
                                VStack(alignment: .leading, spacing: 2) {
                                    Text(profile.name)
                                        .font(.caption.weight(.semibold))
                                    Text(profile.allowedDomains.joined(separator: ", "))
                                        .font(.caption2)
                                        .foregroundStyle(.secondary)
                                        .lineLimit(1)
                                }
                                Spacer()
                                Button {
                                    currentURLText = profile.loginURL.absoluteString
                                    loadURL = profile.loginURL
                                } label: {
                                    Image(systemName: "arrow.up.right.square")
                                }
                                Button {
                                    store.removeCampusProfile(profile)
                                } label: {
                                    Image(systemName: "trash")
                                }
                            }
                        }
                    }
                }

                Panel(title: "Add Profile", icon: "plus") {
                    TextField("Name", text: $profileName)
                        .textFieldStyle(.roundedBorder)
                    TextField("Login URL", text: $loginURL)
                        .textFieldStyle(.roundedBorder)
                    TextField("Allowed domains, comma separated", text: $allowedDomains)
                        .textFieldStyle(.roundedBorder)
                    Button {
                        store.addCampusProfile(name: profileName, loginURLText: loginURL, allowedDomainsText: allowedDomains)
                        profileName = ""
                        loginURL = ""
                        allowedDomains = ""
                    } label: {
                        Label("Save Profile", systemImage: "checkmark")
                            .frame(maxWidth: .infinity)
                    }
                    .buttonStyle(.bordered)
                }

                Panel(title: "Session", icon: "lock") {
                    Text("Login happens inside WebKit. GraphiteScholar stores the browser session cookie locally, not your school password.")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                    Button(role: .destructive) {
                        WKWebsiteDataStore.default().removeData(
                            ofTypes: WKWebsiteDataStore.allWebsiteDataTypes(),
                            modifiedSince: .distantPast
                        ) {
                            DispatchQueue.main.async {
                                store.searchStatus = .idle("Campus browser session cleared")
                            }
                        }
                    } label: {
                        Label("Clear Web Session", systemImage: "trash")
                    }
                }
            }
        }
    }
}

private struct CampusAccessWebView: NSViewRepresentable {
    var url: URL?
    var title: String
    var profiles: [CampusAccessProfile]
    var onPDFDownloaded: (URL, URL) -> Void
    var onPDFCandidate: (URL) -> Void

    func makeCoordinator() -> Coordinator {
        Coordinator(title: title, profiles: profiles, onPDFDownloaded: onPDFDownloaded, onPDFCandidate: onPDFCandidate)
    }

    func makeNSView(context: Context) -> WKWebView {
        let configuration = WKWebViewConfiguration()
        configuration.websiteDataStore = .default()
        let webView = WKWebView(frame: .zero, configuration: configuration)
        webView.navigationDelegate = context.coordinator
        context.coordinator.webView = webView
        if let url {
            webView.load(URLRequest(url: url))
        }
        return webView
    }

    func updateNSView(_ webView: WKWebView, context: Context) {
        context.coordinator.title = title
        context.coordinator.profiles = profiles
        guard let url, webView.url != url else { return }
        webView.load(URLRequest(url: url))
    }

    final class Coordinator: NSObject, WKNavigationDelegate {
        weak var webView: WKWebView?
        var title: String
        var profiles: [CampusAccessProfile]
        var onPDFDownloaded: (URL, URL) -> Void
        var onPDFCandidate: (URL) -> Void

        init(
            title: String,
            profiles: [CampusAccessProfile],
            onPDFDownloaded: @escaping (URL, URL) -> Void,
            onPDFCandidate: @escaping (URL) -> Void
        ) {
            self.title = title
            self.profiles = profiles
            self.onPDFDownloaded = onPDFDownloaded
            self.onPDFCandidate = onPDFCandidate
        }

        func webView(_ webView: WKWebView, didFinish navigation: WKNavigation!) {
            let js = """
            (() => {
              const meta = document.querySelector('meta[name="citation_pdf_url"]')?.content;
              if (meta) return meta;
              const link = Array.from(document.querySelectorAll('a[href]')).map(a => a.href).find(h => /pdf(\\?|$)|download/i.test(h));
              return link || '';
            })();
            """
            webView.evaluateJavaScript(js) { [weak self] value, _ in
                guard let self,
                      let raw = value as? String,
                      let url = URL(string: raw),
                      self.isAllowed(url) else { return }
                DispatchQueue.main.async {
                    self.onPDFCandidate(url)
                }
            }
        }

        @MainActor
        func webView(_ webView: WKWebView, decidePolicyFor navigationResponse: WKNavigationResponse, decisionHandler: @escaping @MainActor @Sendable (WKNavigationResponsePolicy) -> Void) {
            guard let response = navigationResponse.response as? HTTPURLResponse,
                  let url = response.url else {
                decisionHandler(.allow)
                return
            }
            let mime = response.mimeType?.lowercased() ?? ""
            let isPDF = mime.contains("pdf") || url.pathExtension.lowercased() == "pdf"
            guard isPDF, isAllowed(url) else {
                decisionHandler(.allow)
                return
            }
            decisionHandler(.cancel)
            Task { [weak self] in
                await self?.downloadPDF(from: url)
            }
        }

        private func downloadPDF(from url: URL) async {
            let cookies = await allCookies(for: url)
            do {
                let local = try await PaperIO.downloadPDF(from: url, title: title, cookies: cookies)
                await MainActor.run {
                    onPDFDownloaded(local, url)
                }
            } catch {
                _ = await MainActor.run {
                    NSAlert(error: error).runModal()
                }
            }
        }

        private func allCookies(for url: URL) async -> [HTTPCookie] {
            await withCheckedContinuation { continuation in
                WKWebsiteDataStore.default().httpCookieStore.getAllCookies { cookies in
                    guard let host = url.host else {
                        continuation.resume(returning: [])
                        return
                    }
                    continuation.resume(returning: cookies.filter { host.hasSuffix($0.domain.trimmingCharacters(in: CharacterSet(charactersIn: "."))) })
                }
            }
        }

        private func isAllowed(_ url: URL) -> Bool {
            guard let host = url.host else { return false }
            if profiles.isEmpty { return true }
            return profiles.contains { profile in
                profile.allowedDomains.contains { host.hasSuffix($0) } || host == profile.loginURL.host
            }
        }
    }
}
