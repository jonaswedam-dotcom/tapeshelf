import Foundation

struct FetchedSound {
    let data: Data
    let ext: String
    let name: String
    let source: String
}

enum FetchError: LocalizedError {
    case notALink, unavailable, noSound, refused(Int), tooBig

    var errorDescription: String? {
        switch self {
        case .notALink: return "That doesn't look like a link. Copy it from TikTok's Share menu and try again."
        case .unavailable: return "This video is private, was removed, or isn't available where you are."
        case .noSound: return "Couldn't find a sound at that link. Try a TikTok video link."
        case .refused(let code): return "The site refused the download (error \(code)). Wait a minute and try again."
        case .tooBig: return "That video is too long to save as a sound."
        }
    }
}

/// Turns a shared link into audio. TikTok pages carry the video address in an embedded JSON block;
/// the video downloads when the request carries the cookies from that page visit, so one
/// ephemeral session is used for both steps.
final class LinkFetcher {
    static let userAgent = "Mozilla/5.0 (Macintosh; Intel Mac OS X 10_15_7) AppleWebKit/605.1.15 (KHTML, like Gecko) Version/18.0 Safari/605.1.15"
    private let session: URLSession
    private let maxBytes = 80 * 1024 * 1024

    init() {
        let config = URLSessionConfiguration.ephemeral
        config.timeoutIntervalForRequest = 25
        config.timeoutIntervalForResource = 90
        config.httpAdditionalHeaders = ["User-Agent": Self.userAgent, "Accept-Language": "en-US,en;q=0.9"]
        session = URLSession(configuration: config)
    }

    static func findURL(in text: String) -> URL? {
        let detector = try? NSDataDetector(types: NSTextCheckingResult.CheckingType.link.rawValue)
        let range = NSRange(text.startIndex..., in: text)
        return detector?.firstMatch(in: text, options: [], range: range)?.url
    }

    func fetch(_ url: URL) async throws -> FetchedSound {
        guard let scheme = url.scheme?.lowercased(), scheme == "https" || scheme == "http" else { throw FetchError.notALink }
        let (data, response) = try await session.data(from: url)
        let http = response as? HTTPURLResponse
        if let code = http?.statusCode, code >= 400 { throw FetchError.refused(code) }
        let type = (http?.value(forHTTPHeaderField: "Content-Type") ?? "").lowercased()
        let finalURL = response.url ?? url

        // A direct link to a media file
        if type.hasPrefix("audio/") || type.hasPrefix("video/") {
            guard data.count <= maxBytes else { throw FetchError.tooBig }
            let name = Self.cleanName(finalURL.deletingPathExtension().lastPathComponent)
            return FetchedSound(data: data, ext: Self.ext(for: type, url: finalURL), name: name, source: url.absoluteString)
        }

        let html = String(decoding: data, as: UTF8.self)
        if finalURL.host?.lowercased().contains("tiktok") == true, let sound = try await tiktok(html: html, source: url) {
            return sound
        }
        // Other sites that publish their media in Open Graph tags
        if let media = Self.metaContent(html, property: "og:video") ?? Self.metaContent(html, property: "og:audio"),
           let mediaURL = URL(string: media, relativeTo: finalURL)?.absoluteURL {
            let (bytes, mediaType) = try await download(mediaURL, referer: finalURL)
            let title = Self.metaContent(html, property: "og:title") ?? "Saved sound"
            return FetchedSound(data: bytes, ext: Self.ext(for: mediaType, url: mediaURL), name: Self.cleanName(title), source: url.absoluteString)
        }
        throw FetchError.noSound
    }

    private func tiktok(html: String, source: URL) async throws -> FetchedSound? {
        guard let json = Self.scriptJSON(html, id: "__UNIVERSAL_DATA_FOR_REHYDRATION__"),
              let scope = json["__DEFAULT_SCOPE__"] as? [String: Any],
              let detail = scope["webapp.video-detail"] as? [String: Any] else { return nil }
        if let status = detail["statusCode"] as? Int, status != 0 { throw FetchError.unavailable }
        guard let item = (detail["itemInfo"] as? [String: Any])?["itemStruct"] as? [String: Any] else { throw FetchError.unavailable }

        let video = item["video"] as? [String: Any] ?? [:]
        let music = item["music"] as? [String: Any] ?? [:]
        var candidates: [String] = []
        for key in ["playAddr", "downloadAddr"] {
            if let s = video[key] as? String, !s.isEmpty { candidates.append(s) }
        }
        if let rates = video["bitrateInfo"] as? [[String: Any]] {
            for rate in rates {
                if let list = (rate["PlayAddr"] as? [String: Any])?["UrlList"] as? [String] { candidates += list }
            }
        }
        // Photo posts have no video, only the sound
        if let s = music["playUrl"] as? String, !s.isEmpty { candidates.append(s) }

        let author = (item["author"] as? [String: Any])?["uniqueId"] as? String
        let name = Self.tiktokName(desc: item["desc"] as? String, music: music["title"] as? String, author: author)
        let referer = URL(string: "https://www.tiktok.com/")!
        var lastError: Error = FetchError.noSound
        for candidate in candidates {
            guard let url = URL(string: candidate) else { continue }
            do {
                let (bytes, type) = try await download(url, referer: referer)
                return FetchedSound(data: bytes, ext: Self.ext(for: type, url: url), name: name, source: source.absoluteString)
            } catch {
                lastError = error
            }
        }
        throw lastError
    }

    private func download(_ url: URL, referer: URL) async throws -> (Data, String) {
        var request = URLRequest(url: url)
        request.setValue(referer.absoluteString, forHTTPHeaderField: "Referer")
        let (data, response) = try await session.data(for: request)
        let http = response as? HTTPURLResponse
        let code = http?.statusCode ?? 0
        guard (200..<300).contains(code) else { throw FetchError.refused(code) }
        let type = (http?.value(forHTTPHeaderField: "Content-Type") ?? "").lowercased()
        let isMedia = type.hasPrefix("video/") || type.hasPrefix("audio/") || type.contains("octet-stream") || type.contains("mp4")
        guard isMedia, data.count > 4096 else { throw FetchError.noSound }
        guard data.count <= maxBytes else { throw FetchError.tooBig }
        return (data, type)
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
        if type.contains("m4a") || type.contains("x-m4a") { return "m4a" }
        if type.contains("mp4") || type.hasPrefix("video/") { return "mp4" }
        let fromPath = url.pathExtension.lowercased()
        return fromPath.isEmpty ? "mp4" : fromPath
    }

    static func tiktokName(desc: String?, music: String?, author: String?) -> String {
        let words = (desc ?? "").split(whereSeparator: \.isWhitespace).filter { !$0.hasPrefix("#") && !$0.hasPrefix("@") }
        var name = words.joined(separator: " ").trimmingCharacters(in: .whitespacesAndNewlines)
        if name.isEmpty, let music, !music.isEmpty, music.lowercased() != "original sound" { name = music }
        if name.isEmpty, let author, !author.isEmpty { name = "Sound by @\(author)" }
        return cleanName(name.isEmpty ? "TikTok sound" : name)
    }

    static func cleanName(_ raw: String) -> String {
        let name = raw.replacingOccurrences(of: "_", with: " ").trimmingCharacters(in: .whitespacesAndNewlines)
        if name.isEmpty { return "Saved sound" }
        return name.count > 48 ? String(name.prefix(47)) + "…" : name
    }
}
