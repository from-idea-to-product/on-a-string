import CoreVideo
import Foundation

/// The spot where the ball sits, at one moment.
struct BallSample {
    static let interval = 1.0 / 30
    let time: Double
    /// How many points are as bright as a ball, and how bright the brightest are.
    let area: Double
    let shine: Double
    /// How much changed around the ball since the last sample.
    let motion: Double
}

/// The brightness of a frame around the ball. The golfer fills the height of the frame, upright or not,
/// so steps measured by height keep the ball about the same size.
private struct BallView {
    private let base: UnsafePointer<UInt8>
    private let width, height, stride, x, y: Int
    private let step: Double

    /// Valid only while the image is locked.
    init?(_ image: CVPixelBuffer, around ball: Point, steps: Double) {
        guard let base = CVPixelBufferGetBaseAddressOfPlane(image, 0) else { return nil }
        self.base = UnsafePointer(base.assumingMemoryBound(to: UInt8.self))
        width = CVPixelBufferGetWidthOfPlane(image, 0)
        height = CVPixelBufferGetHeightOfPlane(image, 0)
        stride = CVPixelBufferGetBytesPerRowOfPlane(image, 0)
        step = Double(height) / steps
        x = Int(ball.x * Double(width))
        y = Int(ball.y * Double(height))
    }

    func patch(_ columns: ClosedRange<Int>, _ rows: ClosedRange<Int>) -> [UInt8] {
        rows.flatMap { row in
            columns.map { column in
                base[min(max(y + Int(Double(row) * step), 0), height - 1) * stride
                     + min(max(x + Int(Double(column) * step), 0), width - 1)]
            }
        }
    }
}

/// When a ball was gone, and how surely it was a ball that left.
struct BallExit: Codable {
    var time: Double
    let clarity: Double
    /// Where the ball lay, and how bright that spot was halfway between ball and ground.
    fileprivate let place: Int
    fileprivate let half: Int
}

/// What happened to the ball around one moment.
struct BallLook: Codable {
    var exit: BallExit?
    /// What looks like a ball before and after. Some of it may be a tee or a spare ball. In steps from the tapped spot.
    var before: [Point] = []
    var after: [Point] = []

    /// Whether a ball lay there before, not counting the furniture.
    func wasThere(except furniture: [Point] = []) -> Bool { !balls(except: furniture).isEmpty }

    /// The same ball lies there before and after, so nobody hit it.
    func stays(except furniture: [Point] = []) -> Bool {
        balls(except: furniture).contains { ball in after.contains { ($0 - ball).length <= 1.5 } }
    }

    private func balls(except furniture: [Point]) -> [Point] {
        before.filter { ball in !furniture.contains { ($0 - ball).length <= 2.5 } }
    }
}

/// Small pictures of the ground around the tapped ball, taken near one swing.
/// Later balls rarely lie exactly where the first one was tapped, so the ball is looked for all around.
struct BallPictures {
    private static let reach = 30
    private static let side = 2 * reach + 1
    private static let ball = disc(3.4), core = disc(2.3)
    private let torso: Double
    /// Makes up for a ball that looks smaller than usual because the golfer stands farther away.
    private var zoom = 1.0
    private var taken: [(time: Double, pixels: [UInt8])] = []

    /// `torso` is in frame widths. It tells how big the ball must look.
    init(torso: Double) { self.torso = torso }

    mutating func add(_ image: CVPixelBuffer, of ball: Point, at time: Double) {
        CVPixelBufferLockBaseAddress(image, .readOnly)
        defer { CVPixelBufferUnlockBaseAddress(image, .readOnly) }
        guard let view = BallView(image, around: ball, steps: 360) else { return }
        taken.append((time, view.patch(-Self.reach...Self.reach, -Self.reach...Self.reach)))
        let tall = torso * Double(CVPixelBufferGetWidth(image)) / Double(CVPixelBufferGetHeight(image)), usual = 0.2 * 9 / 16
        zoom = tall > 0 ? min(1.5, max(1, usual / tall)) : 1
    }

    /// The clearest ball that was there before and left bare ground behind.
    func exit(near time: Double) -> BallExit? {
        let before = typical(from: time - 0.73, to: time - 0.3), after = typical(from: time + 0.3, to: time + 0.73)
        let justBefore = typical(from: time - 0.36, to: time - 0.1), later = typical(from: time + 0.7, to: time + 1.13)
        var best: (place: Int, clarity: Double, before: [Int], after: [Int])?
        for (before, after, trust) in [(before, after, 1), (justBefore, after, 0.95), (before, later, 0.97)] {
            guard let before, let after, let ball = gone(before, after) else { continue }
            let clarity = ball.clarity * trust * zoom * zoom
            if clarity > best?.clarity ?? 0 { best = (ball.place, clarity, before, after) }
        }
        guard let best else { return nil }
        let half = (Self.shine(at: best.place) { best.before[$0] } + Self.shine(at: best.place) { best.after[$0] }) / 2
        guard let last = taken.lastIndex(where: { frame in
            abs(frame.time - time) < 0.5 && Self.shine(at: best.place) { Int(frame.pixels[$0]) } > half
        }) else { return nil }
        let next = last + 1 < taken.count ? taken[last + 1].time : taken[last].time
        return BallExit(time: (taken[last].time + min(next, taken[last].time + 0.07)) / 2, clarity: best.clarity, place: best.place, half: half)
    }

    /// The same exit to the frame. The pictures only have to cover the moments around it.
    func sharpened(_ exit: BallExit) -> BallExit {
        var sharp = exit
        let gone = taken.first { frame in Self.shine(at: exit.place) { Int(frame.pixels[$0]) } <= exit.half }
        let last = taken.last { frame in Self.shine(at: exit.place) { Int(frame.pixels[$0]) } > exit.half }
        if let last { sharp.time = last.time + 1.0 / 120 } else if let gone { sharp.time = gone.time - 1.0 / 120 }
        return sharp
    }

    private static func shine(at place: Int, _ pixel: (Int) -> Int) -> Int { core.reduce(0) { $0 + pixel(place + $1) } }

    /// Everything that looks like a ball at one moment.
    private func balls(from start: Double, to end: Double) -> [Point] {
        guard let contrast = typical(from: start, to: end).map(withoutShadow) else { return [] }
        return Self.places(columns: 14, rows: 6).map { (place: $0, size: Self.size(of: contrast, at: $0) * zoom * zoom) }
            .filter { $0.size >= 4.5 }.sorted { $0.size > $1.size }
            .reduce(into: []) { found, next in
                let spot = Point(x: Double(next.place % Self.side - Self.reach), y: Double(next.place / Self.side - Self.reach))
                if !found.contains(where: { ($0 - spot).length <= 4 }) { found.append(spot) }
            }
    }

    /// What looks like a ball before and after the swing.
    func resting(near time: Double) -> (before: [Point], after: [Point]) {
        (balls(from: time - 0.73, to: time - 0.3), balls(from: time + 0.35, to: time + 0.95))
    }

    /// About how many points around `place` stand out like a ball.
    private static func size(of contrast: [Int], at place: Int) -> Double {
        var sum = 0
        for step in ball { sum += min(64, max(0, contrast[place + step] - 30)) }
        return Double(sum) / 64
    }

    private static func places(columns: Int, rows: Int) -> [Int] {
        (reach - rows...reach + rows).flatMap { row in (reach - columns...reach + columns).map { row * side + $0 } }
    }

    private func gone(_ before: [Int], _ after: [Int]) -> (place: Int, clarity: Double)? {
        let drop = withoutShadow(zip(before, after).map { $0 - $1 })
        guard let best = Self.places(columns: 20, rows: 12).filter({ drop[$0] > 30 })
            .map({ (place: $0, size: Self.size(of: drop, at: $0)) }).max(by: { $0.size < $1.size }) else { return nil }
        // A club put down in front of the ball hides it too, but is no bare ground.
        let ground = withoutShadow(after)
        let left = Self.core.reduce(0) { $0 + abs(ground[best.place + $1]) }
        guard left <= 20 * Self.core.count else { return nil }
        let row = best.place / Self.side, column = best.place % Self.side
        let changed = drop.indices.filter { i in
            let away = max(abs(i / Self.side - row), abs(i % Self.side - column))
            return away > 4 && away <= 22 && abs(drop[i]) > 21
        }
        let spread = Double(changed.count) / 90
        return (best.place, min(best.size, 25) / (1 + spread * spread))
    }

    /// The golfer's shadow moves with the swing and darkens a wide area evenly. The ball and a club are small or thin.
    private func withoutShadow(_ pixels: [Int]) -> [Int] {
        func near(_ place: Int) -> [Int] { Array(stride(from: max(0, place - 8), to: min(Self.side, place + 9), by: 2)) }
        let around = (0..<Self.side).map(near)
        // Counting is much faster than sorting. Differences of shades lie between -255 and 255.
        var counts = [Int](repeating: 0, count: 511)
        var flat = pixels
        counts.withUnsafeMutableBufferPointer { counts in
            pixels.withUnsafeBufferPointer { pixels in
                for row in 0..<Self.side {
                    for column in 0..<Self.side {
                        var low = 511, taken = 0
                        for y in around[row] {
                            for x in around[column] {
                                let shade = pixels[y * Self.side + x] + 255
                                counts[shade] += 1
                                low = min(low, shade)
                                taken += 1
                            }
                        }
                        var middle = low, seen = counts[low]
                        while seen <= taken / 2 {
                            middle += 1
                            seen += counts[middle]
                        }
                        flat[row * Self.side + column] = pixels[row * Self.side + column] - (middle - 255)
                        for y in around[row] { for x in around[column] { counts[pixels[y * Self.side + x] + 255] = 0 } }
                    }
                }
            }
        }
        return flat
    }

    private func typical(from start: Double, to end: Double) -> [Int]? {
        let near = taken.filter { (start...end).contains($0.time) }.map(\.pixels)
        guard near.count >= 4 else { return nil }
        var shades = [UInt8](repeating: 0, count: near.count)
        return near[0].indices.map { i in
            for k in near.indices { shades[k] = near[k][i] }
            shades.sort()
            return Int(shades[near.count / 2])
        }
    }

    private static func disc(_ radius: Double) -> [Int] {
        (-3...3).flatMap { row in
            (-3...3).filter { Double(row * row + $0 * $0) <= radius * radius }.map { row * side + $0 }
        }
    }
}

/// Measures the spot in frames of any size, about 30 times a second.
final class BallGauge {
    private let ball: Point
    private var last: [UInt8] = []
    private var next = 0.0

    init(_ ball: Point) { self.ball = ball }

    func read(_ image: CVPixelBuffer, at time: Double) -> BallSample? {
        guard time >= next else { return nil }
        CVPixelBufferLockBaseAddress(image, .readOnly)
        defer { CVPixelBufferUnlockBaseAddress(image, .readOnly) }
        guard let view = BallView(image, around: ball, steps: 540) else { return nil }
        next = time + BallSample.interval - 0.005
        let spot = view.patch(-10...10, -10...10), around = view.patch(-22...22, -19...11)
        defer { last = around }
        let brightest = spot.sorted(by: >).prefix(22).map(Double.init)
        let changes = zip(around, last).map { abs(Double($0) - Double($1)) }
        return BallSample(time: time, area: Double(spot.filter { $0 > 156 }.count),
                          shine: brightest.reduce(0, +) / Double(brightest.count),
                          motion: changes.reduce(0, +) / Double(around.count))
    }
}

/// Written while recording, so the full video need not be read again to watch the ball.
/// Called only from Capture's serial queue.
final class BallLog {
    private let gauge: BallGauge
    private let file: FileHandle

    init(url: URL, ball: Point) throws {
        gauge = BallGauge(ball)
        try Data().write(to: url)
        file = try FileHandle(forWritingTo: url)
    }

    deinit { try? file.close() }

    func offer(_ image: CVPixelBuffer, at seconds: Double) {
        guard let sample = gauge.read(image, at: seconds) else { return }
        let row = [sample.time, sample.area, sample.shine, sample.motion].map { Float($0) }
        try? row.withUnsafeBytes { try file.write(contentsOf: $0) }
    }
}

/// Tells a ball that was hit from one that is only covered for a moment: it was there and steady, then stays gone.
struct BallTrack {
    struct Departure {
        let time: Double
        let strength: Double
    }

    let ball: Point
    private let samples: [BallSample]

    init(_ samples: [BallSample], of ball: Point) {
        self.samples = samples
        self.ball = ball
    }

    init?(url: URL, of ball: Point?) {
        guard let ball, let data = try? Data(contentsOf: url), data.count >= 16 else { return nil }
        self.ball = ball
        let values = data.withUnsafeBytes { raw in
            (0..<raw.count / 4).map { Double(raw.loadUnaligned(fromByteOffset: $0 * 4, as: Float.self)) }
        }
        samples = Swift.stride(from: 0, to: values.count - 3, by: 4).map {
            BallSample(time: values[$0], area: values[$0 + 1], shine: values[$0 + 2], motion: values[$0 + 3])
        }
    }

    /// Looks where something moved near the ball, and where a hit was heard.
    func departures(heard: [Double]) -> [Departure] {
        let moved = samples.indices.filter { i in
            samples[max(0, i - 3)...min(samples.count - 1, i + 3)].allSatisfy { $0.motion <= samples[i].motion }
        }.map { samples[$0].time }
        return (moved + heard).compactMap(departure).sorted { $0.strength > $1.strength }
            .reduce(into: []) { found, next in
                if !found.contains(where: { abs($0.time - next.time) < 1.2 }) { found.append(next) }
            }
            .sorted { $0.time < $1.time }
    }

    private func departure(at time: Double) -> Departure? {
        let before = samples(from: time - 0.57, to: time - 0.16), after = samples(from: time + 0.5, to: time + 1.03)
        guard let motion = samples(from: time - 0.11, to: time + 0.12).map(\.motion).max(), motion >= 1.9,
              let there = typical(before), let gone = typical(after), isBall(there),
              gone.area <= there.area * 0.67, there.shine - gone.shine >= 24 else { return nil }
        let steady = share(of: before) {
            abs($0.area - there.area) <= max(3, there.area * 0.17) && abs($0.shine - there.shine) <= 8
        }
        let empty = share(of: after) { $0.area <= there.area * 0.71 && $0.shine < there.shine - 17 }
        guard steady >= 0.66, empty >= 0.68 else { return nil }
        return Departure(time: time, strength: steady + empty + min(0.5, motion / 17))
    }

    private func isBall(_ look: (area: Double, shine: Double)) -> Bool {
        (8...250).contains(look.area) && look.shine >= 155
    }

    private func typical(_ part: ArraySlice<BallSample>) -> (area: Double, shine: Double)? {
        guard part.count >= 8, let area = part.map(\.area).median, let shine = part.map(\.shine).median else { return nil }
        return (area, shine)
    }

    private func share(of part: ArraySlice<BallSample>, where fits: (BallSample) -> Bool) -> Double {
        Double(part.filter(fits).count) / Double(part.count)
    }

    private func samples(from start: Double, to end: Double) -> ArraySlice<BallSample> {
        func first(from time: Double) -> Int {
            var low = 0, high = samples.count
            while low < high {
                let middle = (low + high) / 2
                if samples[middle].time < time { low = middle + 1 } else { high = middle }
            }
            return low
        }
        return samples[first(from: start)..<first(from: end)]
    }
}
