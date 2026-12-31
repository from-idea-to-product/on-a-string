import AVFoundation

/// The same measurements on simulated and real shots, all of them things the analysis depends on.
enum Likeness {
    /// The simulated club leaves no blur and the lamps do not flicker, so less changes at impact than in reality.
    /// Its shadows have harder edges too, which makes the ball harder to see leaving. Both make it a stricter test.
    static let knownGaps: Set = ["ball: flicker at impact", "ball: only the ball gone"]

    struct Range: Codable {
        let low, middle, high: Double

        init(_ values: [Double]) {
            let ordered = values.sorted()
            func at(_ share: Double) -> Double { ordered.isEmpty ? 0 : ordered[Int(share * Double(ordered.count - 1))] }
            (low, middle, high) = (at(0.1), at(0.5), at(0.9))
        }
    }

    static func compare(_ sample: [String: [Double]], with reality: [String: Range]) -> Bool {
        var alike = true
        print("\nsimulated against real: median (real median, middle 80%)")
        for (name, values) in sample.sorted(by: { $0.key < $1.key }) {
            guard let range = reality[name], let middle = values.median else { continue }
            let fits = (range.low...range.high).contains(middle), known = knownGaps.contains(name)
            print(String(format: "  %@ %@ %.2f  (%.2f, %.2f to %.2f)", fits ? "ok   " : known ? "known" : "OFF  ",
                         name, middle, range.middle, range.low, range.high))
            if !fits, !known { alike = false }
        }
        return alike
    }

    static func measure(_ practices: [RecordedPractice]) async throws -> [String: [Double]] {
        try await withThrowingTaskGroup(of: [String: [Double]].self) { group in
            for practice in practices { group.addTask { try await measure(practice) } }
            return try await group.reduce(into: [:]) { $0.merge($1, uniquingKeysWith: +) }
        }
    }

    private static func measure(_ practice: RecordedPractice) async throws -> [String: [Double]] {
        var found: [String: [Double]] = [:]
        func add(_ name: String, _ value: Double?) { if let value { found[name, default: []].append(value) } }

        let setup = try JSONDecoder().decode(PracticeSetup.self, from: Data(contentsOf: practice.file("setup.json")))
        let poses = PoseLog.load(practice.file("poses.track"))
        let hits = SoundTrack(url: practice.file("sound.levels"))?.hits(above: 7) ?? []
        let samples = try ballSamples(practice.file("ball.track"))
        let asset = AVURLAsset(url: practice.file("Practice.mov"))
        let track = try await asset.loadTracks(withMediaType: .video)[0]
        let frames = FrameReader(asset: asset, track: track, size: try await track.load(.naturalSize))
        add("ball: usual flicker", samples.map(\.motion).median)

        for shot in try practice.truth() {
            func near(_ from: Double, _ to: Double) -> [BallSample] {
                samples.filter { (shot.time + from...shot.time + to).contains($0.time) }
            }
            let before = near(-0.57, -0.16), after = near(0.5, 1.03)
            // Without a ball at the tapped spot there is nothing to compare.
            if let area = before.map(\.area).median, area >= 4 {
                add("ball: size before", area)
                add("ball: brightness before", before.map(\.shine).median)
                add("ball: brightness after, in the shadow", after.map(\.shine).median)
                add("ball: flicker at impact", near(-0.12, 0.12).map(\.motion).max())
                if let ball = setup.ball {
                    var pictures = BallPictures(torso: Stance(poses).size)
                    try frames.read(from: max(0, shot.time - 0.75), to: shot.time + 1.15) { image, time in
                        pictures.add(image, of: ball, at: time)
                    }
                    add("ball: only the ball gone", pictures.exit(near: shot.time)?.clarity ?? 0)
                }
            }
            add("sound: hit above the background", hits.filter { abs($0.time - shot.time) < 0.1 }.map(\.prominence).max())

            let body = poses.filter { abs($0.time - shot.time) < 4 }
            add("body: hands in view", Double(body.filter { $0.hands != nil }.count) / Double(max(1, body.count)))
            add("body: torso length in the picture", body.compactMap(\.torso).median)
            add("body: hips while watching", body.filter { (0.5...1.2).contains($0.time - shot.time) }.compactMap(\.turn).median)
            guard let path = HandPath(body), let phases = path.phases(near: shot.time) else { continue }
            add("swing: shape", path.shape(phases))
            add("swing: down, seconds", phases.impact - phases.top)
            if phases.addressIsClear { add("swing: back, seconds", phases.top - phases.address) }
        }
        return found
    }

    private static func ballSamples(_ url: URL) throws -> [BallSample] {
        let data = try Data(contentsOf: url)
        let values = data.withUnsafeBytes { raw in
            (0..<raw.count / 4).map { Double(raw.loadUnaligned(fromByteOffset: $0 * 4, as: Float.self)) }
        }
        return stride(from: 0, to: values.count - 3, by: 4).map {
            BallSample(time: values[$0], area: values[$0 + 1], shine: values[$0 + 2], motion: values[$0 + 3])
        }
    }
}
