import AppKit
import Darwin
import MolisDropIngest

@main
enum MolisDropMain {
    static func main() {
        if CommandLine.arguments.contains("--background") {
            let args = Set(CommandLine.arguments)
            let modes: Set<String> = ["--model-only", "--ui-only", "--workbench-only", "--wheel-only", "--live-runtime", "--stability-only", "--interruption-fixture"]
            let forbidden: Set<String> = ["--panel-only", "--capture", "--workbench-review"]
            guard (args.contains("--preview") || (args.contains("--e2e") && !modes.isDisjoint(with: args))),
                  args.isDisjoint(with: forbidden) else {
                fputs("This check requires a foreground window. No UI was opened.\n", stderr)
                exit(2)
            }
        }
        if CommandLine.arguments.contains("--preview") {
            MainActor.assumeIsolated {
                PanelPreview.run()
            }
            return
        }
        if CommandLine.arguments.contains("--e2e") {
            MainActor.assumeIsolated {
                AppE2E.run()
            }
            return
        }
        if CommandLine.arguments.contains("--capture") {
            PageAdmit.freezeFrontBrowser()
            MolisDropPaths.prepareDiagnostics("capture")
        }
        // Launch Services normally forwards repeated opens. A direct binary
        // launch can still race another writer or mislabel an active job as interrupted.
        guard let lease = WorkspaceLease(MolisDropPaths.root) else {
            fputs("molis-drop is already running for this workspace.\n", stderr)
            return
        }
        defer { withExtendedLifetime(lease) {} }
        let app = NSApplication.shared
        let delegate = AppDelegate()
        app.delegate = delegate
        app.setActivationPolicy(.accessory)
        app.run()
    }
}

/// The OS releases this lease on both normal quit and abrupt process exit.
final class WorkspaceLease {
    private let directory: Int32

    init?(_ root: URL) {
        try? FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        let fd = open(root.path, O_RDONLY | O_DIRECTORY | O_CLOEXEC)
        if fd >= 0, flock(fd, LOCK_EX | LOCK_NB) == -1, errno == EWOULDBLOCK {
            close(fd)
            return nil
        }
        // An unavailable data directory is reported by the store, which can
        // still hold staged edits until access is restored.
        directory = fd
    }

    deinit { if directory >= 0 { close(directory) } }
}
