// Draws the timeline page in the app's own engine (WKWebView) without a window on screen, for `screen-check`.
// Input: the path of a JSON list [{name, html, before, after, width, dark, png}]. Prints {name: what the `after` script returns}.
import Cocoa
import WebKit

struct Shot: Decodable { let name, html, before, after, png: String; let width: Double; let dark: Bool }

@MainActor func draw(_ s: Shot) async throws -> String {
    let conf = WKWebViewConfiguration()
    conf.websiteDataStore = .nonPersistent()
    conf.userContentController.addUserScript(WKUserScript(source: s.before, injectionTime: .atDocumentStart, forMainFrameOnly: true))
    let web = WKWebView(frame: NSRect(x: 0, y: 0, width: s.width, height: 900), configuration: conf)
    let window = NSWindow(contentRect: web.frame, styleMask: [.borderless], backing: .buffered, defer: false)  // never shown
    window.contentView = web
    window.appearance = NSAppearance(named: s.dark ? .darkAqua : .aqua)
    web.loadHTMLString(s.html, baseURL: nil)
    repeat { try await Task.sleep(for: .milliseconds(50)) } while web.isLoading
    try await Task.sleep(for: .milliseconds(300))
    let said = try await web.callAsyncJavaScript(s.after, contentWorld: .page) as? String ?? "null"
    let height = try await web.callAsyncJavaScript("return document.documentElement.scrollHeight", contentWorld: .page) as? Double ?? 900
    window.setContentSize(NSSize(width: s.width, height: min(max(height, 900), 3000)))
    try await Task.sleep(for: .milliseconds(150))
    let image = try await web.takeSnapshot(configuration: nil)
    guard let tiff = image.tiffRepresentation, let png = NSBitmapImageRep(data: tiff)?.representation(using: .png, properties: [:])
    else { throw CocoaError(.fileWriteUnknown) }
    try png.write(to: URL(fileURLWithPath: s.png))
    return said
}

let app = NSApplication.shared
app.setActivationPolicy(.prohibited)
Task { @MainActor in
    do {
        let shots = try JSONDecoder().decode([Shot].self, from: Data(contentsOf: URL(fileURLWithPath: CommandLine.arguments[1])))
        var out: [String: String] = [:]
        for s in shots { out[s.name] = try await draw(s) }
        print(String(decoding: try JSONEncoder().encode(out), as: UTF8.self))
        exit(0)
    } catch {
        FileHandle.standardError.write(Data("shot: \(error)\n".utf8))
        exit(1)
    }
}
app.run()
