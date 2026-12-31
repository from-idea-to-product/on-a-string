import AVFoundation
import SceneKit
import VideoToolbox

/// One thing the golfer does. Every act rakes in a new ball, unless the last one left it there.
struct Act {
    enum Kind: String {
        case good, poor, chip
        /// The club passes behind the ball, or over it.
        case practice, whiff
        /// Sets the club down in front of the ball, then pushes the ball away.
        case fiddle
        /// Stands around, club down.
        case rest
    }

    let kind: Kind
    /// How long the golfer looks after the ball before turning away.
    let watching: Double
    /// 1 for a full swing.
    let size: Double
    /// How far the hit stands out from the background, in dB.
    let loudness: Double

    static let impact = 5.4

    init(_ kind: Kind, watching: Double = 1.2, size: Double = 1, loudness: Double = 20) {
        (self.kind, self.watching, self.size, self.loudness) = (kind, watching, size, loudness)
    }

    var hits: Bool { [.good, .poor, .chip].contains(kind) }
    var leavesBall: Bool { [.practice, .whiff].contains(kind) }
    var length: Double {
        switch kind {
        case .fiddle: return 8.5
        case .rest: return 6
        default: return Self.impact + watching + 2.6
        }
    }

    fileprivate var speed: Vector {
        switch kind {
        case .good: return Vector(0.5, 17, -48)
        case .chip: return Vector(0.2, 5, -9)
        default: return Vector(-1.5, 2.5, -14)
        }
    }
}

/// What there is to see at one moment.
struct Moment {
    var body: Body
    var ball: Vector?
    var looking: Vector
    var neighbor: Body?
    var walker: (body: Body, looking: Vector)?
    var shake = Vector.zero
}

struct Scenario {
    let name: String
    var view = Camera.behind
    var leftHanded = false
    var place = Place()
    var looks = Looks()
    /// How far off the ball the golfer tapped, in picture widths. Nil when they did not tap.
    var tapError: Double? = 0.004
    /// Seconds between hits in other bays.
    var neighbors = 8.0
    /// Someone in the next bay, seen hitting some of those shots.
    var neighbor: (looks: Looks, at: Vector)?
    /// Someone who walks by at this distance from the golfer, towards the camera, at these times.
    var walker: (looks: Looks, near: Double, times: [Double])?
    /// How far the phone trembles, in radians.
    var shake = 0.0
    let acts: [Act]

    static let fixed = [
        Scenario(name: "behind", acts: [Act(.good, watching: 4.2), Act(.poor), Act(.practice), Act(.good, watching: 3.4), Act(.fiddle), Act(.poor)]),
        Scenario(name: "behind-crowded", neighbors: 2, acts: [Act(.poor), Act(.good, watching: 5), Act(.fiddle), Act(.practice), Act(.poor), Act(.good, watching: 3.6)]),
        Scenario(name: "behind-far-tap", tapError: 0.03, acts: [Act(.good, watching: 3.8), Act(.poor), Act(.practice), Act(.poor), Act(.fiddle), Act(.good, watching: 4.5)]),
        Scenario(name: "behind-no-tap", tapError: nil, acts: [Act(.poor), Act(.good, watching: 4), Act(.poor), Act(.practice), Act(.good, watching: 3.5)]),
        Scenario(name: "behind-left-handed", leftHanded: true, acts: [Act(.good, watching: 4), Act(.fiddle), Act(.poor), Act(.practice), Act(.good, watching: 3.6)]),
        Scenario(name: "behind-daylight", place: .daylight, acts: [Act(.poor), Act(.good, watching: 4.6), Act(.practice), Act(.poor), Act(.fiddle), Act(.good, watching: 3.5)]),
        Scenario(name: "facing", view: .facing, acts: [Act(.good, watching: 4), Act(.poor), Act(.practice), Act(.good, watching: 3.5), Act(.fiddle), Act(.poor)]),
        Scenario(name: "facing-left-handed", view: .facing, leftHanded: true, acts: [Act(.poor), Act(.good, watching: 4.4), Act(.practice), Act(.poor), Act(.good, watching: 3.6)])
    ]

    var duration: Double { acts.map(\.length).reduce(1, +) }
    var starts: [Double] { acts.indices.map { i in acts[..<i].map(\.length).reduce(0.5, +) } }

    var shots: [Shot] {
        zip(acts, starts).filter(\.0.hits).map { act, start in
            let time = start + Act.impact
            return Shot(time: time, end: act.kind == .good ? time + act.watching : nil,
                        latest: act.kind == .poor ? time + act.watching + 2 : nil, kind: act.kind.rawValue)
        }
    }

    /// What makes this one hard, for the report.
    var traits: [String] {
        [view.side == .faceOn ? "facing" : "behind", leftHanded ? "left-handed" : "right-handed", place.night ? "night" : "daylight",
         tapError == nil ? "no tap" : abs(tapError!) > 0.015 ? "far tap" : "close tap",
         neighbors < 4 ? "crowded" : nil, neighbor == nil ? nil : "neighbor in view", walker == nil ? nil : "people walking by",
         place.spareBalls.isEmpty ? nil : "spare balls", shake > 0 ? "trembling phone" : nil].compactMap { $0 }
    }

    private var seed: UInt64 { name.utf8.reduce(7) { $0 &* 31 &+ UInt64($1) } }

    /// The golfer's own hits come from `shots`. These are everybody else's.
    var otherHits: [(time: Double, loudness: Double)] {
        var dice = Dice(state: seed &+ 1), hits: [(Double, Double)] = [], time = 1.7
        while time < duration - 1 {
            hits.append((time, .random(in: 8...22, using: &dice)))
            time += .random(in: 0.4...1.6, using: &dice) * neighbors
        }
        return hits
    }

    // MARK: What happens when

    func moment(at time: Double) -> Moment {
        let index = max(0, starts.lastIndex { $0 <= time } ?? 0)
        var now = golfer(during: index, at: time - starts[index])
        if let neighbor {
            // Too close together to be one person's shots, so only some of the hits are theirs.
            var last = -99.0
            let hits = otherHits.map(\.time).filter { hit in
                if hit - last < 7 { return false }
                last = hit
                return true
            }
            let hit = hits.min { abs($0 - time) < abs($1 - time) } ?? -99
            now.neighbor = Self.scaled(Swing3D.body(at: (-1.6...6).contains(time - hit) ? min(time - hit, 2) : -2), neighbor.looks.height)
                .moved { $0 + neighbor.at }
        }
        if let walker, let start = walker.times.last(where: { (0...4).contains(time - $0) }) {
            now.walker = passing(walker.looks, walker.near, time - start)
        }
        if shake > 0 {
            now.shake = Vector(sin(time * 9.1) + sin(time * 23.7), sin(time * 13.3) + sin(time * 31.1), sin(time * 17.9)) * shake / 2
        }
        return now
    }

    private static func scaled(_ body: Body, _ height: Double) -> Body { body.moved { $0 * height } }

    private func passing(_ looks: Looks, _ near: Double, _ time: Double) -> (Body, Vector) {
        let aside = simd_cross(view.forward, Vector(0, 1, 0))
        let place = Vector(view.position.x, 0, view.position.z) + view.forward * (3.4 - near) + aside * (time - 2) * 1.3
        // Upright, turned from the target to where they walk, with swinging legs.
        var body = Body.turned(Self.scaled(Swing3D.watching, looks.height), by: atan2(-aside.x, -aside.z)).moved { $0 + place }
        let step = aside * sin(time * 6) * 0.22
        body.joints[.leftAnkle]! += step
        body.joints[.rightAnkle]! -= step
        body.joints[.leftKnee]! += step * 0.6
        body.joints[.rightKnee]! -= step * 0.6
        for (wrist, elbow, shoulder) in [(Joint.leftWrist, Joint.leftElbow, Joint.leftShoulder), (.rightWrist, .rightElbow, .rightShoulder)] {
            body.joints[elbow]! = body[shoulder] - Vector(0, 0.29, 0)
            body.joints[wrist]! = body[shoulder] - Vector(0, 0.54, 0)
        }
        return (body, aside)
    }

    private func golfer(during index: Int, at t: Double) -> Moment {
        let act = acts[index]
        var dice = Dice(state: seed &* UInt64(index + 1))
        let tempo = Double.random(in: 0.85...1.25, using: &dice)
        let shift = Vector(.random(in: -0.012...0.012, using: &dice), 0, .random(in: -0.02...0.02, using: &dice))
        let reach = Swing3D.ball * looks.height + shift, spot = Vector(reach.x, Swing3D.ball.y, reach.z)
        let hasBall = index > 0 && acts[index - 1].leavesBall
        func sized(_ body: Body) -> Body { Self.scaled(body, looks.height).moved { $0 + shift } }

        var ball: Vector? = spot
        if act.kind == .rest {
            return Moment(body: sized(Body.turned(Swing3D.watching, by: -1.85)), ball: hasBall ? spot : nil, looking: Vector(1, -0.2, 0))
        }
        if !hasBall { ball = t < 1 ? nil : mix(Vector(1.75, spot.y, 0.05), spot, ease((t - 1) / 1.2)) }
        var body = sized(Swing3D.address)
        if !hasBall, t < 3 {
            // The club pulls the ball in from the side, then lets go of it.
            let away = t < 1 ? 0.8 : t < 2.2 ? 0.8 * (1 - ease((t - 1) / 1.2)) : 0
            body = Self.reaching(body, by: Vector(away + 0.05 * (1 - ease((t - 2.2) / 0.6)), 0, 0))
        }
        if act.kind == .fiddle {
            let away = Vector(-0.35, 0.22, 0.05), toCamera = view.side == .downTheLine ? Vector(0, 0.012, 0.035) : Vector(0.055, 0.012, -0.03)
            if t > 3 {
                let covering = ease((t - 4.4) / 0.25) * (1 - ease((t - 6.6) / 0.3))
                body = Self.reaching(body, by: mix(mix(.zero, away, ease((t - 3) / 0.5)), toCamera, covering))
            }
            if t > 7.2 { ball = spot + Vector(0.7 * ease((t - 7.2) / 0.5), 0, 0) }
            return Moment(body: body, ball: ball, looking: spot - body[.nose])
        }

        let s = t - Act.impact
        if s > -1.6 * tempo {
            body = sized(Swing3D.body(at: s < -0.42 ? max(-1.6, -0.42 + (s + 0.42) / tempo) : s, size: act.size))
            // Up and back enough for the club to pass over the ball.
            if act.kind == .practice { body = body.moved { $0 + Vector(-0.13, 0.03, 0) } }
            if act.kind == .whiff { body = body.moved { $0 + Vector(0, 0.06, 0) } }
            if s > act.watching {
                let settled = s - act.watching - 1.4
                body = Body.turned(body, by: -1.85 * ease((s - act.watching) / 0.6))
                if settled > 0 { body = Body.between(body, sized(Swing3D.address), ease(settled / 1.1)) }
            }
        }
        if act.hits, s > 0 {
            let height = spot.y + act.speed.y * s - 4.9 * s * s
            ball = s < 3 && height > -2.9 ? spot + Vector(act.speed.x * s, height - spot.y, act.speed.z * s) : nil
        }
        let away = ease((s - 0.35) / 0.4) * (1 - ease((s - act.watching) / 0.6))
        return Moment(body: body, ball: ball, looking: mix(simd_normalize(spot - body[.nose]), Vector(0, 0, -1), away))
    }

    private static func reaching(_ body: Body, by offset: Vector) -> Body {
        var body = body
        body.clubHead += offset
        for joint in [Joint.leftWrist, .rightWrist] { body.joints[joint]! += offset * 0.25 }
        for joint in [Joint.leftElbow, .rightElbow] { body.joints[joint]! += offset * 0.12 }
        return body
    }

    // MARK: Recording it, as the phone would

    /// Where the ball appears, before any tap error.
    var tap: Point {
        let spot = Vector(Swing3D.ball.x * looks.height, Swing3D.ball.y, Swing3D.ball.z * looks.height)
        return view.tap(leftHanded ? view.mirrored(spot) : spot)
    }

    func film(into folder: URL) throws {
        func file(_ name: String) -> URL { folder.appendingPathComponent(name) }
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        var tap = tap
        tap.x += tapError ?? 0
        let setup = PracticeSetup(side: view.side, leftHanded: leftHanded, ball: tapError == nil ? nil : tap)
        try JSONEncoder().encode(setup).write(to: file("setup.json"))
        try JSONEncoder().encode(traits).write(to: file("traits.json"))
        try listen(to: file("sound.levels"))

        let stage = Stage(view, place, golfer: looks, leftHanded: leftHanded, neighbor: neighbor?.looks, walker: walker?.looks)
        let picture = try MovingPicture(stage, file("Practice.mov"))
        let tracks = try Tracks(folder, ball: setup.ball)
        for frame in 0..<Int(duration * 60) {
            try autoreleasepool {
                stage.show(moment(at: Double(frame) / 60))
                tracks.add(try picture.take(at: frame), at: Double(frame) / 60)
            }
        }
        try tracks.finish()
        try picture.finish()
        // Written last, so it marks a finished film.
        try JSONEncoder().encode(shots).write(to: file("truth.json"))
    }

    /// Steady background noise with short cracks.
    private func listen(to url: URL) throws {
        let rate = 48_000.0
        var dice = Dice(state: seed)
        var samples = (0..<Int(duration * rate)).map { _ in Float.random(in: -0.01...0.01, using: &dice) }
        let own = zip(acts, starts).filter(\.0.hits).map { (time: $1 + Act.impact, loudness: $0.loudness) }
        for hit in own + otherHits {
            let start = Int(hit.time * rate), peak = 0.01 * pow(10, hit.loudness / 20)
            for i in 0..<Int(0.12 * rate) where start + i < samples.count {
                samples[start + i] += Float(Double.random(in: -peak...peak, using: &dice) * exp(-Double(i) / rate / 0.02))
            }
        }
        let meter = try SoundMeter(url: url)
        for start in stride(from: 0, to: samples.count, by: 1024) {
            meter.append(Array(samples[start..<min(samples.count, start + 1024)]), rate: rate, at: Double(start) / rate)
        }
    }
}

/// The pose and ball tracks the app writes while it records.
final class Tracks {
    private let detector = PoseDetector()
    private let log: BallLog?
    private let folder: URL
    private var poses = Data()
    private var next = 0.0

    init(_ folder: URL, ball: Point?) throws {
        self.folder = folder
        log = try ball.map { try BallLog(url: folder.appendingPathComponent("ball.track"), ball: $0) }
    }

    func add(_ image: CVPixelBuffer, at time: Double) {
        log?.offer(image, at: time)
        guard time >= next else { return }
        next = time + 0.095
        let row = [Float(time)] + detector.detect(image, at: time).points.flatMap { [Float($0?.x ?? .nan), Float($0?.y ?? .nan)] }
        row.withUnsafeBytes { poses.append(contentsOf: $0) }
    }

    func finish() throws { try poses.write(to: folder.appendingPathComponent("poses.track")) }
}

/// Draws the stage into the same kind of video the phone records.
final class MovingPicture {
    private static let width = 1080, height = 1920
    private let stage: Stage
    private let renderer: SCNRenderer
    private let queue: MTLCommandQueue
    private let smooth: MTLTexture
    private let depth: MTLTexture
    private let drawn: CVPixelBuffer
    private let target: MTLTexture
    private let transfer: VTPixelTransferSession
    private let writer: AVAssetWriter
    private let input: AVAssetWriterInput
    private let adaptor: AVAssetWriterInputPixelBufferAdaptor

    init(_ stage: Stage, _ url: URL) throws {
        self.stage = stage
        let device = MTLCreateSystemDefaultDevice()!
        renderer = SCNRenderer(device: device)
        renderer.scene = stage.scene
        renderer.pointOfView = stage.camera
        queue = device.makeCommandQueue()!
        func texture(_ format: MTLPixelFormat) -> MTLTexture {
            let kind = MTLTextureDescriptor.texture2DDescriptor(pixelFormat: format, width: Self.width, height: Self.height, mipmapped: false)
            kind.textureType = .type2DMultisample
            kind.sampleCount = 4
            kind.usage = .renderTarget
            kind.storageMode = .private
            return device.makeTexture(descriptor: kind)!
        }
        smooth = texture(.bgra8Unorm_srgb)
        depth = texture(.depth32Float)
        drawn = Self.buffer(kCVPixelFormatType_32BGRA)
        var cache: CVMetalTextureCache?
        CVMetalTextureCacheCreate(nil, nil, device, nil, &cache)
        var shared: CVMetalTexture?
        CVMetalTextureCacheCreateTextureFromImage(nil, cache!, drawn, nil, .bgra8Unorm_srgb, Self.width, Self.height, 0, &shared)
        target = CVMetalTextureGetTexture(shared!)!
        var session: VTPixelTransferSession?
        VTPixelTransferSessionCreate(allocator: nil, pixelTransferSessionOut: &session)
        transfer = session!

        try? FileManager.default.removeItem(at: url)
        writer = try AVAssetWriter(url: url, fileType: .mov)
        input = AVAssetWriterInput(mediaType: .video, outputSettings: [
            AVVideoCodecKey: AVVideoCodecType.hevc, AVVideoWidthKey: Self.width, AVVideoHeightKey: Self.height,
            AVVideoCompressionPropertiesKey: [AVVideoAverageBitRateKey: 8_000_000]
        ])
        adaptor = AVAssetWriterInputPixelBufferAdaptor(assetWriterInput: input, sourcePixelBufferAttributes: nil)
        writer.add(input)
        guard writer.startWriting() else { throw writer.error! }
        writer.startSession(atSourceTime: .zero)
    }

    private static func buffer(_ format: OSType) -> CVPixelBuffer {
        var buffer: CVPixelBuffer?
        CVPixelBufferCreate(nil, width, height, format, [
            kCVPixelBufferMetalCompatibilityKey: true, kCVPixelBufferIOSurfacePropertiesKey: [:] as CFDictionary
        ] as CFDictionary, &buffer)
        return buffer!
    }

    func take(at frame: Int) throws -> CVPixelBuffer {
        let pass = MTLRenderPassDescriptor()
        pass.colorAttachments[0].texture = smooth
        pass.colorAttachments[0].resolveTexture = target
        pass.colorAttachments[0].loadAction = .clear
        pass.colorAttachments[0].storeAction = .multisampleResolve
        pass.depthAttachment.texture = depth
        pass.depthAttachment.loadAction = .clear
        pass.depthAttachment.clearDepth = renderer.usesReverseZ ? 0 : 1
        let commands = queue.makeCommandBuffer()!
        renderer.render(atTime: Double(frame) / 60, viewport: CGRect(x: 0, y: 0, width: Self.width, height: Self.height),
                        commandBuffer: commands, passDescriptor: pass)
        commands.commit()
        commands.waitUntilCompleted()
        let image = Self.buffer(kCVPixelFormatType_420YpCbCr8BiPlanarVideoRange)
        VTPixelTransferSessionTransferImage(transfer, from: drawn, to: image)
        while !input.isReadyForMoreMediaData { usleep(500) }
        guard adaptor.append(image, withPresentationTime: CMTime(value: Int64(frame) * 10, timescale: 600)) else { throw writer.error! }
        return image
    }

    func finish() throws {
        input.markAsFinished()
        let done = DispatchSemaphore(value: 0)
        writer.finishWriting { done.signal() }
        done.wait()
        if writer.status != .completed { throw writer.error! }
    }
}
