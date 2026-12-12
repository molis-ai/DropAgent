import Foundation
import Network

/// Real loopback HTTP and WebKit, with no dependence on internet or personal browser state.
enum TestArticle {
    static func start() async throws -> (url: URL, server: NWListener) {
        let parameters = NWParameters.tcp
        parameters.requiredLocalEndpoint = .hostPort(host: .ipv4(.loopback), port: .any)
        let server = try NWListener(using: parameters)
        let queue = DispatchQueue(label: "local.dropagent.test-article")
        let html = Data("""
            <!doctype html><html lang="zh"><meta charset="utf-8"><title>山雀周报</title>
            <article><h1>山雀周报</h1><p>周四前完成原型评审，编号 7319。</p>
            <a href="/details">查看记录</a></article></html>
            """.utf8)
        let response = Data("HTTP/1.1 200 OK\r\nContent-Type: text/html; charset=utf-8\r\nContent-Length: \(html.count)\r\nConnection: close\r\n\r\n".utf8) + html
        server.newConnectionHandler = { connection in
            connection.start(queue: queue)
            connection.receive(minimumIncompleteLength: 1, maximumLength: 8192) { _, _, _, error in
                guard error == nil else { connection.cancel(); return }
                connection.send(content: response, completion: .contentProcessed { _ in connection.cancel() })
            }
        }
        let (states, continuation) = AsyncStream<NWListener.State>.makeStream()
        server.stateUpdateHandler = { state in continuation.yield(state) }
        server.start(queue: queue)
        for await state in states {
            switch state {
            case .ready:
                continuation.finish()
                if let port = server.port,
                   let url = URL(string: "http://127.0.0.1:\(port.rawValue)/article") { return (url, server) }
            case .failed(let error), .waiting(let error):
                server.cancel()
                throw error
            case .cancelled: throw CancellationError()
            default: break
            }
        }
        server.cancel()
        throw URLError(.cannotConnectToHost)
    }
}
