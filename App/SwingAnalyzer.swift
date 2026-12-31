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
        let (looks, trusted) = try await look(frames, at: places, poses: poses, ball: ball?.ball, duration: duration) {
            progress(base + (0.9 - base) * $0)
        }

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
        found += judge(try await look(frames, at: missed, trusted: trusted, poses: poses, ball: ball?.ball, duration: duration) {
            progress(0.9 + 0.1 * $0)
        }.looks)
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
    /// only where a ball left or a swing shows in the live track. The two use different chips and run side by side.
    /// Where the ball is hard to see, everything has to be looked at closely.
    private func look(_ frames: FrameReader, at places: [SwingFinder.Place], trusted known: Bool? = nil, poses: [Pose],
                      ball: Point?, duration: Double, progress: @escaping (Double) -> Void) async throws
        -> (looks: [(time: Double, look: SwingLook)], trusted: Bool) {
        let stance = Stance(poses), live = places.map { Coarse(near: $0.time, poses) }
        func everything(after share: Double) async throws -> [(time: Double, look: SwingLook)] {
            let looks = try await each(AsyncStream(places.indices), atOnce: 3) { i in
                (i, try recall("all", places[i].time, ball) {
                    try look(frames, near: places[i], poses: poses, stance: stance, ball: ball, duration: duration)
                })
            } done: { count, _, _ in progress(share + (1 - share) * Double(count) / Double(places.count)) }
            return looks.sorted { $0.0 < $1.0 }.map { (places[$0.0].time, $0.1) }
        }
        if known == false || ball == nil { return (try await everything(after: 0), false) }
        @Sendable func body(_ i: Int, _ seen: BallLook) throws -> SwingLook {
            try recall("body", places[i].time, Point(x: seen.exit?.time ?? 0, y: 0)) {
                try quickLook(frames, near: places[i], ball: seen, at: ball, live: live[i], poses: poses, stance: stance, duration: duration)
            }
        }
        let (clear, found) = AsyncStream.makeStream(of: (place: Int, ball: BallLook).self)
        async let early = each(clear, atOnce: 5) { ($0.place, try body($0.place, $0.ball)) }

        var seen = places.map { _ in BallLook() }, exits: [(time: Double, place: Int)] = []
        func watchBall(_ some: [Int], done share: Double) async throws {
            guard let ball, !some.isEmpty else { return }
            let groups = neighbors(some, of: places)
            try await each(AsyncStream(groups), atOnce: 5) { group in
                try watch(ball, frames, at: group.map { (places[$0].time, live[$0].phases?.impact) }, torso: stance.size, duration: duration)
            } done: { count, group, looks in
                for (place, look) in zip(group, looks) {
                    seen[place] = look
                    guard let exit = look.exit, exit.clarity >= SwingFinder.convincing,
                          !exits.contains(where: { abs($0.time - exit.time) < 0.07 }) else { continue }
                    exits.append((exit.time, place))
                    found.yield((place, look))
                }
                progress(share * Double(count) / Double(groups.count))
            }
        }
        // Hands well in view that hardly moved hit nothing.
        let idle = places.indices.filter { !places[$0].ballLeft && live[$0].isIdle }
        try await watchBall(places.indices.filter { !idle.contains($0) }, done: 0.2)
        found.finish()

        guard known == true || ballTells(zip(live, seen).map { ($0, $1) }) else { return (try await everything(after: 0.2), false) }
        var looks = Dictionary(uniqueKeysWithValues: try await early)
        let rest = places.indices.filter { i in
            let left = (seen[i].exit?.clarity ?? 0) >= SwingFinder.convincing * 0.4
            return looks[i] == nil && twin(i) == nil && (left || live[i].shape > 0.35 && seen[i].wasThere() && !seen[i].stays())
        }
        /// Several signals of one shot need only one look.
        func twin(_ i: Int) -> Int? {
            seen[i].exit.flatMap { exit in exits.first { abs($0.time - exit.time) < 0.07 } }.map(\.place).flatMap { $0 == i ? nil : $0 }
        }
        try await each(AsyncStream(rest), atOnce: 5) { try body($0, seen[$0]) } done: { count, place, look in
            looks[place] = look
            progress(0.2 + 0.8 * Double(count) / Double(rest.count))
        }
        return (places.indices.map { i in
            let look = looks[i] ?? twin(i).flatMap { looks[$0] }
            return (places[i].time, look ?? SwingLook(path: live[i].path, phases: live[i].phases, poses: live[i].poses, ball: seen[i]))
        }, true)
    }

    /// Places so close together that they need the same frames.
    private func neighbors(_ some: [Int], of places: [SwingFinder.Place]) -> [[Int]] {
        some.sorted { places[$0].time < places[$1].time }.reduce(into: []) { groups, i in
            if let last = groups.last, places[i].time - places[last.last!].time < 1.9, places[i].time - places[last[0]].time < 8 {
                groups[groups.count - 1].append(i)
            } else {
                groups.append([i])
            }
        }
    }

    /// What the track made while recording already shows of one moment.
    private struct Coarse {
        let poses: [Pose]
        let path: HandPath?
        let phases: SwingPhases?
        let shape: Double
        let isIdle: Bool

        init(near moment: Double, _ all: [Pose]) {
            poses = all.filter { $0.time > moment - 6 && $0.time < moment + 5 }
            let path = HandPath(poses), phases = path?.phases(near: moment)
            shape = phases.flatMap { path?.shape($0) } ?? 0
            (self.path, self.phases) = (path, phases)
            // Real shots start at about twice this.
            isIdle = shape < 0.2 && path?.covers(moment - 0.7, moment + 0.7) == true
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

    /// Works on several of `all` at once. `done` hears about each on the way.
    @discardableResult
    private func each<Item: Sendable, Result: Sendable>(_ all: AsyncStream<Item>, atOnce: Int,
                                                        _ look: @escaping (Item) throws -> Result,
                                                        done: (Int, Item, Result) -> Void = { _, _, _ in }) async throws -> [Result] {
        try await withThrowingTaskGroup(of: (Item, Result).self) { group in
            var results: [Result] = [], running = 0
            func finish(_ one: (Item, Result)?) {
                guard let (item, result) = one else { return }
                running -= 1
                results.append(result)
                done(results.count, item, result)
            }
            for await item in all {
                if running == atOnce { finish(try await group.next()) }
                running += 1
                group.addTask {
                    try Task.checkCancellation()
                    return try await withCheckedThrowingContinuation { done in
                        Self.work.async { done.resume(with: Swift.Result { (item, try look(item)) }) }
                    }
                }
            }
            while running > 0 { finish(try await group.next()) }
            return results
        }
    }

    /// Watches the ball around several moments close together. Each may come with a better guess from the live track.
    private func watch(_ ball: Point, _ frames: FrameReader, at moments: [(time: Double, impact: Double?)], torso: Double,
                       duration: Double) throws -> [BallLook] {
        try recall("ball", moments[0].time, Point(x: ball.x + Double(moments.count), y: ball.y)) {
            var pictures = BallPictures(torso: torso)
            try frames.pick(from: max(0, moments[0].time - 0.75), to: min(duration, moments.last!.time + 1.15)) { all, free in
                // About 15 a second will do. Most encoders give that many away.
                let sparse = zip(free, free.dropFirst()).contains { $1 - $0 > 0.08 }
                return (sparse ? all : free).reduce(into: []) { if $1 - ($0.last ?? -1) > 0.06 { $0.append($1) } }
            } frame: { pictures.add($0, of: ball, at: $1) }
            return moments.map { moment in
                func clearest(near times: [Double]) -> BallExit? {
                    times.compactMap { pictures.exit(near: $0) }.max { $0.clarity < $1.clarity }
                }
                let times = [moment.time] + [moment.impact].compactMap { $0 }.filter { (0.1...0.6).contains(abs($0 - moment.time)) }
                let exit = clearest(near: times).flatMap { clearest(near: times + [$0.time]) }
                let balls = pictures.resting(near: exit?.time ?? moment.time)
                return BallLook(exit: exit, before: balls.before, after: balls.after)
            }
        }
    }

    /// Moments relative to impact at which the body is needed. Those the live track has are not looked at again.
    private struct Grid {
        let from, to, step: Double
        var near = 0.0

        /// More where the hands move fast. Twice as many change the numbers less than starting one frame later does.
        static let swing = [Grid(from: -1.4, to: -0.5, step: 0.1, near: 0.05), Grid(from: -0.47, to: 0.11, step: 1.0 / 30, near: 0.02),
                            Grid(from: 0.13, to: 0.34, step: 1.0 / 15, near: 0.03)]
        /// Enough to find out when it was.
        static let glimpse = [Grid(from: -1.4, to: 0.9, step: 1.0 / 15, near: 0.03)]
    }

    private func quickLook(_ frames: FrameReader, near place: SwingFinder.Place, ball: BallLook, at spot: Point?, live: Coarse,
                           poses: [Pose], stance: Stance, duration: Double) throws -> SwingLook {
        let seen = poses.filter { $0.hands != nil }.map(\.time)
        func read(around moment: Double, _ grids: [Grid]) throws -> SwingLook {
            let wanted = grids.flatMap { grid in
                stride(from: moment + grid.from, through: moment + grid.to, by: grid.step).filter { time in
                    !seen.contains { abs($0 - time) < grid.near }
                }.map { (time: $0, step: grid.step) }
            }
            // So far the ball was only seen 15 times a second. Here every frame counts.
            let last = ball.exit.map { ($0.time - 0.045)...($0.time + 0.045) } ?? 0...0
            let detector = PoseDetector(following: stance)
            var close: [Pose] = [], pictures = BallPictures(torso: stance.size), bodies = Set<Double>()
            let times = wanted.map(\.time) + (spot == nil || ball.exit == nil ? [] : [last.lowerBound, last.upperBound])
            if let first = times.min(), let end = times.max() {
                try frames.pick(from: max(0, first - 0.02), to: min(duration, end + 0.02)) { all, free in
                    bodies = Set(wanted.compactMap { want in
                        func nearest(_ some: [Double]) -> Double? { some.min { abs($0 - want.time) < abs($1 - want.time) } }
                        return nearest(free).flatMap { abs($0 - want.time) < want.step / 3 ? $0 : nil } ?? nearest(all)
                    })
                    return bodies + all.filter(last.contains)
                } frame: { image, time in
                    if let spot, last.contains(time) { pictures.add(image, of: spot, at: time) }
                    if bodies.contains(time) { close.append(detector.detect(image, at: time)) }
                }
            }
            var ball = ball
            ball.exit = ball.exit.map(pictures.sharpened)
            let around = poses.filter { $0.time > moment - 6 && $0.time < moment + 5 }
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
        return try read(around: moment(), Grid.swing)
    }

    /// Every frame of the ball, the body 30 times a second.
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
                             ball: BallLook(exit: pictures.exit(near: moment), before: balls.before, after: balls.after))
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

private extension AsyncStream {
    init(_ all: some Sequence<Element>) {
        self.init { stream in
            all.forEach { stream.yield($0) }
            stream.finish()
        }
    }
}
