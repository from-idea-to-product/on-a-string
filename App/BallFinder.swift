import CoreVideo
import Foundation

/// Finds the ball when the golfer did not point it out: something small, white and compact in the
/// foreground that comes and goes in the same spot all practice long.
struct BallFinder {
    private static let short = 360
    private var width = 0
    private var height = 0
    private var frames = 0.0
    private var votes: [Double] = []
    private var sum: [Double] = []
    private var squares: [Double] = []

    mutating func add(_ image: CVPixelBuffer) {
        guard let picture = shrink(image) else { return }
        if frames == 0 {
            votes = [Double](repeating: 0, count: picture.count)
            sum = votes
            squares = votes
        }
        frames += 1
        for (i, shade) in picture.enumerated() {
            sum[i] += shade
            squares[i] += shade * shade
        }
        vote(picture)
    }

    /// The likeliest spots, best first.
    func spots(_ count: Int = 3) -> [Point] {
        guard frames > 0 else { return [] }
        var heat = likelihood()
        var found: [Point] = []
        while found.count < count, let best = heat.indices.max(by: { heat[$0] < heat[$1] }), heat[best] > 0.001 {
            let x = best % width, y = best / width
            found.append(Point(x: (Double(x) + 0.5) / Double(width), y: (Double(y) + 0.5) / Double(height)))
            forEachNeighbour(of: x, y, within: 13) { i, _, _ in heat[i] = 0 }
        }
        return found
    }

    private mutating func shrink(_ image: CVPixelBuffer) -> [Double]? {
        CVPixelBufferLockBaseAddress(image, .readOnly)
        defer { CVPixelBufferUnlockBaseAddress(image, .readOnly) }
        guard let base = CVPixelBufferGetBaseAddressOfPlane(image, 0)?.assumingMemoryBound(to: UInt8.self) else { return nil }
        let full = (x: CVPixelBufferGetWidthOfPlane(image, 0), y: CVPixelBufferGetHeightOfPlane(image, 0))
        let stride = CVPixelBufferGetBytesPerRowOfPlane(image, 0)
        let scale = max(1, Double(min(full.x, full.y)) / Double(Self.short))
        width = Int(Double(full.x) / scale)
        height = Int(Double(full.y) / scale)
        func span(_ i: Int) -> Range<Int> { Int(Double(i) * scale)..<Int(Double(i + 1) * scale) }
        return (0..<height).flatMap { y in
            (0..<width).map { x in
                let columns = span(x), rows = span(y)
                var total = 0
                for row in rows { for column in columns { total += Int(base[row * stride + column]) } }
                return Double(total) / Double(rows.count * columns.count)
            }
        }
    }

    private mutating func vote(_ picture: [Double]) {
        var seen = [Bool](repeating: false, count: picture.count)
        for start in picture.count / 2..<picture.count where picture[start] >= 143 && !seen[start] {
            var blob: [Int] = [], waiting = [start]
            seen[start] = true
            while let i = waiting.popLast() {
                blob.append(i)
                forEachNeighbour(of: i % width, i / width, within: 1) { near, _, _ in
                    guard !seen[near], picture[near] >= 143 else { return }
                    seen[near] = true
                    waiting.append(near)
                }
            }
            guard (5...100).contains(blob.count) else { continue }
            let columns = blob.map { $0 % width }, rows = blob.map { $0 / width }
            let wide = columns.max()! - columns.min()! + 1, tall = rows.max()! - rows.min()! + 1
            guard (2...13).contains(wide), (3...13).contains(tall), Double(wide) <= Double(tall) * 1.6,
                  blob.contains(where: { picture[$0] >= 170 }) else { continue }
            let x = columns.reduce(0, +) / blob.count, y = rows.reduce(0, +) / blob.count
            // A ball stands alone. A bucket, a shoe or a painted line has more white next to it.
            var white = 0
            forEachNeighbour(of: x, y, within: 10) { i, _, _ in if picture[i] >= 136 { white += 1 } }
            let extra = Double(max(white - blob.count - 6, 0))
            guard extra <= 15 else { continue }
            votes[y * width + x] += min(Double(blob.count) / 19, 1) * max(0.08, 1 - extra / 16)
        }
    }

    private func likelihood() -> [Double] {
        var heat = [Double](repeating: 0, count: votes.count)
        for y in height / 2..<height {
            for x in 0..<width {
                var support = 0.0
                forEachNeighbour(of: x, y, within: 4) { i, dx, dy in
                    if votes[i] > 0 { support += votes[i] * exp(-Double(dx * dx + dy * dy) / 4.2) }
                }
                guard support > 0 else { continue }
                var change = 0.0, points = 0.0
                forEachNeighbour(of: x, y, within: 2) { i, _, _ in
                    change += max(0, squares[i] / frames - pow(sum[i] / frames, 2)).squareRoot()
                    points += 1
                }
                let comesAndGoes = min(1, max(0.07, (change / points - 8.6) / 19))
                let down = Double(y) / Double(height), side = (Double(x) / Double(width) - 0.5) / 0.47
                heat[y * width + x] = support / frames * comesAndGoes * down * down * exp(-side * side)
            }
        }
        return heat
    }

    private func forEachNeighbour(of x: Int, _ y: Int, within reach: Int, _ body: (Int, Int, Int) -> Void) {
        for row in max(0, y - reach)...min(height - 1, y + reach) {
            for column in max(0, x - reach)...min(width - 1, x + reach) {
                body(row * width + column, column - x, row - y)
            }
        }
    }
}
