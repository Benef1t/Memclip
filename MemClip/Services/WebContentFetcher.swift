import Foundation
import LinkPresentation
import UniformTypeIdentifiers

enum WebContentPlatform: String {
    case generic
    case weibo
    case xiaohongshu

    static func detect(from url: URL) -> WebContentPlatform {
        let host = (url.host ?? "").lowercased()
        let value = url.absoluteString.lowercased()

        if host.contains("weibo.") || host.contains("weibo.com") || host.contains("weibo.cn") || host.contains("sinaurl") {
            return .weibo
        }

        if host.contains("xiaohongshu.com") ||
            host.contains("xhslink.com") ||
            host.contains("xhsurl.com") ||
            host.contains("xhscdn.com") ||
            value.contains("xiaohongshu") {
            return .xiaohongshu
        }

        return .generic
    }

    var label: String? {
        switch self {
        case .generic: return nil
        case .weibo: return "微博"
        case .xiaohongshu: return "小红书"
        }
    }
}

struct WebExtractionResult {
    var title: String?
    var text: String
    var remoteImageURLs: [URL]
    var platform: WebContentPlatform
}

struct WebContentFetcher {
    func extract(from url: URL) async -> WebExtractionResult {
        var title: String?
        var imageURLs: [URL] = []
        let requestedPlatform = WebContentPlatform.detect(from: url)

        if let metadata = try? await fetchLinkMetadata(for: url) {
            title = metadata.title
        }

        guard let fetched = try? await fetchHTML(from: url) else {
            return WebExtractionResult(
                title: title,
                text: "",
                remoteImageURLs: uniqueURLs(imageURLs),
                platform: requestedPlatform
            )
        }

        let html = fetched.html
        let finalURL = fetched.finalURL
        let platform = requestedPlatform == .generic ? WebContentPlatform.detect(from: finalURL) : requestedPlatform

        if title == nil {
            title = firstMetaContent(in: html, keys: ["og:title", "twitter:title"]) ??
                firstMatch(in: html, pattern: #"<title[^>]*>(.*?)</title>"#)
        }

        let description = firstMetaContent(in: html, keys: ["og:description", "twitter:description", "description"])
        let socialText = platform == .generic ? nil : bestSocialText(in: html)
        imageURLs.append(contentsOf: extractImageURLs(from: html, baseURL: finalURL, platform: platform))

        let readableText = cleanedText(
            html
            .replacingOccurrences(of: #"<script[\s\S]*?</script>"#, with: " ", options: .regularExpression)
            .replacingOccurrences(of: #"<style[\s\S]*?</style>"#, with: " ", options: .regularExpression)
            .replacingOccurrences(of: #"<[^>]+>"#, with: " ", options: .regularExpression)
        )
        let textParts = uniqueTexts([description, socialText, readableText])
        let extractedText = String(textParts.joined(separator: "\n\n").prefix(6_000))

        let cleanTitle = cleanedText(title ?? "")
        return WebExtractionResult(
            title: cleanTitle.isEmpty ? nil : cleanTitle,
            text: extractedText,
            remoteImageURLs: uniqueURLs(imageURLs),
            platform: platform
        )
    }

    private func fetchLinkMetadata(for url: URL) async throws -> LPLinkMetadata {
        try await withCheckedThrowingContinuation { continuation in
            let provider = LPMetadataProvider()
            provider.startFetchingMetadata(for: url) { metadata, error in
                if let metadata {
                    continuation.resume(returning: metadata)
                } else {
                    continuation.resume(throwing: error ?? URLError(.badServerResponse))
                }
            }
        }
    }

    private func fetchHTML(from url: URL) async throws -> (html: String, finalURL: URL) {
        var request = URLRequest(url: url)
        request.timeoutInterval = 12
        request.setValue(
            "Mozilla/5.0 (iPhone; CPU iPhone OS 17_0 like Mac OS X) AppleWebKit/605.1.15 (KHTML, like Gecko) Version/17.0 Mobile/15E148 Safari/604.1",
            forHTTPHeaderField: "User-Agent"
        )
        request.setValue(
            "text/html,application/xhtml+xml,application/xml;q=0.9,*/*;q=0.8",
            forHTTPHeaderField: "Accept"
        )
        let (data, response) = try await URLSession.shared.data(for: request)
        let html = String(data: data, encoding: .utf8) ?? String(data: data, encoding: .unicode) ?? ""
        return (html, response.url ?? url)
    }

    private func firstMetaContent(in html: String, keys: [String]) -> String? {
        for key in keys {
            let escapedKey = NSRegularExpression.escapedPattern(for: key)
            let patterns = [
                #"<meta[^>]+(?:property|name)=["']\#(escapedKey)["'][^>]+content=["']([^"']*)["'][^>]*>"#,
                #"<meta[^>]+content=["']([^"']*)["'][^>]+(?:property|name)=["']\#(escapedKey)["'][^>]*>"#
            ]

            for pattern in patterns {
                if let value = firstMatch(in: html, pattern: pattern) {
                    let cleaned = cleanedText(value)
                    if !cleaned.isEmpty {
                        return cleaned
                    }
                }
            }
        }

        return nil
    }

    private func bestSocialText(in html: String) -> String? {
        let keys = ["note_content", "desc", "description", "content", "text_raw", "text", "title"]
        let candidates = keys.flatMap { key in
            allMatches(
                in: html,
                pattern: #""\#(NSRegularExpression.escapedPattern(for: key))"\s*:\s*"((?:\\.|[^"\\]){8,2400})""#
            )
        }
        .map(cleanedText)
        .filter { value in
            value.count >= 8 &&
                !value.localizedCaseInsensitiveContains("javascript") &&
                !value.localizedCaseInsensitiveContains("stylesheet")
        }

        return candidates.max { $0.count < $1.count }
    }

    private func extractImageURLs(from html: String, baseURL: URL, platform: WebContentPlatform) -> [URL] {
        let patterns = [
            #"<meta[^>]+property=["']og:image(?::url)?["'][^>]+content=["']([^"']+)["'][^>]*>"#,
            #"<meta[^>]+content=["']([^"']+)["'][^>]+property=["']og:image(?::url)?["'][^>]*>"#,
            #"<meta[^>]+(?:name|property)=["']twitter:image["'][^>]+content=["']([^"']+)["'][^>]*>"#,
            #"<img[^>]+src=["']([^"']+)["'][^>]*>"#,
            #"(https?:\\?/\\?/[^"'\s<>]+?\.(?:jpg|jpeg|png|webp|heic)[^"'\s<>]*)"#,
            #""(?:url|src|image|imageUrl|image_url|pic|picUrl|pic_url|large|original|origin|thumbnail|cover)"\s*:\s*"(https?:\\?/\\?/[^"\\]+)""#,
            #"(https?:\\?/\\?/[^"'\s<>]+?(?:sinaimg|xhscdn|sns-webpic|xiaohongshu|xhs)[^"'\s<>]*)"#
        ]

        let urls = patterns.flatMap { pattern in
            allMatches(in: html, pattern: pattern).compactMap { rawValue in
                normalizedImageURL(from: rawValue, baseURL: baseURL)
            }
        }
        .flatMap { imageURLVariants(for: $0, platform: platform) }
        .filter { isLikelyImageURL($0, platform: platform) }

        guard platform != .generic else {
            return urls
        }

        return urls.sorted {
            platformImageScore($0, platform: platform) > platformImageScore($1, platform: platform)
        }
    }

    private func normalizedImageURL(from rawValue: String, baseURL: URL) -> URL? {
        var cleaned = cleanedText(rawValue)
            .replacingOccurrences(of: "\\/", with: "/")
            .replacingOccurrences(of: "\\u002F", with: "/")

        if let stopIndex = cleaned.firstIndex(where: { character in
            character == "\"" || character == "'" || character == "<" || character == ">"
        }) {
            cleaned = String(cleaned[..<stopIndex])
        }
        cleaned = cleaned.trimmingCharacters(in: CharacterSet(charactersIn: " \n\r\t,);]"))

        guard
            let url = URL(string: cleaned, relativeTo: baseURL)?.absoluteURL,
            let scheme = url.scheme?.lowercased(),
            scheme == "http" || scheme == "https"
        else {
            return nil
        }

        return url
    }

    private func imageURLVariants(for url: URL, platform: WebContentPlatform) -> [URL] {
        guard platform == .weibo else { return [url] }

        let replacements = ["/orj360/", "/mw690/", "/mw1024/", "/thumb150/", "/thumbnail/"]
        let value = url.absoluteString
        let largeValues = replacements
            .filter { value.contains($0) }
            .map { value.replacingOccurrences(of: $0, with: "/large/") }

        return ([value] + largeValues).compactMap(URL.init(string:))
    }

    private func isLikelyImageURL(_ url: URL, platform: WebContentPlatform) -> Bool {
        if UTType(filenameExtension: url.pathExtension)?.conforms(to: .image) == true {
            return true
        }

        let host = (url.host ?? "").lowercased()
        let value = url.absoluteString.lowercased()

        switch platform {
        case .weibo:
            return host.contains("sinaimg") ||
                value.contains("/large/") ||
                value.contains("/mw690/") ||
                value.contains("/orj360/") ||
                value.contains("weiboimg")
        case .xiaohongshu:
            return host.contains("xhscdn") ||
                host.contains("sns-webpic") ||
                value.contains("sns-webpic") ||
                value.contains("imageview2") ||
                value.contains("xiaohongshu")
        case .generic:
            return false
        }
    }

    private func platformImageScore(_ url: URL, platform: WebContentPlatform) -> Int {
        let host = (url.host ?? "").lowercased()
        let value = url.absoluteString.lowercased()

        switch platform {
        case .weibo:
            if host.contains("sinaimg") || value.contains("/large/") || value.contains("/mw") { return 3 }
            if value.contains("weibo") { return 2 }
        case .xiaohongshu:
            if host.contains("xhscdn") || host.contains("xiaohongshu") || value.contains("sns-webpic") { return 3 }
            if value.contains("xhs") { return 2 }
        case .generic:
            break
        }

        return 1
    }

    private func firstMatch(in text: String, pattern: String) -> String? {
        allMatches(in: text, pattern: pattern).first
    }

    private func allMatches(in text: String, pattern: String) -> [String] {
        guard let expression = try? NSRegularExpression(pattern: pattern, options: [.caseInsensitive]) else {
            return []
        }

        let range = NSRange(text.startIndex..., in: text)
        return expression.matches(in: text, range: range).compactMap { result in
            guard let matchRange = Range(result.range(at: 1), in: text) else { return nil }
            return String(text[matchRange])
        }
    }

    private func uniqueURLs(_ urls: [URL]) -> [URL] {
        var seen = Set<String>()
        return urls.filter { url in
            let value = url.absoluteString
            guard !seen.contains(value) else { return false }
            seen.insert(value)
            return true
        }
    }

    private func uniqueTexts(_ texts: [String?]) -> [String] {
        var seen = Set<String>()
        return texts
            .compactMap { $0 }
            .map(cleanedText)
            .filter { !$0.isEmpty }
            .filter { value in
                let key = String(value.prefix(240))
                guard !seen.contains(key) else { return false }
                seen.insert(key)
                return true
            }
    }

    private func cleanedText(_ text: String) -> String {
        decodedEscapes(text)
            .replacingOccurrences(of: "&nbsp;", with: " ")
            .replacingOccurrences(of: "&amp;", with: "&")
            .replacingOccurrences(of: "&lt;", with: "<")
            .replacingOccurrences(of: "&gt;", with: ">")
            .replacingOccurrences(of: "&quot;", with: "\"")
            .replacingOccurrences(of: "&#34;", with: "\"")
            .replacingOccurrences(of: "&#39;", with: "'")
            .replacingOccurrences(of: "&#x2F;", with: "/")
            .components(separatedBy: .whitespacesAndNewlines)
            .filter { !$0.isEmpty }
            .joined(separator: " ")
            .trimmingCharacters(in: .whitespacesAndNewlines)
    }

    private func decodedEscapes(_ text: String) -> String {
        var result = text.replacingOccurrences(of: "\\/", with: "/")
        guard let expression = try? NSRegularExpression(pattern: #"\\u([0-9a-fA-F]{4})"#) else {
            return result
        }

        let matches = expression.matches(in: result, range: NSRange(result.startIndex..., in: result)).reversed()
        for match in matches {
            guard
                let wholeRange = Range(match.range(at: 0), in: result),
                let codeRange = Range(match.range(at: 1), in: result),
                let code = UInt32(result[codeRange], radix: 16),
                let scalar = UnicodeScalar(code)
            else {
                continue
            }
            result.replaceSubrange(wholeRange, with: String(scalar))
        }

        return result
    }
}
