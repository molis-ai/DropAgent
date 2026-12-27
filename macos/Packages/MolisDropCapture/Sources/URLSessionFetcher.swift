import Foundation

public struct URLSessionFetcher: PageFetching {
    public static let userAgent = "Mozilla/5.0 (Macintosh; Intel Mac OS X 14_7) AppleWebKit/605.1.15 (KHTML, like Gecko) Version/17.6 Safari/605.1.15"

    private static let session: URLSession = {
        let config = URLSessionConfiguration.ephemeral
        config.httpShouldSetCookies = false
        config.urlCredentialStorage = nil
        config.httpMaximumConnectionsPerHost = 3
        config.timeoutIntervalForResource = 18
        return URLSession(configuration: config)
    }()

    public init() {}

    public func fetchHTML(url: URL) async throws -> Data {
        guard let scheme = url.scheme?.lowercased(), ["https", "http"].contains(scheme) else { throw CaptureError.noURL }
        var request = URLRequest(url: url)
        request.timeoutInterval = 12
        request.setValue(Self.userAgent, forHTTPHeaderField: "User-Agent")
        request.setValue("text/html,application/xhtml+xml;q=0.9,*/*;q=0.8", forHTTPHeaderField: "Accept")
        request.setValue("zh-CN,zh;q=0.9,en;q=0.8", forHTTPHeaderField: "Accept-Language")
        let (stream, response) = try await Self.session.bytes(for: request)
        if let http = response as? HTTPURLResponse {
            if [401, 403].contains(http.statusCode) { throw CaptureError.accessRequired }
            if !(200..<300).contains(http.statusCode) { throw CaptureError.noURL }
        }
        let maxBytes = 8 * 1024 * 1024
        guard ["text/html", "application/xhtml+xml", "text/plain"].contains(response.mimeType?.lowercased() ?? "text/html"),
              response.expectedContentLength <= maxBytes else { throw CaptureError.unsupportedContent }
        var data = Data()
        for try await byte in stream {
            guard data.count < maxBytes else { throw CaptureError.unsupportedContent }
            data.append(byte)
        }
        return data
    }
}
