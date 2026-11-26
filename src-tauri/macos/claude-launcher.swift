import AppKit

let workspace = NSWorkspace.shared
let clash = URL(fileURLWithPath: "/Applications/Clash Verge.app", isDirectory: true)
let request = URL(string: "clash-verge://launch-claude")!

func showLaunchError() {
    let alert = NSAlert()
    alert.messageText = "无法打开 Clash Verge"
    alert.informativeText = "请先安装带 Claude 启动检测的 Clash Verge。"
    NSApplication.shared.activate(ignoringOtherApps: true)
    alert.runModal()
}

let app = NSApplication.shared
app.setActivationPolicy(.accessory)
func deliverRequest(to target: NSRunningApplication, deadline: Date) {
    if target.isTerminated || Date() >= deadline {
        showLaunchError()
        app.terminate(nil)
        return
    }
    if !target.isFinishedLaunching {
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.1) {
            deliverRequest(to: target, deadline: deadline)
        }
        return
    }

    workspace.open([request], withApplicationAt: clash, configuration: .init()) { _, error in
        DispatchQueue.main.async {
            if error != nil {
                showLaunchError()
            }
            app.terminate(nil)
        }
    }
}

DispatchQueue.main.async {
    workspace.openApplication(at: clash, configuration: .init()) { target, _ in
        DispatchQueue.main.async {
            guard let target else {
                showLaunchError()
                app.terminate(nil)
                return
            }
            deliverRequest(to: target, deadline: Date().addingTimeInterval(20))
        }
    }
}
app.run()
