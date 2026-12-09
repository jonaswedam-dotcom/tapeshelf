import Foundation

/// A folder shared by the app and the share extension (an App Group).
/// Sounds land here as ready-to-play WAV files; the web app reads them by file URL and removes them.
enum Inbox {
    static let appGroup = "group.com.jonaswedam.tapeshelf"

    struct Item: Codable {
        let id: String
        let name: String
        let source: String?
        let via: String?
        let created: Date
    }

    static var folder: URL? {
        guard let base = FileManager.default.containerURL(forSecurityApplicationGroupIdentifier: appGroup) else { return nil }
        let url = base.appendingPathComponent("Inbox", isDirectory: true)
        try? FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        return url
    }

    static func fileURL(for id: String) -> URL? { folder?.appendingPathComponent("\(id).wav") }

    /// Decodes the media with Apple's decoder and stores it. The description is written last,
    /// so the app never sees half a sound. The temporary media file is always deleted.
    @discardableResult
    static func store(_ media: FetchedMedia) async throws -> Item {
        defer { try? FileManager.default.removeItem(at: media.file) }
        guard folder != nil else { throw InboxError.noContainer }
        let wav = try await AudioConverter.wav(from: media.file)
        let item = Item(id: UUID().uuidString, name: media.name, source: media.source, via: media.via, created: Date())
        guard let file = fileURL(for: item.id), let meta = folder?.appendingPathComponent("\(item.id).json") else { throw InboxError.noContainer }
        try wav.write(to: file, options: .atomic)
        try JSONEncoder().encode(item).write(to: meta, options: .atomic)
        return item
    }

    static func items() -> [Item] {
        guard let folder, let files = try? FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: nil) else { return [] }
        return files
            .filter { $0.pathExtension == "json" }
            .compactMap { try? JSONDecoder().decode(Item.self, from: Data(contentsOf: $0)) }
            .filter { fileURL(for: $0.id).map { FileManager.default.fileExists(atPath: $0.path) } ?? false }
            .sorted { $0.created < $1.created }
    }

    static func remove(id: String) {
        // ids are UUIDs we created; refuse anything else so a caller can't delete other files
        guard UUID(uuidString: id) != nil, let folder,
              let files = try? FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: nil) else { return }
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
