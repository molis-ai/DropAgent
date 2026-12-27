import WebKit
import MolisDropRuntime

/// A single authorized request and its isolated WebKit content world. The Swift
/// caller owns the lifetime. Dismissing a panel does not release this instance.
@MainActor final class PrologueBridge: NSObject, WKScriptMessageHandlerWithReply, WKNavigationDelegate {
    private let world = WKContentWorld.world(name: "molis-drop.Prologue.v1")
    private var web: WKWebView?
    private var operation: CheckedContinuation<ModelReply, Error>?
    private var arguments = ""
    private let id = UUID().uuidString
    private let connection: ModelConnection
    private let transport: ModelTransport
    private let progress: (String) -> Void
    private let checkpoint: @Sendable (Data) async throws -> Void
    private var wire: Task<Void, Never>?
    private var watchdog: Task<Void, Never>?
    private var failure: ModelFailure?
    private var sequence = 0
    private var ready = false
    private var sent = false
    private var grants = ModelImageGrants([])

    init(connection: ModelConnection, transport: ModelTransport = .production,
         checkpoint: @escaping @Sendable (Data) async throws -> Void,
         progress: @escaping (String) -> Void) {
        self.connection = connection
        self.transport = transport
        self.checkpoint = checkpoint
        self.progress = progress
    }

    func perform(messages: [ModelMessage], previous: Data? = nil, extraction: String? = nil,
                 probe: Bool = false, images: [Data] = []) async throws -> ModelReply {
        try Task.checkCancellation()
        guard web == nil, connection.valid, messages.isEmpty == probe else { throw ModelFailure.invalid }
        var resource = Bundle.main.url(forResource: "prologue", withExtension: "js")
        #if DEBUG
        if resource == nil, Bundle.main.bundleURL.pathExtension != "app" {
            resource = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
                .appendingPathComponent(".build/prologue/prologue.js")
        }
        #endif
        guard let resource, let js = try? String(contentsOf: resource, encoding: .utf8) else { throw ModelFailure.unavailable }
        guard !probe || images.isEmpty, images.count <= 6, images.reduce(0, { $0 + $1.count }) <= 10_000_000
        else { throw ModelFailure.limit }
        grants = ModelImageGrants(images)
        let input: [String: Any] = [
            "tickets":grants.tickets,
            "id": id, "model": connection.model, "endpoint": connection.endpoint,
            "protocol": connection.service.rawValue, "probe": probe,
            "credentialRef": ["kind":"credential","id":connection.credential.uuidString,"revision":1] as [String:Any],
            "messages":messages.map { ["role": $0.role.rawValue,"text":$0.text] },
            "extraction":extraction ?? "", "previous":previous.map { String(decoding: $0, as: UTF8.self) } ?? ""
        ]
        let data = try JSONSerialization.data(withJSONObject: input)
        guard data.count < 16_000_000 else { throw ModelFailure.limit }
        arguments = String(decoding: data, as: UTF8.self)
        return try await withTaskCancellationHandler {
            try await withCheckedThrowingContinuation { continuation in
                operation = continuation
                let config = WKWebViewConfiguration()
                config.websiteDataStore = .nonPersistent()
                config.preferences.inactiveSchedulingPolicy = .none
                config.userContentController.addScriptMessageHandler(self, contentWorld: world, name: "molisDrop")
                config.userContentController.addUserScript(WKUserScript(source: js, injectionTime: .atDocumentEnd,
                                                                          forMainFrameOnly: true, in: world))
                let view = WKWebView(frame: .zero, configuration: config)
                web = view
                view.navigationDelegate = self
                view.loadHTMLString("<meta http-equiv='Content-Security-Policy' content=\"default-src 'none'; connect-src 'none'; base-uri 'none'; form-action 'none'\">", baseURL: nil)
                watchdog = Task { [weak self] in
                    do { try await Task.sleep(for: .seconds(probe ? 40 : 195)) } catch { return }
                    self?.finish(.failure(ModelFailure.timeout))
                }
                if Task.isCancelled { finish(.failure(CancellationError())) }
            }
        } onCancel: {
            Task { @MainActor [weak self] in self?.finish(.failure(CancellationError())) }
        }
    }

    private func finish(_ result: Result<ModelReply, Error>) {
        guard let continuation = operation else { return }
        operation = nil
        grants = ModelImageGrants([])
        watchdog?.cancel()
        wire?.cancel()
        let view = web
        if case .failure = result {
            view?.callAsyncJavaScript("window.molisDrop?.cancel(id)", arguments: ["id":id], in: nil, in: world, completionHandler: nil)
        }
        view?.configuration.userContentController.removeScriptMessageHandler(forName: "molisDrop", contentWorld: world)
        view?.navigationDelegate = nil
        view?.stopLoading()
        web = nil
        arguments = ""
        continuation.resume(with: result)
    }

    func webView(_ webView: WKWebView, decidePolicyFor navigationAction: WKNavigationAction,
                 decisionHandler: @escaping @MainActor @Sendable (WKNavigationActionPolicy) -> Void) {
        decisionHandler(navigationAction.request.url?.absoluteString == "about:blank" && !arguments.isEmpty ? .allow : .cancel)
    }

    func webView(_ webView: WKWebView, didFinish navigation: WKNavigation!) {
        guard !arguments.isEmpty, web === webView else { return }
        let value = arguments
        arguments = ""
        webView.callAsyncJavaScript("return await window.molisDrop.perform(JSON.parse(request))",
                                     arguments: ["request":value], in: nil, in: world) { [weak self] result in
            guard let self else { return }
            if let failure { return finish(.failure(failure)) }
            guard case .success(let data as String) = result,
                  let decoded = try? JSONDecoder().decode(ModelReply.self, from: Data(data.utf8)) else {
                return finish(.failure(sent ? ModelFailure.interrupted : ModelFailure.unavailable))
            }
            if decoded.error != nil || !sent {
                finish(.failure(sent ? ModelFailure.invalidOutput : ModelFailure.unavailable))
            } else {
                finish(.success(decoded))
            }
        }
    }
    func webViewWebContentProcessDidTerminate(_ webView: WKWebView) { finish(.failure(ModelFailure.interrupted)) }
    func webView(_ webView: WKWebView, didFail navigation: WKNavigation!, withError error: Error) { finish(.failure(ModelFailure.interrupted)) }
    func webView(_ webView: WKWebView, didFailProvisionalNavigation navigation: WKNavigation!, withError error: Error) { finish(.failure(ModelFailure.unavailable)) }

    func userContentController(_ controller: WKUserContentController, didReceive message: WKScriptMessage,
                               replyHandler reply: @escaping @MainActor (Any?, String?) -> Void) {
        guard let web, web === message.webView, message.frameInfo.isMainFrame,
              let fields = message.body as? [String:Any], fields["v"] as? Int == 1, fields["id"] as? String == id,
              let kind = fields["kind"] as? String, operation != nil else { return reply(nil,"denied") }
        if kind == "hello" {
            guard !ready, fields["protocol"] as? Int == 5 else { return reply(nil,"version") }
            ready = true
            return reply(1,nil)
        }
        guard ready else { return reply(nil,"handshake") }
        switch kind {
        case "claim":
            guard !sent, let ticket = fields["ticket"] as? String, let receipt = try? grants.claim(ticket) else {
                return reply(nil,"denied")
            }
            reply(receipt,nil)
        case "release":
            if let stage = fields["stageId"] as? String { grants.revoke(stage) }
            reply(true,nil)
        case "stop":
            wire?.cancel()
            reply(true, nil)
        case "progress":
            guard let delta = fields["text"] as? String, sent else { return reply(nil,"invalid") }
            progress(delta)
            reply(true,nil)
        case "checkpoint":
            guard let text = fields["data"] as? String, text.utf8.count <= 12_000_000 else {
                failure = .limit
                return reply(nil,"limit")
            }
            Task {
                guard operation != nil else { return reply(nil, "stopped") }
                do {
                    try await checkpoint(Data(text.utf8))
                    reply(true,nil)
                } catch {
                    failure = .storage
                    reply(nil,"storage")
                }
            }
        case "send":
            guard !sent, failure == nil, fields["endpoint"] as? String == connection.endpoint,
                  let url = URL(string: connection.endpoint),
                  fields["scheme"] as? String == (connection.service == .anthropic ? "x-api-key" : "bearer"),
                  let headers = fields["headers"] as? [String:String],
                  headers.keys.allSatisfy({ $0 == "anthropic-version" }),
                  let body = fields["body"] as? String, body.utf8.count <= 2_000_000,
                  let json = try? JSONSerialization.jsonObject(with: Data(body.utf8)) as? [String:Any],
                  json["model"] as? String == connection.model, json["tools"] == nil,
                  let attachments = fields["attachments"] as? [[String:String]],
                  let payload = try? grants.consume(attachments, body:body) else {
                return reply(nil,"denied")
            }
            sent = true
            var request = URLRequest(url: url)
            request.httpMethod = "POST"
            request.httpBody = payload
            request.setValue("application/json", forHTTPHeaderField:"Content-Type")
            request.setValue("text/event-stream", forHTTPHeaderField:"Accept")
            for (name,value) in headers { request.setValue(value, forHTTPHeaderField:name) }
            wire = Task {
                defer { wire = nil }
                do {
                    try Task.checkCancellation()
                    try await transport.send(request,connection) { [weak self] line in
                        guard let self else { throw CancellationError() }
                        try await self.accept(line)
                    }
                    reply(sequence,nil)
                } catch {
                    failure = error as? ModelFailure ?? ((error as? URLError)?.code == .timedOut ? .timeout : .network)
                    reply(nil,"stopped")
                }
            }
        default: reply(nil,"unsupported")
        }
    }

    private func accept(_ frame: String) async throws {
        guard let web, operation != nil else { throw CancellationError() }
        let ack: Int = try await withCheckedThrowingContinuation { completion in
            web.callAsyncJavaScript("return window.molisDrop.frame(id,n,text)",
                arguments: ["id":id, "n":sequence, "text":frame], in:nil, in:world) { result in
                if case .success(let value as Int) = result { completion.resume(returning: value) }
                else { completion.resume(throwing: ModelFailure.invalidOutput) }
            }
        }
        guard ack == sequence + 1 else { throw ModelFailure.invalidOutput }
        sequence += 1
    }
}
