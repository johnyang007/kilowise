import LinkPresentation
import SwiftUI
import UIKit

/// The image and the words that travel with it.
struct ShareArtifact: Identifiable {
    let id = UUID()
    /// Absent when there is nothing to draw — a destination, for instance, which
    /// is a link and not a page.
    let image: UIImage?
    let text: String
    let title: String

    /// Written where a share sheet wants a file name. A title can be an address,
    /// and an address can have a slash in it.
    var fileName: String {
        let words = title.lowercased().split { !$0.isLetter && !$0.isNumber }
        return "kilowise-\(words.joined(separator: "-").prefix(60)).png"
    }
}

/// The system share sheet, given both the picture and the sentence.
///
/// `ShareLink` would be tidier, but it carries one item: a recipient would get
/// the image without the summary or the summary without the image. Handing
/// `UIActivityViewController` both means Messages attaches the picture *and*
/// quotes the figures, and Mail gets a body.
struct ShareSheet: UIViewControllerRepresentable {
    let artifact: ShareArtifact

    func makeUIViewController(context: Context) -> UIActivityViewController {
        let items: [Any] = artifact.image == nil
            ? [artifact.text]
            : [SharePosterSource(artifact: artifact), artifact.text]
        return UIActivityViewController(activityItems: items, applicationActivities: nil)
    }

    func updateUIViewController(_ controller: UIActivityViewController, context: Context) {}
}

/// Names the image properly and gives the sheet something to preview.
private final class SharePosterSource: NSObject, UIActivityItemSource {
    let artifact: ShareArtifact

    init(artifact: ShareArtifact) {
        self.artifact = artifact
    }

    func activityViewControllerPlaceholderItem(_ controller: UIActivityViewController) -> Any {
        artifact.image ?? artifact.text
    }

    func activityViewController(
        _ controller: UIActivityViewController,
        itemForActivityType type: UIActivity.ActivityType?
    ) -> Any? {
        // A file URL where one is wanted, so the attachment arrives named rather
        // than as "Image.png".
        guard let image = artifact.image, let data = image.pngData() else { return artifact.text }
        let url = FileManager.default.temporaryDirectory.appending(path: artifact.fileName)
        do {
            try data.write(to: url, options: .atomic)
            return url
        } catch {
            return image
        }
    }

    func activityViewController(
        _ controller: UIActivityViewController,
        subjectForActivityType type: UIActivity.ActivityType?
    ) -> String {
        artifact.title
    }

    /// What the sheet shows at the top.
    ///
    /// Without this the sheet previews whichever item it likes — which, with a
    /// summary travelling beside the picture, is the summary, so the owner taps
    /// share and sees a page of text where their car should be.
    func activityViewControllerLinkMetadata(_ controller: UIActivityViewController) -> LPLinkMetadata? {
        let metadata = LPLinkMetadata()
        metadata.title = artifact.title
        if let image = artifact.image {
            metadata.imageProvider = NSItemProvider(object: image)
            metadata.iconProvider = NSItemProvider(object: image)
        }
        return metadata
    }
}
