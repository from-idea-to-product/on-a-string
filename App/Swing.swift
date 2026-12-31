import CoreMedia
import Foundation

enum SwingState: String, Codable {
    case kept, pending, ignored
}

enum CameraSide: String, Codable, CaseIterable {
    case faceOn = "正面"
    case downTheLine = "侧后方"

    var title: String { tr(saved: rawValue) }
}

enum Club: String, Codable, CaseIterable {
    case driver = "一号木"
    case wood3 = "3 号木"
    case wood5 = "5 号木"
    case hybrid = "铁木杆"
    case iron4 = "4 号铁"
    case iron5 = "5 号铁"
    case iron6 = "6 号铁"
    case iron7 = "7 号铁"
    case iron8 = "8 号铁"
    case iron9 = "9 号铁"
    case wedge = "挖起杆 P"
    case sand = "沙杆 S"

    var title: String { tr(saved: rawValue) }
}

/// The club in hand from this second of the recording on.
struct ClubChange: Codable {
    let club: Club
    let seconds: Double
}

/// What the golfer felt was off, whether the shot was good or not. The camera sees neither distance nor direction.
enum Flaw: String, Codable, CaseIterable {
    case motion = "动作不顺"
    case distance = "没打远"
    case direction = "方向偏"

    var title: String { tr(saved: rawValue) }
}

/// What the golfer tells the app before recording.
struct PracticeSetup: Codable {
    var side = CameraSide.faceOn
    var leftHanded = false
    /// Fractions of the frame, measured from the top left.
    var ball: Point?
}

struct SwingPhases: Codable {
    let address: Double
    /// False when the hands never settled, so the start is a guess good enough only for cutting.
    let addressIsClear: Bool
    let top: Double
    let impact: Double
    let finish: Double
}

struct Swing: Identifiable, Codable {
    let id: UUID
    let impact: Double?
    let autoStart: Double
    let autoEnd: Double
    var start: Double
    var end: Double
    var state: SwingState
    let clues: [String]
    /// The verdict spoken or tapped on the range. It never changes, `kind` can.
    var called: ShotKind?
    var kind: ShotKind?
    /// Nil when the golfer never said.
    var club: Club?
    /// In the order of `Flaw`. Missing in practices from before there were any.
    private(set) var flaws: [Flaw]?
    /// A favourite, whatever became of the ball. Missing in practices from before there were any.
    var liked: Bool?
    private(set) var motion: SwingMotion?

    init(impact: Double?, start: Double, end: Double, state: SwingState, clues: [String],
         called: ShotKind? = nil, motion: SwingMotion? = nil) {
        id = UUID()
        self.impact = impact
        autoStart = start
        autoEnd = end
        self.start = start
        self.end = end
        self.state = state
        self.clues = clues
        self.called = called
        kind = called
        self.motion = motion
    }

    var moment: Double { impact ?? end }

    var isLiked: Bool { liked == true }
    var hasFlaws: Bool { flaws?.isEmpty == false }
    /// The golfer said how it went, with a verdict or only a flaw.
    var isJudged: Bool { kind != nil || hasFlaws }
    /// The golfer said anything about it at all.
    var isAnswered: Bool { isJudged || isLiked }

    func has(_ flaw: Flaw) -> Bool { flaws?.contains(flaw) == true }

    mutating func toggle(_ flaw: Flaw) {
        flaws = Flaw.allCases.filter { has($0) != ($0 == flaw) }
    }

    /// The reference is cut from a video that somebody slowed down.
    mutating func forgetTimes() { motion?.forgetTimes() }

    func covers(_ time: Double) -> Bool { start <= time && time <= end }

    var range: CMTimeRange {
        CMTimeRange(start: CMTime(seconds: start, preferredTimescale: 600),
                    end: CMTime(seconds: max(start, end), preferredTimescale: 600))
    }

    /// Seconds around impact for which there is video of both shots. The other one may be from another video.
    func window(with other: Swing, duration: Double, otherDuration: Double? = nil) -> ClosedRange<Double>? {
        guard let first = impact, let second = other.impact else { return nil }
        let from = max(min(start - first, other.start - second), -first, -second)
        let to = min(max(end - first, other.end - second), duration - first, (otherDuration ?? duration) - second)
        return from < to ? from...to : nil
    }

    /// For a shot the golfer called or marked but the finder missed.
    static func around(_ mark: Mark, duration: Double) -> Swing {
        let range = mark.range(duration: duration)
        return Swing(impact: nil, start: range.start.seconds, end: range.end.seconds, state: .kept,
                     clues: ["按标记时间截取"], called: mark.kind)
    }
}
