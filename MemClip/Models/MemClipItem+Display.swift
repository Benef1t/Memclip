import Foundation

extension MemoryItem {
    var primaryImageURL: URL? {
        attachments.first(where: \.isDisplayableImage)?.localURL ??
        attachments.first(where: \.isDisplayableImage)?.originalURL
    }
}

private extension CaptureAttachment {
    var isDisplayableImage: Bool {
        kind == .image || kind == .screenshot || kind == .remoteImage
    }
}
