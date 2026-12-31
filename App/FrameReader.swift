import AVFoundation
import VideoToolbox

/// Reads the video at half size, which is all that pose detection and the ball need.
struct FrameReader {
    let asset: AVAsset
    let track: AVAssetTrack
    let size: CGSize

    func read(from start: Double, to end: Double, frame: (CVPixelBuffer, Double) throws -> Void) throws {
        let reader = try AVAssetReader(asset: asset)
        let output = AVAssetReaderTrackOutput(track: track, outputSettings: [
            kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_420YpCbCr8BiPlanarVideoRange,
            kCVPixelBufferWidthKey as String: Int(size.width / 2),
            kCVPixelBufferHeightKey as String: Int(size.height / 2)
        ])
        output.alwaysCopiesSampleData = false
        reader.timeRange = CMTimeRange(start: CMTime(seconds: start, preferredTimescale: 600),
                                       end: CMTime(seconds: end, preferredTimescale: 600))
        reader.add(output)
        guard reader.startReading() else { throw reader.error ?? PracticeError(tr("原片无法读取。")) }
        defer { reader.cancelReading() }
        var more = true
        while more {
            try Task.checkCancellation()
            more = try autoreleasepool {
                guard let sample = output.copyNextSampleBuffer() else { return false }
                if let image = CMSampleBufferGetImageBuffer(sample) {
                    try frame(image, CMSampleBufferGetPresentationTimeStamp(sample).seconds)
                }
                return true
            }
        }
        if reader.status == .failed { throw reader.error ?? PracticeError(tr("原片读取中断。")) }
    }

    /// Reads only the chosen frames, in order. The encoder writes most frames as changes between two others,
    /// so three out of four can be left out without decoding them. `choose` gets the times of all frames, and of
    /// those that come free because others depend on them anyway.
    func pick(from start: Double, to end: Double, _ choose: (_ all: [Double], _ free: [Double]) -> [Double],
              frame: @escaping (CVPixelBuffer, Double) -> Void) throws {
        let reader = try AVAssetReader(asset: asset)
        let output = AVAssetReaderTrackOutput(track: track, outputSettings: nil)
        output.alwaysCopiesSampleData = false
        reader.timeRange = CMTimeRange(start: CMTime(seconds: start, preferredTimescale: 600),
                                       end: CMTime(seconds: end, preferredTimescale: 600))
        reader.add(output)
        guard reader.startReading() else { throw reader.error ?? PracticeError(tr("原片无法读取。")) }
        defer { reader.cancelReading() }
        // Each group starts with a frame that shows later than all before it. The rest lie in between.
        var groups: [[CodedFrame]] = [], latest = -Double.infinity
        while let sample = output.copyNextSampleBuffer() {
            guard CMSampleBufferGetNumSamples(sample) > 0 else { continue }
            let coded = CodedFrame(sample)
            if coded.time > latest || groups.isEmpty { groups.append([coded]) } else { groups[groups.count - 1].append(coded) }
            latest = max(latest, coded.time)
        }
        if reader.status == .failed { throw reader.error ?? PracticeError(tr("原片读取中断。")) }
        guard let first = groups.first?.first, let format = CMSampleBufferGetFormatDescription(first.sample) else { return }

        func times(_ coded: [CodedFrame]) -> [Double] { coded.map(\.time).filter((start...end).contains).sorted() }
        let chosen = Set(choose(times(groups.flatMap { $0 }), times(groups.map { $0[0] })))
        var plan: [(coded: CodedFrame, show: Bool)] = []
        for group in groups {
            let between = group.dropFirst().map { (coded: $0, show: chosen.contains($0.time)) }
            plan.append((group[0], chosen.contains(group[0].time)))
            if between.contains(where: \.show) { plan += between.filter { $0.show || $0.coded.isNeeded } }
        }
        let decoder = try Decoder(format, size: size, order: plan.filter(\.show).map(\.coded.time).sorted(), frame: frame)
        for step in plan { try decoder.decode(step.coded, show: step.show) }
        try decoder.finish()
    }
}

private struct CodedFrame {
    let sample: CMSampleBuffer
    let time: Double
    /// Other frames depend on it.
    let isNeeded: Bool

    init(_ sample: CMSampleBuffer) {
        self.sample = sample
        time = CMSampleBufferGetPresentationTimeStamp(sample).seconds
        let notes = CMSampleBufferGetSampleAttachmentsArray(sample, createIfNecessary: false) as? [[CFString: Any]]
        isNeeded = notes?.first?[kCMSampleAttachmentKey_IsDependedOnByOthers] as? Bool ?? true
    }
}

/// Frames come out of the decoder as they were stored, and are passed on in the order they show.
private final class Decoder {
    private let session: VTDecompressionSession
    private let order: [Double]
    private let frame: (CVPixelBuffer, Double) -> Void
    private let lock = NSLock()
    private var next = 0
    private var early: [Double: CVPixelBuffer] = [:]

    init(_ format: CMFormatDescription, size: CGSize, order: [Double], frame: @escaping (CVPixelBuffer, Double) -> Void) throws {
        var session: VTDecompressionSession?
        let status = VTDecompressionSessionCreate(allocator: nil, formatDescription: format, decoderSpecification: nil,
                                                  imageBufferAttributes: [
                                                    kCVPixelBufferPixelFormatTypeKey: kCVPixelFormatType_420YpCbCr8BiPlanarVideoRange,
                                                    kCVPixelBufferWidthKey: Int(size.width / 2),
                                                    kCVPixelBufferHeightKey: Int(size.height / 2)
                                                  ] as CFDictionary, outputCallback: nil, decompressionSessionOut: &session)
        guard status == noErr, let session else { throw PracticeError(tr("原片无法读取。")) }
        self.session = session
        self.order = order
        self.frame = frame
    }

    deinit { VTDecompressionSessionInvalidate(session) }

    func decode(_ coded: CodedFrame, show: Bool) throws {
        let flags: VTDecodeFrameFlags = show ? [._EnableAsynchronousDecompression] : [._EnableAsynchronousDecompression, ._DoNotOutputFrame]
        let status = VTDecompressionSessionDecodeFrame(session, sampleBuffer: coded.sample, flags: flags, infoFlagsOut: nil) {
            [self] _, _, image, _, _ in
            if let image, show { pass(image, coded.time) }
        }
        guard status == noErr else { throw PracticeError(tr("原片读取中断。")) }
    }

    private func pass(_ image: CVPixelBuffer, _ time: Double) {
        lock.withLock {
            early[time] = image
            while next < order.count, let image = early.removeValue(forKey: order[next]) {
                frame(image, order[next])
                next += 1
            }
        }
    }

    func finish() throws {
        guard VTDecompressionSessionWaitForAsynchronousFrames(session) == noErr, next == order.count
        else { throw PracticeError(tr("原片读取中断。")) }
    }
}
