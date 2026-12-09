import Foundation
import Capacitor

/// Bridge between the web app and the native side.
/// JS: Capacitor.nativePromise("Inbox", "list" | "remove" | "importLink", options)
@objc(InboxPlugin)
public class InboxPlugin: CAPPlugin, CAPBridgedPlugin {
    public let identifier = "InboxPlugin"
    public let jsName = "Inbox"
    public let pluginMethods: [CAPPluginMethod] = [
        CAPPluginMethod(name: "list", returnType: CAPPluginReturnPromise),
        CAPPluginMethod(name: "remove", returnType: CAPPluginReturnPromise),
        CAPPluginMethod(name: "importLink", returnType: CAPPluginReturnPromise)
    ]

    /// Sounds the share extension saved, oldest first, with their bytes as base64.
    @objc func list(_ call: CAPPluginCall) {
        DispatchQueue.global(qos: .userInitiated).async {
            let items: [[String: Any]] = Inbox.items().compactMap { item in
                guard let data = Inbox.data(for: item) else { return nil }
                return ["id": item.id, "name": item.name, "ext": item.ext, "source": item.source ?? "", "data": data.base64EncodedString()]
            }
            call.resolve(["items": items])
        }
    }

    @objc func remove(_ call: CAPPluginCall) {
        guard let id = call.getString("id") else {
            call.reject("Missing id")
            return
        }
        Inbox.remove(id: id)
        call.resolve()
    }

    /// Fetches a pasted link inside the app (no share sheet needed).
    @objc func importLink(_ call: CAPPluginCall) {
        guard let text = call.getString("url"), let url = LinkFetcher.findURL(in: text) else {
            call.reject(FetchError.notALink.localizedDescription)
            return
        }
        Task {
            do {
                let sound = try await LinkFetcher().fetch(url)
                call.resolve(["name": sound.name, "ext": sound.ext, "source": sound.source, "data": sound.data.base64EncodedString()])
            } catch {
                call.reject(error.localizedDescription)
            }
        }
    }
}
