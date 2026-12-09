import Foundation

/// A folder shared by the app and the share extension (an App Group).
/// The extension drops sounds here; the app picks them up the next time it opens.
enum Inbox {
    static let appGroup = "group.com.jonaswedam.tapeshelf"

    struct Item: Codable {
        let id: String
        let name: String
        let ext: String
        let source: String?
        let created: Date
    }

    static var folder: URL? {
        guard let base = FileManager.default.containerURL(forSecurityApplicationGroupIdentifier: appGroup) else { return nil }
        let url = base.appendingPathComponent("Inbox", isDirectory: true)
        try? FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        return url
    }

    /// Writes the media first and the description last, so the app never sees half a sound.
    @discardableResult
    static func save(_ sound: FetchedSound) throws -> Item {
        guard let folder else { throw InboxError.noContainer }
        let item = Item(id: UUID().uuidString, name: sound.name, ext: sound.ext, source: sound.source, created: Date())
        try sound.data.write(to: folder.appendingPathComponent("\(item.id).\(item.ext)"), options: .atomic)
        try JSONEncoder().encode(item).write(to: folder.appendingPathComponent("\(item.id).json"), options: .atomic)
        return item
    }

    static func items() -> [Item] {
        guard let folder, let files = try? FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: nil) else { return [] }
        return files
            .filter { $0.pathExtension == "json" }
            .compactMap { try? JSONDecoder().decode(Item.self, from: Data(contentsOf: $0)) }
            .sorted { $0.created < $1.created }
    }

    static func data(for item: Item) -> Data? {
        guard let folder else { return nil }
        return try? Data(contentsOf: folder.appendingPathComponent("\(item.id).\(item.ext)"))
    }

    static func remove(id: String) {
        guard let folder, let files = try? FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: nil) else { return }
        for file in files where file.deletingPathExtension().lastPathComponent == id {
            try? FileManager.default.removeItem(at: file)
        }
    }
}

enum InboxError: LocalizedError {
    case noContainer
    var errorDescription: String? {
        "Tapeshelf couldn't open its shared storage. Delete the app, install it again, and retry."
    }
}
