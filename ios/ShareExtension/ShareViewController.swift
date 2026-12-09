import UIKit
import UniformTypeIdentifiers

/// The "Tapeshelf" entry in the iOS share sheet. Saves the shared video, sound or link
/// into the shared inbox and closes; the app adds it to the library when it next opens.
final class ShareViewController: UIViewController {
    private let card = UIView()
    private let spinner = UIActivityIndicatorView(style: .medium)
    private let icon = UIImageView()
    private let titleLabel = UILabel()
    private let detailLabel = UILabel()
    private let doneButton = UIButton(type: .system)

    override func viewDidLoad() {
        super.viewDidLoad()
        view.backgroundColor = UIColor.black.withAlphaComponent(0.35)
        buildCard()
        Task { await run() }
    }

    private func buildCard() {
        card.backgroundColor = .secondarySystemBackground
        card.layer.cornerRadius = 22
        card.layer.cornerCurve = .continuous
        card.translatesAutoresizingMaskIntoConstraints = false
        view.addSubview(card)

        icon.tintColor = UIColor(red: 1, green: 0.61, blue: 0.24, alpha: 1)
        icon.contentMode = .scaleAspectFit
        icon.isHidden = true
        titleLabel.font = .preferredFont(forTextStyle: .headline)
        titleLabel.textAlignment = .center
        titleLabel.numberOfLines = 0
        detailLabel.font = .preferredFont(forTextStyle: .subheadline)
        detailLabel.textColor = .secondaryLabel
        detailLabel.textAlignment = .center
        detailLabel.numberOfLines = 0
        doneButton.setTitle("Done", for: .normal)
        doneButton.titleLabel?.font = .preferredFont(forTextStyle: .headline)
        doneButton.isHidden = true
        doneButton.addAction(UIAction { [weak self] _ in self?.finish() }, for: .touchUpInside)
        spinner.startAnimating()

        let stack = UIStackView(arrangedSubviews: [spinner, icon, titleLabel, detailLabel, doneButton])
        stack.axis = .vertical
        stack.alignment = .center
        stack.spacing = 10
        stack.translatesAutoresizingMaskIntoConstraints = false
        card.addSubview(stack)

        NSLayoutConstraint.activate([
            card.centerXAnchor.constraint(equalTo: view.centerXAnchor),
            card.centerYAnchor.constraint(equalTo: view.centerYAnchor),
            card.widthAnchor.constraint(equalToConstant: 300),
            stack.topAnchor.constraint(equalTo: card.topAnchor, constant: 24),
            stack.bottomAnchor.constraint(equalTo: card.bottomAnchor, constant: -20),
            stack.leadingAnchor.constraint(equalTo: card.leadingAnchor, constant: 20),
            stack.trailingAnchor.constraint(equalTo: card.trailingAnchor, constant: -20),
            icon.heightAnchor.constraint(equalToConstant: 36),
            icon.widthAnchor.constraint(equalToConstant: 36)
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
            let sound = try await loadSound()
            try Inbox.save(sound)
            show(title: "Saved to Tapeshelf", detail: "“\(sound.name)” will be in your library when you open Tapeshelf.", symbol: "checkmark.circle.fill")
            try? await Task.sleep(nanoseconds: 1_500_000_000)
            finish()
        } catch {
            show(title: "Couldn't save the sound", detail: error.localizedDescription, symbol: "exclamationmark.triangle.fill", done: true)
        }
    }

    private func loadSound() async throws -> FetchedSound {
        let providers = (extensionContext?.inputItems as? [NSExtensionItem] ?? []).flatMap { $0.attachments ?? [] }

        // A shared video or audio file
        for provider in providers {
            for type in [UTType.movie, UTType.audio] where provider.hasItemConformingToTypeIdentifier(type.identifier) {
                let (data, ext) = try await loadFile(provider, type: type)
                let name = LinkFetcher.cleanName((provider.suggestedName ?? "Shared sound") as String)
                return FetchedSound(data: data, ext: ext, name: name, source: "shared file")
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

    private func loadFile(_ provider: NSItemProvider, type: UTType) async throws -> (Data, String) {
        try await withCheckedThrowingContinuation { continuation in
            provider.loadFileRepresentation(forTypeIdentifier: type.identifier) { url, error in
                guard let url else {
                    continuation.resume(throwing: error ?? FetchError.noSound)
                    return
                }
                do {
                    let data = try Data(contentsOf: url)
                    let ext = url.pathExtension.isEmpty ? (type == .audio ? "m4a" : "mp4") : url.pathExtension.lowercased()
                    continuation.resume(returning: (data, ext))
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
