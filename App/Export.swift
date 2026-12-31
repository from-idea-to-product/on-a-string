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

    /// The only thing written on a good shot, small enough not to be in the way.
    @MainActor private static func watermark() -> CIImage? {
        let shadow = NSShadow()
        shadow.shadowColor = UIColor.black.withAlphaComponent(0.6)
        shadow.shadowBlurRadius = 4
        let text = NSAttributedString(string: "On a String", attributes: [
            .font: UIFont.systemFont(ofSize: 22, weight: .semibold),
            .foregroundColor: UIColor.white.withAlphaComponent(0.75), .shadow: shadow
        ])
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        let size = CGSize(width: ceil(text.size().width) + 16, height: ceil(text.size().height) + 16)
        return UIGraphicsImageRenderer(size: size, format: format).image { _ in
            text.draw(at: CGPoint(x: 8, y: 8))
        }.cgImage.map { CIImage(cgImage: $0) }
    }

    /// The whole recording, copied only when its sound has to go.
    static func original(_ round: Round, sound: Bool) async throws -> URL {
        let source = try await Source(round)
        guard !sound, source.sound != nil else { return round.movie }
        let timeline = AVMutableComposition()
        let target = try timeline.add(.video)
        try target.insertTimeRange(source.whole, of: source.track, at: .zero)
        target.preferredTransform = try await source.track.load(.preferredTransform)
        return try await write(timeline, nil, from: source, to: round)
    }

    /// The given shots one after another. Only misses are marked, with their number when there are several shots.
    @MainActor static func reel(_ swings: [Swing], of round: Round, speed: Double, sound: Bool) async throws -> URL {
        let source = try await Source(round)
        let timeline = AVMutableComposition()
        let target = try timeline.add(.video)
        let audio = try sound && source.sound != nil ? timeline.add(.audio) : nil
        var labels: [(end: CMTime, badge: CIImage?)] = []
        for (index, swing) in swings.enumerated() {
            let range = swing.range.intersection(source.whole)
            guard range.duration.seconds > 0 else { throw PracticeError(tr("标记超出录像范围，请换一杆。")) }
            let start = timeline.duration
            try target.insertTimeRange(range, of: source.track, at: start)
            try await audio?.insert(range, of: source.sound, at: start)
            let image = swing.kind == .miss ? badge(.miss, number: swings.count > 1 ? index + 1 : nil) : nil
            labels.append((CMTimeMultiplyByFloat64(target.timeRange.end, multiplier: 1 / speed), image.map { CIImage(cgImage: $0) }))
        }
        timeline.slow(to: speed)
        let watermark = watermark()
        let overlay = AVVideoComposition(asset: timeline, applyingCIFiltersWithHandler: { request in
            let frame = request.sourceImage
            let scale = frame.extent.width / 720
            var result = frame
            if let label = labels.first(where: { request.compositionTime < $0.end })?.badge {
                let position = CGAffineTransform(translationX: frame.extent.minX + 26 * scale,
                                                 y: frame.extent.maxY - 110 * scale).scaledBy(x: scale, y: scale)
                result = label.transformed(by: position).composited(over: result)
            }
            if let watermark {
                let position = CGAffineTransform(translationX: frame.extent.maxX - (watermark.extent.width + 16) * scale,
                                                 y: frame.extent.minY + 20 * scale).scaledBy(x: scale, y: scale)
                result = watermark.transformed(by: position).composited(over: result)
            }
            request.finish(with: result.cropped(to: frame.extent), context: nil)
        })
        return try await write(timeline, overlay, from: source, to: round)
    }

    /// Both shots at once, with impact at the same moment.
    @MainActor static func sideBySide(_ left: Swing, _ right: Swing, of round: Round, speed: Double, sound: Bool) async throws -> URL {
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
            let target = try timeline.add(.video)
            try target.insertTimeRange(range, of: source.track, at: .zero)
            halves.append(.init(track: target.trackID, badge: badge(swing.kind, number: nil).map { CIImage(cgImage: $0) }))
        }
        // The sound of both at once would blur the two impacts.
        if sound, source.sound != nil {
            let start = (left.impact ?? left.moment) + window.lowerBound
            let range = CMTimeRange(start: CMTime(seconds: start, preferredTimescale: 6000), duration: timeline.duration)
            try await timeline.add(.audio).insert(range, of: source.sound, at: .zero)
        }
        timeline.slow(to: speed)
        let overlay = AVMutableVideoComposition()
        overlay.customVideoCompositorClass = PairCompositor.self
        overlay.renderSize = CGSize(width: 1440, height: 1280)
        overlay.frameDuration = CMTime(value: 1, timescale: source.rate > 31 ? 60 : 30)
        overlay.instructions = [PairInstruction(halves, watermark: watermark(), for: CMTimeRange(start: .zero, duration: timeline.duration))]
        return try await write(timeline, overlay, from: source, to: round)
    }

    private struct Source {
        /// A track does not keep its asset alive, and a composition cannot read from it once that is gone.
        let asset: AVURLAsset
        let track: AVAssetTrack
        /// Nil for practices recorded before sound was kept, or without a microphone.
        let sound: AVAssetTrack?
        let whole: CMTimeRange
        let rate: Float

        init(_ round: Round) async throws {
            asset = AVURLAsset(url: round.movie)
            let duration = try await asset.load(.duration)
            guard duration.isNumeric, let track = try await asset.loadTracks(withMediaType: .video).first
            else { throw PracticeError(tr("找不到可读取的练习录像。")) }
            self.track = track
            sound = try await asset.loadTracks(withMediaType: .audio).first
            whole = CMTimeRange(start: .zero, duration: duration)
            rate = try await track.load(.nominalFrameRate)
        }
    }

    private static func write(_ timeline: AVAsset, _ overlay: AVVideoComposition?, from source: Source, to round: Round) async throws -> URL {
        guard let job = AVAssetExportSession(asset: timeline, presetName: overlay == nil ? AVAssetExportPresetPassthrough : AVAssetExportPresetHighestQuality)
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
    func slow(to speed: Double) {
        let length = CMTimeMultiplyByFloat64(duration, multiplier: 1 / speed)
        scaleTimeRange(CMTimeRange(start: .zero, duration: duration), toDuration: length)
    }

    func add(_ type: AVMediaType) throws -> AVMutableCompositionTrack {
        guard let track = addMutableTrack(withMediaType: type, preferredTrackID: kCMPersistentTrackID_Invalid)
        else { throw PracticeError(tr("无法创建导出任务。")) }
        return track
    }
}

private extension AVMutableCompositionTrack {
    /// The microphone starts and stops a moment away from the camera, so part of the range may have no sound.
    func insert(_ range: CMTimeRange, of source: AVAssetTrack?, at start: CMTime) async throws {
        guard let source else { return }
        let heard = range.intersection(try await source.load(.timeRange))
        guard heard.duration.seconds > 0 else { return }
        try insertTimeRange(heard, of: source, at: start + heard.start - range.start)
    }
}

private final class PairInstruction: NSObject, AVVideoCompositionInstructionProtocol {
    struct Half {
        let track: CMPersistentTrackID
        let badge: CIImage?
    }

    let halves: [Half]
    let watermark: CIImage?
    let timeRange: CMTimeRange
    let enablePostProcessing = false
    let containsTweening = true
    let passthroughTrackID = kCMPersistentTrackID_Invalid
    var requiredSourceTrackIDs: [NSValue]? { halves.map { NSNumber(value: $0.track) } }

    init(_ halves: [Half], watermark: CIImage?, for timeRange: CMTimeRange) {
        self.halves = halves
        self.watermark = watermark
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
        if let watermark = pair.watermark {
            let position = CGAffineTransform(translationX: size.width - watermark.extent.width - 16, y: 20)
            picture = watermark.transformed(by: position).composited(over: picture)
        }
        context.render(picture, to: output)
        request.finish(withComposedVideoFrame: output)
    }
}
