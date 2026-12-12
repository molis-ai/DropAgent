import AppKit
import DropAgentIngest
import Foundation

extension AppSession {
    static let captureFailedCopy = PageAdmitCopy.needAccessibility

    func prepareCapture() {
        guard !captureInFlight else { return }
        lastCaptureToken = PageAdmitToken.snapshot()
        isCapturing = true
        errorText = nil
        offerPrivacySettings = false
        offerCaptureRetry = false
        aiTab = .work
    }

    func captureCurrentPage(token: PageAdmitToken) async {
        guard !captureInFlight else { return }
        lastCaptureToken = token
        isCapturing = true
        errorText = nil
        offerPrivacySettings = false
        offerCaptureRetry = false
        aiTab = .work
        await captureCurrentPage()
    }

    func captureCurrentPage() async {
        guard !captureInFlight else { return }
        guard authorizingID == nil else {
            isCapturing = false
            return
        }
        if isCapturing == false {
            prepareCapture()
        }
        captureInFlight = true
        let canFollow = importFocus()
        defer { captureInFlight = false; isCapturing = false; refresh() }
        let token = lastCaptureToken ?? .snapshot()
        let isCLI = ProcessInfo.processInfo.arguments.contains("--capture")
        if isCLI == false {
            let decision = await PageAdmit.decideOffMain(token: token)
            if decision.proceed == false {
                if decision.promptAccessibility {
                    PageAdmit.requestTrustIfNeeded()
                }
                errorText = captureCopy(decision)
                offerPrivacySettings = decision.offerPrivacySettings
                offerCaptureRetry = true
                aiTab = .work
                isCapturing = false
                return
            }
        }
        do {
            let item = try await ingest.admitCurrentPage(token: token, selecting: false)
            guard canFollow(), !stageEditing, !settingsOpen, !otherOpen, shortcutDraft == nil,
                  !selectedItems.contains(where: { $0.status == .confirm }) else { return }
            resignStageEditor()
            paneFocus = .input
            comparingResult = false
            folderPreviewURL = nil
            if !shelfQuery.isEmpty { spotlight.setText("") }
            shelf.setSelection([item.id])
            syncConfirmDrafts()
            errorText = nil
            offerPrivacySettings = false
            offerCaptureRetry = false
            aiTab = .work
        } catch {
            let failed = await PageAdmit.failureOffMain(token: token)
            errorText = captureCopy(failed)
            offerPrivacySettings = failed.offerPrivacySettings
            offerCaptureRetry = true
            aiTab = .work
        }
        isCapturing = false
    }

    func captureCopy(_ decision: PageAdmitDecision) -> String {
        let message = decision.message
        if message == PageAdmitCopy.noBrowser, hotKeyCaptureOK {
            let key = prefs.captureHotKey.label
            return Copy.t(
                "没读到当前页。把 Safari、Chrome 或 Edge 放到最前面，再按 \(key)。",
                "No current page. Bring Safari, Chrome, or Edge to the front, then press \(key)."
            )
        }
        switch message {
        case PageAdmitCopy.noBrowser:
            return Copy.t(message, "Bring a Safari, Chrome or Edge page to the front, then try again.")
        case PageAdmitCopy.needAccessibility, PageAdmitCopy.needAccessibilityRetry:
            return Copy.t(message, "Click Authorize, enable Accessibility for this app in System Settings, then retry.")
        default:
            if decision.offerPrivacySettings {
                return Copy.t(message, "Click Authorize to allow this app to control your browser, then retry.")
            }
            return Copy.t(message, "Couldn’t read the page address. Show the address bar on a web page and retry.")
        }
    }
}
