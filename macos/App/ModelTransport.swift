import Foundation
import Darwin

/// No cookies, ambient credentials, shared URL cache, redirects or automatic
/// model retries. The signed request is never returned to the script.
struct ModelTransport: Sendable {
    typealias Frame = @Sendable (String) async throws -> Void
    typealias Send = @Sendable (URLRequest, ModelConnection, @escaping Frame) async throws -> Void
    let send: Send
    static let production = ModelTransport { request, connection, frame in
        try publicAddressesOnly(connection)
        let signed = try await ModelVault.shared.authorize(request, connection: connection)
        try Task.checkCancellation()
        let config = URLSessionConfiguration.ephemeral
        config.httpShouldSetCookies = false
        config.httpCookieStorage = nil
        config.urlCredentialStorage = nil
        config.urlCache = nil
        config.timeoutIntervalForRequest = 45
        config.timeoutIntervalForResource = 180
        let session = URLSession(configuration: config, delegate: NoRedirect(), delegateQueue: nil)
        defer { session.invalidateAndCancel() }
        let (bytes, response) = try await session.bytes(for: signed)
        guard let response = response as? HTTPURLResponse, response.url == request.url else { throw ModelFailure.refused }
        switch response.statusCode {
        case 200..<300: break
        case 401,403: throw ModelFailure.permission
        case 402,429: throw ModelFailure.rateLimit
        case 500...599: throw ModelFailure.network
        default: throw ModelFailure.refused
        }
        var block = Data()
        var count = 0
        for try await byte in bytes {
            try Task.checkCancellation()
            count += 1
            guard count <= 4_000_000 else { throw ModelFailure.limit }
            block.append(byte)
            if byte == 10 {
                guard let line = String(data: block, encoding: .utf8) else { throw ModelFailure.invalidOutput }
                try await frame(line)
                block.removeAll(keepingCapacity: true)
            }
        }
        if !block.isEmpty {
            guard let line = String(data: block, encoding: .utf8) else { throw ModelFailure.invalidOutput }
            try await frame(line)
        }
    }

    private final class NoRedirect: NSObject, URLSessionTaskDelegate {
        func urlSession(_ session: URLSession, task: URLSessionTask, willPerformHTTPRedirection response: HTTPURLResponse,
                        newRequest request: URLRequest, completionHandler: @escaping @Sendable (URLRequest?) -> Void) {
            completionHandler(nil)
        }
    }

    static func publicAddressesOnly(_ connection: ModelConnection) throws {
        let hostname = connection.host
        // Some system VPNs return synthetic 198.18/15 answers. Restrict this
        // exception to these precise HTTPS routes. URLSession still verifies
        // the named server certificate and rejects any redirect.
        let knownService = [connection.service.example,
            "https://api.deepseek.com/chat/completions",
            "https://api.deepseek.com/v1/chat/completions",
            "https://api.deepseek.com/anthropic/v1/messages"].contains(connection.endpoint)
        var info: UnsafeMutablePointer<addrinfo>?
        guard getaddrinfo(hostname, nil, nil, &info) == 0, let first = info else { throw ModelFailure.network }
        defer { freeaddrinfo(first) }
        var next: UnsafeMutablePointer<addrinfo>? = first
        while let address = next?.pointee {
            guard let socket = address.ai_addr else { throw ModelFailure.invalid }
            switch address.ai_family {
            case AF_INET:
                let ip = socket.withMemoryRebound(to: sockaddr_in.self, capacity: 1) { $0.pointee.sin_addr.s_addr.bigEndian }
                let a = ip >> 24, b = (ip >> 16) & 255
                guard a > 0, a < 224, a != 10, a != 127,
                      !(a == 100 && (64...127).contains(b)), !(a == 169 && b == 254),
                      !(a == 172 && (16...31).contains(b)), !(a == 192 && [0,168].contains(b)),
                      (knownService || !(a == 198 && [18,19].contains(b))) else { throw ModelFailure.invalid }
            case AF_INET6:
                let ip = socket.withMemoryRebound(to: sockaddr_in6.self, capacity: 1) { $0.pointee.sin6_addr }
                guard withUnsafeBytes(of: ip, { $0[0] & 0xe0 == 0x20 }) else { throw ModelFailure.invalid }
            default: throw ModelFailure.invalid
            }
            next = address.ai_next
        }
    }
}
