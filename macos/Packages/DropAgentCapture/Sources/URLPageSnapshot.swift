import AppKit
import Foundation
import WebKit

public protocol PageSnapshotting: Sendable {
    func snapshotPage(url: URL) async -> Data?
}

public struct NullPageSnapshot: PageSnapshotting {
    public init() {}
    public func snapshotPage(url: URL) async -> Data? { nil }
}

public struct URLPageSnapshot: PageSnapshotting {
    public init() {}

    public func snapshotPage(url: URL) async -> Data? {
        await SnapshotHost.capture(url: url)
    }
}

@MainActor
private enum SnapshotHost {
    // A bulk paste should not start a WebKit renderer per URL at once.
    private static var active = false
    private static var queued: [(UUID, CheckedContinuation<Bool, Never>)] = []

    static func capture(url: URL) async -> Data? {
        if active {
            let ticket = UUID()
            let acquired = await withTaskCancellationHandler {
                await withCheckedContinuation { queued.append((ticket, $0)) }
            } onCancel: {
                Task { @MainActor in
                    if let index = queued.firstIndex(where: { $0.0 == ticket }) {
                        queued.remove(at: index).1.resume(returning: false)
                    }
                }
            }
            guard acquired else { return nil }
        } else { active = true }
        defer {
            if queued.isEmpty { active = false }
            else { queued.removeFirst().1.resume(returning: true) }
        }
        guard !Task.isCancelled else { return nil }
        let configuration = WKWebViewConfiguration()
        configuration.websiteDataStore = .nonPersistent()
        let view = WKWebView(frame: NSRect(x: 0, y: 0, width: 1024, height: 640), configuration: configuration)
        let window = NSWindow(
            contentRect: view.frame,
            styleMask: .borderless,
            backing: .buffered,
            defer: false
        )
        window.isReleasedWhenClosed = false
        // WebKit needs backing and a layout size, but no ordered window. Even
        // negative screen coordinates may belong to an external display.
        window.contentView = view
        defer {
            view.stopLoading()
            view.navigationDelegate = nil
            window.contentView = nil
        }

        let waiter = LoadWaiter()
        view.navigationDelegate = waiter
        view.load(URLRequest(url: url, cachePolicy: .reloadIgnoringLocalCacheData, timeoutInterval: 8))
        // Keep the request timeout short. A cold, nonpersistent WebKit process
        // needs its own startup allowance, particularly under memory pressure.
        guard await waiter.wait(timeoutNanoseconds: 18_000_000_000) else { return nil }
        do { try await Task.sleep(nanoseconds: 250_000_000) } catch { return nil }

        let snapshot = SnapshotOnce()
        return await snapshot.render(view)
    }
}

@MainActor
private final class SnapshotOnce {
    private var continuation: CheckedContinuation<Data?, Never>?
    private var timeout: Task<Void, Never>?

    func render(_ view: WKWebView) async -> Data? {
        await withTaskCancellationHandler {
            await withCheckedContinuation { continuation in
                self.continuation = continuation
                timeout = Task { @MainActor [weak self] in
                    do { try await Task.sleep(for: .seconds(6)) } catch { return }
                    self?.finish(nil)
                }
                view.takeSnapshot(with: nil) { [weak self] image, _ in
                    guard let self, self.continuation != nil else { return }
                    guard let image, let tiff = image.tiffRepresentation,
                          let png = NSBitmapImageRep(data: tiff)?.representation(using: .png, properties: [:]) else {
                        finish(nil)
                        return
                    }
                    finish(png)
                }
            }
        } onCancel: {
            Task { @MainActor [weak self] in self?.finish(nil) }
        }
    }

    private func finish(_ data: Data?) {
        timeout?.cancel()
        timeout = nil
        continuation?.resume(returning: data)
        continuation = nil
    }
}

@MainActor
private final class LoadWaiter: NSObject, WKNavigationDelegate {
    private var continuation: CheckedContinuation<Bool, Never>?
    private var timeout: Task<Void, Never>?
    private var completed: Bool?

    func wait(timeoutNanoseconds: UInt64) async -> Bool {
        if let completed { return completed }
        return await withTaskCancellationHandler {
            await withCheckedContinuation { cont in
                continuation = cont
                timeout = Task { @MainActor [weak self] in
                    do { try await Task.sleep(nanoseconds: timeoutNanoseconds) } catch { return }
                    self?.finish(false)
                }
            }
        } onCancel: {
            Task { @MainActor [weak self] in self?.finish(false) }
        }
    }

    func webView(_ webView: WKWebView, didFinish navigation: WKNavigation!) { finish(true) }
    func webView(_ webView: WKWebView, didFail navigation: WKNavigation!, withError error: Error) { finish(false) }
    func webView(_ webView: WKWebView, didFailProvisionalNavigation navigation: WKNavigation!, withError error: Error) { finish(false) }
    func webViewWebContentProcessDidTerminate(_ webView: WKWebView) { finish(false) }

    private func finish(_ success: Bool) {
        guard completed == nil else { return }
        completed = success
        timeout?.cancel()
        timeout = nil
        continuation?.resume(returning: success)
        continuation = nil
    }
}
