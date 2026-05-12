import Foundation

extension MemoryItem {
    var displayableImageAttachments: [CaptureAttachment] {
        attachments.filter { $0.isDisplayableImage && $0.displayImageURL != nil }
    }

    var primaryImageURL: URL? {
        displayableImageAttachments.first?.displayImageURL
    }
}

extension CaptureAttachment {
    var isDisplayableImage: Bool {
        kind == .image || kind == .screenshot || kind == .remoteImage
    }

    var displayImageURL: URL? {
        localURL ?? originalURL
    }
}
