import Foundation
import AppKit
import ImageIO
import UniformTypeIdentifiers
import VoidCatCore

@main
struct InteractionGIFCheck {
    static var checks = 0

    static func check(_ condition: @autoclosure () -> Bool, _ message: String) {
        checks += 1
        if !condition() {
            fputs("FAIL: " + message + "\n", stderr)
            exit(1)
        }
    }

    static func frameCount(_ data: Data) -> Int {
        guard let source = CGImageSourceCreateWithData(data as CFData, nil) else { return 0 }
        return CGImageSourceGetCount(source)
    }

    static func makeGIF() -> Data {
        let data = NSMutableData()
        let dest = CGImageDestinationCreateWithData(data, UTType.gif.identifier as CFString, 3, nil)!
        CGImageDestinationSetProperties(dest, [kCGImagePropertyGIFDictionary: [kCGImagePropertyGIFLoopCount: 0]] as CFDictionary)
        for i in 0..<3 {
            let ctx = CGContext(data: nil, width: 32, height: 24, bitsPerComponent: 8, bytesPerRow: 0,
                                space: CGColorSpaceCreateDeviceRGB(),
                                bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
            ctx.setFillColor(CGColor(red: i == 0 ? 1 : 0, green: i == 1 ? 1 : 0, blue: i == 2 ? 1 : 0, alpha: 1))
            ctx.fill(CGRect(x: 0, y: 0, width: 32, height: 24))
            CGImageDestinationAddImage(dest, ctx.makeImage()!, [
                kCGImagePropertyGIFDictionary: [kCGImagePropertyGIFDelayTime: 0.1]
            ] as CFDictionary)
        }
        check(CGImageDestinationFinalize(dest), "create GIF fixture")
        return data as Data
    }

    static func main() async throws {
        for scale in [0.75, 1.0, 1.5] {
            for emerge in [0.24, 0.5, 0.62, 0.76, 1.0] {
                for count in 0...6 {
                    let size = CGSize(width: 600 * scale, height: 432 * scale)
                    let left = VoidCatInteractionGeometry(panelSize: size, edgeSide: .left, emerge: emerge, belly: Double(count) / 6, scale: scale)
                    let right = VoidCatInteractionGeometry(panelSize: size, edgeSide: .right, emerge: emerge, belly: Double(count) / 6, scale: scale)
                    let h = left.head
                    let front = Double(h.x) + 158 * 0.245 * scale

                    for geo in [left, right] {
                        check(geo.containsDrop(geo.panelPoint(geo.head)), "face center")
                        check(geo.containsDrop(geo.panelPoint(geo.mouth)), "mouth")
                        check(geo.containsDrop(geo.panelPoint(CGPoint(x: front + 10 * scale, y: Double(h.y) + 6 * scale))), "10pt in front")
                        check(!geo.containsDrop(geo.panelPoint(CGPoint(x: front + 22 * scale, y: Double(h.y) + 6 * scale))), "22pt in front")
                        for distance in [80.0, 100.0, 150.0, 250.0] {
                            let p = geo.panelPoint(CGPoint(x: front + distance * scale, y: Double(h.y) + 6 * scale))
                            check(!geo.containsDrop(p), "distant point")
                            check(!geo.containsFace(p), "distant face point")
                        }
                        check(!geo.containsDrop(geo.panelPoint(CGPoint(x: h.x, y: h.y - 70 * scale))), "above face")
                        check(!geo.containsDrop(CGPoint(x: -1, y: h.y)), "outside panel")
                        check(geo.containsCat(geo.panelPoint(geo.head)), "cat remains clickable")
                        check(!geo.containsCat(CGPoint(x: size.width / 2, y: 2)), "transparent corner")

                        if let thumb = geo.thumbnailFrame(original: CGSize(width: 800, height: 600)) {
                            check(abs(thumb.width - 40) < 0.001 && abs(thumb.height - 30) < 0.001, "thumbnail size")
                            check(!thumb.contains(geo.panelPoint(geo.head)), "thumbnail away from eyes")
                        } else {
                            check(false, "thumbnail exists")
                        }
                    }
                    for x in stride(from: 0.0, through: 220.0 * scale, by: 10 * scale) {
                        for dy in stride(from: -60.0, through: 100.0, by: 10 * scale) {
                            let p = CGPoint(x: x, y: Double(h.y) + dy * scale)
                            check(left.containsDrop(left.panelPoint(p)) == right.containsDrop(right.panelPoint(p)), "mirror drop")
                            check(left.containsCat(left.panelPoint(p), pawReach: 0.85) == right.containsCat(right.panelPoint(p), pawReach: 0.85), "mirror cat")
                        }
                    }
                }
            }
        }

        check(VoidCatInteractionGeometry.thumbnailSize(for: .zero) == nil, "zero preview rejected")
        check(VoidCatInteractionGeometry.thumbnailSize(for: CGSize(width: CGFloat.nan, height: 10)) == nil, "invalid preview rejected")
        check(VoidCatInteractionGeometry.thumbnailSize(for: CGSize(width: 20, height: 10)) == CGSize(width: 20, height: 10), "small preview not enlarged")
        let portrait = VoidCatInteractionGeometry.thumbnailSize(for: CGSize(width: 300, height: 900))!
        check(abs(portrait.height - 40) < 0.001 && portrait.width > 0, "portrait preview")

        let temp = FileManager.default.temporaryDirectory.appendingPathComponent("VoidCatCheck-" + UUID().uuidString)
        try FileManager.default.createDirectory(at: temp, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: temp) }
        let persistence = VoidPersistence(baseDirectory: temp.appendingPathComponent("store"))
        let gif: Data
        if CommandLine.arguments.count > 2 {
            gif = try Data(contentsOf: URL(fileURLWithPath: CommandLine.arguments[2]))
        } else {
            gif = makeGIF()
        }
        check(String(data: gif.prefix(6), encoding: .ascii) == "GIF89a", "GIF89a fixture")
        let saved = try VoidGIF.save(gif, persistence: persistence)
        check(saved.pathExtension == "gif", "saved extension")
        let savedData = try Data(contentsOf: saved)
        check(savedData == gif && frameCount(savedData) == 3, "original GIF bytes and frames")

        let local = temp.appendingPathComponent("local.gif")
        try gif.write(to: local)
        check(VoidGIF.isGIFFile(local), "local GIF detection")
        let copied = try VoidGIF.saveFile(local, persistence: persistence)
        let copiedData = try Data(contentsOf: copied)
        check(copiedData == gif && FileManager.default.fileExists(atPath: local.path), "local GIF copied intact")

        var gif87 = gif
        gif87.replaceSubrange(0..<6, with: Data("GIF87a".utf8))
        check(VoidGIF.isGIF(gif87), "GIF87a header")
        check(!VoidGIF.isGIF(Data("not a gif image".utf8)), "reject non-GIF")

        let remote = URL(string: "https://example.com/cat.GIF?size=large#frame")!
        check(VoidGIF.source(for: remote.absoluteString) == .remote(remote), "GIF URL with query")
        check(VoidGIF.source(fromHTML: "<img alt='cat' src='https://example.com/cat.gif?a=1&amp;b=2'>") ==
              .remote(URL(string: "https://example.com/cat.gif?a=1&b=2")!), "HTML image")
        let tweet = URL(string: "https://video.twimg.com/tweet_video/ABC123.mp4?tag=12")!
        check(VoidGIF.source(fromHTML: "<video loop><source src=\"" + tweet.absoluteString + "\"></video>") == .remote(tweet), "X video HTML")
        check(VoidGIF.source(for: "https://x.com/user/status/123") == nil, "post link is not media")
        check(VoidGIF.source(for: "https://video.twimg.com/ext_tw_video/ABC.mp4") == nil, "ordinary video unchanged")
        check(VoidGIF.source(for: "https://example.com/photo.png") == nil, "static image unchanged")
        check(VoidGIF.source(fromHTML: "<img src='data:image/gif;base64," + gif.base64EncodedString() + "'>") == .data(gif), "embedded GIF")

        if CommandLine.arguments.count > 1 {
            let video = URL(fileURLWithPath: CommandLine.arguments[1])
            let converted = try await VoidGIF.convertVideo(at: video)
            check(VoidGIF.isGIF(converted), "converted GIF header")
            let frames = frameCount(converted)
            check(frames > 1 && frames <= 60, "converted frame count")
            let source = CGImageSourceCreateWithData(converted as CFData, nil)!
            let image = CGImageSourceCreateImageAtIndex(source, 0, nil)!
            check(max(image.width, image.height) <= 480, "converted dimensions")
            print("Converted video: " + String(frames) + " frames, " + String(image.width) + "x" + String(image.height) + ", " + String(converted.count) + " bytes")
        }
        print("PASS: " + String(checks) + " checks")
    }
}
