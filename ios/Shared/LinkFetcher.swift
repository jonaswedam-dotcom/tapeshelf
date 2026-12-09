import Foundation

/// A media file downloaded or shared into the app, still in its original format.
struct FetchedMedia {
    let file: URL          // temporary file; the caller deletes it
    let name: String
    let source: String     // the link it came from, or "shared file"
    let via: String        // which version was used, e.g. "tiktok-download", "tiktok-video", "tiktok-sound"
}

enum FetchError: LocalizedError {
    case notALink, unavailable, noSound, refused(Int), tooBig

    var errorDescription: String? {
        switch self {
        case .notALink: return "That doesn't look like a link. Copy it from TikTok's Share menu and try again."
        case .unavailable: return "This video is private, was removed, or isn't available where you are."
        case .noSound: return "Couldn't find a sound at that link. Try a TikTok video link."
        case .refused(let code): return "The site refused the download (error \(code)). Wait a minute and try again."
        case .tooBig: return "That video is too big to save as a sound."
        }
    }
}

/// Turns a shared link into a media file. TikTok pages carry the video addresses in an embedded
/// JSON block; the files download when the request carries the cookies from that page visit, so
/// one ephemeral session is used for every step. Everything streams to disk with a size limit,
/// so a huge file can't exhaust the share extension's memory.
final class LinkFetcher {
    static let userAgent = "Mozilla/5.0 (Macintosh; Intel Mac OS X 10_15_7) AppleWebKit/605.1.15 (KHTML, like Gecko) Version/18.0 Safari/605.1.15"
    private let session: URLSession
    private let maxMediaBytes = 150 * 1024 * 1024
    private let maxPageBytes = 8 * 1024 * 1024

    init() {
        let config = URLSessionConfiguration.ephemeral
        config.timeoutIntervalForRequest = 25
        config.timeoutIntervalForResource = 120
        config.httpAdditionalHeaders = ["User-Agent": Self.userAgent, "Accept-Language": "en-US,en;q=0.9"]
        session = URLSession(configuration: config)
    }

    static func findURL(in text: String) -> URL? {
        let detector = try? NSDataDetector(types: NSTextCheckingResult.CheckingType.link.rawValue)
        let range = NSRange(text.startIndex..., in: text)
        guard let url = detector?.firstMatch(in: text, options: [], range: range)?.url,
              let scheme = url.scheme?.lowercased(), scheme == "https" || scheme == "http" else { return nil }
        return url
    }

    func fetch(_ url: URL) async throws -> FetchedMedia {
        guard let scheme = url.scheme?.lowercased(), scheme == "https" || scheme == "http" else { throw FetchError.notALink }
        let (file, response) = try await get(url, referer: nil, limit: maxMediaBytes)
        let type = (response.value(forHTTPHeaderField: "Content-Type") ?? "").lowercased()
        let finalURL = response.url ?? url

        // A direct link to a media file
        if type.hasPrefix("audio/") || type.hasPrefix("video/") {
            let name = Self.cleanName(finalURL.deletingPathExtension().lastPathComponent)
            return FetchedMedia(file: try Self.withExtension(file, Self.ext(for: type, url: finalURL)), name: name, source: url.absoluteString, via: "direct")
        }

        let size = (try? file.resourceValues(forKeys: [.fileSizeKey]).fileSize) ?? 0
        guard size <= maxPageBytes, let data = try? Data(contentsOf: file) else {
            try? FileManager.default.removeItem(at: file)
            throw FetchError.noSound
        }
        try? FileManager.default.removeItem(at: file)
        let html = String(decoding: data, as: UTF8.self)

        if finalURL.host?.lowercased().contains("tiktok") == true, let media = try await tiktok(html: html, source: url) {
            return media
        }
        // Other sites that publish their media in Open Graph tags
        if let media = Self.metaContent(html, property: "og:video") ?? Self.metaContent(html, property: "og:audio"),
           let mediaURL = URL(string: media, relativeTo: finalURL)?.absoluteURL {
            let file = try await download(mediaURL, referer: finalURL)
            let title = Self.metaContent(html, property: "og:title") ?? "Saved sound"
            return FetchedMedia(file: file, name: Self.cleanName(title), source: url.absoluteString, via: "page-media")
        }
        throw FetchError.noSound
    }

    private func tiktok(html: String, source: URL) async throws -> FetchedMedia? {
        guard let json = Self.scriptJSON(html, id: "__UNIVERSAL_DATA_FOR_REHYDRATION__"),
              let scope = json["__DEFAULT_SCOPE__"] as? [String: Any],
              let detail = scope["webapp.video-detail"] as? [String: Any] else { return nil }
        if let status = detail["statusCode"] as? Int, status != 0 { throw FetchError.unavailable }
        guard let item = (detail["itemInfo"] as? [String: Any])?["itemStruct"] as? [String: Any] else { throw FetchError.unavailable }

        let video = item["video"] as? [String: Any] ?? [:]
        let music = item["music"] as? [String: Any] ?? [:]

        // Best audio first. The download version usually carries 128 kbps stereo AAC; the
        // playback versions are often 32 kbps HE-AAC. The separate sound file comes last because
        // it can differ from what the video plays (voice-overs, edits).
        var candidates: [(String, String)] = []
        if let s = video["downloadAddr"] as? String, !s.isEmpty { candidates.append((s, "tiktok-download")) }
        if let s = video["playAddr"] as? String, !s.isEmpty { candidates.append((s, "tiktok-video")) }
        if let rates = video["bitrateInfo"] as? [[String: Any]] {
            let sorted = rates.sorted { ($0["Bitrate"] as? Int ?? 0) > ($1["Bitrate"] as? Int ?? 0) }
            for rate in sorted {
                if let first = ((rate["PlayAddr"] as? [String: Any])?["UrlList"] as? [String])?.first { candidates.append((first, "tiktok-video")) }
            }
        }
        if let s = music["playUrl"] as? String, !s.isEmpty { candidates.append((s, "tiktok-sound")) }
        var seen = Set<String>()
        candidates = candidates.filter { seen.insert($0.0).inserted }

        let author = (item["author"] as? [String: Any])?["uniqueId"] as? String
        let name = Self.tiktokName(desc: item["desc"] as? String, music: music["title"] as? String, author: author)
        let referer = URL(string: "https://www.tiktok.com/")!
        var lastError: Error = FetchError.noSound
        for (address, via) in candidates {
            guard let url = URL(string: address) else { continue }
            do {
                let file = try await download(url, referer: referer)
                return FetchedMedia(file: file, name: name, source: source.absoluteString, via: via)
            } catch {
                lastError = error
            }
        }
        throw lastError
    }

    /// Downloads a media file to disk, checking status, type and size.
    private func download(_ url: URL, referer: URL) async throws -> URL {
        let (file, response) = try await get(url, referer: referer, limit: maxMediaBytes)
        let type = (response.value(forHTTPHeaderField: "Content-Type") ?? "").lowercased()
        let size = (try? file.resourceValues(forKeys: [.fileSizeKey]).fileSize) ?? 0
        let isMedia = type.hasPrefix("video/") || type.hasPrefix("audio/") || type.contains("octet-stream") || type.contains("mp4")
        guard isMedia, size > 4096 else {
            try? FileManager.default.removeItem(at: file)
            throw FetchError.noSound
        }
        return try Self.withExtension(file, Self.ext(for: type, url: url))
    }

    private func get(_ url: URL, referer: URL?, limit: Int) async throws -> (URL, HTTPURLResponse) {
        var request = URLRequest(url: url)
        if let referer { request.setValue(referer.absoluteString, forHTTPHeaderField: "Referer") }
        let (tmp, response) = try await session.download(for: request)
        let file = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.moveItem(at: tmp, to: file)
        guard let http = response as? HTTPURLResponse else {
            try? FileManager.default.removeItem(at: file)
            throw FetchError.noSound
        }
        guard (200..<300).contains(http.statusCode) else {
            try? FileManager.default.removeItem(at: file)
            throw FetchError.refused(http.statusCode)
        }
        let size = (try? file.resourceValues(forKeys: [.fileSizeKey]).fileSize) ?? 0
        guard size <= limit else {
            try? FileManager.default.removeItem(at: file)
            throw FetchError.tooBig
        }
        return (file, http)
    }

    private static func withExtension(_ file: URL, _ ext: String) throws -> URL {
        let target = file.appendingPathExtension(ext)
        try FileManager.default.moveItem(at: file, to: target)
        return target
    }

    // MARK: - Parsing helpers

    static func scriptJSON(_ html: String, id: String) -> [String: Any]? {
        guard let idRange = html.range(of: "id=\"\(id)\""),
              let open = html.range(of: ">", range: idRange.upperBound..<html.endIndex),
              let close = html.range(of: "</script>", range: open.upperBound..<html.endIndex),
              let data = String(html[open.upperBound..<close.lowerBound]).data(using: .utf8) else { return nil }
        return (try? JSONSerialization.jsonObject(with: data)) as? [String: Any]
    }

    static func metaContent(_ html: String, property: String) -> String? {
        let p = NSRegularExpression.escapedPattern(for: property)
        let patterns = [
            "<meta[^>]+(?:property|name)=[\"']\(p)[\"'][^>]*content=[\"']([^\"']+)[\"']",
            "<meta[^>]+content=[\"']([^\"']+)[\"'][^>]*(?:property|name)=[\"']\(p)[\"']"
        ]
        for pattern in patterns {
            guard let regex = try? NSRegularExpression(pattern: pattern, options: [.caseInsensitive]),
                  let match = regex.firstMatch(in: html, range: NSRange(html.startIndex..., in: html)),
                  let range = Range(match.range(at: 1), in: html) else { continue }
            return String(html[range]).replacingOccurrences(of: "&amp;", with: "&")
        }
        return nil
    }

    static func ext(for type: String, url: URL) -> String {
        if type.contains("mpeg") { return "mp3" }
        if type.contains("wav") { return "wav" }
        if type.contains("aac") { return "aac" }
        if type.contains("m4a") { return "m4a" }
        if type.contains("mp4") || type.hasPrefix("video/") { return "mp4" }
        let fromPath = url.pathExtension.lowercased()
        return fromPath.isEmpty || fromPath.count > 5 ? "mp4" : fromPath
    }

    static func tiktokName(desc: String?, music: String?, author: String?) -> String {
        let words = (desc ?? "").split(whereSeparator: \.isWhitespace).filter { !$0.hasPrefix("#") && !$0.hasPrefix("@") }
        var name = words.joined(separator: " ").trimmingCharacters(in: .whitespacesAndNewlines)
        if name.isEmpty, let music, !music.isEmpty, !music.lowercased().hasPrefix("original sound") { name = music }
        if name.isEmpty, let author, !author.isEmpty { name = "Sound by @\(author)" }
        return cleanName(name.isEmpty ? "TikTok sound" : name)
    }

    static func cleanName(_ raw: String) -> String {
        let name = raw.replacingOccurrences(of: "_", with: " ").trimmingCharacters(in: .whitespacesAndNewlines)
        if name.isEmpty { return "Saved sound" }
        return name.count > 60 ? String(name.prefix(59)) + "…" : name
    }
}
