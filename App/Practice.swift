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
    private var clubs: URL { folder.appendingPathComponent("clubs.json") }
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
    /// The practices of one day share this.
    var dayID: String { String(id.prefix(8)) }
    private var hour: String { began?.formatted(Self.format.hour().minute()) ?? id }
    var title: String { name.isEmpty ? [day, hour].joined(separator: " ") : name }
    /// For places that already say which day it was.
    var shortTitle: String { name.isEmpty ? hour : name }

    /// "Yesterday" while that says enough, the date after that.
    private var day: String { recent ?? date }
    private var date: String { began?.formatted(Self.format.month().day()) ?? "" }
    private var recent: String? {
        guard let began else { return nil }
        let calendar = Calendar.current
        return calendar.isDateInToday(began) ? tr("今天") : calendar.isDateInYesterday(began) ? tr("昨天") : nil
    }

    /// Such as 12/30, for places with little room.
    var shortDay: String { began?.formatted(Self.format.month(.defaultDigits).day()) ?? id }
    var heading: String {
        [recent, began?.formatted(Self.format.month().day().weekday())].compactMap { $0 }.joined(separator: " · ")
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
    func save(_ clubs: [ClubChange]) throws { try write(clubs, to: self.clubs) }

    func loadMarks() throws -> [Mark] { try read([Mark].self, from: journal) ?? [] }
    func loadSetup() throws -> PracticeSetup? { try read(PracticeSetup.self, from: setup) }
    func loadClubs() throws -> [ClubChange] { try read([ClubChange].self, from: clubs) ?? [] }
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

    private static func prepareLibrary() throws { try prepare(library) }

    private static func prepare(_ folder: URL) throws {
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        var url = folder
        var flags = URLResourceValues()
        flags.isExcludedFromBackup = true
        try url.setResourceValues(flags)
    }

    private static let references = support.appendingPathComponent("References", isDirectory: true)

    /// Holds the imported swing that shots with this club from this place are compared with.
    static func reference(for club: Club?, _ setup: PracticeSetup) -> Round {
        let name = [club?.rawValue ?? "-", setup.side.rawValue, setup.leftHanded ? "L" : "R"].joined(separator: " ")
        return Round(folder: references.appendingPathComponent(name, isDirectory: true))
    }

    static func trial() -> Round {
        Round(folder: FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true))
    }

    /// Takes over everything the other one holds.
    func replace(with other: Round) throws {
        try Self.prepare(Self.references)
        try delete()
        try FileManager.default.moveItem(at: other.folder, to: folder)
    }

    static func availableCapacity() throws -> Int? {
        // URL keeps returning the first value it read until its cache is cleared.
        var url = support
        url.removeAllCachedResourceValues()
        return try url.resourceValues(forKeys: [.volumeAvailableCapacityKey]).volumeAvailableCapacity
    }
}
