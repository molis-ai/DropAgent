import Foundation

public struct ResultID: Hashable, Codable, Sendable, RawRepresentable {
    public var rawValue: String

    public init(rawValue: String) {
        self.rawValue = rawValue
    }

    public init() {
        self.rawValue = UUID().uuidString
    }
}

public enum ResultStatus: String, Codable, Sendable {
    case done
    case failed
}

public struct ModelUsage: Codable, Equatable, Sendable {
    public let input: Int?
    public let output: Int?
    public let total: Int?
    public init(input: Int?, output: Int?, total: Int?) {
        self.input = input
        self.output = output
        self.total = total
    }
}

public struct ResultRecord: Codable, Equatable, Sendable, Identifiable {
    public var id: ResultID
    public var sourceItemIDs: [ItemID]
    public var recipe: String
    public var title: String
    public var kind: ItemKind
    public var output: URL?
    /// Retain the owning workspace for failed attempts that have no deliverable.
    public var jobDirectory: URL?
    public var isolationShown: IsolationShown
    public var createdAt: Date
    public var status: ResultStatus
    public var failureReason: String?
    public var modelUsage: ModelUsage?

    public init(
        id: ResultID = ResultID(),
        sourceItemIDs: [ItemID],
        recipe: String,
        title: String,
        kind: ItemKind,
        output: URL? = nil,
        jobDirectory: URL? = nil,
        isolationShown: IsolationShown = .none,
        createdAt: Date = Date(),
        status: ResultStatus = .done,
        modelUsage: ModelUsage? = nil,
        failureReason: String? = nil
    ) {
        self.id = id
        self.sourceItemIDs = sourceItemIDs
        self.recipe = recipe
        self.title = title
        self.kind = kind
        self.output = output
        self.jobDirectory = jobDirectory
        self.isolationShown = isolationShown
        self.createdAt = createdAt
        self.status = status
        self.modelUsage = modelUsage
        self.failureReason = failureReason
    }

    public var timeLabel: String {
        let formatter = DateFormatter()
        formatter.dateFormat = "H:mm"
        return formatter.string(from: createdAt)
    }

    public static func uniqueTitle(_ base: String, among titles: [String]) -> String {
        if titles.contains(base) == false { return base }
        let ext = URL(fileURLWithPath: base).pathExtension
        let stem = ext.isEmpty ? base : String(base.dropLast(ext.count + 1))
        var n = 2
        while true {
            let candidate = ext.isEmpty ? "\(stem) \(n)" : "\(stem) \(n).\(ext)"
            if titles.contains(candidate) == false { return candidate }
            n += 1
        }
    }

    public func takeawayItem() -> Item {
        let url = output ?? URL(string: "molis-drop:unavailable")!
        return Item(
            id: ItemID(rawValue: id.rawValue),
            kind: kind,
            title: title,
            sourceURL: url,
            parts: output.map { [ItemPart(name: title, url: $0)] } ?? [],
            status: status == .done ? .done : .failed,
            recipe: recipe,
            output: output,
            isolationShown: isolationShown,
            createdAt: createdAt,
            failureReason: failureReason
        )
    }
}
