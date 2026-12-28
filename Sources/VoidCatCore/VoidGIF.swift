import Foundation
#if canImport(AVFoundation)
import AVFoundation
import ImageIO
import UniformTypeIdentifiers
import CoreGraphics
#endif

public enum VoidGIF {
    public static let maxDownloadBytes = 30 * 1024 * 1024
    public static let framesPerSecond = 10
    public static let maxDuration = 6.0
    public static let maxPixelSize = 480

    public enum Source: Equatable, Sendable {
        case data(Data)
        case remote(URL)
    }

    public enum GIFError: Error {
        case invalidData
        case tooLarge
        case downloadFailed
        case conversionFailed
    }

    public static func isGIF(_ data: Data) -> Bool {
        guard data.count >= 13 else { return false }
        let header = String(data: data.prefix(6), encoding: .ascii)
        return header == "GIF87a" || header == "GIF89a"
    }

    public static func isGIFFile(_ url: URL) -> Bool {
        guard url.isFileURL, let handle = try? FileHandle(forReadingFrom: url) else { return false }
        defer { try? handle.close() }
        guard let header = try? handle.read(upToCount: 13) else { return false }
        return isGIF(header)
    }

    /// Resolves either a direct X GIF video URL (`video.twimg.com/tweet_video/<ID>.mp4`)
    /// OR an X GIF dragged poster thumbnail (`pbs.twimg.com/tweet_video_thumb/<ID>.jpg` / `?format=jpg`)
    /// to its canonical downloadable MP4 URL (`https://video.twimg.com/tweet_video/<ID>.mp4`).
    public static func twitterGIFVideoURL(from url: URL) -> URL? {
        guard let scheme = url.scheme?.lowercased(), scheme == "http" || scheme == "https",
              let host = url.host?.lowercased() else { return nil }
        if (host == "video.twimg.com" || host.hasSuffix(".video.twimg.com"))
            && url.path.lowercased().hasPrefix("/tweet_video/")
            && url.pathExtension.lowercased() == "mp4" {
            return url
        }
        if (host == "pbs.twimg.com" || host.hasSuffix(".pbs.twimg.com"))
            && url.path.lowercased().hasPrefix("/tweet_video_thumb/") {
            let lastComponent = url.lastPathComponent
            let mediaID = (lastComponent as NSString).deletingPathExtension
            guard !mediaID.isEmpty, mediaID.count <= 64,
                  mediaID.unicodeScalars.allSatisfy({
                      ($0.value >= 48 && $0.value <= 57) // 0-9
                      || ($0.value >= 65 && $0.value <= 90) // A-Z
                      || ($0.value >= 97 && $0.value <= 122) // a-z
                      || $0 == "_" || $0 == "-"
                  }) else {
                return nil
            }
            return URL(string: "https://video.twimg.com/tweet_video/\(mediaID).mp4")
        }
        return nil
    }

    public static func isTwitterGIF(_ url: URL) -> Bool {
        twitterGIFVideoURL(from: url) != nil
    }

    public static func isRemoteGIF(_ url: URL) -> Bool {
        guard let scheme = url.scheme?.lowercased(), scheme == "http" || scheme == "https" else { return false }
        if isTwitterGIF(url) { return true }
        if url.pathExtension.lowercased() == "gif" { return true }
        let components = URLComponents(url: url, resolvingAgainstBaseURL: false)
        return components?.queryItems?.contains {
            ($0.name.lowercased() == "format" || $0.name.lowercased() == "fm")
                && $0.value?.lowercased() == "gif"
        } ?? false
    }

    public static func decodeDataURL(_ value: String) -> Data? {
        let lower = value.lowercased()
        guard lower.hasPrefix("data:image/gif"),
              let comma = value.firstIndex(of: ",") else { return nil }
        let meta = lower[..<comma]
        let payload = String(value[value.index(after: comma)...])
        let data: Data?
        if meta.contains(";base64") {
            data = Data(base64Encoded: payload, options: .ignoreUnknownCharacters)
        } else {
            data = payload.removingPercentEncoding.map { Data($0.utf8) }
        }
        guard let data = data, isGIF(data), data.count <= maxDownloadBytes else { return nil }
        return data
    }

    private static func matches(_ pattern: String, _ text: String) -> [[String]] {
        guard let regex = try? NSRegularExpression(pattern: pattern, options: [.caseInsensitive, .dotMatchesLineSeparators]) else {
            return []
        }
        let ns = text as NSString
        return regex.matches(in: text, range: NSRange(location: 0, length: ns.length)).map { match in
            (0..<match.numberOfRanges).map { i in
                let range = match.range(at: i)
                return range.location == NSNotFound ? "" : ns.substring(with: range)
            }
        }
    }

    private static func decodeEntities(_ value: String) -> String {
        value
            .replacingOccurrences(of: "&amp;", with: "&")
            .replacingOccurrences(of: "&#38;", with: "&")
            .replacingOccurrences(of: "&#x26;", with: "&")
            .replacingOccurrences(of: "&quot;", with: "\"")
            .replacingOccurrences(of: "&#47;", with: "/")
            .trimmingCharacters(in: .whitespacesAndNewlines)
    }

    public static func source(for value: String, baseURL: URL? = nil) -> Source? {
        let v = decodeEntities(value)
        if let data = decodeDataURL(v) { return .data(data) }
        let url: URL?
        if v.hasPrefix("//") {
            url = URL(string: "https:" + v)
        } else {
            url = URL(string: v, relativeTo: baseURL)?.absoluteURL
        }
        guard let url = url, isRemoteGIF(url) else { return nil }
        return .remote(twitterGIFVideoURL(from: url) ?? url)
    }

    /// Extract animated media from a dragged image/video fragment, not from a large copied article.
    public static func source(fromHTML html: String, baseURL: URL? = nil) -> Source? {
        let withoutTags = html.replacingOccurrences(of: "<[^>]+>", with: " ", options: .regularExpression)
            .trimmingCharacters(in: .whitespacesAndNewlines)
        if withoutTags.count > 160 { return nil }

        var candidates: [Source] = []
        let tags = matches(#"<(?:img|video|source|a)\b[^>]*>"#, html)
        // Prefer actual media elements over enclosing links.
        let ordered = tags.sorted {
            let a = $0[0].lowercased().hasPrefix("<a")
            let b = $1[0].lowercased().hasPrefix("<a")
            return !a && b
        }
        for tag in ordered {
            let attrs = matches(#"([a-zA-Z_:][-a-zA-Z0-9_:.]*)\s*=\s*(?:"([^"]*)"|'([^']*)'|([^\s>]+))"#, tag[0])
            var values: [String: String] = [:]
            for attr in attrs {
                let value = !attr[2].isEmpty ? attr[2] : (!attr[3].isEmpty ? attr[3] : attr[4])
                values[attr[1].lowercased()] = value
            }
            for key in ["src", "poster", "data-src", "data-original", "href"] {
                if let value = values[key], let found = source(for: value, baseURL: baseURL) {
                    candidates.append(found)
                }
            }
            if let srcset = values["srcset"], !srcset.lowercased().hasPrefix("data:") {
                for entry in decodeEntities(srcset).split(separator: ",") {
                    if let first = entry.trimmingCharacters(in: .whitespaces).split(separator: " ").first,
                       let found = source(for: String(first), baseURL: baseURL) {
                        candidates.append(found)
                    }
                }
            }
        }
        if let embedded = candidates.first(where: {
            if case .data = $0 { return true }
            return false
        }) { return embedded }
        if let gif = candidates.first(where: {
            if case .remote(let url) = $0 { return !isTwitterGIF(url) }
            return false
        }) { return gif }
        return candidates.first
    }

    public static func save(_ data: Data, persistence: VoidPersistence, id: UUID = UUID()) throws -> URL {
        guard isGIF(data) else { throw GIFError.invalidData }
        return try persistence.saveStorageFile(data: data, fileExtension: "gif", id: id)
    }

    public static func saveFile(_ url: URL, persistence: VoidPersistence, id: UUID = UUID()) throws -> URL {
        guard isGIFFile(url) else { throw GIFError.invalidData }
        return try save(Data(contentsOf: url), persistence: persistence, id: id)
    }

    public static func loadRemote(_ url: URL) async throws -> Data {
        guard isRemoteGIF(url) else { throw GIFError.invalidData }
        let resolvedURL = twitterGIFVideoURL(from: url) ?? url
        var request = URLRequest(url: resolvedURL)
        request.timeoutInterval = 25
        let (bytes, response) = try await URLSession.shared.bytes(for: request)
        guard let http = response as? HTTPURLResponse, (200..<300).contains(http.statusCode) else {
            throw GIFError.downloadFailed
        }
        if http.expectedContentLength > Int64(maxDownloadBytes) {
            throw GIFError.tooLarge
        }

        let isTwitterVideo = isTwitterGIF(resolvedURL)
        if isTwitterVideo {
            let temporary = FileManager.default.temporaryDirectory
                .appendingPathComponent("VoidCat-\(UUID().uuidString).mp4")
            FileManager.default.createFile(atPath: temporary.path, contents: nil)
            let handle = try FileHandle(forWritingTo: temporary)
            defer {
                try? handle.close()
                try? FileManager.default.removeItem(at: temporary)
            }
            var totalBytes = 0
            var chunk = Data()
            chunk.reserveCapacity(64 * 1024)
            for try await byte in bytes {
                try Task.checkCancellation()
                totalBytes += 1
                guard totalBytes <= maxDownloadBytes else { throw GIFError.tooLarge }
                chunk.append(byte)
                if chunk.count >= 64 * 1024 {
                    try handle.write(contentsOf: chunk)
                    chunk.removeAll(keepingCapacity: true)
                }
            }
            if !chunk.isEmpty {
                try handle.write(contentsOf: chunk)
            }
            try handle.close()
            try Task.checkCancellation()
            #if canImport(AVFoundation)
            return try await convertVideo(at: temporary)
            #else
            throw GIFError.conversionFailed
            #endif
        }

        var data = Data()
        if http.expectedContentLength > 0 {
            data.reserveCapacity(min(Int(http.expectedContentLength), maxDownloadBytes))
        }
        for try await byte in bytes {
            try Task.checkCancellation()
            guard data.count < maxDownloadBytes else { throw GIFError.tooLarge }
            data.append(byte)
        }
        guard isGIF(data) else { throw GIFError.invalidData }
        return data
    }

    #if canImport(AVFoundation)
    public static func convertVideo(at url: URL) async throws -> Data {
        // Downloaded files may have no extension; AVFoundation benefits from an .mp4 suffix.
        let copy = FileManager.default.temporaryDirectory
            .appendingPathComponent("VoidCat-\(UUID().uuidString).mp4")
        try FileManager.default.copyItem(at: url, to: copy)
        defer { try? FileManager.default.removeItem(at: copy) }

        let asset = AVURLAsset(url: copy)
        let duration = try await asset.load(.duration).seconds
        guard duration.isFinite, duration > 0 else { throw GIFError.conversionFailed }
        let length = min(duration, maxDuration)
        let count = max(1, Int(ceil(length * Double(framesPerSecond) - 0.0001)))

        let generator = AVAssetImageGenerator(asset: asset)
        generator.appliesPreferredTrackTransform = true
        generator.maximumSize = CGSize(width: maxPixelSize, height: maxPixelSize)
        let tolerance = CMTime(seconds: 0.5 / Double(framesPerSecond), preferredTimescale: 600)
        generator.requestedTimeToleranceBefore = tolerance
        generator.requestedTimeToleranceAfter = tolerance

        let output = NSMutableData()
        guard let destination = CGImageDestinationCreateWithData(output, UTType.gif.identifier as CFString, count, nil) else {
            throw GIFError.conversionFailed
        }
        CGImageDestinationSetProperties(destination, [
            kCGImagePropertyGIFDictionary: [kCGImagePropertyGIFLoopCount: 0]
        ] as CFDictionary)

        for index in 0..<count {
            try Task.checkCancellation()
            let start = Double(index) / Double(framesPerSecond)
            let delay = max(0.01, min(1.0 / Double(framesPerSecond), length - start))
            let time = CMTime(seconds: start, preferredTimescale: 600)
            let image = try await generator.image(at: time).image
            CGImageDestinationAddImage(destination, image, [
                kCGImagePropertyGIFDictionary: [
                    kCGImagePropertyGIFDelayTime: delay,
                    kCGImagePropertyGIFUnclampedDelayTime: delay
                ]
            ] as CFDictionary)
        }
        guard CGImageDestinationFinalize(destination) else { throw GIFError.conversionFailed }
        let data = output as Data
        guard isGIF(data) else { throw GIFError.conversionFailed }
        return data
    }
    #endif
}
