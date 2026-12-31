import Foundation
import AVFoundation

enum ShotKind: String, Codable, CaseIterable {
    case good = "好球"
    case miss = "坏球"
    var title: String { tr(saved: rawValue) }
    var command: String { self == .good ? tr("留好球") : tr("留坏球") }

    // The recognizer can return different characters for the same Mandarin syllable.
    private var spoken: [String] {
        switch self {
        case .good: return ["留好球", "刘好球", "留好求", "keepgood"]
        case .miss: return ["留坏球", "刘坏球", "留坏求", "keepmiss"]
        }
    }

    /// Which command the letters heard so far end with, and how many of them it takes up.
    static func match(_ heard: String) -> (kind: ShotKind, length: Int)? {
        allCases.lazy.compactMap { kind in
            kind.spoken.first(where: heard.hasSuffix).map { (kind, $0.count) }
        }.first
    }
}

struct Mark: Identifiable, Codable {
    let id: UUID
    var kind: ShotKind
    let seconds: Double

    init(_ kind: ShotKind, at seconds: Double) {
        self.id = UUID()
        self.kind = kind
        self.seconds = max(0, seconds)
    }

    func range(duration: Double) -> CMTimeRange {
        let start = max(0, seconds - 10)
        let end = min(duration, seconds + 1)
        return CMTimeRange(start: CMTime(seconds: start, preferredTimescale: 600),
                           duration: CMTime(seconds: max(0, end - start), preferredTimescale: 600))
    }
}

func clock(_ seconds: Double) -> String {
    let whole = Int(max(0, seconds))
    return String(format: "%02d:%02d", whole / 60, whole % 60)
}

func fileSize(_ bytes: Int) -> String {
    ByteCountFormatter.string(fromByteCount: Int64(bytes), countStyle: .file)
}

struct PracticeError: LocalizedError {
    let message: String
    init(_ message: String) { self.message = message }
    var errorDescription: String? { message }
}

/// One practice. Its folder is named after the moment it began.
struct Round: Identifiable, Hashable {
    let folder: URL
    private(set) var name: String

    var id: String { folder.lastPathComponent }
    var movie: URL { folder.appendingPathComponent("Practice.mov") }
    var sound: URL { folder.appendingPathComponent("sound.levels") }
    var poses: URL { folder.appendingPathComponent("poses.track") }
    var ball: URL { folder.appendingPathComponent("ball.track") }
    var shared: URL { folder.appendingPathComponent("On a String.mp4") }
    private var journal: URL { folder.appendingPathComponent("marks.json") }
    private var setup: URL { folder.appendingPathComponent("setup.json") }
    private var swings: URL { folder.appendingPathComponent("swings.json") }
    private var label: URL { folder.appendingPathComponent("name.txt") }

    init(began date: Date = Date()) {
        self.init(folder: Self.library.appendingPathComponent(Self.stamp.string(from: date), isDirectory: true))
    }

    private init(folder: URL) {
        self.folder = folder
        name = ""
        name = (try? String(contentsOf: label, encoding: .utf8)) ?? ""
    }

    private var began: Date? { Self.stamp.date(from: id) }
    private var day: String { began?.formatted(Self.format.month().day()) ?? id }
    var title: String { name.isEmpty ? day : name }

    /// What the title leaves out about when it was.
    var when: String {
        guard let began else { return "" }
        let calendar = Calendar.current
        let recent = calendar.isDateInToday(began) ? tr("今天") : calendar.isDateInYesterday(began) ? tr("昨天") : nil
        guard name.isEmpty else { return recent ?? day }
        return (recent ?? began.formatted(Self.format.weekday())) + " " + began.formatted(Self.format.hour().minute())
    }
    var hasMovie: Bool { FileManager.default.fileExists(atPath: movie.path) }
    var size: Int { (try? FileManager.default.attributesOfItem(atPath: movie.path)[.size] as? Int) ?? 0 }

    mutating func rename(_ text: String) throws {
        let text = text.trimmingCharacters(in: .whitespacesAndNewlines)
        try text.write(to: label, atomically: true, encoding: .utf8)
        name = text
    }

    func create() throws {
        try Self.prepareLibrary()
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: false)
    }

    func delete() throws {
        guard FileManager.default.fileExists(atPath: folder.path) else { return }
        try FileManager.default.removeItem(at: folder)
    }

    func save(_ marks: [Mark]) throws { try write(marks, to: journal) }
    func save(_ setup: PracticeSetup) throws { try write(setup, to: self.setup) }
    func save(_ swings: [Swing]) throws { try write(swings, to: self.swings) }

    func loadMarks() throws -> [Mark] { try read([Mark].self, from: journal) ?? [] }
    func loadSetup() throws -> PracticeSetup? { try read(PracticeSetup.self, from: setup) }
    /// Nil until the practice has been analysed.
    func loadSwings() throws -> [Swing]? { try read([Swing].self, from: swings) }

    private func write<T: Encodable>(_ value: T, to url: URL) throws {
        try JSONEncoder().encode(value).write(to: url, options: .atomic)
    }

    private func read<T: Decodable>(_ type: T.Type, from url: URL) throws -> T? {
        guard FileManager.default.fileExists(atPath: url.path) else { return nil }
        return try JSONDecoder().decode(type, from: Data(contentsOf: url))
    }
}

extension Round {
    private static let support = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
    private static let library = support.appendingPathComponent("Rounds", isDirectory: true)
    private static let stamp: DateFormatter = {
        let format = DateFormatter()
        format.locale = Locale(identifier: "en_US_POSIX")
        format.dateFormat = "yyyyMMdd-HHmmss"
        return format
    }()

    private static var format: Date.FormatStyle { .dateTime.locale(Language.current.locale) }

    /// Newest first.
    static func all() -> [Round] {
        try? adoptSingleRound()
        let folders = (try? FileManager.default.contentsOfDirectory(at: library, includingPropertiesForKeys: nil)) ?? []
        return folders.map { Round(folder: library.appendingPathComponent($0.lastPathComponent, isDirectory: true)) }
            .filter(\.hasMovie).sorted { $0.id > $1.id }
    }

    /// Versions before the list kept one practice in CurrentRound.
    private static func adoptSingleRound() throws {
        let old = Round(folder: support.appendingPathComponent("CurrentRound", isDirectory: true))
        guard old.hasMovie else { return }
        try prepareLibrary()
        let made = try FileManager.default.attributesOfItem(atPath: old.movie.path)[.creationDate] as? Date
        try FileManager.default.moveItem(at: old.folder, to: Round(began: made ?? Date()).folder)
    }

    private static func prepareLibrary() throws {
        try FileManager.default.createDirectory(at: library, withIntermediateDirectories: true)
        var url = library
        var flags = URLResourceValues()
        flags.isExcludedFromBackup = true
        try url.setResourceValues(flags)
    }

    static func availableCapacity() throws -> Int? {
        // URL keeps returning the first value it read until its cache is cleared.
        var url = support
        url.removeAllCachedResourceValues()
        return try url.resourceValues(forKeys: [.volumeAvailableCapacityKey]).volumeAvailableCapacity
    }
}

/// What the list shows about a practice.
struct RoundDigest {
    /// Nil until the practice has been analysed.
    var count: Int?
    /// Four moments of one swing.
    var cover: [Double] = []
}

extension Round {
    func digest() async -> RoundDigest {
        guard let kept = try? loadSwings()?.filter({ $0.state == .kept }) else { return RoundDigest() }
        let clear = kept.filter { $0.motion != nil }
        guard let best = clear.last(where: { $0.kind == .good }) ?? clear.last ?? kept.last else {
            return RoundDigest(count: 0)
        }
        let even = (0..<4).map { best.start + (best.end - best.start) * (Double($0) + 0.5) / 4 }
        return RoundDigest(count: kept.count, cover: best.motion?.keyPoses.map(\.time) ?? even)
    }
}
