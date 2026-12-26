import Foundation

public struct ModelMessage: Codable, Sendable, Equatable {
    public enum Role: String, Codable, Sendable { case system, user, assistant }
    public let role: Role
    public let text: String

    public init(_ role: Role, _ text: String) {
        self.role = role
        self.text = text
    }
}

public struct ModelReply: Codable, Sendable {
    public let text: String
    public let session: String?
    public let run: String?
    public let input: Int?
    public let output: Int?
    public let total: Int?
    public let error: String?

    public init(text: String) {
        self.text = text
        session = nil
        run = nil
        input = nil
        output = nil
        total = nil
        error = nil
    }
}

/// The only authority Job receives. No credentials or command lines.
public struct ModelExecution: Sendable {
    public typealias Execute = @Sendable (_ messages: [ModelMessage], _ extraction: String?, _ attempt: UUID, _ images: [Data]) async throws -> ModelReply
    public let connection: UUID
    public let revision: UUID
    public let name: String
    public let sendImages: Bool
    public let persistReply: @Sendable (UUID, Data) async throws -> Void
    public let discard: @Sendable (UUID) async -> Void
    public let execute: Execute

    public init(connection: UUID, revision: UUID, name: String, sendImages: Bool = false,
                persistReply: @escaping @Sendable (UUID, Data) async throws -> Void = { _,_ in },
                discard: @escaping @Sendable (UUID) async -> Void = { _ in },
                execute: @escaping Execute) {
        self.connection = connection
        self.revision = revision
        self.sendImages = sendImages
        self.name = name
        self.persistReply = persistReply
        self.discard = discard
        self.execute = execute
    }
}
