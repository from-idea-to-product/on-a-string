import AVFoundation
import Vision

/// A swing from the photo library, kept like a small practice of its own.
enum ReferenceVideo {
    private static let longest = 61.0

    /// Many swings on the net are slowed down. So the video is also tried faster, and the pace with the fullest swing wins.
    static func bring(_ movie: URL, for club: Club?, _ setup: PracticeSetup, progress: @escaping (Double) -> Void) async throws -> Round {
        let round = Round.reference(for: club, setup)
        var setup = setup
        setup.ball = nil
        var best: (trial: Round, size: Double)?
        defer { try? best?.trial.delete() }
        let paces = [1.0, 2, 4, 8]
        for (index, pace) in paces.enumerated() {
            let trial = Round.trial()
            try trial.create()
            try await upright(movie, pace: pace, to: trial.movie)
            let analyzer = SwingAnalyzer(movie: trial.movie, setup: setup, marks: [], sound: nil, livePoses: [], liveBall: nil)
            let swings = try await analyzer.run { progress((Double(index) + $0) / Double(paces.count)) }
            let found = swings.compactMap { swing in fullness(swing).map { (swing: swing, size: $0) } }.max { $0.size < $1.size }
            guard var found, found.size > best?.size ?? 0 else {
                try? trial.delete()
                continue
            }
            found.swing.state = .kept
            if pace > 1 { found.swing.forgetTimes() }
            try trial.save([found.swing])
            try trial.save(setup)
            try? best?.trial.delete()
            best = (trial, found.size)
        }
        guard let best else { throw PracticeError(tr("没有在视频里找到挥杆。请选全身入镜、机位和你一样的一段。")) }
        try round.replace(with: best.trial)
        return round
    }

    /// How far the hands go up on both sides, in torso lengths. Nil without a swing in a rhythm that people have.
    private static func fullness(_ swing: Swing) -> Double? {
        guard swing.state != .ignored, swing.impact != nil, let motion = swing.motion,
              (0.5...2.4).contains(motion.phases.top - motion.phases.address), (0.15...0.6).contains(motion.phases.impact - motion.phases.top)
        else { return nil }
        let poses = motion.keyPoses.map { Pose(time: $0.time, points: $0.points) }
        guard poses.count == 4, let torso = poses[0].torso, torso > 0 else { return nil }
        let heights = poses.compactMap { pose in pose.hands.flatMap { hands in pose.hips.map { (hands.y - $0.y) / torso } } }
        guard heights.count == 4 else { return nil }
        let size = min(heights[1], heights[3]) - max(heights[0], heights[2])
        return size > 0.6 ? size : nil
    }

    /// How far across the picture the golfer stands, or the middle when nobody is seen.
    private static func golfer(in asset: AVAsset, _ duration: Double) async -> CGFloat {
        let generator = AVAssetImageGenerator(asset: asset)
        generator.appliesPreferredTrackTransform = true
        var places: [Double] = []
        for share in [0.1, 0.3, 0.5, 0.7, 0.9] {
            guard let image = try? await generator.image(at: CMTime(seconds: duration * share, preferredTimescale: 600)).image else { continue }
            let request = VNDetectHumanRectanglesRequest()
            request.upperBodyOnly = false
            try? VNImageRequestHandler(cgImage: image).perform([request])
            if let person = request.results?.max(by: { $0.boundingBox.height < $1.boundingBox.height }) { places.append(person.boundingBox.midX) }
        }
        return places.median ?? 0.5
    }

    /// Turns any video into what the camera of this app records: upright, 1080 by 1920, in plain colours, with the golfer inside.
    private static func upright(_ movie: URL, pace: Double, to target: URL) async throws {
        let asset = AVURLAsset(url: movie), size = CGSize(width: 1080, height: 1920)
        guard let track = try await asset.loadTracks(withMediaType: .video).first else { throw PracticeError(tr("这段视频打不开，请换一段。")) }
        let duration = try await asset.load(.duration)
        guard duration.seconds <= longest else { throw PracticeError(tr("视频太长，请先在相册里剪到 1 分钟以内。")) }
        let (natural, turn) = try await track.load(.naturalSize, .preferredTransform)
        let timeline = AVMutableComposition()
        guard let copy = timeline.addMutableTrack(withMediaType: .video, preferredTrackID: kCMPersistentTrackID_Invalid)
        else { throw PracticeError(tr("无法创建导出任务。")) }
        try copy.insertTimeRange(CMTimeRange(start: .zero, duration: duration), of: track, at: .zero)
        copy.scaleTimeRange(CMTimeRange(start: .zero, duration: duration), toDuration: CMTimeMultiplyByFloat64(duration, multiplier: 1 / pace))

        let shown = CGRect(origin: .zero, size: natural).applying(turn)
        let scale = max(size.width / shown.width, size.height / shown.height)
        let middle = await golfer(in: asset, duration.seconds) * shown.width * scale
        let left = min(0, max(size.width - shown.width * scale, size.width / 2 - middle))
        let place = turn.concatenating(CGAffineTransform(translationX: -shown.minX, y: -shown.minY))
            .concatenating(CGAffineTransform(scaleX: scale, y: scale))
            .concatenating(CGAffineTransform(translationX: left, y: (size.height - shown.height * scale) / 2))
        let layer = AVMutableVideoCompositionLayerInstruction(assetTrack: copy)
        layer.setTransform(place, at: .zero)
        let instruction = AVMutableVideoCompositionInstruction()
        instruction.timeRange = CMTimeRange(start: .zero, duration: timeline.duration)
        instruction.layerInstructions = [layer]
        let picture = AVMutableVideoComposition()
        picture.renderSize = size
        picture.frameDuration = CMTime(value: 1, timescale: 60)
        picture.instructions = [instruction]
        picture.colorPrimaries = AVVideoColorPrimaries_ITU_R_709_2
        picture.colorTransferFunction = AVVideoTransferFunction_ITU_R_709_2
        picture.colorYCbCrMatrix = AVVideoYCbCrMatrix_ITU_R_709_2

        guard let job = AVAssetExportSession(asset: timeline, presetName: AVAssetExportPreset1920x1080) else { throw PracticeError(tr("无法创建导出任务。")) }
        job.videoComposition = picture
        job.outputURL = target
        job.outputFileType = .mov
        await job.export()
        try Task.checkCancellation()
        if job.status != .completed { throw job.error ?? PracticeError(tr("这段视频打不开，请换一段。")) }
    }
}
