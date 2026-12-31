import AVFoundation

protocol LookMemory: Sendable {
    func recall<Seen: Codable>(_ key: String, _ look: () throws -> Seen) throws -> Seen
}

/// Goes over the whole practice after it ends. The original video is only read, never changed.
struct SwingAnalyzer {
    let movie: URL
    let setup: PracticeSetup
    let marks: [Mark]
    let sound: SoundTrack?
    let livePoses: [Pose]
    let liveBall: BallTrack?
    /// Looking takes nearly all the time, so the tests remember what was seen.
    var memory: LookMemory?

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

    /// Watching the ball only takes a few frames. Detecting the body is by far the slowest part, so that is done
    /// only where a ball left or a swing shows in the live track.
    private func look(_ frames: FrameReader, at places: [SwingFinder.Place], poses: [Pose], ball: Point?, duration: Double,
                      progress: @escaping (Double) -> Void) async throws -> [(time: Double, look: SwingLook)] {
        let stance = Stance(poses), live = places.map { Coarse(near: $0.time, poses) }
        let seen = try await each(places.indices, atOnce: 6, progress: { progress($0 * 0.4) }) { i -> BallLook in
            guard let ball else { return BallLook() }
            return try recall("ball", places[i].time, ball) {
                try watch(ball, frames, near: places[i].time, or: live[i].phases?.impact, torso: stance.size, duration: duration)
            }
        }
        let trusted = ballTells(zip(live, seen).map { ($0, $1) })
        return try await each(places.indices, atOnce: 3, progress: { progress(0.4 + $0 * 0.6) }) { i in
            let place = places[i], ball = seen[i]
            let left = (ball.exit?.clarity ?? 0) >= SwingFinder.convincing * 0.4
            guard left || !trusted || live[i].shape > 0.35 && ball.wasThere() && !ball.stays() else {
                return (place.time, SwingLook(path: live[i].path, phases: live[i].phases, poses: live[i].poses, ball: ball))
            }
            return (place.time, try recall("body", place.time, Point(x: ball.exit?.time ?? 0, y: trusted ? 1 : 0)) {
                try look(frames, near: place, ball: ball, live: live[i], often: !trusted, poses: poses, stance: stance, duration: duration)
            })
        }
    }

    /// What the track made while recording already shows of one moment.
    private struct Coarse {
        let poses: [Pose]
        let path: HandPath?
        let phases: SwingPhases?
        let shape: Double

        init(near moment: Double, _ all: [Pose]) {
            poses = all.filter { $0.time > moment - 6 && $0.time < moment + 5 }
            let path = HandPath(poses), phases = path?.phases(near: moment)
            shape = phases.flatMap { path?.shape($0) } ?? 0
            (self.path, self.phases) = (path, phases)
        }
    }

    /// Whether most balls that did not stay after a swing were seen leaving. Only then can the ball rule places out.
    private func ballTells(_ seen: [(live: Coarse, ball: BallLook)]) -> Bool {
        let swings = seen.filter { $0.live.shape > 0.7 && $0.ball.wasThere() && !$0.ball.stays() }
        let left = swings.filter { ($0.ball.exit?.clarity ?? 0) >= SwingFinder.convincing }
        return left.count >= 4 && left.count * 2 > swings.count
    }

    private func recall<Seen: Codable>(_ what: String, _ time: Double, _ with: Point?, _ look: () throws -> Seen) throws -> Seen {
        try memory?.recall("\(what) \(time) \(with?.x ?? 0) \(with?.y ?? 0)", look) ?? look()
    }

    /// The video reader waits forever once all threads Swift shares are blocked, so the work gets its own.
    private static let work = DispatchQueue(label: "FairwayPair.look", qos: .userInitiated, attributes: .concurrent)

    private func each<Result: Sendable>(_ all: Range<Int>, atOnce: Int, progress: (Double) -> Void,
                                        _ look: @escaping (Int) throws -> Result) async throws -> [Result] {
        try await withThrowingTaskGroup(of: (Int, Result).self) { group in
            var waiting = all.makeIterator()
            func start() {
                guard let next = waiting.next() else { return }
                group.addTask {
                    try Task.checkCancellation()
                    return try await withCheckedThrowingContinuation { done in
                        Self.work.async { done.resume(with: Swift.Result { (next, try look(next)) }) }
                    }
                }
            }
            for _ in 0..<atOnce { start() }
            var results: [(Int, Result)] = []
            while let result = try await group.next() {
                results.append(result)
                progress(Double(results.count) / Double(all.count))
                start()
            }
            return results.sorted { $0.0 < $1.0 }.map(\.1)
        }
    }

    private func watch(_ ball: Point, _ frames: FrameReader, near moment: Double, or other: Double?, torso: Double,
                       duration: Double) throws -> BallLook {
        var pictures = BallPictures(torso: torso)
        try frames.pick(from: max(0, moment - 0.75), to: min(duration, moment + 1.15)) { all, free in
            // About 15 a second will do. Most encoders give that many away.
            let sparse = zip(free, free.dropFirst()).contains { $1 - $0 > 0.08 }
            return (sparse ? all : free).reduce(into: []) { if $1 - ($0.last ?? -1) > 0.06 { $0.append($1) } }
        } frame: { pictures.add($0, of: ball, at: $1) }
        let moments = [moment] + [other].compactMap { $0 }.filter { (0.1...0.6).contains(abs($0 - moment)) }
        func clearest(near moments: [Double]) -> BallExit? {
            moments.compactMap { pictures.exit(near: $0) }.max { $0.clarity < $1.clarity }
        }
        guard let rough = clearest(near: moments), var exit = clearest(near: moments + [rough.time]) else {
            let balls = pictures.resting(near: moment)
            return BallLook(before: balls.before, after: balls.after)
        }
        let balls = pictures.resting(near: exit.time)
        if exit.clarity >= SwingFinder.convincing * 0.4 {
            // The few frames so far only tell roughly when. Now every frame counts.
            try frames.pick(from: max(0, exit.time - 0.1), to: min(duration, exit.time + 0.1)) { all, _ in all }
                frame: { pictures.add($0, of: ball, at: $1) }
            pictures.sort()
            exit = BallExit(time: pictures.exit(near: exit.time)?.time ?? exit.time, clarity: exit.clarity)
        }
        return BallLook(exit: exit, before: balls.before, after: balls.after)
    }

    /// Moments relative to impact at which the body is needed. Those the live track has are not looked at again.
    private struct Grid {
        let from, to, step: Double
        var near = 0.0

        /// More where the hands move fast. Twice as many change the numbers less than starting one frame later does.
        static let swing = [Grid(from: -1.4, to: -0.5, step: 0.1, near: 0.05), Grid(from: -0.47, to: 0.11, step: 1.0 / 30, near: 0.017),
                            Grid(from: 0.13, to: 0.34, step: 1.0 / 15, near: 0.03)]
        /// Where the ball is no help, the body has to tell everything.
        static let often = [Grid(from: -1.4, to: 0.3, step: 1.0 / 30), Grid(from: -0.12, to: 0.12, step: 1.0 / 60)]
        /// Enough to find out when it was.
        static let glimpse = [Grid(from: -1.4, to: 0.9, step: 1.0 / 15, near: 0.03)]
    }

    private func look(_ frames: FrameReader, near place: SwingFinder.Place, ball: BallLook, live: Coarse, often: Bool, poses: [Pose],
                      stance: Stance, duration: Double) throws -> SwingLook {
        let seen = poses.filter { $0.hands != nil }.map(\.time)
        func read(around moment: Double, _ grids: [Grid]) throws -> SwingLook {
            let wanted = grids.flatMap { grid in
                stride(from: moment + grid.from, through: moment + grid.to, by: grid.step).filter { time in
                    often || !seen.contains { abs($0 - time) < grid.near }
                }
            }
            let detector = PoseDetector(following: stance)
            var close: [Pose] = []
            if let first = wanted.min(), let last = wanted.max() {
                try frames.pick(from: max(0, first - 0.02), to: min(duration, last + 0.02)) { all, _ in
                    wanted.compactMap { moment in all.min { abs($0 - moment) < abs($1 - moment) } }
                } frame: { close.append(detector.detect($0, at: $1)) }
            }
            // At full density the live track would only add its noise.
            let window = often ? moment + grids[0].from...moment + grids[0].to : moment...moment
            let around = poses.filter { $0.time > moment - 6 && $0.time < moment + 5 && !window.contains($0.time) }
            let all = (around + close).sorted { $0.time < $1.time }
            let path = HandPath(all), phases = path?.phases(near: moment)
            let fits = !place.ballLeft || abs((phases?.impact ?? moment) - moment) < 0.35
            return SwingLook(path: path, phases: fits ? phases : nil, poses: all, ball: ball)
        }
        func moment() throws -> Double {
            if let exit = ball.exit, exit.clarity >= SwingFinder.convincing
                || live.phases.map({ abs($0.impact - exit.time) < 0.15 }) == true { return exit.time }
            if place.ballLeft { return place.time }
            return try live.phases?.impact ?? read(around: place.time, Grid.glimpse).phases?.impact ?? place.time
        }
        return try read(around: moment(), often ? Grid.often : Grid.swing)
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
