import Foundation
import CoreGraphics

/// Transient descriptor of an upright, uncropped PhotoKit thumbnail. Scores
/// rank candidates for human review, never authorize a deletion.
struct VisualSignature: Sendable {
    private static let grid = 24
    private static let side = grid * 4
    private struct Cell: Sendable {
        var light: Float = 0
        var red: Float = 0
        var blue: Float = 0
        var detail: Float = 0

        func toward(_ b: Cell, by t: Float) -> Cell {
            Cell(light: light + t * (b.light - light), red: red + t * (b.red - red),
                 blue: blue + t * (b.blue - blue), detail: detail + t * (b.detail - detail))
        }
    }

    private let aspect: Double
    private let pixels: [UInt8]
    private let cells: [Cell]

    init?(_ image: CGImage) {
        let side = Self.side, grid = Self.grid
        guard min(image.width, image.height) >= 16,
              let space = CGColorSpace(name: CGColorSpace.sRGB),
              let context = CGContext(data: nil, width: side, height: side, bitsPerComponent: 8,
                                      bytesPerRow: side * 4, space: space,
                                      bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue |
                                          CGBitmapInfo.byteOrder32Big.rawValue),
              let data = context.data else { return nil }
        let frame = CGRect(x: 0, y: 0, width: side, height: side)
        context.setFillColor(gray: 1, alpha: 1)
        context.fill(frame)
        context.interpolationQuality = .high
        context.draw(image, in: frame)

        var pixels = [UInt8](repeating: 0, count: side * side)
        var cells = [Cell](repeating: Cell(), count: grid * grid)
        withExtendedLifetime(context) {
            let bytes = data.assumingMemoryBound(to: UInt8.self)
            for i in pixels.indices {
                let r = Int(bytes[4 * i]), g = Int(bytes[4 * i + 1]), b = Int(bytes[4 * i + 2])
                let light = (54 * r + 183 * g + 19 * b + 128) >> 8
                pixels[i] = UInt8(light)
                let tile = (i / side / 4) * grid + (i % side) / 4
                cells[tile].light += Float(light) / 16
                cells[tile].red += Float(r - light) / 16
                cells[tile].blue += Float(b - light) / 16
            }
        }
        // Local contrast keeps flat horizons or similarly colored backgrounds
        // from outweighing the object in the foreground.
        for i in cells.indices {
            let left = i % grid == 0 ? i : i - 1
            let right = i % grid == grid - 1 ? i : i + 1
            let top = i < grid ? i : i - grid
            let bottom = i + grid >= cells.count ? i : i + grid
            let adjacent = cells[left].light + cells[right].light + cells[top].light + cells[bottom].light
            cells[i].detail = cells[i].light - adjacent / 4
        }
        self.aspect = Double(image.width) / Double(image.height)
        self.pixels = pixels
        self.cells = cells
    }

    func similarity(to other: VisualSignature, screenshot: Bool) -> Double {
        let shape = 1 - min(aspect, other.aspect) / max(aspect, other.aspect)
        guard shape < (screenshot ? 0.02 : 0.20) else { return 0 }
        if screenshot { return screenScore(other) }
        var best = Self.alignedScore(cells, other.cells)
        // An integer cell is about 4% of a side. Only compare the overlap,
        // and reserve the highest scores for frames without translation.
        if best < 0.94 {
            for dy in -1...1 {
                for dx in -1...1 where dx != 0 || dy != 0 {
                    let penalty = 0.025 * Double(abs(dx) + abs(dy))
                    best = max(best, Self.alignedScore(cells, other.cells, x: dx, y: dy) - penalty)
                }
            }
        }
        // Test a small central crop in either direction for ambiguous pairs.
        // Do this on the descriptor only, without decoding another thumbnail.
        if (0.50..<0.92).contains(best) {
            best = max(best, Self.alignedScore(centerCrop(), other.cells) - 0.035,
                       Self.alignedScore(cells, other.centerCrop()) - 0.035)
        }
        return min(1, max(0, best - 0.38 * shape))
    }

    private func centerCrop() -> [Cell] {
        let grid = Self.grid
        let scale = Float(grid - 2) / Float(grid)
        return cells.indices.map { index in
            let x = 0.5 + (Float(index % grid) + 0.5) * scale
            let y = 0.5 + (Float(index / grid) + 0.5) * scale
            let i = Int(y) * grid + Int(x)
            let dx = x - Float(Int(x))
            let top = cells[i].toward(cells[i + 1], by: dx)
            let bottom = cells[i + grid].toward(cells[i + grid + 1], by: dx)
            return top.toward(bottom, by: y - Float(Int(y)))
        }
    }

    private static func alignedScore(_ cells: [Cell], _ other: [Cell], x: Int = 0, y: Int = 0) -> Double {
        let grid = Self.grid
        var left = 0.0, right = 0.0, ll = 0.0, rr = 0.0, lr = 0.0
        var edgeDelta = 0.0, edgeEnergy = 0.0, color = 0.0, peak = 0.0
        for row in max(0, -y)..<min(grid, grid - y) {
            for col in max(0, -x)..<min(grid, grid - x) {
                let i = row * grid + col
                let a = cells[i], b = other[i + y * grid + x]
                let l = Double(a.light), r = Double(b.light)
                peak = max(peak, abs(l - r))
                left += l
                right += r
                ll += l * l
                rr += r * r
                lr += l * r
                let u = Double(a.detail), v = Double(b.detail)
                edgeDelta += (u - v) * (u - v)
                edgeEnergy += u * u + v * v
                color += Double(abs(a.red - b.red) + abs(a.blue - b.blue))
            }
        }
        let n = Double((grid - abs(x)) * (grid - abs(y)))
        let spread = max(0, ll - left * left / n) + max(0, rr - right * right / n)
        let brightness = abs(left - right) / n
        let tint = color / n
        // A featureless patch contains little evidence. Match it only if the
        // preview contents themselves agree closely.
        if spread < 72 * n {
            return (ll + rr - 2 * lr) < 0.5 * n && tint < 1 && peak < 6 ? 1 : 0
        }
        let layoutLoss = max(0, 1 - 2 * (lr - left * right / n) / spread)
        let detailLoss = edgeDelta / (edgeEnergy + n * 32)
        let score = 1 - 0.54 * layoutLoss - 0.165 * detailLoss - 0.003 * tint - 0.0016 * brightness
        return peak > 28 ? min(0.98, score) : score
    }

    // Screenshots with the same bars, background or app chrome can contain
    // different messages. Even a small changed region matters here.
    private func screenScore(_ other: VisualSignature) -> Double {
        var peak = 0, total = 0, color: Float = 0
        for i in cells.indices {
            let origin = 4 * (i / Self.grid * Self.side + i % Self.grid)
            var delta = 0
            for y in 0..<4 {
                for x in 0..<4 {
                    let j = origin + y * Self.side + x
                    delta += abs(Int(pixels[j]) - Int(other.pixels[j]))
                }
            }
            peak = max(peak, delta)
            total += delta
            color = max(color, abs(cells[i].red - other.cells[i].red) + abs(cells[i].blue - other.cells[i].blue))
        }
        let average = Double(total) / Double(pixels.count)
        return max(0, 1 - Double(peak) / 900 - 0.035 * average - 0.006 * Double(color))
    }
}
