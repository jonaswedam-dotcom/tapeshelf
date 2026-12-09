import UIKit
import UniformTypeIdentifiers

/// The "Tapeshelf" entry in the iOS share sheet. Downloads the shared link (or takes the shared
/// file), decodes it with Apple's decoder and stores it in the shared inbox; the app adds it to
/// the library the next time it opens.
final class ShareViewController: UIViewController {
    private let card = UIView()
    private let spinner = UIActivityIndicatorView(style: .medium)
    private let icon = UIImageView()
    private let titleLabel = UILabel()
    private let detailLabel = UILabel()
    private let doneButton = UIButton(type: .system)
    private let accent = UIColor(red: 1, green: 0.62, blue: 0.26, alpha: 1)

    override func viewDidLoad() {
        super.viewDidLoad()
        view.backgroundColor = UIColor.black.withAlphaComponent(0.3)
        buildCard()
        Task { await run() }
    }

    private func buildCard() {
        let blur = UIVisualEffectView(effect: UIBlurEffect(style: .systemThickMaterial))
        blur.translatesAutoresizingMaskIntoConstraints = false
        blur.layer.cornerRadius = 24
        blur.layer.cornerCurve = .continuous
        blur.clipsToBounds = true
        card.translatesAutoresizingMaskIntoConstraints = false
        card.addSubview(blur)
        view.addSubview(card)

        icon.tintColor = accent
        icon.contentMode = .scaleAspectFit
        icon.isHidden = true
        icon.preferredSymbolConfiguration = UIImage.SymbolConfiguration(pointSize: 34, weight: .semibold)
        titleLabel.font = .systemFont(ofSize: 17, weight: .semibold)
        titleLabel.textAlignment = .center
        titleLabel.numberOfLines = 0
        detailLabel.font = .preferredFont(forTextStyle: .subheadline)
        detailLabel.textColor = .secondaryLabel
        detailLabel.textAlignment = .center
        detailLabel.numberOfLines = 0
        var config = UIButton.Configuration.filled()
        config.title = "Done"
        config.baseBackgroundColor = accent
        config.baseForegroundColor = .black
        config.cornerStyle = .capsule
        doneButton.configuration = config
        doneButton.isHidden = true
        doneButton.addAction(UIAction { [weak self] _ in self?.finish() }, for: .touchUpInside)
        spinner.startAnimating()

        let stack = UIStackView(arrangedSubviews: [spinner, icon, titleLabel, detailLabel, doneButton])
        stack.axis = .vertical
        stack.alignment = .center
        stack.spacing = 8
        stack.setCustomSpacing(16, after: detailLabel)
        stack.translatesAutoresizingMaskIntoConstraints = false
        card.addSubview(stack)

        NSLayoutConstraint.activate([
            card.centerXAnchor.constraint(equalTo: view.centerXAnchor),
            card.centerYAnchor.constraint(equalTo: view.centerYAnchor),
            card.widthAnchor.constraint(equalToConstant: 290),
            blur.topAnchor.constraint(equalTo: card.topAnchor),
            blur.bottomAnchor.constraint(equalTo: card.bottomAnchor),
            blur.leadingAnchor.constraint(equalTo: card.leadingAnchor),
            blur.trailingAnchor.constraint(equalTo: card.trailingAnchor),
            stack.topAnchor.constraint(equalTo: card.topAnchor, constant: 26),
            stack.bottomAnchor.constraint(equalTo: card.bottomAnchor, constant: -22),
            stack.leadingAnchor.constraint(equalTo: card.leadingAnchor, constant: 22),
            stack.trailingAnchor.constraint(equalTo: card.trailingAnchor, constant: -22),
            doneButton.widthAnchor.constraint(equalToConstant: 140)
        ])
    }

    private func show(title: String, detail: String, symbol: String? = nil, done: Bool = false) {
        titleLabel.text = title
        detailLabel.text = detail
        spinner.isHidden = symbol != nil
        icon.isHidden = symbol == nil
        if let symbol { icon.image = UIImage(systemName: symbol) }
        doneButton.isHidden = !done
    }

    private func run() async {
        show(title: "Saving sound…", detail: "Getting the audio from what you shared.")
        do {
            let media = try await loadMedia()
            let item = try await Inbox.store(media)
            UINotificationFeedbackGenerator().notificationOccurred(.success)
            show(title: "Saved to Tapeshelf", detail: "“\(item.name)” will be in your library when you open Tapeshelf.", symbol: "checkmark.circle.fill")
            try? await Task.sleep(nanoseconds: 1_300_000_000)
            finish()
        } catch {
            UINotificationFeedbackGenerator().notificationOccurred(.error)
            show(title: "Couldn't save the sound", detail: error.localizedDescription, symbol: "exclamationmark.triangle.fill", done: true)
        }
    }

    private func loadMedia() async throws -> FetchedMedia {
        let providers = (extensionContext?.inputItems as? [NSExtensionItem] ?? []).flatMap { $0.attachments ?? [] }

        // A shared video or audio file
        for provider in providers {
            for type in [UTType.movie, UTType.audio] where provider.hasItemConformingToTypeIdentifier(type.identifier) {
                let file = try await copyFile(provider, type: type)
                let name = LinkFetcher.cleanName(provider.suggestedName ?? "Shared sound")
                return FetchedMedia(file: file, name: name, source: "shared file", via: "file")
            }
        }
        // A link, or text that contains one (TikTok shares both)
        for provider in providers where provider.hasItemConformingToTypeIdentifier(UTType.url.identifier) {
            if let url = try? await provider.loadItem(forTypeIdentifier: UTType.url.identifier) as? URL, !url.isFileURL {
                return try await LinkFetcher().fetch(url)
            }
        }
        for provider in providers where provider.hasItemConformingToTypeIdentifier(UTType.plainText.identifier) {
            if let text = try? await provider.loadItem(forTypeIdentifier: UTType.plainText.identifier) as? String,
               let url = LinkFetcher.findURL(in: text) {
                return try await LinkFetcher().fetch(url)
            }
        }
        throw FetchError.notALink
    }

    /// Copies the shared file to our temp folder without loading it into memory.
    private func copyFile(_ provider: NSItemProvider, type: UTType) async throws -> URL {
        try await withCheckedThrowingContinuation { continuation in
            provider.loadFileRepresentation(forTypeIdentifier: type.identifier) { url, error in
                guard let url else {
                    continuation.resume(throwing: error ?? FetchError.noSound)
                    return
                }
                let ext = url.pathExtension.isEmpty ? (type == .audio ? "m4a" : "mp4") : url.pathExtension.lowercased()
                let target = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString).appendingPathExtension(ext)
                do {
                    let size = (try url.resourceValues(forKeys: [.fileSizeKey]).fileSize) ?? 0
                    guard size <= 500 * 1024 * 1024 else { throw FetchError.tooBig }
                    try FileManager.default.copyItem(at: url, to: target)
                    continuation.resume(returning: target)
                } catch {
                    continuation.resume(throwing: error)
                }
            }
        }
    }

    private func finish() {
        extensionContext?.completeRequest(returningItems: nil)
    }
}
