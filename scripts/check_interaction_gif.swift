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

    /// A self-contained three-frame animated GIF89a, with no external encoder required.
    static func makeGIF() -> Data {
        var bytes: [UInt8] = Array("GIF89a".utf8)
        bytes += [2, 0, 2, 0, 0x81, 0, 0]
        bytes += [255, 0, 0,  0, 255, 0,  0, 0, 255,  255, 255, 255]
        bytes += [0x21, 0xFF, 0x0B] + Array("NETSCAPE2.0".utf8) + [3, 1, 0, 0, 0]
        for frame in 0..<3 {
            bytes += [0x21, 0xF9, 4, 0, 10, 0, 0, 0]
            bytes += [0x2C, 0, 0, 0, 0, 2, 0, 2, 0, 0]
            // Reset the LZW dictionary before every pixel to keep codes at three bits.
            var codes: [Int] = []
            for _ in 0..<4 { codes += [4, frame] }
            codes.append(5)
            var packed: [UInt8] = []
            var buffer = 0
            var bits = 0
            for code in codes {
                buffer |= code << bits
                bits += 3
                while bits >= 8 {
                    packed.append(UInt8(buffer & 0xFF))
                    buffer >>= 8
                    bits -= 8
                }
            }
            if bits > 0 { packed.append(UInt8(buffer & 0xFF)) }
            bytes += [2, UInt8(packed.count)] + packed + [0]
        }
        bytes.append(0x3B)
        return Data(bytes)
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

        let generated = makeGIF()
        let generatedURL = try VoidGIF.save(generated, persistence: persistence)
        let generatedData = try Data(contentsOf: generatedURL)
        check(generatedData == generated && frameCount(generatedData) == 3, "generated GIF89a frames")
        if let source = CGImageSourceCreateWithData(generatedData as CFData, nil) {
            let first = CGImageSourceCreateImageAtIndex(source, 0, nil)
            let second = CGImageSourceCreateImageAtIndex(source, 1, nil)
            check(first != nil && second != nil, "decode animated frames")
            if let first = first, let second = second {
                check(first.dataProvider?.data as Data? != second.dataProvider?.data as Data?, "animation changes between frames")
            }
        } else {
            check(false, "decode GIF89a")
        }

        var gif87 = Data("GIF87a".utf8)
        gif87 += Data([2, 0, 2, 0, 0x81, 0, 0])
        gif87 += Data([255, 0, 0, 0, 255, 0, 0, 0, 255, 255, 255, 255])
        // Reuse the first image block without GIF89a extension blocks.
        let imageStart = generated.range(of: Data([0x2C, 0, 0, 0, 0, 2, 0, 2, 0, 0]))!.lowerBound
        let dataLength = Int(generated[imageStart + 11])
        gif87 += generated[imageStart..<(imageStart + 13 + dataLength)]
        gif87.append(0x3B)
        check(VoidGIF.isGIF(gif87), "GIF87a header")
        let saved87 = try VoidGIF.save(gif87, persistence: persistence)
        let data87 = try Data(contentsOf: saved87)
        check(saved87.pathExtension == "gif" && data87 == gif87 && frameCount(data87) == 1, "GIF87a saved intact")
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
