import AppKit
import Darwin
import WebKit

private let clashID = "io.github.clash-verge-rev.clash-verge-rev"
private let clashURL = URL(fileURLWithPath: "/Applications/Clash Verge.app", isDirectory: true)
private let claudeID = "com.anthropic.claudefordesktop"
private let claudeURL = URL(fileURLWithPath: "/Applications/.Claude-original.noindex/Claude.app", isDirectory: true)
private let checkURL = URL(string: "https://ip.net.coffee/claude/")!

private func clashIsRouting() -> Bool {
    guard NSRunningApplication.runningApplications(withBundleIdentifier: clashID)
        .contains(where: { $0.bundleURL?.standardizedFileURL == clashURL.standardizedFileURL }) else { return false }

    let process = Process()
    let output = Pipe()
    process.executableURL = URL(fileURLWithPath: "/bin/ps")
    process.arguments = ["-axo", "comm="]
    process.standardOutput = output
    process.standardError = FileHandle.nullDevice
    do { try process.run() } catch { return false }
    let paths = String(decoding: output.fileHandleForReading.readDataToEndOfFile(), as: UTF8.self)
    process.waitUntilExit()
    let coreFolders = [
        clashURL.path + "/Contents/MacOS/",
        "/Library/Application Support/clash-verge-service/cores/"
    ]
    let hasCore = coreFolders.contains { folder in
        paths.split(whereSeparator: \.isNewline).contains { path in
            path == folder + "verge-mihomo" || path == folder + "verge-mihomo-alpha"
        }
    }
    guard process.terminationStatus == 0, hasCore else { return false }

    let configURL = FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent(
        "Library/Application Support/\(clashID)/clash-verge.yaml"
    )
    guard let config = try? String(contentsOf: configURL, encoding: .utf8),
          let tunStart = config.range(of: "\ntun:\n") else { return false }
    let tun = config[tunStart.upperBound...].split(separator: "\n")
        .prefix(while: { $0.first?.isWhitespace == true })
        .map { $0.trimmingCharacters(in: .whitespaces) }
    guard tun.contains("enable: true"),
          let deviceLine = tun.first(where: { $0.hasPrefix("device: ") }) else { return false }
    let device = deviceLine.dropFirst("device: ".count).trimmingCharacters(in: CharacterSet(charactersIn: "'\""))
    guard device.hasPrefix("utun"), if_nametoindex(device) != 0 else { return false }

    var interfaces: UnsafeMutablePointer<ifaddrs>?
    guard getifaddrs(&interfaces) == 0, let first = interfaces else { return false }
    defer { freeifaddrs(first) }
    var current: UnsafeMutablePointer<ifaddrs>? = first
    while let entry = current {
        let info = entry.pointee
        if String(cString: info.ifa_name) == device,
           info.ifa_addr?.pointee.sa_family == UInt8(AF_INET),
           info.ifa_flags & UInt32(IFF_UP) != 0 {
            return true
        }
        current = info.ifa_next
    }
    return false
}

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
            return "检测页没有返回可用的 Cloudflare 和 Claude IPv4 出口。"
        }
        guard cloudflare == claude else {
            return "Cloudflare 和 Claude 的出口 IP 不一致。"
        }
        guard region == "正常" else {
            return "检测页未确认 Claude 出口属于支持地区。"
        }
        guard dnsStatus == "未检测到泄露", isIPv4(dnsExit),
              dnsCountry.range(of: "^[a-zA-Z]{2}$", options: .regularExpression) != nil,
              dnsCountry.lowercased() != "cn" else {
            return "DNS 检测未通过，或没有确认 DNS 出口。"
        }
        guard udpStatus == "未检测到泄露", udpExit == claude else {
            return "WebRTC UDP 检测未通过，或 UDP 出口与 Claude 不一致。"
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

final class Launcher: NSObject, NSApplicationDelegate, WKNavigationDelegate {
    private let checkOnly = CommandLine.arguments.contains("--check-only")
    private let window = NSWindow(
        contentRect: NSRect(x: 0, y: 0, width: 445, height: 215),
        styleMask: [.titled, .closable], backing: .buffered, defer: false
    )
    private let titleLabel = NSTextField(labelWithString: "")
    private let details = NSTextField(wrappingLabelWithString: "")
    private let progress = NSProgressIndicator()
    private var retry: NSButton!
    private var view: WKWebView?
    private var timer: Timer?
    private var deadline = Date()
    private var checking = false
    private var readingPage = false

    func applicationDidFinishLaunching(_ notification: Notification) {
        configureWindow()
        if checkOnly {
            window.orderBack(nil)
        } else {
            window.makeKeyAndOrderFront(nil)
            NSApp.activate(ignoringOtherApps: true)
        }
        check()
    }

    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool { true }

    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool {
        window.makeKeyAndOrderFront(nil)
        return true
    }

    private func configureWindow() {
        window.title = "Claude 启动检测"
        window.center()
        titleLabel.font = .systemFont(ofSize: 20, weight: .semibold)
        details.font = .systemFont(ofSize: 13)
        details.textColor = .secondaryLabelColor
        details.preferredMaxLayoutWidth = 380
        details.maximumNumberOfLines = 3
        progress.style = .spinning
        progress.controlSize = .small
        progress.isDisplayedWhenStopped = false

        retry = NSButton(title: "重新检测", target: self, action: #selector(check))
        retry.keyEquivalent = "\r"
        let clash = NSButton(title: "打开 Clash Verge", target: self, action: #selector(openClash))
        let page = NSButton(title: "查看检测页", target: self, action: #selector(openPage))
        let buttons = NSStackView(views: [clash, page, retry])
        buttons.spacing = 8
        let content = NSStackView(views: [titleLabel, details, progress, buttons])
        content.orientation = .vertical
        content.alignment = .leading
        content.spacing = 14
        content.translatesAutoresizingMaskIntoConstraints = false
        let container = NSView()
        container.addSubview(content)
        window.contentView = container
        NSLayoutConstraint.activate([
            content.leadingAnchor.constraint(equalTo: container.leadingAnchor, constant: 24),
            content.trailingAnchor.constraint(equalTo: container.trailingAnchor, constant: -24),
            content.centerYAnchor.constraint(equalTo: container.centerYAnchor),
        ])
    }

    @objc private func openClash() {
        NSWorkspace.shared.openApplication(at: clashURL, configuration: .init())
    }

    @objc private func openPage() { NSWorkspace.shared.open(checkURL) }

    @objc private func check() {
        guard !checking else { return }
        guard clashIsRouting() else {
            finish(problem: "请先启动 Clash Verge 并开启 TUN，再重新检测。")
            return
        }

        checking = true
        readingPage = false
        titleLabel.stringValue = "正在检测 Claude 出口…"
        details.stringValue = "等待 Cloudflare、Claude、DNS 和 WebRTC UDP 的检测结果。"
        progress.startAnimation(nil)
        retry.isEnabled = false
        deadline = Date().addingTimeInterval(35)

        let configuration = WKWebViewConfiguration()
        configuration.websiteDataStore = .nonPersistent()
        let page = WKWebView(frame: NSRect(x: 0, y: 0, width: 1, height: 1), configuration: configuration)
        page.navigationDelegate = self
        window.contentView?.addSubview(page, positioned: .below, relativeTo: nil)
        view = page

        let privacyRules = """
        [
          {"trigger":{"url-filter":"^https://ip[.]net[.]coffee/api/session$"},"action":{"type":"block"}},
          {"trigger":{"url-filter":"^https://www[.]googletagmanager[.]com/"},"action":{"type":"block"}}
        ]
        """
        WKContentRuleListStore.default().compileContentRuleList(
            forIdentifier: "claude-launch-check", encodedContentRuleList: privacyRules
        ) { [weak self, weak page] rules, _ in
            DispatchQueue.main.async {
                guard let self, let page, self.view === page else { return }
                if let rules { page.configuration.userContentController.add(rules) }
                page.load(URLRequest(url: checkURL, cachePolicy: .reloadIgnoringLocalCacheData, timeoutInterval: 15))
            }
        }
        timer = Timer.scheduledTimer(withTimeInterval: 0.75, repeats: true) { [weak self] _ in
            self?.poll()
        }
    }

    private func poll() {
        if Date() >= deadline {
            finish(problem: "检测超时。请检查 Clash Verge 的连接和检测页后重试。")
            return
        }
        guard !readingPage, let page = view, page.url == checkURL else { return }
        readingPage = true
        page.evaluateJavaScript(readPage) { [weak self, weak page] raw, _ in
            guard let self, let page, self.view === page else { return }
            self.readingPage = false
            guard let json = (raw as? String)?.data(using: .utf8),
                  let result = try? JSONDecoder().decode(CheckResult.self, from: json) else { return }
            if result.cloudflare == "获取失败" || result.claude == "获取失败" {
                self.finish(problem: "检测页无法获取 Cloudflare 或 Claude 的出口 IP。")
            } else if result.complete {
                self.finish(problem: result.problem)
            }
        }
    }

    func webView(_ webView: WKWebView, decidePolicyFor action: WKNavigationAction,
                 decisionHandler: @escaping (WKNavigationActionPolicy) -> Void) {
        decisionHandler(action.targetFrame?.isMainFrame == true && action.request.url == checkURL ? .allow : .cancel)
    }

    func webView(_ webView: WKWebView, didFailProvisionalNavigation: WKNavigation!, withError error: Error) {
        if view === webView { finish(problem: "无法访问检测页。请检查连接后重试。") }
    }

    func webViewWebContentProcessDidTerminate(_ webView: WKWebView) {
        if view === webView { finish(problem: "检测页已停止运行。请重新检测。") }
    }

    private func finish(problem: String?) {
        timer?.invalidate()
        timer = nil
        view?.navigationDelegate = nil
        view?.stopLoading()
        view?.removeFromSuperview()
        view = nil
        checking = false
        progress.stopAnimation(nil)

        if let problem {
            if checkOnly {
                FileHandle.standardError.write(Data((problem + "\n").utf8))
                exit(1)
            }
            titleLabel.stringValue = "已拦截 Claude 启动"
            details.stringValue = problem
            retry.isEnabled = true
            return
        }
        guard clashIsRouting() else {
            finish(problem: "检测期间 Clash Verge 的 TUN 已断开。请恢复后重试。")
            return
        }
        if checkOnly {
            print("通过：Clash Verge TUN、三个出口一致、Claude 支持地区、DNS 和 WebRTC UDP。")
            exit(0)
        }
        guard Bundle(url: claudeURL)?.bundleIdentifier == claudeID else {
            finish(problem: "找不到原版 Claude 应用。")
            return
        }
        titleLabel.stringValue = "检测已通过，正在打开 Claude…"
        details.stringValue = ""
        progress.startAnimation(nil)
        NSWorkspace.shared.openApplication(at: claudeURL, configuration: .init()) { [weak self] app, error in
            DispatchQueue.main.async {
                if let error {
                    self?.finish(problem: "Claude 启动失败。\(error.localizedDescription)")
                } else if app?.bundleIdentifier == claudeID {
                    NSApp.terminate(nil)
                } else {
                    self?.finish(problem: "未能确认 Claude 已启动。")
                }
            }
        }
    }
}

let app = NSApplication.shared
let launcher = Launcher()
app.setActivationPolicy(CommandLine.arguments.contains("--check-only") ? .accessory : .regular)
app.delegate = launcher
app.run()
