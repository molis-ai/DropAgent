import CryptoKit
import Foundation
import Security

enum ModelProtocol: String, CaseIterable, Codable, Identifiable, Sendable {
    case chat = "openai-compatible"
    case responses = "openai-responses"
    case anthropic = "anthropic-compatible"

    var id: String { rawValue }
    var title: String {
        switch self {
        case .chat: "OpenAI Chat Completions"
        case .responses: "OpenAI Responses"
        case .anthropic: "Anthropic Messages"
        }
    }

    var example: String {
        switch self {
        case .chat: "https://api.openai.com/v1/chat/completions"
        case .responses: "https://api.openai.com/v1/responses"
        case .anthropic: "https://api.anthropic.com/v1/messages"
        }
    }
}

struct ModelConnection: Codable, Identifiable, Equatable, Sendable {
    var id = UUID()
    var revision = UUID()
    var credential = UUID()
    var name = ""
    var service = ModelProtocol.chat
    var endpoint = ModelProtocol.chat.example
    var model = ""
    var checked: Date?

    var host: String { URL(string: endpoint)?.host ?? "" }
    var displayName: String { name.isEmpty ? model : name }
    var valid: Bool {
        guard let target = URLComponents(string: endpoint), target.scheme == "https",
              let host = target.host?.lowercased(), host.contains("."), host.utf8.count <= 253,
              host.split(separator: ".").last?.first?.isLetter == true,
              ![".local", ".internal", ".localhost", ".lan", ".home", ".arpa"].contains(where: host.hasSuffix),
              host.range(of: #"^[a-z0-9.-]+$"#, options: .regularExpression) != nil,
              target.user == nil, target.password == nil, target.fragment == nil, target.query == nil,
              !target.path.isEmpty, target.url?.absoluteString == endpoint, endpoint.count < 1024,
              !model.isEmpty, model.count <= 200, name.count <= 80,
              !model.contains(where: \.isNewline), !name.contains(where: \.isNewline)
        else { return false }
        return true
    }
}

enum ModelFailure: String, Error, LocalizedError, Sendable {
    case invalid, keychain, unavailable, interrupted, permission, timeout, rateLimit, refused, network, invalidOutput, storage, busy, limit
    var errorDescription: String? {
        let zh = switch self {
        case .invalid: "检查 HTTPS 端点、模型 ID 和密钥。更换服务地址必须重新输入密钥。"
        case .keychain: "无法访问模型密钥，请解锁钥匙串或重新配置。"
        case .unavailable: "内置 Prologue 资源缺失或不兼容，请检查应用版本。"
        case .interrupted: "上次请求结果未知，可能已计费。未自动重发。"
        case .permission: "服务拒绝了密钥或模型，请核对配置和权限。"
        case .timeout: "等待模型超时，可能已计费。未自动重发。"
        case .rateLimit: "请求受限或额度不足，请检查服务账户后重试。"
        case .refused: "服务拒绝请求，请核对模型 ID、协议和材料长度。"
        case .network: "连接中断或服务不可用。请求可能已计费，未自动重发。"
        case .invalidOutput: "回复为空、被截断、拒答或不符合动作要求，请核对后再试。"
        case .storage: "本机记录未能保存。检查磁盘和钥匙串，未重新请求模型。"
        case .busy: "正在处理上一项请求，请先等待或停止。"
        case .limit: "内容超过上限，请减少材料或新建对话。"
        }
        let en = switch self {
        case .invalid: "Check the HTTPS endpoint, model ID and key. Re-enter your key if you changed the endpoint."
        case .keychain: "Unlock Keychain or update this connection."
        case .unavailable: "The embedded Prologue runtime is missing or incompatible."
        case .interrupted, .network, .timeout: "Response interrupted. Charges are possible. Nothing was resent."
        case .permission: "Check your key and model access."
        case .rateLimit: "Check rate limits and available credit."
        case .refused: "Check the endpoint, model ID and input size."
        case .invalidOutput: "The reply was incomplete, refused or invalid."
        case .storage: "Could not save locally. Check storage and Keychain. Nothing was resent."
        case .busy: "Wait for the current request or stop it first."
        case .limit: "Reduce the selection or start a new conversation."
        }
        return AppLanguage.systemIsChinese ? zh : en
    }
}

/// The model secret and the storage key have separate accounts. Configuration
/// files contain references only. A modified address cannot reuse a stored key.
actor ModelVault {
    static let shared = ModelVault()
    private let service: String
    private init() {
        let base = (Bundle.main.bundleIdentifier ?? "local.dropagent.development") + ".prologue"
        #if DEBUG
        service = CommandLine.arguments.contains("--e2e") ? base + ".test." + UUID().uuidString : base
        #else
        service = base
        #endif
    }
    #if DEBUG
    func clearDiagnosticHistoryKey() throws {
        guard CommandLine.arguments.contains("--e2e"), service.contains(".test.") else { throw ModelFailure.invalid }
        let result = SecItemDelete(query("history-encryption-v1") as CFDictionary)
        guard result == errSecSuccess || result == errSecItemNotFound else { throw ModelFailure.keychain }
    }
    #endif
    private struct Secret: Codable { let endpoint: String; let token: String }
    private func query(_ account: String) -> [String: Any] {
        [kSecClass as String: kSecClassGenericPassword, kSecAttrService as String: service,
         kSecAttrAccount as String: account, kSecAttrSynchronizable as String: false]
    }

    private func load(_ account: String) throws -> Data? {
        var options = query(account)
        options[kSecReturnData as String] = true
        var object: CFTypeRef?
        let code = SecItemCopyMatching(options as CFDictionary, &object)
        if code == errSecItemNotFound { return nil }
        guard code == errSecSuccess, let bytes = object as? Data else { throw ModelFailure.keychain }
        return bytes
    }

    private func insert(_ account: String, bytes: Data) throws {
        var options = query(account)
        options[kSecValueData as String] = bytes
        options[kSecAttrAccessible as String] = kSecAttrAccessibleWhenUnlockedThisDeviceOnly
        guard SecItemAdd(options as CFDictionary, nil) == errSecSuccess else { throw ModelFailure.keychain }
    }

    func add(_ connection: ModelConnection, token: String) throws {
        guard connection.valid, !token.isEmpty, token.utf8.count < 8192,
              token.utf8.allSatisfy({ 33...126 ~= $0 }) else { throw ModelFailure.invalid }
        try insert(connection.credential.uuidString, bytes: JSONEncoder().encode(Secret(endpoint: connection.endpoint, token: token)))
    }

    func remove(_ id: UUID) throws {
        let status = SecItemDelete(query(id.uuidString) as CFDictionary)
        guard status == errSecSuccess || status == errSecItemNotFound else { throw ModelFailure.keychain }
    }

    func authorize(_ request: URLRequest, connection: ModelConnection) throws -> URLRequest {
        guard connection.valid, request.url?.absoluteString == connection.endpoint,
              let bytes = try load(connection.credential.uuidString),
              let value = try? JSONDecoder().decode(Secret.self, from: bytes),
              value.endpoint == connection.endpoint else { throw ModelFailure.keychain }
        var signed = request
        if connection.service == .anthropic { signed.setValue(value.token, forHTTPHeaderField: "x-api-key") }
        else { signed.setValue("Bearer " + value.token, forHTTPHeaderField: "Authorization") }
        return signed
    }

    private func storageKey(create: Bool) throws -> SymmetricKey {
        let id = "history-encryption-v1"
        if let bytes = try load(id) { return SymmetricKey(data: bytes) }
        guard create else { throw ModelFailure.storage }
        let key = SymmetricKey(size: .bits256)
        try insert(id, bytes: key.withUnsafeBytes { Data($0) })
        return key
    }

    func write(_ data: Data, to file: URL) throws {
        try Task.checkCancellation()
        let key = try storageKey(create: !FileManager.default.fileExists(atPath: file.path))
        guard let box = try AES.GCM.seal(data, using: key, authenticating: Data(file.lastPathComponent.utf8)).combined
        else { throw ModelFailure.storage }
        try FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true,
                                                attributes: [.posixPermissions: 0o700])
        try Task.checkCancellation()
        try box.write(to: file, options: .atomic)
    }

    func read(_ file: URL) throws -> Data? {
        guard FileManager.default.fileExists(atPath: file.path) else { return nil }
        return try AES.GCM.open(AES.GCM.SealedBox(combined: Data(contentsOf: file)), using: storageKey(create: false),
                                authenticating: Data(file.lastPathComponent.utf8))
    }
}
