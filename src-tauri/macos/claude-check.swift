import AppKit
import Darwin
import WebKit

private let checkURL = URL(string: "https://ip.net.coffee/claude/")!

private func isIPv4(_ value: String) -> Bool {
    var address = in_addr()
    return inet_pton(AF_INET, value, &address) == 1
}

private struct CheckResult: Decodable {
    let cloudflare: String
    let claude: String
    let region: String
    let dnsStatus: String
    let dnsExit: String
    let dnsCountry: String
    let udpStatus: String
    let udpExit: String

    var complete: Bool {
        !cloudflare.isEmpty && !claude.isEmpty && !region.isEmpty && !dnsStatus.isEmpty && !udpStatus.isEmpty
    }

    var problem: String? {
        guard isIPv4(cloudflare), isIPv4(claude) else {
            return "missingIp"
        }
        guard cloudflare == claude else {
            return "ipMismatch"
        }
        guard region == "正常" else {
            return "unsupportedRegion"
        }
        guard dnsStatus == "未检测到泄露", isIPv4(dnsExit),
              dnsCountry.range(of: "^[a-zA-Z]{2}$", options: .regularExpression) != nil,
              dnsCountry.lowercased() != "cn" else {
            return "dnsFailed"
        }
        guard udpStatus == "未检测到泄露", udpExit == claude else {
            return "udpFailed"
        }
        return nil
    }
}

private let readPage = """
(() => {
  const text = selector => document.querySelector(selector)?.textContent.trim() ?? '';
  const value = (card, row) => text(`#${card} .risk-row:nth-child(${row}) .risk-value`);
  return JSON.stringify({
    cloudflare: text('#ipAddr'),
    claude: text('#ipAddrClaude'),
    region: text('#claudeRegionSupport'),
    dnsStatus: value('dnsLeakContent', 1),
    dnsExit: value('dnsLeakContent', 2),
    dnsCountry: document.querySelector('#dnsLeakContent .risk-row:nth-child(2) .risk-value img')?.alt ?? '',
    udpStatus: value('udpLeakContent', 1),
    udpExit: value('udpLeakContent', 2),
  });
})()
"""

final class ClaudeCheck: NSObject, WKNavigationDelegate {
    private let window = NSWindow(
        contentRect: NSRect(x: 0, y: 0, width: 8, height: 8),
        styleMask: [.borderless], backing: .buffered, defer: false
    )
    private let page = WKWebView(frame: .zero, configuration: {
        let configuration = WKWebViewConfiguration()
        configuration.websiteDataStore = .nonPersistent()
        return configuration
    }())
    private var evaluating = false

    func start() {
        page.navigationDelegate = self
        window.contentView = page
        window.ignoresMouseEvents = true
        window.alphaValue = 0.01
        window.orderBack(nil)

        let rules = """
        [
          {"trigger":{"url-filter":"^https://ip[.]net[.]coffee/api/session$"},"action":{"type":"block"}},
          {"trigger":{"url-filter":"^https://www[.]googletagmanager[.]com/"},"action":{"type":"block"}}
        ]
        """
        WKContentRuleListStore.default().compileContentRuleList(
            forIdentifier: "clash-verge-claude-check", encodedContentRuleList: rules
        ) { [weak self] rules, _ in
            DispatchQueue.main.async {
                guard let self, let rules else { Self.finish("pageUnavailable") }
                self.page.configuration.userContentController.add(rules)
                self.page.load(URLRequest(url: checkURL, cachePolicy: .reloadIgnoringLocalCacheData, timeoutInterval: 15))
            }
        }
        Timer.scheduledTimer(withTimeInterval: 0.75, repeats: true) { [weak self] _ in
            self?.poll()
        }
        DispatchQueue.main.asyncAfter(deadline: .now() + 35) { Self.finish("timeout") }
    }

    private func poll() {
        guard !evaluating, page.url == checkURL else { return }
        evaluating = true
        page.evaluateJavaScript(readPage) { [weak self] raw, _ in
            self?.evaluating = false
            guard let json = (raw as? String)?.data(using: .utf8),
                  let result = try? JSONDecoder().decode(CheckResult.self, from: json) else { return }
            if result.cloudflare == "获取失败" || result.claude == "获取失败" {
                Self.finish("missingIp")
            } else if result.complete {
                Self.finish(result.problem)
            }
        }
    }

    func webView(_ view: WKWebView, decidePolicyFor action: WKNavigationAction,
                 decisionHandler: @escaping (WKNavigationActionPolicy) -> Void) {
        decisionHandler(action.targetFrame?.isMainFrame == true && action.request.url == checkURL ? .allow : .cancel)
    }

    func webView(_ view: WKWebView, didFailProvisionalNavigation: WKNavigation!, withError error: Error) {
        Self.finish("pageUnavailable")
    }

    func webViewWebContentProcessDidTerminate(_ view: WKWebView) { Self.finish("pageUnavailable") }

    private static func finish(_ problem: String?) -> Never {
        if let problem {
            FileHandle.standardOutput.write(Data((problem + "\n").utf8))
            exit(1)
        }
        exit(0)
    }
}

let app = NSApplication.shared
let check = ClaudeCheck()
app.setActivationPolicy(.accessory)
DispatchQueue.main.async { check.start() }
app.run()
