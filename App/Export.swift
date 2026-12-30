import AVFoundation
import CoreImage
import UIKit

enum CoachVideo {
    // Render text once and composite only the small badge on each frame.
    @MainActor private static func badge(_ kind: ShotKind?, number: Int?) -> CGImage? {
        let words = [number.map { String(format: "%02d", $0) }, Language.current == .chinese ? kind?.rawValue : nil,
                     kind.map { $0 == .good ? "GOOD" : "MISS" }]
            .compactMap { $0 }.joined(separator: "   ")
        guard !words.isEmpty else { return nil }
        let color = kind == .good ? UIColor(red: 0.80, green: 1, blue: 0.45, alpha: 1)
            : kind == .miss ? UIColor(red: 1, green: 0.79, blue: 0.52, alpha: 1) : .white
        let text = NSAttributedString(string: words, attributes: [
            .font: UIFont.boldSystemFont(ofSize: 32), .foregroundColor: color
        ])
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        let size = CGSize(width: ceil(text.size().width) + 44, height: 68)
        return UIGraphicsImageRenderer(size: size, format: format).image { _ in
            let path = UIBezierPath(roundedRect: CGRect(origin: .zero, size: size), cornerRadius: 16)
            UIColor.black.withAlphaComponent(0.77).setFill()
            path.fill()
            text.draw(at: CGPoint(x: 22, y: 13))
        }.cgImage
    }

    /// The given shots one after another. A single shot carries no number.
    @MainActor static func reel(_ swings: [Swing], of round: Round, speed: Double) async throws -> URL {
        let source = try await Source(round)
        let timeline = AVMutableComposition()
        let target = try timeline.addVideo()
        var labels: [(end: CMTime, badge: CIImage?)] = []
        for (index, swing) in swings.enumerated() {
            let range = swing.range.intersection(source.whole)
            guard range.duration.seconds > 0 else { throw PracticeError(tr("标记超出录像范围，请换一杆。")) }
            let start = timeline.duration
            try target.insertTimeRange(range, of: source.track, at: start)
            let slowed = CMTimeMultiplyByFloat64(range.duration, multiplier: 1 / speed)
            target.scaleTimeRange(CMTimeRange(start: start, duration: range.duration), toDuration: slowed)
            let image = badge(swing.kind, number: swings.count > 1 ? index + 1 : nil)
            labels.append((start + slowed, image.map { CIImage(cgImage: $0) }))
        }
        let overlay = AVVideoComposition(asset: timeline, applyingCIFiltersWithHandler: { request in
            let frame = request.sourceImage
            guard let label = labels.first(where: { request.compositionTime < $0.end })?.badge else {
                return request.finish(with: frame, context: nil)
            }
            let scale = frame.extent.width / 720
            let position = CGAffineTransform(translationX: frame.extent.minX + 26 * scale,
                                             y: frame.extent.maxY - 110 * scale).scaledBy(x: scale, y: scale)
            let result = label.transformed(by: position).composited(over: frame)
            request.finish(with: result.cropped(to: frame.extent), context: nil)
        })
        return try await write(timeline, overlay, from: source, to: round)
    }

    /// Both shots at once, with impact at the same moment.
    @MainActor static func sideBySide(_ left: Swing, _ right: Swing, of round: Round, speed: Double) async throws -> URL {
        let source = try await Source(round)
        guard let window = left.window(with: right, duration: source.whole.duration.seconds) else {
            throw PracticeError(tr("这两杆无法对齐，请换一杆。"))
        }
        let timeline = AVMutableComposition()
        var halves: [PairInstruction.Half] = []
        for swing in [left, right] {
            let impact = swing.impact ?? swing.moment
            let range = CMTimeRange(start: CMTime(seconds: impact + window.lowerBound, preferredTimescale: 6000),
                                    end: CMTime(seconds: impact + window.upperBound, preferredTimescale: 6000))
            let target = try timeline.addVideo()
            try target.insertTimeRange(range, of: source.track, at: .zero)
            halves.append(.init(track: target.trackID, badge: badge(swing.kind, number: nil).map { CIImage(cgImage: $0) }))
        }
        let length = CMTimeMultiplyByFloat64(timeline.duration, multiplier: 1 / speed)
        timeline.scaleTimeRange(CMTimeRange(start: .zero, duration: timeline.duration), toDuration: length)
        let overlay = AVMutableVideoComposition()
        overlay.customVideoCompositorClass = PairCompositor.self
        overlay.renderSize = CGSize(width: 1440, height: 1280)
        overlay.frameDuration = CMTime(value: 1, timescale: source.rate > 31 ? 60 : 30)
        overlay.instructions = [PairInstruction(halves, for: CMTimeRange(start: .zero, duration: timeline.duration))]
        return try await write(timeline, overlay, from: source, to: round)
    }

    private struct Source {
        /// A track does not keep its asset alive, and a composition cannot read from it once that is gone.
        let asset: AVURLAsset
        let track: AVAssetTrack
        let whole: CMTimeRange
        let rate: Float

        init(_ round: Round) async throws {
            asset = AVURLAsset(url: round.movie)
            let duration = try await asset.load(.duration)
            guard duration.isNumeric, let track = try await asset.loadTracks(withMediaType: .video).first
            else { throw PracticeError(tr("找不到可读取的练习录像。")) }
            self.track = track
            whole = CMTimeRange(start: .zero, duration: duration)
            rate = try await track.load(.nominalFrameRate)
        }
    }

    private static func write(_ timeline: AVAsset, _ overlay: AVVideoComposition, from source: Source, to round: Round) async throws -> URL {
        guard let job = AVAssetExportSession(asset: timeline, presetName: AVAssetExportPresetHighestQuality)
        else { throw PracticeError(tr("无法创建导出任务。")) }
        let fm = FileManager.default
        let temporary = fm.temporaryDirectory.appendingPathComponent(UUID().uuidString + ".mp4")
        defer { try? fm.removeItem(at: temporary) }
        job.videoComposition = overlay
        job.outputURL = temporary
        job.outputFileType = .mp4
        job.shouldOptimizeForNetworkUse = true
        await withCheckedContinuation { (continuation: CheckedContinuation<Void, Never>) in
            job.exportAsynchronously { withExtendedLifetime(source) { continuation.resume() } }
        }
        guard job.status == .completed else {
            throw job.error ?? PracticeError(tr("无法合成画面。"))
        }
        if fm.fileExists(atPath: round.shared.path) {
            _ = try fm.replaceItemAt(round.shared, withItemAt: temporary)
        } else {
            try fm.moveItem(at: temporary, to: round.shared)
        }
        return round.shared
    }
}

private extension AVMutableComposition {
    func addVideo() throws -> AVMutableCompositionTrack {
        guard let track = addMutableTrack(withMediaType: .video, preferredTrackID: kCMPersistentTrackID_Invalid)
        else { throw PracticeError(tr("无法创建导出任务。")) }
        return track
    }
}

private final class PairInstruction: NSObject, AVVideoCompositionInstructionProtocol {
    struct Half {
        let track: CMPersistentTrackID
        let badge: CIImage?
    }

    let halves: [Half]
    let timeRange: CMTimeRange
    let enablePostProcessing = false
    let containsTweening = true
    let passthroughTrackID = kCMPersistentTrackID_Invalid
    var requiredSourceTrackIDs: [NSValue]? { halves.map { NSNumber(value: $0.track) } }

    init(_ halves: [Half], for timeRange: CMTimeRange) {
        self.halves = halves
        self.timeRange = timeRange
    }
}

/// Draws two shots next to each other. Core Animation labels would be shorter, but that export never ends in the simulator.
private final class PairCompositor: NSObject, AVVideoCompositing {
    private let context = CIContext()
    let sourcePixelBufferAttributes: [String: any Sendable]? = [
        kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_420YpCbCr8BiPlanarVideoRange
    ]
    let requiredPixelBufferAttributesForRenderContext: [String: any Sendable] = [
        kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_32BGRA
    ]

    func renderContextChanged(_ newRenderContext: AVVideoCompositionRenderContext) {}

    func startRequest(_ request: AVAsynchronousVideoCompositionRequest) {
        guard let pair = request.videoCompositionInstruction as? PairInstruction,
              let output = request.renderContext.newPixelBuffer() else {
            return request.finish(with: PracticeError(tr("无法合成画面。")))
        }
        let size = request.renderContext.size
        let width = size.width / CGFloat(pair.halves.count)
        var picture = CIImage(color: .black).cropped(to: CGRect(origin: .zero, size: size))
        for (index, half) in pair.halves.enumerated() {
            guard let buffer = request.sourceFrame(byTrackID: half.track) else { continue }
            let frame = CIImage(cvPixelBuffer: buffer), x = CGFloat(index) * width
            picture = frame.transformed(by: CGAffineTransform(translationX: x, y: 0)
                .scaledBy(x: width / frame.extent.width, y: size.height / frame.extent.height)).composited(over: picture)
            if let badge = half.badge {
                picture = badge.transformed(by: CGAffineTransform(translationX: x + 26, y: size.height - 110)).composited(over: picture)
            }
        }
        context.render(picture, to: output)
        request.finish(withComposedVideoFrame: output)
    }
}
