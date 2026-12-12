import Foundation

public struct CaptureService: Sendable {
    private let browser: FrontBrowserReading
    private let fetcher: PageFetching
    private let snapshot: WindowSnapshotting
    private let pageSnapshot: PageSnapshotting

    public init(
        browser: FrontBrowserReading,
        fetcher: PageFetching,
        snapshot: WindowSnapshotting,
        pageSnapshot: PageSnapshotting = NullPageSnapshot()
    ) {
        self.browser = browser
        self.fetcher = fetcher
        self.snapshot = snapshot
        self.pageSnapshot = pageSnapshot
    }

    public func captureFrontBrowser(target: BrowserFront? = nil) async throws -> PageCapture {
        let target = target ?? BrowserFront.current()
        let page: (url: URL, title: String)
        do {
            let browser = self.browser
            page = try await Task.detached {
                try browser.frontPage(of: target)
            }.value
        } catch CaptureError.unsupportedBrowser {
            throw CaptureError.unsupportedBrowser
        } catch {
            throw CaptureError.noURL
        }
        let pid = target?.pid ?? 0
        return await fillPage(url: page.url, title: page.title, windowPID: pid)
    }

    public func captureURL(_ url: URL, title: String = "", includingSnapshot: Bool = true) async -> PageCapture {
        await fillPage(url: url, title: title, windowPID: nil, includingSnapshot: includingSnapshot)
    }

    public func capturePageImage(_ url: URL) async -> Data? {
        await pageSnapshot.snapshotPage(url: url)
    }

    private func snapshotPNG(url: URL, windowPID: pid_t?) async -> Data? {
        if let windowPID, let png = try? await snapshot.snapshotFrontWindow(of: windowPID) {
            return png
        }
        return await pageSnapshot.snapshotPage(url: url)
    }

    private func fillPage(url: URL, title: String, windowPID: pid_t?, includingSnapshot: Bool = true) async -> PageCapture {
        // Capture before a slow network response can put a different tab in frame.
        async let image = includingSnapshot ? snapshotPNG(url: url, windowPID: windowPID) : nil
        var failures: [CaptureFailure] = []
        var markdown: Data?
        var htmlText: String?
        do {
            let html = try await fetcher.fetchHTML(url: url)
            let decoded = String(decoding: html, as: UTF8.self)
            htmlText = decoded
            let text = HTMLMarkdown.convert(decoded, baseURL: url)
            let loginForm = decoded.range(of: #"<input\b[^>]*\btype\s*=\s*["']?password\b"#, options: [.regularExpression, .caseInsensitive]) != nil
            if loginForm && text.count < 800 && !decoded.localizedCaseInsensitiveContains("<article") {
                failures.append(.accessRequired)
            } else if text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                failures.append(.markdownMissing)
            } else {
                markdown = Data(text.utf8)
            }
        } catch CaptureError.accessRequired {
            failures.append(.accessRequired)
        } catch CaptureError.unsupportedContent {
            failures.append(.unsupportedContent)
        } catch URLError.timedOut {
            failures.append(.timeout)
        } catch {
            failures.append(.network)
        }

        let png = await image
        if includingSnapshot && png == nil {
            failures.append(.snapshotMissing)
        }

        return PageCapture(
            url: url,
            title: PageTitle.resolved(browserTitle: title, url: url, html: htmlText),
            markdown: markdown,
            snapshotPNG: png,
            failures: failures
        )
    }
}
