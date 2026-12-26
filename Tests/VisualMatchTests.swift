import Foundation
import CoreGraphics
import ImageIO

// Run from the project directory using scripts/test.sh.
// Reads only the six thumbnails included with the demo, never the Photos library.
@main
struct VisualMatchTests {
    static func sample(_ name: String, size: Int) -> CGImage {
        let url = URL(fileURLWithPath: "Listay/Assets.xcassets/\(name).imageset/\(name).jpg")
        let source = CGImageSourceCreateWithURL(url as CFURL, nil)!
        return CGImageSourceCreateThumbnailAtIndex(source, 0, [
            kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceCreateThumbnailWithTransform: true,
            kCGImageSourceThumbnailMaxPixelSize: size
        ] as CFDictionary)!
    }

    static func canvas(_ w: Int, _ h: Int) -> CGContext {
        CGContext(data: nil, width: w, height: h, bitsPerComponent: 8, bytesPerRow: w * 4,
                  space: CGColorSpace(name: CGColorSpace.sRGB)!,
                  bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
    }

    static func screen(_ different: Bool) -> CGImage {
        let ctx = canvas(180, 400)
        ctx.setFillColor(gray: 1, alpha: 1)
        ctx.fill(CGRect(x: 0, y: 0, width: 180, height: 400))
        ctx.setFillColor(gray: 0.1, alpha: 1)
        for line in 0..<18 {
            let width = line == 5 && different ? 114 : 142
            ctx.fill(CGRect(x: 8, y: line * 20 + 20, width: width, height: 3))
        }
        return ctx.makeImage()!
    }

    static func colorChart(_ checkerboard: Bool) -> VisualSignature {
        let ctx = canvas(240, 240)
        for i in 0..<16 {
            let x = i % 4, y = i / 4
            let orange = checkerboard ? (x + y).isMultiple(of: 2) : x < 2
            ctx.setFillColor(red: orange ? 1 : 0, green: 0.4, blue: orange ? 0 : 1, alpha: 1)
            ctx.fill(CGRect(x: 60 * x, y: 60 * y, width: 60, height: 60))
        }
        return VisualSignature(ctx.makeImage()!)!
    }

    static func flat(_ value: CGFloat, height: Int = 160) -> VisualSignature {
        let ctx = canvas(100, height)
        ctx.setFillColor(gray: value, alpha: 1)
        ctx.fill(CGRect(x: 0, y: 0, width: 100, height: height))
        return VisualSignature(ctx.makeImage()!)!
    }

    static func main() {
        var matches = [VisualSignature]()
        for name in ["canoe", "cat", "forest", "latte", "tram", "village"] {
            let original = sample(name, size: 224)
            let w = original.width, h = original.height
            let bounds = CGRect(x: 0, y: 0, width: w, height: h)
            let signature = VisualSignature(original)!
            precondition(signature.similarity(to: signature, screenshot: false) == 1)
            precondition(signature.similarity(to: signature, screenshot: true) == 1)
            let unrelated = matches.map { signature.similarity(to: $0, screenshot: false) }.max() ?? 0
            precondition(unrelated < 0.80, "Different scenes matched: \(name)")
            matches.append(signature)
            let brighter = canvas(w, h)
            brighter.draw(original, in: bounds)
            brighter.setFillColor(gray: 1, alpha: 0.12)
            brighter.fill(bounds)
            let shifted = canvas(w, h)
            shifted.draw(original, in: bounds.offsetBy(dx: CGFloat(w) * 0.04, dy: 0))
            let cropped = original.cropping(to: bounds.insetBy(dx: CGFloat(w) * 0.04, dy: CGFloat(h) * 0.04))!
            let subject = canvas(w, h)
            subject.draw(original, in: bounds)
            subject.setFillColor(gray: 0.6, alpha: 1)
            subject.fill(CGRect(x: w/3, y: h/3, width: w/9, height: h/8))
            let images = [sample(name, size: 192), brighter.makeImage()!, shifted.makeImage()!, cropped, subject.makeImage()!]
            let scores = images.map { image -> Double in
                let other = VisualSignature(image)!
                let value = signature.similarity(to: other, screenshot: false)
                precondition((0...1).contains(value))
                precondition(abs(other.similarity(to: signature, screenshot: false) - value) < 0.000001)
                return value
            }
            let firstView = VisualSignature(original.cropping(to: CGRect(x: 0, y: 0, width: w - 12, height: h - 12))!)!
            let secondView = VisualSignature(original.cropping(to: CGRect(x: w/50, y: h/50, width: w - 12, height: h - 12))!)!
            let movement = firstView.similarity(to: secondView, screenshot: false)
            precondition(scores[0] >= 0.985, "Resized copy missed: \(name)")
            precondition(scores[1] >= 0.91, "Exposure change missed: \(name)")
            precondition(scores.dropFirst(2).allSatisfy { $0 >= 0.80 } && movement >= 0.80,
                         "Related scene missed: \(name)")
            print(name, "resize, light, shift, crop, subject, 2D motion, unrelated",
                  (scores + [movement, unrelated]).map { String(format: "%.3f", $0) })
        }
        let first = VisualSignature(screen(false))!, changed = VisualSignature(screen(true))!
        precondition(first.similarity(to: changed, screenshot: true) < 0.80)
        precondition(first.similarity(to: VisualSignature(screen(false))!, screenshot: true) == 1)
        precondition(colorChart(true).similarity(to: colorChart(false), screenshot: false) < 0.80)
        precondition(flat(0.50).similarity(to: flat(0.56), screenshot: false) < 0.80)
        precondition(flat(0.50).similarity(to: flat(0.50), screenshot: false) == 1)
        precondition(flat(0.50).similarity(to: flat(0.50, height: 80), screenshot: false) == 0)
        precondition(VisualSignature(canvas(8, 8).makeImage()!) == nil)
        print("OK — copies, changed exposure, motion, cropping, different scenes, text, geometry and flat colors.")
    }
}
