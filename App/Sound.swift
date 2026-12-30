import Accelerate
import AVFoundation

/// Loudness per frequency band. Speech cannot be rebuilt from it, so no recording is kept.
enum SoundBands {
    static let count = 8
    static let hop = 256
    static let window = 512
    static let firstImpactBand = 4

    static func byte(_ decibels: Float) -> UInt8 { UInt8(max(0, min(255, (decibels + 100) * 2))) }
    static func decibels(_ byte: UInt8) -> Double { Double(byte) / 2 - 100 }
}

/// Called only from Capture's serial queue.
final class SoundMeter {
    private let file: FileHandle
    private let fft = vDSP.FFT(log2n: 9, radix: .radix2, ofType: DSPSplitComplex.self)!
    private let taper = vDSP.window(ofType: Float.self, usingSequence: .hanningDenormalized,
                                    count: SoundBands.window, isHalfWindow: false)
    private var pending: [Float] = []
    private var lastRow = [UInt8](repeating: 0, count: SoundBands.count)
    private var rate = 0.0
    private var start = 0.0
    private var rows = 0

    init(url: URL) throws {
        try Data().write(to: url)
        file = try FileHandle(forWritingTo: url)
    }

    deinit { try? file.close() }

    func append(_ buffer: CMSampleBuffer, at seconds: Double) {
        guard let description = CMSampleBufferGetFormatDescription(buffer),
              let format = CMAudioFormatDescriptionGetStreamBasicDescription(description)?.pointee,
              let samples = Self.samples(buffer, format) else { return }
        append(samples, rate: format.mSampleRate, at: seconds)
    }

    func append(_ samples: [Float], rate: Double, at seconds: Double) {
        var output = Data()
        if self.rate == 0 {
            self.rate = rate
            start = seconds
            for value in [start, Double(SoundBands.hop) / rate] {
                withUnsafeBytes(of: value) { output.append(contentsOf: $0) }
            }
        }
        // Dropped buffers would shift every later hit, so hold the last level across the gap.
        let written = Double(rows * SoundBands.hop + pending.count) / rate
        let missing = Int((seconds - start - written) * rate) / SoundBands.hop
        if missing > 4 {
            for _ in 0..<missing { output.append(contentsOf: lastRow) }
            rows += missing
        }
        pending += samples
        var offset = 0
        while pending.count - offset >= SoundBands.window {
            lastRow = row(Array(pending[offset..<offset + SoundBands.window]))
            output.append(contentsOf: lastRow)
            rows += 1
            offset += SoundBands.hop
        }
        pending.removeFirst(offset)
        try? file.write(contentsOf: output)
    }

    private func row(_ samples: [Float]) -> [UInt8] {
        let half = SoundBands.window / 2
        let tapered = vDSP.multiply(samples, taper)
        var real = [Float](repeating: 0, count: half)
        var imaginary = real
        var power = real
        real.withUnsafeMutableBufferPointer { r in
            imaginary.withUnsafeMutableBufferPointer { i in
                var split = DSPSplitComplex(realp: r.baseAddress!, imagp: i.baseAddress!)
                tapered.withUnsafeBytes {
                    vDSP_ctoz($0.bindMemory(to: DSPComplex.self).baseAddress!, 2, &split, 1, vDSP_Length(half))
                }
                fft.forward(input: split, output: &split)
                vDSP_zvmags(&split, 1, &power, 1, vDSP_Length(half))
            }
        }
        return (0..<SoundBands.count).map { band in
            let low = max(1, half >> (SoundBands.count - band)), high = half >> (SoundBands.count - 1 - band)
            let mean = vDSP.mean(power[low..<max(low + 1, high)]) / Float(half * half)
            return SoundBands.byte(10 * log10(mean + 1e-10))
        }
    }

    private static func samples(_ buffer: CMSampleBuffer, _ format: AudioStreamBasicDescription) -> [Float]? {
        guard let block = CMSampleBufferGetDataBuffer(buffer) else { return nil }
        var length = 0
        var pointer: UnsafeMutablePointer<CChar>?
        guard CMBlockBufferGetDataPointer(block, atOffset: 0, lengthAtOffsetOut: nil, totalLengthOut: &length,
                                          dataPointerOut: &pointer) == noErr, let pointer else { return nil }
        let bytes = UnsafeRawBufferPointer(start: pointer, count: length)
        let interleaved = format.mFormatFlags & kAudioFormatFlagIsNonInterleaved == 0
        let step = interleaved ? max(1, Int(format.mChannelsPerFrame)) : 1
        if format.mFormatFlags & kAudioFormatFlagIsFloat != 0 {
            let values = bytes.bindMemory(to: Float.self)
            return stride(from: 0, to: values.count, by: step).map { values[$0] }
        }
        guard format.mBitsPerChannel == 16 else { return nil }
        let values = bytes.bindMemory(to: Int16.self)
        return stride(from: 0, to: values.count, by: step).map { Float(values[$0]) / 32768 }
    }
}

struct SoundHit {
    let time: Double
    let prominence: Double
    let bands: [Double]
}

struct SoundTrack {
    private let start: Double
    private let hop: Double
    private let rows: [UInt8]
    private let levels: [Double]
    private let floor: [Double]
    private static let block = 48

    init?(url: URL) {
        guard let data = try? Data(contentsOf: url), data.count > 16 + SoundBands.count * 200 else { return nil }
        start = data.withUnsafeBytes { $0.loadUnaligned(fromByteOffset: 0, as: Double.self) }
        hop = data.withUnsafeBytes { $0.loadUnaligned(fromByteOffset: 8, as: Double.self) }
        let rows = Array(data[16...])
        self.rows = rows
        let bands = SoundBands.firstImpactBand..<SoundBands.count
        let levels = (0..<rows.count / SoundBands.count).map { row -> Double in
            let sum = bands.reduce(0.0) { $0 + SoundBands.decibels(rows[row * SoundBands.count + $1]) }
            return sum / Double(bands.count)
        }
        floor = stride(from: 0, to: levels.count, by: Self.block).map { index in
            let near = stride(from: max(0, index - 190), to: min(levels.count, index + 190), by: 4)
            return near.map { row in levels[row] }.median ?? 0
        }
        self.levels = levels
    }

    /// Short, sudden sounds that stand out from the last second or so of background.
    func hits(above minimum: Double) -> [SoundHit] {
        var found: [SoundHit] = []
        guard levels.count > 60 else { return [] }
        for i in 12..<levels.count - 30 {
            let base = floor[i / Self.block]
            let prominence = levels[i] - base
            guard prominence >= minimum, levels[i] >= levels[i - 10...i + 10].max()!,
                  levels[i] - levels[i - 10...i - 3].min()! >= minimum * 0.6,
                  levels[i] - levels[i + 18...i + 30].min()! >= minimum * 0.4 else { continue }
            let onset = (i - 6...i).first { levels[$0] - base >= prominence / 2 } ?? i
            let hit = SoundHit(time: start + (Double(onset) + 1) * hop, prominence: prominence,
                               bands: (0..<SoundBands.count).map {
                                   SoundBands.decibels(rows[i * SoundBands.count + $0]) - levels[i]
                               })
            if let last = found.last, hit.time - last.time < 0.15 {
                if hit.prominence > last.prominence { found[found.count - 1] = hit }
            } else {
                found.append(hit)
            }
        }
        return found
    }
}

extension Collection where Element == Double {
    var median: Double? {
        guard !isEmpty else { return nil }
        let ordered = sorted()
        let middle = ordered.count / 2
        return ordered.count.isMultiple(of: 2) ? (ordered[middle - 1] + ordered[middle]) / 2 : ordered[middle]
    }
}
