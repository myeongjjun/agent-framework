// The timeline page as a small app: a Dock icon with the must-see count, and one hotkey that shows and hides it.
// `brief timeline` builds it. RegisterEventHotKey needs no privacy permission (unlike a key listener).
import Carbon.HIToolbox
import Cocoa
import WebKit

let info = Bundle.main.infoDictionary ?? [:]

final class App: NSObject, NSApplicationDelegate, NSWindowDelegate, WKNavigationDelegate {
    let web = WKWebView(frame: .zero)
    var window: NSWindow!
    var shown = ""  // "<url> <code>" of the loaded page
    var bounced = false  // the Dock icon bounced for the rows that wait now
    var back: NSRunningApplication?  // where the user was when the hotkey opened the window

    func applicationDidFinishLaunching(_ note: Notification) {
        window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 1320, height: 900),
                          styleMask: [.titled, .closable, .miniaturizable, .resizable], backing: .buffered, defer: false)
        window.title = info["CFBundleDisplayName"] as? String ?? "Timeline"
        window.contentView = web
        window.delegate = self
        window.isReleasedWhenClosed = false
        window.collectionBehavior = [.moveToActiveSpace, .fullScreenPrimary]
        window.center()
        window.setFrameAutosaveName("timeline")
        web.navigationDelegate = self
        NSApp.applicationIconImage = icon()
        menu()
        hotkey()
        Timer.scheduledTimer(withTimeInterval: 3, repeats: true) { _ in self.signal() }
        show()
    }

    func applicationShouldHandleReopen(_ app: NSApplication, hasVisibleWindows: Bool) -> Bool { show(); return true }
    func application(_ app: NSApplication, open urls: [URL]) { show() }  // brief-timeline://open, from the cmux Sessions panel
    func windowShouldClose(_ sender: NSWindow) -> Bool { window.orderOut(nil); return false }

    func show() {
        let front = NSWorkspace.shared.frontmostApplication
        if front?.processIdentifier != ProcessInfo.processInfo.processIdentifier { back = front }
        window.makeKeyAndOrderFront(nil)
        NSApp.activate(ignoringOtherApps: true)
        ensure()
    }

    @objc func toggle() {
        if window.isVisible && NSApp.isActive {
            window.orderOut(nil)
            back?.activate(options: [])
        } else {
            show()
        }
    }

    @objc func reload() { shown = ""; ensure() }

    /// Ask `brief timeline --ensure` for the server; it starts one when none runs. Load the page only when it changed.
    func ensure() {
        guard let command = info["BriefCommand"] as? [String], command.count > 1 else { return }
        DispatchQueue.global().async {
            let p = Process(), out = Pipe()
            p.executableURL = URL(fileURLWithPath: command[0])
            p.arguments = Array(command.dropFirst()) + ["timeline", "--ensure"]
            p.environment = ProcessInfo.processInfo.environment.merging(info["BriefEnvironment"] as? [String: String] ?? [:]) { $1 }
            p.standardOutput = out
            guard (try? p.run()) != nil else { return }
            let said = String(decoding: out.fileHandleForReading.readDataToEndOfFile(), as: UTF8.self)
                .trimmingCharacters(in: .whitespacesAndNewlines)
            DispatchQueue.main.async {
                guard said != self.shown, let first = said.split(separator: " ").first, let url = URL(string: String(first)) else { return }
                self.shown = said
                self.web.load(URLRequest(url: url))
            }
        }
    }

    func request(_ path: String, _ body: [String: Any]? = nil, then: @escaping (Data) -> Void = { _ in }) {
        guard let first = shown.split(separator: " ").first, let url = URL(string: String(first) + path) else { return }
        var r = URLRequest(url: url, timeoutInterval: 3)
        if let body { r.httpMethod = "POST"; r.httpBody = try? JSONSerialization.data(withJSONObject: body) }
        URLSession.shared.dataTask(with: r) { data, _, _ in if let data { DispatchQueue.main.async { then(data) } } }.resume()
    }

    /// A new must-see row brings the window up once. While the user types, the Dock icon bounces instead, and the window
    /// waits for a pause: seconds since the last key press is a number any app may read, no key and no permission.
    func signal() {
        request("signal") { data in
            guard let said = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
                  let rows = said["new"] as? [[String: Any]] else { return }
            let hot = said["hot"] as? Int ?? 0
            NSApp.dockTile.badgeLabel = hot > 0 ? String(hot) : nil
            let ids = rows.compactMap { $0["id"] as? String }
            if ids.isEmpty { self.bounced = false; return }
            if NSApp.isActive && self.window.isVisible { self.request("shown", ["ids": ids]); return }
            guard said["auto"] as? Bool == true else { return }
            if CGEventSource.secondsSinceLastEventType(.combinedSessionState, eventType: .keyDown) < 8 {
                if !self.bounced { NSApp.requestUserAttention(.informationalRequest); self.bounced = true }
                return
            }
            self.request("shown", ["ids": ids, "raised": true])
            self.show()
            self.web.evaluateJavaScript("scrollTo(0,0);pull()")
        }
    }

    func webView(_ web: WKWebView, didFailProvisionalNavigation nav: WKNavigation!, withError error: Error) { shown = "" }
    func webViewWebContentProcessDidTerminate(_ web: WKWebView) { shown = ""; ensure() }

    func icon() -> NSImage {
        NSImage(size: NSSize(width: 512, height: 512), flipped: true) { _ in
            NSColor(white: 0.12, alpha: 1).setFill()
            NSBezierPath(roundedRect: NSRect(x: 50, y: 50, width: 412, height: 412), xRadius: 92, yRadius: 92).fill()
            let bars: [(CGFloat, CGFloat, CGFloat, NSColor)] = [
                (115, 130, 280, .systemRed), (190, 215, 205, .systemOrange), (115, 300, 150, .systemBlue), (285, 300, 110, .systemGray)]
            for (x, y, width, color) in bars {
                color.setFill()
                NSBezierPath(roundedRect: NSRect(x: x, y: y, width: width, height: 48), xRadius: 10, yRadius: 10).fill()
            }
            return true
        }
    }

    func hotkey() {
        let key = UInt32(info["HotKeyCode"] as? Int ?? kVK_ANSI_O)
        var type = EventTypeSpec(eventClass: OSType(kEventClassKeyboard), eventKind: UInt32(kEventHotKeyPressed))
        InstallEventHandler(GetApplicationEventTarget(), { _, _, me in
            Unmanaged<App>.fromOpaque(me!).takeUnretainedValue().toggle()
            return noErr
        }, 1, &type, Unmanaged.passUnretained(self).toOpaque(), nil)
        var ref: EventHotKeyRef?
        let status = RegisterEventHotKey(key, UInt32(cmdKey | optionKey), EventHotKeyID(signature: 0x4252_5446, id: 1),
                                         GetApplicationEventTarget(), 0, &ref)
        if status != noErr { NSLog("timeline: hotkey not registered (%d)", status) }
    }

    func menu() {
        let bar = NSMenu(), item = NSMenuItem(), sub = NSMenu()
        sub.addItem(withTitle: "새로 읽기", action: #selector(reload), keyEquivalent: "r")
        sub.addItem(withTitle: "창 숨기기", action: #selector(NSWindow.performClose(_:)), keyEquivalent: "w")
        sub.addItem(withTitle: "끝내기", action: #selector(NSApplication.terminate(_:)), keyEquivalent: "q")
        item.submenu = sub
        bar.addItem(item)
        let edit = NSMenuItem(), copy = NSMenu(title: "편집")
        copy.addItem(withTitle: "복사", action: #selector(NSText.copy(_:)), keyEquivalent: "c")
        edit.submenu = copy
        bar.addItem(edit)
        NSApp.mainMenu = bar
    }
}

let app = NSApplication.shared
let delegate = App()
app.delegate = delegate
app.setActivationPolicy(.regular)
app.run()
