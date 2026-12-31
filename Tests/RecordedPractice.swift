import AVFoundation

enum Hearing: String, CaseIterable, Codable {
    case normal, silent, noisy
}

/// A folder with the files the phone writes, and the truth.
struct RecordedPractice {
    let folder: URL
    let memory: Memory
    var name: String { folder.lastPathComponent }

    init(folder: URL) {
        self.folder = folder
        memory = Memory(folder.appendingPathComponent("looks.cache"))
    }

    func file(_ name: String) -> URL { folder.appendingPathComponent(name) }

    /// The first time, taken from what the golfer kept on the phone. Correct truth.json by hand after that.
    func truth() throws -> [Shot] {
        let url = file("truth.json")
        if let data = try? Data(contentsOf: url) { return try JSONDecoder().decode([Shot].self, from: data) }
        let swings = try JSONDecoder().decode([Swing].self, from: Data(contentsOf: file("swings.json")))
        let shots = swings.filter { $0.state == .kept }.map {
            Shot(time: $0.moment, end: abs($0.end - $0.autoEnd) > 0.05 ? $0.end : nil)
        }
        try JSONEncoder().encode(shots).write(to: url)
        return shots
    }

    func setup() throws -> PracticeSetup { try JSONDecoder().decode(PracticeSetup.self, from: Data(contentsOf: file("setup.json"))) }

    /// What makes this one hard.
    func traits() throws -> [String] {
        if let data = try? Data(contentsOf: file("traits.json")) { return try JSONDecoder().decode([String].self, from: data) }
        let setup = try setup()
        return [setup.side == .faceOn ? "facing" : "behind", setup.leftHanded ? "left-handed" : "right-handed"]
    }

    func swings(_ hearing: Hearing) async throws -> [Swing] {
        let setup = try setup()
        let found = try await SwingAnalyzer(movie: file("Practice.mov"), setup: setup, marks: [], sound: try sound(hearing),
                                            livePoses: PoseLog.load(file("poses.track")),
                                            liveBall: BallTrack(url: file("ball.track"), of: setup.ball),
                                            memory: memory).run { _ in }
        memory.save()
        return found
    }

    private func sound(_ hearing: Hearing) throws -> SoundTrack? {
        let levels = file("sound.levels")
        switch hearing {
        case .silent: return nil
        case .normal: return SoundTrack(url: levels)
        case .noisy:
            let url = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
            defer { try? FileManager.default.removeItem(at: url) }
            try crowded(Data(contentsOf: levels), hits: truth().map(\.time)).write(to: url)
            return SoundTrack(url: url)
        }
    }

    /// Copies the golfer's own hits, a little quieter, to about every other second, as if every bay were busy.
    private func crowded(_ quiet: Data, hits: [Double]) -> Data {
        let start = quiet.withUnsafeBytes { $0.loadUnaligned(fromByteOffset: 0, as: Double.self) }
        let hop = quiet.withUnsafeBytes { $0.loadUnaligned(fromByteOffset: 8, as: Double.self) }
        let length = 30 * SoundBands.count
        func offset(_ time: Double) -> Int { 16 + max(0, Int((time - start) / hop) - 3) * SoundBands.count }
        let sources = hits.map(offset).filter { $0 + length <= quiet.count }
        guard !sources.isEmpty else { return quiet }

        var loud = quiet
        var random = Dice(state: UInt64(quiet.count))
        var time = start + 1
        while offset(time) + length <= quiet.count {
            let source = sources.randomElement(using: &random)!, quieter = Int.random(in: 0...16, using: &random)
            for i in 0..<length {
                loud[offset(time) + i] = max(loud[offset(time) + i], UInt8(max(0, Int(quiet[source + i]) - quieter)))
            }
            time += Double.random(in: 0.3...4, using: &random)
        }
        return loud
    }
}

/// The same chance on every run.
struct Dice: RandomNumberGenerator {
    var state: UInt64

    mutating func next() -> UInt64 {
        state &+= 0x9E37_79B9_7F4A_7C15
        var z = state
        z = (z ^ (z >> 30)) &* 0xBF58_476D_1CE4_E5B9
        z = (z ^ (z >> 27)) &* 0x94D0_49BB_1331_11EB
        return z ^ (z >> 31)
    }
}

/// Remembers what was seen around each possible shot, so a change to the rules is tested without reading video.
/// run.sh forgets it all when the code that looks changes.
final class Memory: LookMemory, @unchecked Sendable {
    private let url: URL
    private let lock = NSLock()
    private var looks: [String: Data]
    private var changed = false

    init(_ url: URL) {
        self.url = url
        looks = (try? PropertyListDecoder().decode([String: Data].self, from: Data(contentsOf: url))) ?? [:]
    }

    func recall<Seen: Codable>(_ key: String, _ look: () throws -> Seen) throws -> Seen {
        if let known = lock.withLock({ looks[key] }) { return try PropertyListDecoder().decode(Seen.self, from: known) }
        let seen = try look()
        let encoder = PropertyListEncoder()
        encoder.outputFormat = .binary
        let data = try encoder.encode(seen)
        lock.withLock { (looks[key], changed) = (data, true) }
        return seen
    }

    func save() {
        lock.withLock {
            guard changed else { return }
            let encoder = PropertyListEncoder()
            encoder.outputFormat = .binary
            try? encoder.encode(looks).write(to: url)
            changed = false
        }
    }
}
