import AVFoundation

/// Goes over the whole practice after it ends. The original video is only read, never changed.
struct SwingAnalyzer {
    let movie: URL
    let setup: PracticeSetup
    let marks: [Mark]
    let sound: SoundTrack?
    let livePoses: [Pose]
    let liveBall: BallTrack?
    /// Looking takes nearly all the time, so the tests remember it here.
    var recall: (SwingFinder.Place, Point?, () throws -> SwingLook) throws -> SwingLook = { try $2() }

    func run(progress: @escaping (Double) -> Void) async throws -> [Swing] {
        let asset = AVURLAsset(url: movie)
        let duration = try await asset.load(.duration).seconds
        guard duration.isFinite, duration > 0, let track = try await asset.loadTracks(withMediaType: .video).first
        else { throw PracticeError(tr("找不到可读取的练习录像。")) }
        let frames = FrameReader(asset: asset, track: track, size: try await track.load(.naturalSize))

        var poses = livePoses
        let covered = Double(poses.count) * 0.2 >= duration * 0.5
        var ball = liveBall
        let hits = sound?.hits(above: 7) ?? []
        let base = covered && ball != nil ? 0 : 0.5
        if base > 0 {
            let spots = try ball == nil ? setup.ball.map { [$0] } ?? findBall(frames, duration: duration, poses: poses) : []
            let seen = try scan(frames, poses: !covered, balls: spots, duration: duration) { progress($0 * base) }
            if !covered { poses = seen.poses }
            ball = ball ?? SwingFinder.likeliest(seen.balls, hits: hits)
        }

        let finder = SwingFinder(hits: hits, poses: poses, ball: ball, duration: duration)
        let places = finder.places(in: 0...duration)
        let looks = try await look(frames, at: places, poses: poses, ball: ball?.ball, duration: duration) { progress(base + (0.9 - base) * $0) }

        let first = distinct(looks.map { (look: $0.look, verdict: finder.judge($0.look, near: $0.time)) })
        let habits = SwingFinder.habits(of: first)
        let usualBall = SwingFinder.usualBall(of: looks.map(\.look))
        let furniture = SwingFinder.furniture(in: first)
        let exitsShow = SwingFinder.exitsShow(in: first.map(\.verdict))
        let swingsShow = SwingFinder.swingsShow(in: looks.map(\.look))
        func judge(_ looks: [(time: Double, look: SwingLook)]) -> [(look: SwingLook, verdict: SwingFinder.Verdict)] {
            looks.map { ($0.look, finder.judge($0.look, near: $0.time, habits: habits, usualBall: usualBall,
                                                  furniture: furniture, exitsShow: exitsShow,
                                                  swingsShow: swingsShow)) }
        }
        var found = judge(looks)

        let kept = found.filter { $0.verdict.state == .kept }.map(\.verdict.impact)
        let missed = SwingFinder.gaps(between: kept, duration: duration)
            .flatMap { finder.places(in: $0, sensitive: true) }
            .filter { place in !places.contains { abs($0.time - place.time) < 0.7 } }
        found += judge(try await look(frames, at: missed, poses: poses, ball: ball?.ball, duration: duration) { progress(0.9 + 0.1 * $0) })
        let swings = distinct(found).map { swing($0.look, $0.verdict, finder) }
        return Self.attach(marks, to: swings, duration: duration)
    }

    private func findBall(_ frames: FrameReader, duration: Double, poses: [Pose]) throws -> [Point] {
        var finder = BallFinder()
        for share in stride(from: 0.01, to: 1, by: 0.02) {
            var added = false
            try frames.read(from: duration * share, to: min(duration, duration * share + 0.05)) { image, _ in
                if !added { finder.add(image) }
                added = true
            }
        }
        // A white shoe looks like a ball too, but a foot is often right there.
        let aspect = frames.size.height / frames.size.width, close = Stance(poses).size * 0.5
        return finder.spots().filter { spot in
            let place = Point(x: spot.x, y: (1 - spot.y) * aspect)
            let stood = poses.filter { pose in
                [pose[.leftAnkle], pose[.rightAnkle]].contains { $0.map { ($0 - place).length < close } == true }
            }
            return stood.count * 5 < poses.count
        }
    }

    private func scan(_ frames: FrameReader, poses wanted: Bool, balls: [Point], duration: Double,
                      progress: (Double) -> Void) throws -> (poses: [Pose], balls: [BallTrack]) {
        let detector = PoseDetector()
        let gauges = balls.map(BallGauge.init)
        var poses: [Pose] = []
        var samples = balls.map { _ in [BallSample]() }
        var next = 0.0
        try frames.read(from: 0, to: duration) { image, time in
            for (i, gauge) in gauges.enumerated() {
                if let sample = gauge.read(image, at: time) { samples[i].append(sample) }
            }
            guard time >= next else { return }
            next = time + 0.1
            if wanted { poses.append(detector.detect(image, at: time)) }
            progress(time / duration)
        }
        return (poses, zip(samples, balls).map { BallTrack($0, of: $1) })
    }

    /// Looks at a few places at a time, since decoding and pose detection leave each other idle.
    private func look(_ frames: FrameReader, at places: [SwingFinder.Place], poses: [Pose], ball: Point?, duration: Double,
                      progress: (Double) -> Void) async throws -> [(time: Double, look: SwingLook)] {
        let stance = Stance(poses)
        return try await withThrowingTaskGroup(of: (Double, SwingLook).self) { group in
            var waiting = places.makeIterator()
            func start() {
                guard let place = waiting.next() else { return }
                group.addTask {
                    (place.time, try recall(place, ball) {
                        try look(frames, near: place, poses: poses, stance: stance, ball: ball, duration: duration)
                    })
                }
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
                      ball: Point?, duration: Double) throws -> SwingLook {
        func read(around moment: Double, until follow: Double, every step: Double, closely reach: Double) throws -> SwingLook {
            let start = max(0, moment - 1.4), end = min(duration, moment + follow)
            let detector = PoseDetector(following: stance)
            var close: [Pose] = []
            var pictures = BallPictures(torso: stance.size)
            var next = 0.0
            try frames.read(from: start, to: ball == nil ? end : min(duration, moment + 1.15)) { image, time in
                if let ball { pictures.add(image, of: ball, at: time) }
                guard time <= end, time >= next || abs(time - moment) < reach else { return }
                next = time + step - 0.005
                close.append(detector.detect(image, at: time))
            }
            let around = poses.filter { ($0.time > moment - 6 && $0.time < start) || ($0.time > end && $0.time < moment + 5) }
            let all = (around + close).sorted { $0.time < $1.time }
            let path = HandPath(all)
            let phases = path?.phases(near: moment)
            let fits = !place.ballLeft || abs((phases?.impact ?? moment) - moment) < 0.35
            let balls = pictures.resting(near: moment)
            return SwingLook(path: path, phases: fits ? phases : nil, poses: all,
                             ballExit: pictures.exit(near: moment), ballsBefore: balls.before, ballsAfter: balls.after)
        }
        var moment = place.time
        if place.shape == nil, !place.ballLeft {
            let glimpse = try read(around: moment, until: 0.9, every: 1.0 / 15, closely: 0)
            if let phases = glimpse.phases { moment = phases.impact }
        }
        return try read(around: moment, until: 0.3, every: 1.0 / 30, closely: 0.12)
    }

    /// Nobody hits two shots within this time, so the clearest one counts.
    private static let apart = 2.5

    private func distinct(_ found: [(look: SwingLook, verdict: SwingFinder.Verdict)])
        -> [(look: SwingLook, verdict: SwingFinder.Verdict)] {
        var chosen: [(look: SwingLook, verdict: SwingFinder.Verdict)] = []
        for item in found.sorted(by: { $0.verdict.score > $1.verdict.score })
        where !chosen.contains(where: { abs($0.verdict.impact - item.verdict.impact) < Self.apart }) {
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
