import Foundation

struct Shot: Codable {
    let time: Double
    /// The clip must last at least until here: the golfer dragged it there, or still watches the ball.
    var end: Double?
    /// After a poor shot nothing is left to see from here on.
    var latest: Double?
    var kind: String?
}

struct Tally: Codable, Equatable {
    var shots = 0, kept = 0, asked = 0, missed = 0
    var wronglyKept = 0, wronglyAsked = 0
    /// Impact more than 0.1 s off.
    var offBeat = 0
    var knownEnds = 0, goodEnds = 0

    static func + (a: Tally, b: Tally) -> Tally {
        Tally(shots: a.shots + b.shots, kept: a.kept + b.kept, asked: a.asked + b.asked, missed: a.missed + b.missed,
              wronglyKept: a.wronglyKept + b.wronglyKept, wronglyAsked: a.wronglyAsked + b.wronglyAsked,
              offBeat: a.offBeat + b.offBeat, knownEnds: a.knownEnds + b.knownEnds, goodEnds: a.goodEnds + b.goodEnds)
    }

    /// One number for what needs no help from the golfer: 100 when every shot is kept and nothing else is.
    var score: Double { shots + kept + wronglyKept == 0 ? 0 : 200 * Double(kept) / Double(shots + kept + wronglyKept) }

    var summary: String {
        String(format: "score %.1f  kept %d of %d, asked %d, missed %d  |  not shots: kept %d, asked %d  |  ends right %d of %d, impact off %d",
               score, kept, shots, asked, missed, wronglyKept, wronglyAsked, goodEnds, knownEnds, offBeat)
    }

    /// Everything that moved since the baseline, and whether that is good.
    func changes(since old: Tally) -> [(text: String, worse: Bool)] {
        func change(_ name: String, _ before: Int, _ now: Int, more isBetter: Bool) -> (String, Bool)? {
            before == now ? nil : ("\(name) \(before) -> \(now)", (now > before) != isBetter)
        }
        return [
            change("kept", old.kept, kept, more: true), change("missed", old.missed, missed, more: false),
            change("wrongly kept", old.wronglyKept, wronglyKept, more: false),
            change("wrongly asked", old.wronglyAsked, wronglyAsked, more: false),
            change("ends right", old.goodEnds, goodEnds, more: true), change("impact off", old.offBeat, offBeat, more: false)
        ].compactMap { $0 }
    }
}

struct Result {
    let practice: String
    let traits: [String]
    let tally: Tally
    /// By kind of shot.
    let kinds: [String: Tally]
    let problems: [String]

    init(_ practice: RecordedPractice, _ swings: [Swing]) throws {
        self.practice = practice.name
        traits = try practice.traits()
        var free = swings.filter { $0.state != .ignored }
        var kinds: [String: Tally] = [:], problems: [String] = []
        func problem(_ what: String, _ time: Double, _ clues: [String] = []) {
            problems.append("\(practice.name) \(what) \(String(format: "%.1f", time)) \(clues.joined(separator: ", "))")
        }
        for shot in try practice.truth() {
            var tally = Tally(shots: 1, knownEnds: shot.end == nil && shot.latest == nil ? 0 : 1)
            defer { kinds[shot.kind ?? "shot", default: Tally()] = kinds[shot.kind ?? "shot", default: Tally()] + tally }
            let near = free.indices.filter { abs(free[$0].moment - shot.time) < 0.5 }
            guard let index = near.first(where: { free[$0].state == .kept }) ?? near.first else {
                tally.missed = 1
                problem("missed", shot.time, [shot.kind].compactMap { $0 })
                continue
            }
            let swing = free.remove(at: index)
            if swing.state == .kept { tally.kept = 1 } else { tally.asked = 1; problem("asked about", shot.time, swing.clues) }
            if abs(swing.moment - shot.time) > 0.1 { tally.offBeat = 1; problem("wrong impact for", shot.time, [String(format: "%+.2f s", swing.moment - shot.time)]) }
            guard tally.knownEnds == 1 else { continue }
            if let end = shot.end, swing.end < end - 0.1 {
                problem("ends early", shot.time)
            } else if let latest = shot.latest, swing.end > latest {
                problem("ends late", shot.time)
            } else {
                tally.goodEnds = 1
            }
        }
        var others = Tally()
        for swing in free {
            if swing.state == .kept { others.wronglyKept += 1; problem("wrongly kept", swing.moment, swing.clues) } else { others.wronglyAsked += 1 }
        }
        self.kinds = kinds
        self.problems = problems
        tally = kinds.values.reduce(others, +)
    }
}
