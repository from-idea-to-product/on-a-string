import Foundation

/// The hands over time, relative to the hips and measured in torso lengths, y up.
struct HandPath: Codable {
    let times: [Double]
    let points: [Point]
    let torso: Double

    init?(_ poses: [Pose]) {
        guard let torso = poses.compactMap(\.torso).median, torso > 0.02,
              let hipX = poses.compactMap({ $0.hips?.x }).median,
              let hipY = poses.compactMap({ $0.hips?.y }).median else { return nil }
        let seen = poses.filter { $0.hands != nil }
        guard seen.count >= 8 else { return nil }
        let raw = seen.map { Point(x: ($0.hands!.x - hipX) / torso, y: ($0.hands!.y - hipY) / torso) }
        self.torso = torso
        times = seen.map(\.time)
        points = raw.indices.map { i in
            let near = raw[max(0, i - 1)...min(raw.count - 1, i + 1)]
            guard near.count == 3 else { return raw[i] }
            return Point(x: near.map(\.x).median!, y: near.map(\.y).median!)
        }
    }

    func at(_ time: Double) -> Point? {
        guard let next = times.firstIndex(where: { $0 >= time }), next > 0 else { return nil }
        let gap = times[next] - times[next - 1]
        guard gap > 0, gap < 0.5 else { return nil }
        let share = (time - times[next - 1]) / gap
        let a = points[next - 1], b = points[next]
        return Point(x: a.x + (b.x - a.x) * share, y: a.y + (b.y - a.y) * share)
    }

    /// Torso lengths per second.
    func speed(at time: Double) -> Double {
        guard let before = at(time - 0.05), let after = at(time + 0.05) else { return 0 }
        return (after - before).length / 0.1
    }

    func isStill(from start: Double, to end: Double) -> Bool {
        let near = steps(from: start, to: end).compactMap(at)
        guard near.count >= 4, let x = near.map(\.x).median, let y = near.map(\.y).median else { return false }
        return near.allSatisfy { ($0 - Point(x: x, y: y)).length < 0.14 }
    }

    func covers(_ start: Double, _ end: Double) -> Bool {
        let all = steps(from: start, to: end)
        return all.compactMap(at).count * 10 >= all.count * 8
    }

    private func steps(from start: Double, to end: Double) -> [Double] {
        start <= end ? Array(stride(from: start, through: end, by: 0.02)) : []
    }

    private func highest(from start: Double, to end: Double) -> (time: Double, y: Double)? {
        steps(from: start, to: end).compactMap { t in at(t).map { (t, $0.y) } }.max { $0.1 < $1.1 }
    }

    /// Impact is the one low point with the hands high shortly before and shortly after it.
    func phases(near center: Double) -> SwingPhases? {
        let valleys = steps(from: center - 0.9, to: center + 0.9).compactMap { t -> (Double, Double, Double)? in
            guard let y = at(t)?.y, let before = highest(from: t - 0.7, to: t - 0.1),
                  let after = highest(from: t + 0.1, to: t + 0.9) else { return nil }
            return (t, min(before.y, after.y) - y, y)
        }
        guard let depth = valleys.map(\.1).max(), depth > 0.12,
              let impact = valleys.filter({ $0.1 > depth * 0.97 }).map(\.0).median,
              let low = at(impact)?.y, let peak = highest(from: impact - 0.9, to: impact - 0.1) else { return nil }
        let rise = peak.y - low
        let top = turn(from: peak.time, to: impact, peak: peak.y, rise: rise)
        let address = takeaway(before: top, rise: rise, impact: impact)
        let seen = address.clear && covers(address.time, top)
        return SwingPhases(address: address.time, addressIsClear: seen, top: top, impact: impact, finish: finish(after: impact))
    }

    /// Hands hover at the top, so the turn is read back from how the drop speeds up:
    /// under steady acceleration a 40% drop takes twice as long as a 10% drop.
    private func turn(from peak: Double, to impact: Double, peak height: Double, rise: Double) -> Double {
        func last(above share: Double) -> Double? {
            steps(from: peak, to: impact).last { (at($0)?.y ?? -9) > height - rise * share }
        }
        guard let early = last(above: 0.1), let late = last(above: 0.4) else { return peak }
        return min(max(2 * early - late, peak - 0.1), impact - 0.1)
    }

    private func takeaway(before top: Double, rise: Double, impact: Double) -> (time: Double, clear: Bool) {
        let topY = at(top)?.y ?? 0
        let candidates = steps(from: top - 3, to: top - 0.3).reversed()
        let still = candidates.first { t in
            guard let y = at(t)?.y else { return false }
            return y < topY - rise * 0.6 && isStill(from: t - 0.25, to: t)
        }
        let before = still.map { steps(from: $0 - 0.7, to: $0 - 0.2).compactMap(at) } ?? []
        guard let still, let x = before.map(\.x).median, let y = before.map(\.y).median else {
            // No pause before the swing: use the last moment the hands were near where they return.
            let home = at(impact) ?? Point(x: 0, y: 0)
            let away = steps(from: top - 1.8, to: top - 0.3).compactMap { t in at(t).map { (t, ($0 - home).length) } }
            if let last = away.last(where: { $0.1 < 0.25 }) { return (last.0, true) }
            return (away.min { $0.1 < $1.1 }?.0 ?? top - 0.9, false)
        }
        let rest = Point(x: x, y: y)
        let left = steps(from: still - 0.7, to: top).last { t in at(t).map { ($0 - rest).length < 0.08 } ?? false }
        return (left ?? still, true)
    }

    private func finish(after impact: Double) -> Double {
        let peak = highest(from: impact + 0.15, to: impact + 1.6)?.time ?? impact + 1
        return steps(from: max(impact + 0.3, peak - 0.3), to: impact + 2.5).first { isStill(from: $0, to: $0 + 0.2) } ?? peak
    }

    /// 0 for hands that barely move, 1 for a full swing in a normal rhythm.
    func shape(_ phases: SwingPhases) -> Double {
        guard let low = at(phases.impact)?.y, let top = at(phases.top)?.y,
              let follow = highest(from: phases.impact + 0.1, to: phases.impact + 1.6)?.y else { return 0 }
        let size = min(1, max(0, min(top, follow) - low) / 0.8)
        let fastest = steps(from: phases.impact - 0.3, to: phases.impact + 0.3).map(speed).max() ?? 0
        let back = phases.top - phases.address, down = phases.impact - phases.top
        let rhythm = (0.3...2.4).contains(back) && (0.1...0.8).contains(down) ? 1 : 0.5
        return (size * 0.6 + min(1, fastest / 6) * 0.4) * rhythm
    }

    /// Hand positions through the hitting area, for comparing one swing with another.
    func outline(around impact: Double) -> [Point?] {
        stride(from: -0.7, through: 0.5, by: 0.05).map { at(impact + $0) }
    }
}
