import AppKit
import Foundation
import Vision
import VoidCatCore

enum CardActionError: LocalizedError {
    case imageLoadFailed
    case noTextRecognized
}

enum CardActions {
    @MainActor
    static func copyImage(for item: VoidItem) -> Bool {
        if let url = item.fileURL, VoidGIF.isGIFFile(url), let data = try? Data(contentsOf: url) {
            let pb = NSPasteboard.general
            pb.clearContents()
            let entry = NSPasteboardItem()
            entry.setString(url.absoluteString, forType: .fileURL)
            entry.setData(data, forType: NSPasteboard.PasteboardType("com.compuserve.gif"))
            let wrote = pb.writeObjects([entry])
            ClipboardImageWatcher.markInternalPasteboardChange()
            return wrote
        }
        guard let url = item.fileURL, let image = NSImage(contentsOf: url) else {
            return false
        }
        let pb = NSPasteboard.general
        pb.clearContents()
        let wrote = pb.writeObjects([image])
        ClipboardImageWatcher.markInternalPasteboardChange()
        return wrote
    }

    @MainActor
    static func copyPlainText(for item: VoidItem) -> Bool {
        let raw: String
        switch item.kind {
        case .text:
            raw = item.textContent ?? item.title
        case .url:
            raw = item.urlString ?? item.title
        case .file, .image:
            raw = item.filePath ?? item.title
        }
        let cleaned = TextCleaner.cleanPlainText(raw)
        let pb = NSPasteboard.general
        pb.clearContents()
        let wrote = pb.setString(cleaned, forType: .string)
        ClipboardImageWatcher.markInternalPasteboardChange()
        return wrote
    }

    @MainActor
    static func openItem(_ item: VoidItem) {
        switch item.kind {
        case .url:
            if let url = item.webURL {
                NSWorkspace.shared.open(url)
            }
        case .file, .image:
            if let url = item.fileURL {
                NSWorkspace.shared.open(url)
            }
        case .text:
            _ = copyPlainText(for: item)
        }
    }

    /// Offline OCR via Apple Vision with automatic multi-language detection (macOS 13+).
    static func runOfflineOCR(
        for item: VoidItem,
        completion: @escaping @MainActor (Result<String, Error>) -> Void
    ) {
        guard let url = item.fileURL else {
            Task { @MainActor in completion(.failure(CardActionError.imageLoadFailed)) }
            return
        }

        DispatchQueue.global(qos: .userInitiated).async {
            guard let image = NSImage(contentsOf: url),
                  let cgImage = image.cgImage(forProposedRect: nil, context: nil, hints: nil) else {
                Task { @MainActor in completion(.failure(CardActionError.imageLoadFailed)) }
                return
            }

            let request = VNRecognizeTextRequest()
            request.recognitionLevel = .accurate
            request.automaticallyDetectsLanguage = true
            request.usesLanguageCorrection = true

            let handler = VNImageRequestHandler(cgImage: cgImage, options: [:])
            do {
                try handler.perform([request])
                let observations = request.results ?? []
                let lines = observations.compactMap { $0.topCandidates(1).first?.string }
                let joined = TextCleaner.cleanPlainText(lines.joined(separator: "\n"))
                if joined.isEmpty {
                    Task { @MainActor in completion(.failure(CardActionError.noTextRecognized)) }
                } else {
                    Task { @MainActor in
                        let pb = NSPasteboard.general
                        pb.clearContents()
                        pb.setString(joined, forType: .string)
                        ClipboardImageWatcher.markInternalPasteboardChange()
                        completion(.success(joined))
                    }
                }
            } catch {
                Task { @MainActor in completion(.failure(error)) }
            }
        }
    }

    /// Compresses/converts an image item to JPEG off the main thread in VoidCat's temp export directory
    /// so it never leaves orphan files inside managed `Storage/` (and never vanishes mid-paste).
    static func compressToJPEGAsync(
        for item: VoidItem,
        quality: CGFloat = 0.78,
        completion: @escaping @MainActor ((url: URL, oldBytes: Int, newBytes: Int)?) -> Void
    ) {
        guard let srcURL = item.fileURL else {
            Task { @MainActor in completion(nil) }
            return
        }
        let stem = srcURL.deletingPathExtension().lastPathComponent
        DispatchQueue.global(qos: .userInitiated).async {
            guard let srcData = try? Data(contentsOf: srcURL),
                  let image = NSImage(data: srcData),
                  let tiff = image.tiffRepresentation,
                  let bitmap = NSBitmapImageRep(data: tiff),
                  let jpegData = bitmap.representation(using: .jpeg, properties: [.compressionFactor: quality]) else {
                Task { @MainActor in completion(nil) }
                return
            }

            let exportDir = FileManager.default.temporaryDirectory
                .appendingPathComponent("VoidCatJPEGExports", isDirectory: true)
            do {
                try FileManager.default.createDirectory(at: exportDir, withIntermediateDirectories: true)
                let outURL = exportDir.appendingPathComponent("\(stem)-\(UUID().uuidString.prefix(8)).jpg")
                try jpegData.write(to: outURL, options: .atomic)
                Task { @MainActor in
                    let pb = NSPasteboard.general
                    pb.clearContents()
                    pb.writeObjects([outURL as NSURL])
                    ClipboardImageWatcher.markInternalPasteboardChange()
                    completion((outURL, srcData.count, jpegData.count))
                }
            } catch {
                Task { @MainActor in completion(nil) }
            }
        }
    }

    static func formatByteSize(_ bytes: Int) -> String {
        let kb = Double(bytes) / 1024.0
        if kb < 1024 {
            return String(format: "%.0f KB", max(1, kb))
        }
        return String(format: "%.1f MB", kb / 1024.0)
    }
}
