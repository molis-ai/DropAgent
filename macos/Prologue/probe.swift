import WebKit
import AppKit
@MainActor final class Probe: NSObject, WKScriptMessageHandler {
    var expected = 0
    func userContentController(_ controller: WKUserContentController, didReceive message: WKScriptMessage) {
        guard message.body as? Int == expected else { print("FAIL",message.body); exit(1) }
        if expected % 30 == 0 { print(Date(), "PASS",expected); fflush(nil) }
        if expected == 300 { exit(0) }
        expected += 1
    }
}
let app = NSApplication.shared
app.setActivationPolicy(.prohibited)
let configuration = WKWebViewConfiguration()
configuration.websiteDataStore = .nonPersistent()
configuration.preferences.inactiveSchedulingPolicy = .none
let world = WKContentWorld.world(name: "PrologueProbe")
let receiver = Probe()
configuration.userContentController.add(receiver, contentWorld: world, name: "probe")
let code = try String(contentsOfFile:CommandLine.arguments[1], encoding:.utf8)
configuration.userContentController.addUserScript(WKUserScript(source:code, injectionTime:.atDocumentEnd, forMainFrameOnly:true, in:world))
let web = WKWebView(frame:.zero,configuration:configuration)
web.loadHTMLString("<meta http-equiv='Content-Security-Policy' content=\"default-src 'none'\">",baseURL:nil)
DispatchQueue.main.asyncAfter(deadline:.now()+345) { print("timeout");exit(2) }
app.run()
