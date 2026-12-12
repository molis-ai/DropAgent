import Foundation

public enum ShelfError: Error, Equatable, Sendable {
    case emptyParts
    case missingItem
    case runningLocked
    case changedSelection
}

private struct ShelfDocument: Codable {
    var items: [Item]
    var results: [ResultRecord]
    // Part of the same atomic write as .running, never a live result.
    var ifInterrupted: ResultRecord?
}

public final class ShelfStore: @unchecked Sendable {
    private let lock = NSLock()
    // Take the snapshot *after* acquiring the writer lock. A slow older write
    // can otherwise replace a newer atomic file after concurrent admission.
    private let writer = NSLock()
    private var writeFailed = false
    private var unreadable = false
    private var ordered: [Item] = []
    private var artifacts: [ResultRecord] = []
    private var ifInterrupted: ResultRecord?
    private var selectionIDs: Set<ItemID> = []
    private let fileURL: URL
    public var onChange: (@Sendable () -> Void)?

    public init(fileURL: URL) {
        self.fileURL = fileURL
    }

    public var hasUnsavedChanges: Bool { writer.withLock { writeFailed || unreadable } }

    public func items() -> [Item] {
        lock.lock()
        defer { lock.unlock() }
        return ordered
    }

    public func results() -> [ResultRecord] {
        lock.lock()
        defer { lock.unlock() }
        return artifacts
    }

    public func result(id: ResultID) -> ResultRecord? {
        lock.lock()
        defer { lock.unlock() }
        return artifacts.first { $0.id == id }
    }

    public func item(id: ItemID) -> Item? {
        lock.lock()
        defer { lock.unlock() }
        return ordered.first { $0.id == id }
    }

    public var selection: Set<ItemID> {
        lock.lock()
        defer { lock.unlock() }
        return selectionIDs
    }

    public func selectedItems() -> [Item] {
        lock.lock()
        defer { lock.unlock() }
        return ordered.filter { selectionIDs.contains($0.id) }
    }

    @discardableResult
    public func add(_ item: Item) throws -> Item {
        try add(contentsOf: [item])
        return item
    }

    public func add(contentsOf batch: [Item], selecting: Bool = true) throws {
        guard !batch.isEmpty else { return }
        guard batch.allSatisfy({ !$0.parts.isEmpty }) else { throw ShelfError.emptyParts }
        lock.lock()
        ordered.insert(contentsOf: batch.reversed(), at: 0)
        if selecting { selectionIDs = Set(batch.map(\.id)) }
        lock.unlock()
        persist()
        notify()
    }

    public func remove(ids: [ItemID], beforeRemoving: () throws -> Void = {}) throws {
        lock.lock()
        for id in ids {
            if let existing = ordered.first(where: { $0.id == id }), existing.status == .running {
                lock.unlock()
                throw ShelfError.runningLocked
            }
        }
        do { try beforeRemoving() }
        catch { lock.unlock(); throw error }
        ordered.removeAll { ids.contains($0.id) }
        selectionIDs.subtract(ids)
        lock.unlock()
        persist()
        notify()
    }

    @discardableResult
    public func addResult(_ record: ResultRecord) -> ResultRecord {
        lock.lock()
        artifacts.insert(record, at: 0)
        lock.unlock()
        persist()
        notify()
        return record
    }

    public func removeResults(ids: [ResultID]) {
        lock.lock()
        artifacts.removeAll { ids.contains($0.id) }
        lock.unlock()
        persist()
        notify()
    }

    public func patchResult(id: ResultID, mutate: (inout ResultRecord) -> Void) {
        lock.lock()
        guard let index = artifacts.firstIndex(where: { $0.id == id }) else {
            lock.unlock()
            return
        }
        mutate(&artifacts[index])
        lock.unlock()
        persist()
        notify()
    }

    public func patch(id: ItemID, mutate: (inout Item) -> Void) throws {
        lock.lock()
        guard let index = ordered.firstIndex(where: { $0.id == id }) else {
            lock.unlock()
            throw ShelfError.missingItem
        }
        mutate(&ordered[index])
        lock.unlock()
        persist()
        notify()
    }

    /// A recipe replaces the whole draft. Without one, only discard drafts
    /// outside the selection (e.g. after a filter change).
    public func updateConfirmations(_ ids: Set<ItemID>, recipe: String? = nil) {
        let changed = lock.withLock {
            var changed = false
            for i in ordered.indices {
                if ids.contains(ordered[i].id) {
                    guard let recipe, ordered[i].status != .running, ordered[i].status != .done,
                          ordered[i].status != .confirm || ordered[i].recipe != recipe else { continue }
                    ordered[i].status = .confirm
                    ordered[i].recipe = recipe
                } else if ordered[i].status == .confirm {
                    ordered[i].status = .idle
                    ordered[i].recipe = nil
                } else { continue }
                changed = true
            }
            return changed
        }
        if changed { persist(); notify() }
    }

    /// Check the whole batch and change it as a single transition, before copying
    /// anything or starting a process. Only one job owns shelf inputs at a time.
    public func beginJob(_ items: [Item], recipe: String, isolation: IsolationShown,
                         ifInterrupted recovery: ResultRecord? = nil) throws {
        try lock.withLock {
            guard !ordered.contains(where: { $0.status == .running }) else { throw ShelfError.runningLocked }
            let indexes = try matchingIndexes(items)
            ifInterrupted = recovery
            for i in indexes {
                ordered[i].status = .running
                ordered[i].recipe = recipe
                ordered[i].event = "复制到 input/ 与 work/"
                ordered[i].isolationShown = isolation
                ordered[i].failureReason = nil
            }
        }
        persist()
        notify()
    }

    private func matchingIndexes(_ items: [Item]) throws -> [Int] {
        try items.map { item in
            guard let i = ordered.firstIndex(where: { $0.id == item.id }) else { throw ShelfError.missingItem }
            guard ordered[i] == item, !item.isAwaitingPage else { throw ShelfError.changedSelection }
            return i
        }
    }

    public func markSent(_ items: [Item]) throws {
        guard !items.isEmpty else { return }
        try lock.withLock {
            let indexes = try matchingIndexes(items)
            guard indexes.allSatisfy({ ordered[$0].status != .running }) else { throw ShelfError.runningLocked }
            for i in indexes {
                ordered[i].isolationShown = .tui
                if ordered[i].status != .done {
                    ordered[i].status = .sent
                    ordered[i].recipe = nil
                    ordered[i].event = ""
                }
            }
        }
        persist()
        notify()
    }

    /// Detailed activity is logged by Job. Do not rewrite the entire shelf for
    /// each token, page or progress update.
    public func reportProgress(_ event: String, for ids: Set<ItemID>) {
        let changed = lock.withLock {
            var changed = false
            for i in ordered.indices where ids.contains(ordered[i].id) && ordered[i].status == .running {
                if ordered[i].event == event { continue }
                ordered[i].event = event
                changed = true
            }
            return changed
        }
        if changed { notify() }
    }

    public func finishJob(_ items: [Item], result: ResultRecord?) {
        lock.withLock {
            for item in items {
                guard let i = ordered.firstIndex(where: { $0.id == item.id }), ordered[i].status == .running else { continue }
                ordered[i].status = .idle
                ordered[i].recipe = nil
                ordered[i].event = item.kind == .web ? item.event : ""
                ordered[i].failureReason = nil
                ordered[i].output = nil
                ordered[i].isolationShown = .none
            }
            ifInterrupted = nil
            if let result { artifacts.insert(result, at: 0) }
        }
        persist()
        notify()
    }

    public func toggleSelect(id: ItemID, command: Bool) {
        lock.lock()
        if command {
            if selectionIDs.contains(id) {
                selectionIDs.remove(id)
            } else {
                selectionIDs.insert(id)
            }
        } else if selectionIDs.count == 1, selectionIDs.contains(id) {
            selectionIDs = []
        } else {
            selectionIDs = [id]
        }
        lock.unlock()
        notify()
    }

    public func setSelection(_ ids: Set<ItemID>) {
        lock.lock()
        selectionIDs = ids
        lock.unlock()
        notify()
    }

    public func moveSelection(offset: Int) {
        lock.lock()
        defer {
            lock.unlock()
            notify()
        }
        guard !ordered.isEmpty else {
            selectionIDs = []
            return
        }
        let current = ordered.firstIndex { selectionIDs.contains($0.id) } ?? (offset > 0 ? -1 : ordered.count)
        let next = min(max(current + offset, 0), ordered.count - 1)
        selectionIDs = [ordered[next].id]
    }

    public enum Recovery: Equatable, Sendable {
        case clean, interrupted, backedUp(URL), unreadable
    }

    @discardableResult
    public func load() -> Recovery {
        writer.lock()
        defer { writer.unlock() }
        let retrying = unreadable
        var document = ShelfDocument(items: [], results: [])
        var recovery = Recovery.clean
        do {
            let data = try Data(contentsOf: fileURL)
            if let saved = try? JSONDecoder().decode(ShelfDocument.self, from: data) {
                document = saved
            } else if let legacy = try? JSONDecoder().decode([Item].self, from: data) {
                document.items = legacy
            } else {
                let backup = fileURL.deletingLastPathComponent().appendingPathComponent("shelf-recovery-\(UUID().uuidString).json")
                try FileManager.default.moveItem(at: fileURL, to: backup)
                recovery = .backedUp(backup)
            }
        } catch CocoaError.fileReadNoSuchFile {
            // First launch.
        } catch {
            unreadable = true
            return .unreadable
        }
        unreadable = false
        var recoveredDraft = false
        if let record = document.ifInterrupted, record.status == .failed, record.output == nil,
           record.jobDirectory != nil, !record.sourceItemIDs.isEmpty,
           Set(document.items.filter({ $0.status == .running }).map(\.id)) == Set(record.sourceItemIDs),
           !document.results.contains(where: { $0.id == record.id }) {
            document.results.insert(record, at: 0)
        }
        for i in document.items.indices {
            var item = document.items[i]
            if item.status == .running || item.status == .confirm {
                let interrupted = item.status == .running
                item.status = interrupted ? .failed : .idle
                item.failureReason = interrupted ? "上次处理已中断，请重新选择动作。" : nil
                item.isolationShown = .none
                item.recipe = nil
                if !item.isAwaitingPage { item.event = "" }
                if interrupted { recovery = .interrupted }
                else { recoveredDraft = true }
            }
            if item.isAwaitingPage {
                item.event = "抓取已中断"
                recovery = .interrupted
            }
            document.items[i] = item
        }
        lock.withLock {
            // A retry may follow new admissions while a disconnected volume was unavailable.
            if retrying && (!ordered.isEmpty || !artifacts.isEmpty) {
                let newer = Set(ordered.map(\.id))
                let newerResults = Set(artifacts.map(\.id))
                document.items = ordered + document.items.filter { !newer.contains($0.id) }
                document.results = artifacts + document.results.filter { !newerResults.contains($0.id) }
            }
            if !retrying { ifInterrupted = nil }
            ordered = document.items
            artifacts = document.results
            selectionIDs = []
        }
        if recovery == .interrupted || recoveredDraft { writeSnapshot() }
        return recovery
    }

    public func retrySave() {
        if writer.withLock({ unreadable }) { load() }
        persist()
        notify()
    }

    public func persist() {
        writer.withLock { writeSnapshot() }
    }

    private func writeSnapshot() {
        guard !unreadable else { return }
        let document = lock.withLock { ShelfDocument(items: ordered, results: artifacts, ifInterrupted: ifInterrupted) }
        do {
            try FileManager.default.createDirectory(at: fileURL.deletingLastPathComponent(), withIntermediateDirectories: true)
            try JSONEncoder().encode(document).write(to: fileURL, options: .atomic)
            writeFailed = false
        } catch {
            writeFailed = true
        }
    }

    private func notify() {
        onChange?()
    }
}
