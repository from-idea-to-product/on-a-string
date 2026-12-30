import AVFoundation

/// Goes over the whole practice after it ends. The original video is only read, never changed.
struct SwingAnalyzer {
    let movie: URL
    let setup: PracticeSetup
    let marks: [Mark]
    let sound: SoundTrack?
    let livePoses: [Pose]

    func run(progress: @escaping (Double) -> Void) async throws -> [Swing] {
        let asset = AVURLAsset(url: movie)
        let duration = try await asset.load(.duration).seconds
        guard duration.isFinite, duration > 0, let track = try await asset.loadTracks(withMediaType: .video).first
        else { throw PracticeError(tr("找不到可读取的练习录像。")) }
        let frames = FrameReader(asset: asset, track: track, size: try await track.load(.naturalSize))

        var poses = livePoses
        let covered = Double(poses.count) * 0.2 >= duration * 0.5
        if !covered { poses = try scan(frames, duration: duration) { progress($0 * 0.5) } }
        let base = covered ? 0 : 0.5

        let finder = SwingFinder(hits: sound?.hits(above: 7) ?? [], poses: poses, duration: duration)
        let places = finder.places(in: 0...duration)
        let looks = try await look(frames, at: places, poses: poses, duration: duration) { progress(base + (0.9 - base) * $0) }

        let first = distinct(looks.map { (look: $0.look, verdict: finder.judge($0.look, near: $0.time)) })
        let habits = SwingFinder.habits(of: first)
        let ballIsVisible = SwingFinder.ballIsVisible(in: first.map(\.verdict))
        func judge(_ looks: [(time: Double, look: SwingLook)]) -> [(look: SwingLook, verdict: SwingFinder.Verdict)] {
            looks.map { ($0.look, finder.judge($0.look, near: $0.time, habits: habits, ballIsVisible: ballIsVisible)) }
        }
        var found = judge(looks)

        let kept = found.filter { $0.verdict.state == .kept }.map(\.verdict.impact)
        let missed = SwingFinder.gaps(between: kept, duration: duration)
            .flatMap { finder.places(in: $0, sensitive: true) }
            .filter { place in !places.contains { abs($0.time - place.time) < 0.7 } }
        found += judge(try await look(frames, at: missed, poses: poses, duration: duration) { progress(0.9 + 0.1 * $0) })
        let swings = distinct(found).map { swing($0.look, $0.verdict, finder) }
        return Self.attach(marks, to: swings, duration: duration)
    }

    private func scan(_ frames: FrameReader, duration: Double, progress: (Double) -> Void) throws -> [Pose] {
        let detector = PoseDetector()
        var poses: [Pose] = []
        var next = 0.0
        try frames.read(from: 0, to: duration) { image, time in
            guard time >= next else { return }
            next = time + 0.1
            poses.append(detector.detect(image, at: time))
            progress(time / duration)
        }
        return poses
    }

    /// Looks at a few places at a time, since decoding and pose detection leave each other idle.
    private func look(_ frames: FrameReader, at places: [SwingFinder.Place], poses: [Pose], duration: Double,
                      progress: (Double) -> Void) async throws -> [(time: Double, look: SwingLook)] {
        let stance = Stance(poses)
        return try await withThrowingTaskGroup(of: (Double, SwingLook).self) { group in
            var waiting = places.makeIterator()
            func start() {
                guard let place = waiting.next() else { return }
                group.addTask { (place.time, try look(frames, near: place, poses: poses, stance: stance, duration: duration)) }
            }
            for _ in 0..<3 { start() }
            var looks: [(time: Double, look: SwingLook)] = []
            while let look = try await group.next() {
                looks.append(look)
                progress(Double(looks.count) / Double(places.count))
                start()
            }
            return looks.sorted { $0.time < $1.time }
        }
    }

    private func look(_ frames: FrameReader, near place: SwingFinder.Place, poses: [Pose], stance: Stance,
                      duration: Double) throws -> SwingLook {
        func read(around moment: Double, until follow: Double, every step: Double, closely reach: Double) throws -> SwingLook {
            let start = max(0, moment - 1.4), end = min(duration, moment + follow)
            let detector = PoseDetector(following: stance)
            let watch = setup.ball.map(BallWatch.init)
            var close: [Pose] = []
            var ball = BallTrace()
            var next = 0.0
            try frames.read(from: start, to: max(end, min(duration, moment + 0.5))) { image, time in
                if let patch = watch?.patch(in: image) { ball.patches.append((time, patch)) }
                guard time <= end, time >= next || abs(time - moment) < reach else { return }
                next = time + step - 0.005
                close.append(detector.detect(image, at: time))
            }
            let around = poses.filter { ($0.time > moment - 6 && $0.time < start) || ($0.time > end && $0.time < moment + 5) }
            let all = (around + close).sorted { $0.time < $1.time }
            let path = HandPath(all)
            return SwingLook(path: path, phases: path?.phases(near: moment), poses: all, ball: ball)
        }
        var moment = place.time
        if place.shape == nil {
            let glimpse = try read(around: moment, until: 0.9, every: 1.0 / 15, closely: 0)
            if let phases = glimpse.phases {
                moment = phases.impact
            } else if glimpse.ball.left(at: moment) == false {
                return glimpse
            }
        }
        return try read(around: moment, until: 0.3, every: 1.0 / 30, closely: 0.12)
    }

    private func distinct(_ found: [(look: SwingLook, verdict: SwingFinder.Verdict)])
        -> [(look: SwingLook, verdict: SwingFinder.Verdict)] {
        var chosen: [(look: SwingLook, verdict: SwingFinder.Verdict)] = []
        for item in found.sorted(by: { $0.verdict.score > $1.verdict.score })
        where !chosen.contains(where: { abs($0.verdict.impact - item.verdict.impact) < 1.2 }) {
            chosen.append(item)
        }
        return chosen.sorted { $0.verdict.impact < $1.verdict.impact }
    }

    private func swing(_ look: SwingLook, _ verdict: SwingFinder.Verdict, _ finder: SwingFinder) -> Swing {
        let bounds = finder.bounds(look, impact: verdict.impact)
        let motion = look.phases.map { SwingMotion(look, phases: $0, impact: verdict.impact, setup: setup) }
        return Swing(impact: verdict.impact, start: bounds.start, end: bounds.end, state: verdict.state,
                     clues: verdict.clues, motion: motion)
    }

    /// A call belongs to the swing just made. It also proves there was one.
    static func attach(_ marks: [Mark], to swings: [Swing], duration: Double) -> [Swing] {
        var swings = swings
        for mark in marks {
            let recent = swings.indices.filter {
                swings[$0].called == nil && (0.2...15).contains(mark.seconds - swings[$0].moment)
            }
            if let index = recent.last(where: { swings[$0].state == .kept })
                ?? recent.last(where: { swings[$0].state == .pending }) {
                swings[index].called = mark.kind
                swings[index].kind = mark.kind
                swings[index].state = .kept
            } else {
                swings.append(.around(mark, duration: duration))
            }
        }
        return swings.sorted { $0.moment < $1.moment }
    }
}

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
}

/// Cuts out the spot where the golfer said the ball is.
struct BallWatch {
    let ball: Point

    func patch(in image: CVPixelBuffer) -> [UInt8]? {
        CVPixelBufferLockBaseAddress(image, .readOnly)
        defer { CVPixelBufferUnlockBaseAddress(image, .readOnly) }
        guard let base = CVPixelBufferGetBaseAddressOfPlane(image, 0)?.assumingMemoryBound(to: UInt8.self) else { return nil }
        let width = CVPixelBufferGetWidthOfPlane(image, 0), height = CVPixelBufferGetHeightOfPlane(image, 0)
        let stride = CVPixelBufferGetBytesPerRowOfPlane(image, 0)
        let reach = width / 25, x = Int(ball.x * Double(width)), y = Int(ball.y * Double(height))
        guard x >= reach, x + reach < width, y >= reach, y + reach < height else { return nil }
        return (y - reach..<y + reach).flatMap { row in
            (x - reach..<x + reach).map { base[row * stride + $0] }
        }
    }
}
