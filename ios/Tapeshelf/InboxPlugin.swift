import UIKit
import Capacitor

/// Bridge between the web app and the native side.
/// JS: Capacitor.nativePromise("Inbox", <method>, options)
@objc(InboxPlugin)
public class InboxPlugin: CAPPlugin, CAPBridgedPlugin {
    public let identifier = "InboxPlugin"
    public let jsName = "Inbox"
    public let pluginMethods: [CAPPluginMethod] = [
        CAPPluginMethod(name: "list", returnType: CAPPluginReturnPromise),
        CAPPluginMethod(name: "remove", returnType: CAPPluginReturnPromise),
        CAPPluginMethod(name: "importLink", returnType: CAPPluginReturnPromise),
        CAPPluginMethod(name: "clipboardInfo", returnType: CAPPluginReturnPromise),
        CAPPluginMethod(name: "readClipboard", returnType: CAPPluginReturnPromise),
        CAPPluginMethod(name: "haptic", returnType: CAPPluginReturnPromise)
    ]

    /// Capacitor only serves files from inside the app's own sandbox, and the inbox lives in the
    /// shared App Group folder. So each sound is copied to the app's temp folder before the web
    /// app reads it; `remove` deletes both copies.
    private static var servedFolder: URL {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("inbox", isDirectory: true)
        try? FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        return url
    }

    private func describe(_ item: Inbox.Item) -> [String: Any]? {
        guard let file = Inbox.fileURL(for: item.id) else { return nil }
        let served = Self.servedFolder.appendingPathComponent("\(item.id).wav")
        if !FileManager.default.fileExists(atPath: served.path) {
            do { try FileManager.default.copyItem(at: file, to: served) } catch { return nil }
        }
        return ["id": item.id, "name": item.name, "source": item.source ?? "", "via": item.via ?? "", "path": served.path]
    }

    /// Sounds waiting in the shared inbox, oldest first. The web app reads each file by path.
    @objc func list(_ call: CAPPluginCall) {
        DispatchQueue.global(qos: .userInitiated).async {
            call.resolve(["items": Inbox.items().compactMap(self.describe)])
        }
    }

    @objc func remove(_ call: CAPPluginCall) {
        guard let id = call.getString("id") else {
            call.reject("Missing id")
            return
        }
        Inbox.remove(id: id)
        if UUID(uuidString: id) != nil {
            try? FileManager.default.removeItem(at: Self.servedFolder.appendingPathComponent("\(id).wav"))
        }
        call.resolve()
    }

    /// Fetches a pasted link inside the app and stores it in the inbox like a share would.
    @objc func importLink(_ call: CAPPluginCall) {
        guard let text = call.getString("url"), let url = LinkFetcher.findURL(in: text) else {
            call.reject(FetchError.notALink.localizedDescription)
            return
        }
        Task {
            do {
                let media = try await LinkFetcher().fetch(url)
                let item = try await Inbox.store(media)
                call.resolve(self.describe(item) ?? [:])
            } catch {
                call.reject(error.localizedDescription)
            }
        }
    }

    /// Whether the clipboard holds a link, without reading it (so iOS shows no paste prompt).
    @objc func clipboardInfo(_ call: CAPPluginCall) {
        DispatchQueue.main.async {
            let board = UIPasteboard.general
            let changeCount = board.changeCount
            guard board.hasURLs || board.hasStrings else {
                call.resolve(["hasLink": false, "changeCount": changeCount])
                return
            }
            board.detectPatterns(for: [\.probableWebURL]) { result in
                let hasLink = (try? result.get())?.contains(\.probableWebURL) ?? false
                call.resolve(["hasLink": hasLink, "changeCount": changeCount])
            }
        }
    }

    /// Reads the clipboard after the user taps Paste (iOS may ask for permission).
    @objc func readClipboard(_ call: CAPPluginCall) {
        DispatchQueue.main.async {
            let board = UIPasteboard.general
            let text = board.url?.absoluteString ?? board.string ?? ""
            call.resolve(["text": text])
        }
    }

    @objc func haptic(_ call: CAPPluginCall) {
        let style = call.getString("style") ?? "light"
        DispatchQueue.main.async {
            switch style {
            case "success": UINotificationFeedbackGenerator().notificationOccurred(.success)
            case "warning": UINotificationFeedbackGenerator().notificationOccurred(.warning)
            case "error": UINotificationFeedbackGenerator().notificationOccurred(.error)
            case "select": UISelectionFeedbackGenerator().selectionChanged()
            default: UIImpactFeedbackGenerator(style: .light).impactOccurred()
            }
            call.resolve()
        }
    }
}
