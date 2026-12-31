import Foundation

enum Metric: String, Codable, CaseIterable {
    case backswing = "上杆用时"
    case downswing = "下杆用时"
    case tempo = "上下杆节奏比"
    case headShift = "头部移动"
    case hipShift = "上杆髋部横移"
    case leadElbow = "顶点前导臂角度"
    case spine = "准备时脊柱前倾"
    case spineChange = "触球时脊柱变化"

    var title: String { tr(saved: rawValue) }

    /// Differences smaller than this are within what one phone camera can resolve.
    var noise: Double {
        switch self {
        case .backswing: return 0.15
        case .downswing: return 0.06
        case .tempo: return 0.8
        case .headShift, .hipShift: return 6
        case .leadElbow: return 12
        case .spine, .spineChange: return 5
        }
    }

    /// A grown-up's hips to shoulders in centimetres, close enough to turn a share of it into a length.
    private static let torso = 50.0

    func text(_ value: Double) -> String {
        switch self {
        case .backswing, .downswing: return tr("\(String(format: "%.2f", value)) 秒")
        case .tempo: return String(format: "%.1f : 1", value)
        case .headShift, .hipShift: return tr("约 \(String(format: "%.0f", value * Self.torso / 100)) 厘米")
        case .leadElbow, .spine: return String(format: "%.0f°", value)
        case .spineChange:
            let angle = String(format: "%.0f°", abs(value))
            return value.rounded() == 0 ? tr("没变") : value > 0 ? tr("下压 \(angle)") : tr("抬起 \(angle)")
        }
    }

    func comparison(_ value: Double, with usual: Double) -> String {
        let more = value > usual
        switch self {
        case .backswing: return more ? tr("上杆更慢") : tr("上杆更快")
        case .downswing: return more ? tr("下杆更慢") : tr("下杆更快")
        case .tempo: return more ? tr("上杆占比更长") : tr("上杆占比更短")
        case .headShift: return more ? tr("头部移动更多") : tr("头部移动更少")
        case .hipShift: return more ? tr("髋部移动更多") : tr("髋部移动更少")
        case .leadElbow: return more ? tr("手臂更直") : tr("手臂更弯")
        case .spine: return more ? tr("前倾更多") : tr("前倾更少")
        case .spineChange: return more ? tr("触球时更往下压") : tr("触球时起身更多")
        }
    }
}

struct KeyPose: Codable, Identifiable {
    let name: String
    let time: Double
    let points: [Point?]
    var id: String { name }
}

/// Measurements of one swing from a single camera. They describe the picture and do not grade it.
struct SwingMotion: Codable {
    let phases: SwingPhases
    private(set) var values: [Metric: Double]
    let keyPoses: [KeyPose]

    init(_ look: SwingLook, phases: SwingPhases, impact: Double, setup: PracticeSetup) {
        // Impact heard is sharper than impact seen.
        let phases = SwingPhases(address: phases.address, addressIsClear: phases.addressIsClear,
                                 top: phases.top, impact: impact, finish: phases.finish)
        self.phases = phases
        let moments = [("准备", phases.address - 0.05), ("顶点", phases.top), ("触球", impact), ("收杆", phases.finish)]
        let keys = moments.map { KeyPose(name: $0.0, time: $0.1, points: Self.steady(look.poses, at: $0.1)) }
        keyPoses = keys

        let address = Pose(time: 0, points: keys[0].points), top = Pose(time: 0, points: keys[1].points)
        let hit = Pose(time: 0, points: keys[2].points)
        let back = phases.top - phases.address, down = impact - phases.top
        var values: [Metric: Double] = [:]
        if down > 0.08 { values[.downswing] = down }
        if down > 0.08, back > 0.2, phases.addressIsClear {
            values[.backswing] = back
            values[.tempo] = back / down
        }
        if let torso = address.torso ?? look.path?.torso {
            if let from = address.head, let to = hit.head { values[.headShift] = (to - from).length / torso * 100 }
            if setup.side == .faceOn, let from = address.hips, let to = top.hips {
                values[.hipShift] = abs(to.x - from.x) / torso * 100
            }
        }
        switch setup.side {
        case .faceOn:
            values[.leadElbow] = Self.leadElbow(top, leftHanded: setup.leftHanded)
        case .downTheLine:
            values[.spine] = Self.lean(address)
            if let from = Self.lean(address), let to = Self.lean(hit) { values[.spineChange] = to - from }
        }
        self.values = values
    }

    /// For a video in slow motion, where the body still tells something but the clock does not.
    mutating func forgetTimes() {
        for metric in [Metric.backswing, .downswing, .tempo] { values[metric] = nil }
    }

    func closestPose(to time: Double) -> Double {
        keyPoses.map(\.time).min { abs($0 - time) < abs($1 - time) } ?? time
    }

    /// Joints are only kept for the key moments, so there is nothing to draw in between.
    func pose(at time: Double, within frame: Double) -> [Point?]? {
        keyPoses.first { abs($0.time - time) < frame }?.points
    }

    private static func steady(_ poses: [Pose], at time: Double) -> [Point?] {
        let near = poses.filter { abs($0.time - time) <= 0.07 }
        return Joint.allCases.map { joint in
            let points = near.compactMap { $0[joint] }
            guard let x = points.map(\.x).median, let y = points.map(\.y).median else { return nil }
            return Point(x: x, y: y)
        }
    }

    private static func leadElbow(_ pose: Pose, leftHanded: Bool) -> Double? {
        let joints: [Joint] = leftHanded ? [.rightShoulder, .rightElbow, .rightWrist]
                                         : [.leftShoulder, .leftElbow, .leftWrist]
        guard let shoulder = pose[joints[0]], let elbow = pose[joints[1]], let wrist = pose[joints[2]] else { return nil }
        let a = shoulder - elbow, b = wrist - elbow
        guard a.length > 0, b.length > 0 else { return nil }
        let angle = acos(max(-1, min(1, (a.x * b.x + a.y * b.y) / (a.length * b.length)))) * 180 / .pi
        // The body often hides this arm at the top. A lead arm folded this far is a misread, not a swing.
        return angle > 70 ? angle : nil
    }

    private static func lean(_ pose: Pose) -> Double? {
        guard let hips = pose.hips, let shoulders = pose.shoulders else { return nil }
        let spine = shoulders - hips
        return atan2(abs(spine.x), spine.y) * 180 / .pi
    }
}

struct MotionNote: Identifiable {
    let metric: Metric
    let value: Double
    let usual: Double
    var id: Metric { metric }
    /// Above 1 the difference is larger than one phone camera's error.
    var weight: Double { abs(value - usual) / metric.noise }
    var stands: Bool { weight > 1 }
}

/// Compares the golfer only with their own swings with the same club, from the same session and camera position.
enum MotionReview {
    static let enough = 3

    static func usual(_ swings: [Swing], _ metric: Metric) -> Double? {
        let values = swings.compactMap { $0.motion?.values[metric] }
        return values.count >= enough ? values.median : nil
    }

    static func notes(for swing: Swing, among swings: [Swing]) -> [MotionNote] {
        let others = swings.filter { $0.id != swing.id && $0.state == .kept && $0.club == swing.club }
        let good = others.filter { $0.kind == .good }
        return Metric.allCases.compactMap { metric in
            guard let value = swing.motion?.values[metric],
                  let usual = usual(good, metric) ?? usual(others, metric) else { return nil }
            return MotionNote(metric: metric, value: value, usual: usual)
        }
    }

    /// What sets two shots apart, the clearest first.
    static func differences(from first: Swing, to second: Swing) -> [MotionNote] {
        Metric.allCases.compactMap { metric in
            guard let usual = first.motion?.values[metric], let value = second.motion?.values[metric] else { return nil }
            return MotionNote(metric: metric, value: value, usual: usual)
        }.sorted { $0.weight > $1.weight }
    }

    /// How misses differ from good shots over several practices, the clearest first. Every shot is held against its own
    /// practice, so that another day or another place of the phone does not pass for a difference between the two.
    static func contrast(over practices: [[Swing]]) -> [MotionNote] {
        Metric.allCases.compactMap { metric in
            var all: [Double] = [], good: [Double] = [], miss: [Double] = []
            for swings in practices {
                let values = swings.compactMap { $0.motion?.values[metric] }
                guard let middle = values.median else { continue }
                all += values
                for swing in swings {
                    guard let value = swing.motion?.values[metric] else { continue }
                    if swing.kind == .good { good.append(value - middle) }
                    if swing.kind == .miss { miss.append(value - middle) }
                }
            }
            guard min(good.count, miss.count) >= enough, let middle = all.median, let usual = good.median, let other = miss.median
            else { return nil }
            // A few odd shots can move a median. Most misses have to lie on the same side of the good shots.
            let beyond = miss.map { value in good.filter { other > usual ? value > $0 : value < $0 }.count }.reduce(0, +)
            guard Double(beyond) >= 0.65 * Double(good.count * miss.count) else { return nil }
            return MotionNote(metric: metric, value: middle + other, usual: middle + usual)
        }.filter(\.stands).sorted { $0.weight > $1.weight }
    }

    /// How some shots differ from the rest, the clearest first. `value` is theirs, `usual` that of the rest.
    static func contrast(_ some: [Swing], with rest: [Swing]) -> [MotionNote] {
        Metric.allCases.compactMap { metric in
            guard let value = usual(some, metric), let usual = usual(rest, metric) else { return nil }
            return MotionNote(metric: metric, value: value, usual: usual)
        }.sorted { $0.weight > $1.weight }
    }
}
