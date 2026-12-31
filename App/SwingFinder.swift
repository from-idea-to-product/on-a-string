import Foundation

/// Everything read from the video around one possible swing.
struct SwingLook: Codable {
    let path: HandPath?
    let phases: SwingPhases?
    let poses: [Pose]
    let ballExit: BallExit?
    /// What looks like a ball before and after the swing. Some of it may be a tee or a spare ball.
    let ballsBefore: [Point]
    let ballsAfter: [Point]

    func balls(_ seen: [Point], except furniture: [Point]) -> [Point] {
        seen.filter { ball in !furniture.contains { ($0 - ball).length <= 2.5 } }
    }

    /// The same ball lies there before and after, so nobody hit it.
    func ballStays(except furniture: [Point]) -> Bool {
        balls(ballsBefore, except: furniture).contains { ball in ballsAfter.contains { ($0 - ball).length <= 1.5 } }
    }
}

/// Weighs sound, movement and the ball. The weights are starting values, to be tuned on real range video.
struct SwingFinder {
    /// What this golfer's surest swings have in common in this session.
    struct Habits {
        let lag: Double
        let spread: Double
        let loudness: Double
        let tone: [Double]
        let outline: [Point?]
    }

    struct Verdict {
        let score: Double
        let impact: Double
        let hit: SoundHit?
        let ballLeft: Bool?
        let clues: [String]

        var state: SwingState { score >= 0.7 ? .kept : score >= 0.25 ? .pending : .ignored }
    }

    private static let convincing = 4.0

    let hits: [SoundHit]
    let poses: [Pose]
    let duration: Double
    private let departures: [BallTrack.Departure]

    init(hits: [SoundHit], poses: [Pose], ball: BallTrack?, duration: Double) {
        self.hits = hits
        self.poses = poses
        self.duration = duration
        departures = ball?.departures(heard: hits.map(\.time)) ?? []
    }

    /// The spot a ball left most often just as a hit was heard. Without two such hits, the first spot.
    static func likeliest(_ balls: [BallTrack], hits: [SoundHit]) -> BallTrack? {
        let counts = balls.map { ball in
            ball.departures(heard: hits.map(\.time)).filter { gone in hits.contains { abs($0.time - gone.time) < 0.12 } }.count
        }
        guard let most = counts.max(), counts[0] < 2, most >= 2 else { return balls.first }
        return balls[counts.firstIndex(of: most)!]
    }

    // MARK: Where to look

    /// Any signal alone is enough to be looked at. Only the video check afterwards can rule it out.
    private func moments(in range: ClosedRange<Double>, sensitive: Bool = false) -> [Double] {
        let moves = movements(in: range, above: sensitive ? 2 : 3)
        let heard = hits.filter {
            range.contains($0.time) && $0.prominence >= (sensitive ? 7 : 12) && couldBeGolfer($0.time, sensitive)
        }.map(\.time)
        let left = departures.map(\.time).filter(range.contains)
        let others = (heard + moves).filter { time in !left.contains { abs($0 - time) < 0.7 } }
        return others.sorted().reduce(into: left) { found, time in
            if let last = found.last, abs(time - last) < 0.7 { return }
            found.append(time)
        }.sorted()
    }

    struct Place {
        let time: Double
        /// How much of a swing the live track already shows here. Nil when it cannot tell.
        let shape: Double?
        /// The ball left at exactly this time, so other people moving nearby must not shift it.
        var ballLeft = false
    }

    /// Moments around one swing become one place. Hands seen to be still need no closer look.
    func places(in range: ClosedRange<Double>, sensitive: Bool = false) -> [Place] {
        let all: [Place] = moments(in: range, sensitive: sensitive).compactMap { moment in
            let ballLeft = departures.contains { $0.time == moment }
            let near = Array(poses(from: moment - 3.5, to: moment + 3))
            let hands = near.filter { $0.hands != nil && abs($0.time - moment) < 0.7 }
            guard hands.count >= 10, let path = HandPath(near), path.covers(moment - 0.7, moment + 0.7) else {
                return Place(time: moment, shape: nil, ballLeft: ballLeft)
            }
            if path.isStill(from: moment - 0.7, to: moment + 0.7) {
                // A club set down in front of the ball hides it too, but makes no sound.
                let heard = hits.contains { abs($0.time - moment) < 0.12 }
                return ballLeft && heard ? Place(time: moment, shape: nil, ballLeft: true) : nil
            }
            if ballLeft { return Place(time: moment, shape: nil, ballLeft: true) }
            // Ten pictures a second are too few to rule out a small chip.
            return path.phases(near: moment).map { Place(time: $0.impact, shape: path.shape($0)) } ?? Place(time: moment, shape: nil)
        }
        // Nobody hits two shots this close together, so sounds next to a seen swing belong to it or to others.
        let sure = all.filter { ($0.shape ?? 0) > 0.35 }
        return all.filter { place in place.shape != nil || place.ballLeft || !sure.contains { abs($0.time - place.time) < 2.5 } }
            .sorted { $0.time < $1.time }
            .reduce(into: []) { places, place in
                guard let last = places.last, place.time - last.time < 0.5 else { return places.append(place) }
                if !last.ballLeft, place.ballLeft || (place.shape ?? 0) > (last.shape ?? 0) { places[places.count - 1] = place }
            }
    }

    private func poses(from start: Double, to end: Double) -> ArraySlice<Pose> {
        var low = 0, high = poses.count
        while low < high {
            let middle = (low + high) / 2
            if poses[middle].time < start { low = middle + 1 } else { high = middle }
        }
        let last = poses[low...].firstIndex { $0.time > end } ?? poses.count
        return poses[low..<last]
    }

    private func speeds(from start: Double, to end: Double) -> [(time: Double, speed: Double)] {
        let near = Array(poses(from: start, to: end))
        return zip(near, near.dropFirst()).compactMap { a, b in
            guard let from = a.hands, let to = b.hands, let fromHips = a.hips, let toHips = b.hips,
                  let torso = b.torso, torso > 0.02, b.time > a.time, b.time - a.time < 0.35 else { return nil }
            return ((a.time + b.time) / 2, ((to - toHips) - (from - fromHips)).length / torso / (b.time - a.time))
        }
    }

    private func movements(in range: ClosedRange<Double>, above minimum: Double) -> [Double] {
        let all = speeds(from: range.lowerBound, to: range.upperBound)
        return all.indices.compactMap { i in
            guard all[i].speed >= minimum else { return nil }
            let near = all[max(0, i - 12)...min(all.count - 1, i + 12)].filter { abs($0.time - all[i].time) < 1 }
            return near.contains { $0.speed > all[i].speed } ? nil : all[i].time
        }
    }

    private func couldBeGolfer(_ time: Double, _ sensitive: Bool) -> Bool {
        guard poses(from: time - 1.5, to: time + 1.5).contains(where: { $0.hips != nil }) else { return false }
        let near = speeds(from: time - 0.6, to: time + 0.6)
        guard near.count >= 4 else { return true }
        return near.contains { $0.speed >= (sensitive ? 1 : 1.5) }
    }

    // MARK: Is it a swing

    func judge(_ look: SwingLook, near moment: Double, habits: Habits? = nil, usualBall: Double? = nil,
               furniture: [Point]? = nil, exitsShow: Bool = false, swingsShow: Bool = false) -> Verdict {
        let shape = look.phases.flatMap { phases in look.path.map { $0.shape(phases) } }
        let swung = look.phases.map { $0.impact + (habits?.lag ?? 0) } ?? moment
        let exit = Self.exit(in: look, shape: shape, swung: swung)
        let gone = departures.filter { abs($0.time - swung) < 0.35 }.min { abs($0.time - swung) < abs($1.time - swung) }
        let expected = exit?.time ?? gone?.time ?? swung
        let spread = exit == nil && gone == nil ? habits?.spread ?? 0.12 : 0.06
        func match(_ hit: SoundHit) -> Double {
            let late = (hit.time - expected) / spread
            var fit = exp(-late * late / 2) * min(1, hit.prominence / 20)
            if let habits {
                let quiet = max(0, habits.loudness - hit.prominence - 8) / 20
                let off = zip(hit.bands, habits.tone).map { abs($0 - $1) }.reduce(0, +) / Double(SoundBands.count)
                fit *= max(0.5, 1 - quiet - max(0, off - 5) / 20)
            }
            return fit
        }
        let best = hits.filter { abs($0.time - expected) < 0.35 }.max { match($0) < match($1) }
        let sound = best.map(match) ?? 0
        let heard = sound > 0.25 ? best : nil
        let impact = heard?.time ?? expected
        let left = exit != nil ? true : look.ballStays(except: furniture ?? []) ? false : nil

        let still = shape == nil && look.path?.covers(moment - 0.7, moment + 0.7) == true

        var score = -3.2 + 4 * (shape ?? 0) + (heard == nil ? -1 : 2.6 * sound)
        if still { score -= 2 }
        // Habits come from swings that could be read, so this golfer's hands are normally in view.
        if !still, shape == nil, habits != nil, left != true { score -= 1.5 }
        if heard != nil, let habits, let path = look.path, let phases = look.phases {
            score += 0.8 * likeness(path.outline(around: phases.impact), habits.outline)
        }
        if left == true {
            score += 3.2
            // Heard, or vanishing just like the other balls of the day: that settles it, unless a golfer whose
            // swings are easy to see did not swing. Then the ball may only have been moved or covered.
            if swingsShow, (shape ?? 0) <= 0.35 {
                score = min(score, 0.5)
            } else if heard != nil || usualBall.map({ (exit?.clarity ?? 0) >= $0 * 0.8 }) == true {
                score = max(score, 2)
            }
        }
        // Someone else's shot can land exactly on a practice swing. With the ball still there, let the golfer decide.
        let wasThere = !look.balls(look.ballsBefore, except: furniture ?? []).isEmpty
        if left == false && furniture != nil || left == nil && exitsShow && !wasThere { score = min(score - 2.5, 0.5) }
        let clues = [
            shape.map { $0 > 0.7 ? "完整挥杆" : $0 > 0.35 ? "动作较小" : "动作不明显" } ?? (still ? "没有挥杆动作" : "看不清动作"),
            heard == nil ? "没有对应的击球声" : "有击球声",
            left.map { $0 ? "球已离开" : "球还在原位" }
        ].compactMap { $0 }
        return Verdict(score: 1 / (1 + exp(-score)), impact: impact, hit: heard, ballLeft: left, clues: clues)
    }

    /// The ball that left, if that fits the swing.
    private static func exit(in look: SwingLook, shape: Double?, swung: Double) -> BallExit? {
        guard let exit = look.ballExit else { return nil }
        let late = abs(exit.time - swung)
        guard let shape, let impact = look.phases?.impact else { return late < 0.5 && exit.clarity >= convincing ? exit : nil }
        // A small or half hidden ball will do when it goes at the very moment the hands come through.
        let together = shape > 0.35 && abs(exit.time - impact) < 0.08
        return late < 0.35 && exit.clarity >= (together ? convincing * 0.4 : convincing) ? exit : nil
    }

    private func likeness(_ a: [Point?], _ b: [Point?]) -> Double {
        let gaps = zip(a, b).compactMap { p, q in p.flatMap { p in q.map { (p - $0).length } } }
        guard gaps.count >= 12 else { return 0 }
        return max(0, 1 - gaps.reduce(0, +) / Double(gaps.count) / 0.6)
    }

    static func habits(of sure: [(look: SwingLook, verdict: Verdict)]) -> Habits? {
        let known = sure.filter { $0.verdict.score >= 0.85 && $0.verdict.hit != nil && $0.look.phases != nil }
        guard known.count >= 4 else { return nil }
        let lags = known.map { $0.verdict.hit!.time - $0.look.phases!.impact }
        let lag = lags.median!
        let outlines = known.map { $0.look.path!.outline(around: $0.look.phases!.impact) }
        return Habits(
            lag: lag,
            spread: min(0.12, max(0.05, lags.map { abs($0 - lag) }.median! * 3)),
            loudness: known.map { $0.verdict.hit!.prominence }.median!,
            tone: (0..<SoundBands.count).map { band in known.map { $0.verdict.hit!.bands[band] }.median! },
            outline: outlines[0].indices.map { i in
                let points = outlines.compactMap { $0[i] }
                guard let x = points.map(\.x).median, let y = points.map(\.y).median else { return nil }
                return Point(x: x, y: y)
            })
    }

    /// What still looks like a ball right after one was hit: a tee, a spare ball, a mark on the mat.
    /// Nil while too little is known about this practice.
    static func furniture(in found: [(look: SwingLook, verdict: Verdict)]) -> [Point]? {
        let kept = found.filter { $0.verdict.state == .kept }, left = kept.filter { $0.verdict.ballLeft == true }
        if !left.isEmpty { return left.flatMap(\.look.ballsAfter) }
        guard kept.count >= 3 else { return nil }
        // No ball was seen leaving. Then it is what remains after most of the shots.
        return kept.flatMap(\.look.ballsAfter).filter { spot in
            kept.filter { $0.look.ballsAfter.contains { ($0 - spot).length <= 2.5 } }.count * 2 > kept.count
        }
    }

    /// Whether the ball is so easy to see here that a hit without it leaving must be someone else's.
    static func exitsShow(in verdicts: [Verdict]) -> Bool {
        let sure = verdicts.filter { $0.state == .kept && $0.ballLeft != false }
        let seen = sure.filter { $0.ballLeft == true }.count
        return seen >= 4 && seen * 5 >= sure.count * 3
    }

    /// Whether full swings can be made out in this practice at all, whatever was heard.
    static func swingsShow(in looks: [SwingLook]) -> Bool {
        looks.filter { look in look.phases.flatMap { phases in look.path.map { $0.shape(phases) > 0.7 } } == true }.count >= 4
    }

    /// How clearly a ball usually vanishes in this practice, known from the second one on.
    static func usualBall(of looks: [SwingLook]) -> Double? {
        let clear = looks.compactMap(\.ballExit?.clarity).filter { $0 >= convincing }
        return clear.count >= 2 ? clear.median : nil
    }

    // MARK: Where it starts and ends

    /// Generous on purpose: a second of stillness on each side beats a clipped takeaway.
    func bounds(_ look: SwingLook, impact: Double) -> (start: Double, end: Double) {
        guard let phases = look.phases else { return (max(0, impact - 5), min(duration, impact + 4)) }
        let start = min(phases.address - 1, impact - 1.8)
        let end = max(min(phases.finish + 1, impact + 5), impact + 1.8, watched(after: impact))
        return (max(0, start, impact - 6), min(duration, end))
    }

    /// After a good shot the golfer keeps facing the ball in the air. After a poor one they soon turn away.
    private func watched(after impact: Double) -> Double {
        let turns = poses(from: impact + 0.5, to: impact + 7).compactMap { pose in pose.turn.map { (time: pose.time, turn: $0) } }
        let finish = turns.filter { $0.time < impact + 1.2 }.map(\.turn)
        guard let wide = finish.map(abs).median, let side = finish.median else { return impact }
        // Seen squarely, left and right hip are easily mixed up. Then only their distance counts.
        let squarely = wide > 0.28, facing = squarely ? wide : side
        var last = impact
        for i in turns.indices {
            let near = turns[max(0, i - 2)...min(turns.count - 1, i + 2)].map { squarely ? abs($0.turn) : $0.turn }
            // Someone may walk by meanwhile. Back in the same pose, the golfer never stopped watching.
            guard turns[i].time - last < 3.5, abs(near.median! - facing) < 0.18 else { break }
            last = turns[i].time
        }
        return last == impact ? impact : last + 0.8
    }

    /// Stretches much longer than this golfer's usual rhythm, where a shot may have been missed.
    static func gaps(between impacts: [Double], duration: Double) -> [ClosedRange<Double>] {
        let edges = [0] + impacts.sorted() + [duration]
        let spans = zip(edges, edges.dropFirst()).map { $0...max($0, $1) }
        guard impacts.count >= 3,
              let usual = spans.dropFirst().dropLast().map({ $0.upperBound - $0.lowerBound }).median else {
            return spans.filter { $0.upperBound - $0.lowerBound > 45 }
        }
        return spans.filter { $0.upperBound - $0.lowerBound > max(12, usual * 1.8) }
    }
}
