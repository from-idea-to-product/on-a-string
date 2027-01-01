import Foundation

// Cuts whole practices, from the files the phone records to the finished clips, and compares the shots with the truth.
// How to use it: run.sh. How to work with it: README.md.

let tests = URL(fileURLWithPath: CommandLine.arguments[1])
let options = Set(CommandLine.arguments.dropFirst(2))
let recording = options.contains("record")
let validating = options.contains("validate")
checkContrast()
checkFraming()
let blender = URL(fileURLWithPath: ProcessInfo.processInfo.environment["RANGELAB"] ?? tests.path + "/../../RangeLab")

/// Tuning sets show every mistake. Validation sets only show totals: whoever looks at single mistakes starts tuning to them.
struct TestSet {
    let name: String
    let folder: String
    var validation = false
    var prepare: () async throws -> Void = {}

    static let all = [
        TestSet(name: "real", folder: "Practices"),
        TestSet(name: "planned", folder: "Simulated/planned") { try film(Scenario.fixed, "planned") },
        TestSet(name: "chance", folder: "Simulated/chance") { try film((1...20).map(Scenario.chance), "chance") },
        TestSet(name: "blender", folder: "Blender/hd") { try await BlenderVideos.prepare("hd", from: blender, into: tests) },
        TestSet(name: "fresh", folder: "Fresh", validation: true),
        TestSet(name: "unseen-chance", folder: "Simulated/unseen", validation: true) { try film((1001...1020).map(Scenario.chance), "unseen") },
        TestSet(name: "unseen-blender", folder: "Blender/confirm", validation: true) { try await BlenderVideos.prepare("confirm", from: blender, into: tests) },
        TestSet(name: "unseen-blender-wide", folder: "Blender/wide", validation: true) { try await BlenderVideos.prepare("wide", from: blender, into: tests) },
        TestSet(name: "unseen-blender-small", folder: "Blender/legacy", validation: true) { try await BlenderVideos.prepare("legacy", from: blender, into: tests) }
    ]

    /// One at a time, since drawing already keeps the graphics chip busy.
    private static func film(_ scenarios: [Scenario], _ set: String) throws {
        for scenario in scenarios {
            let folder = tests.appendingPathComponent("Simulated/\(set)/\(scenario.name)")
            if FileManager.default.fileExists(atPath: folder.appendingPathComponent("truth.json").path) { continue }
            print("filming \(scenario.name)")
            try scenario.film(into: folder)
        }
    }

    func practices() -> [RecordedPractice] {
        let all = try? FileManager.default.contentsOfDirectory(at: tests.appendingPathComponent(folder).resolvingSymlinksInPath(),
                                                               includingPropertiesForKeys: nil)
        return (all ?? []).filter { FileManager.default.fileExists(atPath: $0.appendingPathComponent("Practice.mov").path) }
            .map(RecordedPractice.init).sorted { $0.name < $1.name }
    }
}

func load<Value: Decodable>(_ file: String, _ empty: Value) -> Value {
    (try? JSONDecoder().decode(Value.self, from: Data(contentsOf: tests.appendingPathComponent(file)))) ?? empty
}

func save(_ value: some Encodable, as file: String) throws {
    let encoder = JSONEncoder()
    encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
    let url = tests.appendingPathComponent(file)
    try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
    try encoder.encode(value).write(to: url)
}

func measure(_ practices: [RecordedPractice], _ hearing: Hearing) async throws -> [Result] {
    try await withThrowingTaskGroup(of: Result.self) { group in
        // Longest first, so that none is left running alone at the end.
        func size(_ practice: RecordedPractice) -> Int { (try? practice.file("poses.track").resourceValues(forKeys: [.fileSizeKey]).fileSize) ?? 0 }
        var waiting = practices.sorted { size($0) > size($1) }.makeIterator()
        func start() {
            guard let practice = waiting.next() else { return }
            group.addTask { try Result(practice, try await practice.swings(hearing)) }
        }
        // Each reads up to three places at once. With more, the video readers block every thread and wait forever.
        for _ in 0..<4 { start() }
        var results: [Result] = []
        while let result = try await group.next() {
            results.append(result)
            start()
        }
        return results.sorted { $0.practice < $1.practice }
    }
}

/// Where it does badly: every trait and kind of shot, worst first.
func breakdown(_ results: [Result]) {
    var groups: [String: Tally] = [:]
    for result in results {
        for trait in result.traits { groups[trait, default: Tally()] = groups[trait, default: Tally()] + result.tally }
        for (kind, tally) in result.kinds where kind != "shot" { groups["shot: \(kind)", default: Tally()] = groups["shot: \(kind)", default: Tally()] + tally }
    }
    for (name, tally) in groups.sorted(by: { $0.value.score < $1.value.score }) {
        print("    " + name.padding(toLength: 20, withPad: " ", startingAt: 0)
              + String(format: "%5.1f  kept %d of %d, wrongly kept %d", tally.score, tally.kept, tally.shots, tally.wronglyKept))
    }
}

@MainActor func run() async throws -> Bool {
    var baseline = load("baseline.json", [String: Tally]()), passed = true
    let named = Set(TestSet.all.map(\.name)), single = options.subtracting(named).subtracting(Hearing.allCases.map(\.rawValue))
        .subtracting(["record", "validate"])
    let hearings = Hearing.allCases.filter { options.contains($0.rawValue) }
    for set in TestSet.all where options.isDisjoint(with: named) ? recording || set.validation == validating : options.contains(set.name) {
        try await set.prepare()
        var practices = set.practices()
        if !single.isEmpty { practices = practices.filter { single.contains($0.name) } }
        if practices.isEmpty {
            // Real recordings and the Blender videos are not on every Mac. Missing what was asked for is a failure.
            if single.isEmpty { print("\(set.name): no practices here") }
            if options.contains(set.name) { passed = false }
            continue
        }
        // What was seen is remembered, so more than one kind of sound costs little.
        for hearing in hearings.isEmpty ? (recording || validating ? Hearing.allCases : [.normal]) : hearings {
            let key = "\(set.name) \(hearing.rawValue)", results = try await measure(practices, hearing)
            let tally = results.map(\.tally).reduce(Tally(), +)
            print("\n\(key)\n  \(tally.summary)")
            if hearing == .normal, results.count > 1 { breakdown(results) }
            if !single.isEmpty {
                results.flatMap(\.problems).forEach { print("    \($0)") }
                continue
            }
            let problems = Set(results.flatMap(\.problems)), before = Set(load("Results/\(key).json", [String]()))
            if recording {
                baseline[key] = tally
                try save(problems.sorted(), as: "Results/\(key).json")
                continue
            }
            guard let old = baseline[key], old.shots == tally.shots else {
                print("  FAILED: the practices changed, record a new baseline")
                passed = false
                continue
            }
            for change in tally.changes(since: old) {
                print("  \(change.worse ? "WORSE " : "better") \(change.text)")
                if change.worse { passed = false }
            }
            if !set.validation {
                for problem in problems.subtracting(before).sorted() { print("    new    \(problem)") }
                for problem in before.subtracting(problems).sorted() { print("    fixed  \(problem)") }
            }
        }
    }
    if recording { try save(baseline, as: "baseline.json") }
    if single.isEmpty, !validating { passed = try await checkLikeness() && passed }
    return passed
}

/// Only the planned practices filmed like the real ones can be held against them.
func checkLikeness() async throws -> Bool {
    let planned = TestSet.all[1].practices().filter { ["behind", "behind-crowded", "behind-far-tap"].contains($0.name) }
    let real = TestSet.all[0].practices()
    if recording, !real.isEmpty { try save(try await Likeness.measure(real).mapValues(Likeness.Range.init), as: "reality.json") }
    return Likeness.compare(try await Likeness.measure(planned), with: load("reality.json", [:]))
}

setvbuf(stdout, nil, _IOLBF, 0)
let started = Date(), passed = try await run()
print("\n\(recording ? "RECORDED" : passed ? "PASSED" : "FAILED") in \(Int(-started.timeIntervalSinceNow)) s")
exit(passed || recording ? 0 : 1)
