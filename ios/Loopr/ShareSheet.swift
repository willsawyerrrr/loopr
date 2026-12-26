import LinkPresentation
import RouteKit
import SwiftUI

/// A GPX file on disk and the title its share sheet shows.
struct SharedFile: Identifiable {
    let url: URL
    let title: String

    var id: URL { url }
}

/// The system share sheet for a GPX file, for presenting without a tap on a `ShareLink`.
struct ShareSheet: UIViewControllerRepresentable {
    let file: SharedFile

    func makeUIViewController(context: Context) -> UIActivityViewController {
        UIActivityViewController(activityItems: [ItemSource(file: file)], applicationActivities: nil)
    }

    func updateUIViewController(_ controller: UIActivityViewController, context: Context) {}

    private final class ItemSource: NSObject, UIActivityItemSource {
        let file: SharedFile

        init(file: SharedFile) {
            self.file = file
        }

        func activityViewControllerPlaceholderItem(_ controller: UIActivityViewController) -> Any { file.url }

        func activityViewController(
            _ controller: UIActivityViewController, itemForActivityType activityType: UIActivity.ActivityType?
        ) -> Any? { file.url }

        func activityViewController(
            _ controller: UIActivityViewController, dataTypeIdentifierForActivityType activityType: UIActivity.ActivityType?
        ) -> String { GPXFile.contentType.identifier }

        func activityViewControllerLinkMetadata(_ controller: UIActivityViewController) -> LPLinkMetadata? {
            let metadata = LPLinkMetadata()
            metadata.title = file.title
            return metadata
        }
    }
}
