import Foundation

/// Something to practise against one habit. It fits every golfer: what to do comes from the measurement, not from the person.
enum Drill: String, CaseIterable, Identifiable {
    case pause, feet, wall, head, hip, arm, setup

    /// Useful to anyone, for as long as there is nothing better to go by.
    static let basics: [Drill] = [.feet, .pause, .wall]

    var id: Self { self }
    var picture: String { "Drill" + rawValue.capitalized }

    /// The drill against what the misses do. Nil when that is nothing to work on, such as a head that moves less.
    init?(against note: MotionNote) {
        switch (note.metric, note.value > note.usual) {
        case (.backswing, false), (.tempo, false): self = .pause
        case (.backswing, true), (.tempo, true), (.downswing, _): self = .feet
        case (.headShift, true), (.spineChange, true): self = .head
        case (.spineChange, false): self = .wall
        case (.hipShift, true): self = .hip
        case (.leadElbow, false): self = .arm
        case (.spine, _): self = .setup
        case (.headShift, false), (.hipShift, false), (.leadElbow, true): return nil
        }
    }

    var title: String {
        switch self {
        case .pause: return tr("上杆别赶")
        case .feet: return tr("稳住节奏")
        case .wall: return tr("触球别起身")
        case .head: return tr("头稳住")
        case .hip: return tr("转髋，别横移")
        case .arm: return tr("前手臂伸展")
        case .setup: return tr("站姿每次一样")
        }
    }

    var short: String {
        switch self {
        case .pause: return tr("到顶停一下")
        case .feet: return tr("双脚并拢")
        case .wall: return tr("臀部贴墙")
        case .head: return tr("额头靠墙")
        case .hip: return tr("脚外侧立根杆")
        case .arm: return tr("慢慢上杆")
        case .setup: return tr("球杆贴背")
        }
    }

    var steps: String {
        switch self {
        case .pause: return tr("上到顶点停一下，再下杆。")
        case .feet: return tr("双脚并拢，只打半挥杆。")
        case .wall: return tr("臀部贴着墙，空手慢慢挥，全程别离开。")
        case .head: return tr("额头轻轻靠墙，空手慢慢转身。")
        case .hip: return tr("后脚外侧立一根杆，慢慢上杆，别碰到它。")
        case .arm: return tr("慢慢上到顶点，前手臂保持舒展，不用绷直。")
        case .setup: return tr("球杆贴着背，从髋部弯下去，背保持平。")
        }
    }

    var amount: String { self == .pause || self == .feet ? tr("10 球") : tr("10 次 · 不用球") }

    /// What to look for in someone else's swing.
    var look: String {
        switch self {
        case .pause: return tr("上杆急不急，到顶有没有停顿。")
        case .feet: return tr("从头到尾，快慢顺不顺。")
        case .wall: return tr("触球时，上身有没有抬起来。")
        case .head: return tr("头有没有离开原来的位置。")
        case .hip: return tr("上杆时，髋是在转还是往外移。")
        case .arm: return tr("到顶时，前手臂弯了多少。")
        case .setup: return tr("准备时，背平不平。")
        }
    }

    /// A public lesson on YouTube.
    var lesson: String {
        switch self {
        case .pause: return "sMew52ymE2g"
        case .feet: return "XSUXILtiOYA"
        case .wall: return "U6noJPKRb88"
        case .head: return "78ZUqnSBrJs"
        case .hip: return "plrXvRiO7gQ"
        case .arm: return "DcoQYbY77s4"
        case .setup: return "1iSFTrz8AHs"
        }
    }
}

/// A public swing on YouTube, upright like the golfer's own.
struct ProSwing: Identifiable {
    let id: String
    let name: String
    let side: CameraSide
    var leftHanded = false
    var wood = false

    /// Those filmed the way the golfer films, with their kind of club first. Empty when none is known.
    static func like(_ setup: PracticeSetup, with club: Club?) -> [ProSwing] {
        let fitting = all.filter { $0.side == setup.side && $0.leftHanded == setup.leftHanded }
        return fitting.filter { $0.wood == club?.isWood } + fitting.filter { $0.wood != club?.isWood }
    }

    private static var all: [ProSwing] {
        [ProSwing(id: "sSDAgqRUIOQ", name: tr("斯科特"), side: .downTheLine),
         ProSwing(id: "Aa75DgIvb7w", name: tr("麦克罗伊"), side: .downTheLine),
         ProSwing(id: "w9ISmhUDKUI", name: tr("科达"), side: .downTheLine),
         ProSwing(id: "Ui_B_wc-_to", name: tr("谢夫勒"), side: .downTheLine),
         ProSwing(id: "_tD7p6Th8iQ", name: tr("麦克罗伊 · 木杆"), side: .downTheLine, wood: true),
         ProSwing(id: "ro7RZErg7ng", name: tr("麦克罗伊"), side: .faceOn),
         ProSwing(id: "Yt_MYqMgrfo", name: tr("科达"), side: .faceOn),
         ProSwing(id: "foVZXKXmxsc", name: tr("麦克罗伊 · 木杆"), side: .faceOn, wood: true),
         ProSwing(id: "BWc28L8UPzc", name: tr("巴蒂亚"), side: .downTheLine, leftHanded: true),
         ProSwing(id: "PlST4jkC_5Y", name: tr("沃森"), side: .downTheLine, leftHanded: true)]
    }
}

private extension Club {
    var isWood: Bool { [.driver, .wood3, .wood5].contains(self) }
}
