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
        guard let base = CVPixelBufferGetBaseAddressOfPlane(image, 0)?.assumingMemoryBound(to: UInt8.self) else { return nil }
        next = time + BallSample.interval - 0.005
        let width = CVPixelBufferGetWidthOfPlane(image, 0), height = CVPixelBufferGetHeightOfPlane(image, 0)
        let stride = CVPixelBufferGetBytesPerRowOfPlane(image, 0)
        let step = max(1, min(width, height) / 540), x = Int(ball.x * Double(width)), y = Int(ball.y * Double(height))
        func patch(_ columns: ClosedRange<Int>, _ rows: ClosedRange<Int>) -> [UInt8] {
            rows.flatMap { row in
                columns.map { column in
                    base[min(max(y + row * step, 0), height - 1) * stride + min(max(x + column * step, 0), width - 1)]
                }
            }
        }
        let spot = patch(-10...10, -10...10), around = patch(-22...22, -19...11)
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

    private let samples: [BallSample]

    init(_ samples: [BallSample]) { self.samples = samples }

    init?(url: URL) {
        guard let data = try? Data(contentsOf: url), data.count >= 16 else { return nil }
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

    /// The same ball sits there before and after.
    func stays(at time: Double) -> Bool {
        guard let before = typical(samples(from: time - 0.73, to: time - 0.26)),
              let after = typical(samples(from: time + 0.3, to: time + 0.77)) else { return false }
        return isBall(before) && isBall(after) && abs(before.area - after.area) <= max(2.5, before.area * 0.12)
            && abs(before.shine - after.shine) <= 7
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
