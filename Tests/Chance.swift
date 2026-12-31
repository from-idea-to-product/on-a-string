import SceneKit

extension Scenario {
    /// A practice nobody planned: another golfer, phone, bay and light every time, but the same for the same number.
    static func chance(_ number: Int) -> Scenario {
        var dice = Dice(state: UInt64(number) &* 7919)
        func pick(_ range: ClosedRange<Double>) -> Double { .random(in: range, using: &dice) }
        func maybe(_ share: Double) -> Bool { pick(0...1) < share }
        func one<Value>(_ of: [Value]) -> Value { of.randomElement(using: &dice)! }

        func person() -> Looks {
            let skins = [Paint(0.92, 0.74, 0.62), Paint(0.78, 0.56, 0.44), Paint(0.58, 0.39, 0.28), Paint(0.34, 0.22, 0.16)]
            let clothes = [Paint(0.92, 0.92, 0.90), Paint(0.80, 0.74, 0.68), Paint(0.12, 0.13, 0.16), Paint(0.15, 0.25, 0.48),
                           Paint(0.62, 0.13, 0.14), Paint(0.20, 0.42, 0.27), Paint(0.85, 0.55, 0.62), Paint(0.45, 0.46, 0.48)]
            return Looks(height: pick(0.88...1.08), girth: pick(0.85...1.25), skin: one(skins), shirt: one(clothes),
                         stripes: maybe(0.3) ? one(clothes) : nil, trousers: one(clothes),
                         hair: one([Paint(0.10, 0.09, 0.09), Paint(0.35, 0.22, 0.12), Paint(0.72, 0.60, 0.38), Paint(0.90, 0.90, 0.88)]),
                         shoes: one([Paint(0.10, 0.11, 0.16), Paint(0.90, 0.90, 0.90)]))
        }

        let looks = person(), leftHanded = maybe(0.25)
        var place = Place()
        if maybe(0.35) {
            place = .daylight
            place.lamp = Vector(pick(-3...2), 5, pick(-3...3))
            place.lampLight = pick(500...900)
            place.fillLight = pick(450...700)
        } else {
            place.lamp = Vector(pick(-1.2...0), pick(2.5...2.8), pick(-1...0.8))
            place.lampLight = pick(1000...1700)
            place.fillLight = pick(300...520)
            place.grain = pick(0.1...0.35)
        }
        place.softness = pick(3...12)
        place.mat = one([Paint(0.48, 0.45, 0.23), Paint(0.20, 0.38, 0.20), Paint(0.30, 0.31, 0.32), Paint(0.42, 0.50, 0.30)])
        place.floor = one([Paint(0.62, 0.48, 0.40), Paint(0.45, 0.45, 0.45), Paint(0.30, 0.28, 0.27)])
        place.ball = maybe(0.15) ? Paint(0.88, 0.86, 0.25) : Paint(0.90, 0.89, 0.86)
        if maybe(0.4) {
            place.spareBalls = (0..<Int(pick(1...5))).map { _ in Vector(pick(0.2...0.6), 0, pick(-0.5...0.5)) }
        }

        let kinds: [Act.Kind] = [.good, .good, .poor, .poor, .chip, .practice, .practice, .whiff, .fiddle, .rest]
        var acts = [Act(.good, watching: pick(3...5)), Act(.poor, watching: pick(0.9...1.6))]
        while acts.count < 7 { 
            let kind = one(kinds)
            let watching = kind == .good ? pick(3...5.5) : pick(0.9...1.6)
            let size = kind == .chip ? pick(0.35...0.6) : kind == .practice ? pick(0.5...1) : pick(0.8...1)
            // Some hits are lost in the noise of the range.
            acts.append(Act(kind, watching: watching, size: size, loudness: maybe(0.15) ? pick(3...8) : pick(12...26)))
        }
        acts.shuffle(using: &dice)

        var scenario = Scenario(name: String(format: "chance-%03d", number), leftHanded: leftHanded, place: place, looks: looks,
                                tapError: maybe(0.2) ? nil : pick(-1...1) * (maybe(0.3) ? 0.03 : 0.006),
                                neighbors: maybe(0.4) ? pick(1.5...3) : pick(5...15), shake: maybe(0.2) ? pick(0.0005...0.002) : 0, acts: acts)
        // Try places for the phone until the golfer, the ball and a raised hand all fit the picture.
        repeat {
            let facing = maybe(0.4), away = pick(2.7...4.5), aside = pick(-0.7...0.7), up = pick(0.6...1.5)
            let position = facing ? Vector(away + 0.3, up, aside) : Vector(0.42 + aside, up, away)
            let middle = Vector(facing ? 0.3 : 0.42 + aside * 0.3, pick(0.9...1.4), facing ? aside * 0.3 : 0)
            scenario.view = .looking(from: position, at: middle, side: facing ? .faceOn : .downTheLine, verticalView: pick(60...72))
        } while !scenario.fits
        let facing = scenario.view.side == .faceOn
        if maybe(facing ? 0.6 : 0.3) {
            scenario.neighbor = (person(), Vector(facing ? pick(-3.6 ... -2.6) : pick(-2.4 ... -1.9), 0, facing ? pick(-0.8...0.8) : pick(-2.5 ... -1.2)))
        }
        if maybe(0.3) {
            let times = (0..<2).map { _ in pick(2...scenario.duration - 6) }
            scenario.walker = (person(), maybe(0.5) ? pick(-2.2 ... -1.5) : pick(1.3...1.8), times.sorted())
        }
        return scenario
    }

    private var fits: Bool {
        let corners = [Vector(0, 0, 0.3), Vector(0, 0, -0.3), Vector(0.2, 1.95 * looks.height, 0), Vector(-0.25, 1.2, 0), Vector(0.5, 1.2, 0)]
        let seen = corners.map { view.tap(leftHanded ? view.mirrored($0) : $0) } + [tap]
        return seen.allSatisfy { (0.05...0.95).contains($0.x) && (0.03...0.96).contains($0.y) }
    }
}
