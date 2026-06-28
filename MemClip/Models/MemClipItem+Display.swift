import Foundation

extension MemoryItem {
    var displayableImageAttachments: [CaptureAttachment] {
        attachments.filter { $0.isDisplayableImage && $0.displayImageURL != nil }
    }

    var primaryImageURL: URL? {
        displayableImageAttachments.first?.displayImageURL
    }

    var isVoiceMemo: Bool {
        sourceKind == .voice
    }

    var audioAttachment: CaptureAttachment? {
        attachments.first { $0.kind == .audio }
    }

    /// True when this is a voice memo whose original audio is not present on this
    /// device (e.g. it exceeded the CloudKit sync cap and stayed on the origin device).
    var isVoiceAudioLocalOnly: Bool {
        guard isVoiceMemo, let audioAttachment else { return false }
        guard let url = audioAttachment.localURL else { return true }
        return !FileManager.default.fileExists(atPath: url.path)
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
