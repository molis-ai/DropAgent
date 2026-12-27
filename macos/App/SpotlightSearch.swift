import AppKit
import Darwin
import Foundation

struct SpotlightHit: Identifiable, Equatable {
    var id: String { path }
    var url: URL
    var name: String
    var path: String
    var folder: Bool
}

@MainActor
final class SpotlightSearch: ObservableObject {
    @Published var text = ""
    @Published var hits: [SpotlightHit] = []
    @Published var gathering = false

    private var debounce: Task<Void, Never>?
    private var generation = 0

    var isActive: Bool {
        text.trimmingCharacters(in: .whitespacesAndNewlines).count >= 2
    }

    func setText(_ value: String) {
        stop()
        text = value
        let trimmed = value.trimmingCharacters(in: .whitespacesAndNewlines)
        guard trimmed.count >= 2 else { return }
        debounce = Task { @MainActor in
            try? await Task.sleep(nanoseconds: 160_000_000)
            guard Task.isCancelled == false else { return }
            await start(trimmed)
        }
    }

    func stop() {
        debounce?.cancel()
        debounce = nil
        generation += 1
        hits = []
        gathering = false
    }

    nonisolated static func spotlightQuery(for raw: String) -> String {
        let escaped = raw
            .replacingOccurrences(of: "\\", with: "\\\\")
            .replacingOccurrences(of: "\"", with: "\\\"")
        return "kMDItemDisplayName == \"*\(escaped)*\"cd || kMDItemFSName == \"*\(escaped)*\"cd"
    }

    nonisolated static func collect(query: String, roots: [URL], limit: Int = 24, indexRoot: URL? = nil) -> [SpotlightHit] {
        var byPath: [String: SpotlightHit] = [:]
        for path in indexRoot.map({ mdfindPaths(query: query, root: $0, limit: limit) }) ?? [] {
            if Task.isCancelled { return [] }
            if let hit = hit(fromPath: path) {
                byPath[hit.path] = hit
            }
            if byPath.count >= limit { break }
        }
        if byPath.count < limit {
            for hit in walk(query: query, roots: roots, limit: limit) {
                byPath[hit.path] = hit
                if byPath.count >= limit { break }
            }
        }
        let needle = normalize(query)
        return byPath.values.sorted { lhs, rhs in
            let lName = normalize(lhs.name)
            let rName = normalize(rhs.name)
            let lStart = lName.hasPrefix(needle)
            let rStart = rName.hasPrefix(needle)
            if lStart != rStart { return lStart && !rStart }
            if lhs.name.count != rhs.name.count { return lhs.name.count < rhs.name.count }
            return lhs.name.localizedStandardCompare(rhs.name) == .orderedAscending
        }
    }

    private func start(_ raw: String) async {
        let gen = generation
        gathering = true
        let test = CommandLine.arguments.contains("--e2e") || CommandLine.arguments.contains("--preview")
        let roots = test ? [MolisDropPaths.root.appendingPathComponent("SearchBox")] : Self.defaultRoots()
        let index = test ? roots.first : FileManager.default.homeDirectoryForCurrentUser
        let lookup = Task.detached(priority: .userInitiated) {
            SpotlightSearch.collect(query: raw, roots: roots, indexRoot: index)
        }
        let found = await withTaskCancellationHandler { await lookup.value } onCancel: { lookup.cancel() }
        guard !Task.isCancelled, generation == gen else { return }
        hits = found
        gathering = false
    }

    nonisolated static func defaultRoots() -> [URL] {
        let fm = FileManager.default
        let home = fm.homeDirectoryForCurrentUser
        var roots = ["Desktop", "Documents", "Downloads", "Pictures", "Movies"].map {
            home.appendingPathComponent($0, isDirectory: true)
        }
        let iCloud = home.appendingPathComponent("Library/Mobile Documents/com~apple~CloudDocs", isDirectory: true)
        roots.append(iCloud)
        return roots.filter { fm.fileExists(atPath: $0.path) }
    }

    nonisolated private static func normalize(_ value: String) -> String {
        value.folding(options: [.caseInsensitive, .diacriticInsensitive], locale: .current)
    }

    nonisolated private static func mdfindPaths(query: String, root: URL, limit: Int) -> [String] {
        guard !Task.isCancelled else { return [] }
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/usr/bin/mdfind")
        process.arguments = ["-0", "-onlyin", root.path, spotlightQuery(for: query)]
        let out = Pipe()
        process.standardOutput = out
        process.standardError = FileHandle.nullDevice
        do { try process.run() } catch { return [] }
        let reader = out.fileHandleForReading
        defer {
            if process.isRunning { process.terminate() }
            try? reader.close()
        }
        let end = ProcessInfo.processInfo.systemUptime + 3
        var descriptor = pollfd(fd: reader.fileDescriptor, events: Int16(POLLIN), revents: 0)
        var buffer = [UInt8](repeating: 0, count: 8192)
        var paths = [String]()
        var pending = Data()
        while !Task.isCancelled && ProcessInfo.processInfo.systemUptime < end && paths.count < limit * 3 {
            let ready = poll(&descriptor, 1, 80)
            if ready == 0 { continue }
            if ready < 0 { break }
            let size = Darwin.read(descriptor.fd, &buffer, buffer.count)
            guard size > 0 else { break }
            pending.append(contentsOf: buffer.prefix(size))
            while let end = pending.firstIndex(of: 0) {
                if let path = String(data: pending[..<end], encoding: .utf8), !path.isEmpty { paths.append(path) }
                pending.removeSubrange(...end)
            }
        }
        return paths
    }

    nonisolated private static let skipNames: Set<String> = [
        "Library", "node_modules", ".git", ".build", "DerivedData",
        "Pods", ".Trash", "Application Support", "Containers",
    ]

    nonisolated private static func walk(query: String, roots: [URL], limit: Int) -> [SpotlightHit] {
        let fm = FileManager.default
        let needle = normalize(query)
        var hits: [SpotlightHit] = []
        for root in roots {
            guard hits.count < limit else { break }
            guard let enumerator = fm.enumerator(
                at: root,
                includingPropertiesForKeys: [.isDirectoryKey],
                options: [.skipsHiddenFiles, .skipsPackageDescendants]
            ) else { continue }
            let rootCount = root.pathComponents.count
            while let url = enumerator.nextObject() as? URL {
                if Task.isCancelled { return [] }
                if hits.count >= limit { break }
                let name = url.lastPathComponent
                let values = try? url.resourceValues(forKeys: [.isDirectoryKey])
                let isDir = values?.isDirectory == true
                if isDir, skipNames.contains(name) {
                    enumerator.skipDescendants()
                    continue
                }
                let depth = url.pathComponents.count - rootCount
                if depth > 6 {
                    if isDir { enumerator.skipDescendants() }
                    continue
                }
                if normalize(name).contains(needle) {
                    hits.append(
                        SpotlightHit(url: url, name: name, path: url.path, folder: isDir)
                    )
                }
            }
        }
        return hits
    }

    nonisolated static func hit(fromPath path: String) -> SpotlightHit? {
        if path.contains("/.Trash/") || path.contains("/.Trashes/") { return nil }
        let url = URL(fileURLWithPath: path)
        let name = url.lastPathComponent
        if name.hasPrefix(".") { return nil }
        var isDir: ObjCBool = false
        guard FileManager.default.fileExists(atPath: path, isDirectory: &isDir) else { return nil }
        return SpotlightHit(url: url, name: name, path: path, folder: isDir.boolValue)
    }
}
