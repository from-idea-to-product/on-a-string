import CoreMedia
import Vision

enum Joint: Int, CaseIterable {
    case nose, leftEar, rightEar, leftShoulder, rightShoulder, leftElbow, rightElbow, leftWrist, rightWrist
    case leftHip, rightHip, leftKnee, rightKnee, leftAnkle, rightAnkle

    var vision: VNHumanBodyPoseObservation.JointName {
        switch self {
        case .nose: return .nose
        case .leftEar: return .leftEar
        case .rightEar: return .rightEar
        case .leftShoulder: return .leftShoulder
        case .rightShoulder: return .rightShoulder
        case .leftElbow: return .leftElbow
        case .rightElbow: return .rightElbow
        case .leftWrist: return .leftWrist
        case .rightWrist: return .rightWrist
        case .leftHip: return .leftHip
        case .rightHip: return .rightHip
        case .leftKnee: return .leftKnee
        case .rightKnee: return .rightKnee
        case .leftAnkle: return .leftAnkle
        case .rightAnkle: return .rightAnkle
        }
    }

    static let bones: [(Joint, Joint)] = [
        (.leftShoulder, .rightShoulder), (.leftHip, .rightHip),
        (.leftShoulder, .leftHip), (.rightShoulder, .rightHip),
        (.leftShoulder, .leftElbow), (.leftElbow, .leftWrist),
        (.rightShoulder, .rightElbow), (.rightElbow, .rightWrist),
        (.leftHip, .leftKnee), (.leftKnee, .leftAnkle),
        (.rightHip, .rightKnee), (.rightKnee, .rightAnkle)
    ]
}

struct Point: Codable {
    var x: Double
    var y: Double
    static func - (a: Point, b: Point) -> Point { Point(x: a.x - b.x, y: a.y - b.y) }
    var length: Double { (x * x + y * y).squareRoot() }

    static func mean(_ points: [Point?]) -> Point? {
        let known = points.compactMap { $0 }
        guard !known.isEmpty else { return nil }
        return Point(x: known.map(\.x).reduce(0, +) / Double(known.count),
                     y: known.map(\.y).reduce(0, +) / Double(known.count))
    }
}

/// Both axes are in frame widths, y points up, so distances and angles are true to the picture.
struct Pose: Codable {
    let time: Double
    private(set) var points: [Point?]

    init(time: Double, points: [Point?] = Array(repeating: nil, count: Joint.allCases.count)) {
        self.time = time
        self.points = points
    }

    subscript(_ joint: Joint) -> Point? { points[joint.rawValue] }

    var hands: Point? { Point.mean([self[.leftWrist], self[.rightWrist]]) }
    var hips: Point? { Point.mean([self[.leftHip], self[.rightHip]]) }
    var shoulders: Point? { Point.mean([self[.leftShoulder], self[.rightShoulder]]) }
    var head: Point? { Point.mean([self[.leftEar], self[.rightEar]]) ?? self[.nose] }
    var torso: Double? {
        guard let hips, let shoulders else { return nil }
        return (shoulders - hips).length
    }
    /// How far apart the hips look, in torso lengths. It changes as the golfer turns.
    var turn: Double? {
        guard let left = self[.leftHip], let right = self[.rightHip], let torso, torso > 0.02 else { return nil }
        return (right.x - left.x) / torso
    }
}

/// Where the golfer stood and how big they looked over the whole practice.
struct Stance {
    let size: Double
    let hips: Point?

    init(_ poses: [Pose] = []) {
        size = poses.compactMap(\.torso).median ?? 0
        let hips = poses.compactMap(\.hips)
        self.hips = hips.map(\.x).median.flatMap { x in hips.map(\.y).median.map { Point(x: x, y: $0) } }
    }
}

/// Follows the golfer, who stands closest to the phone and so looks biggest. When they are briefly
/// not recognised, someone smaller in the background must not take their place.
final class PoseDetector {
    private let request = VNDetectHumanBodyPoseRequest()
    private var size: Double
    private var anchor: Point?

    init(following stance: Stance = Stance()) {
        size = stance.size
        anchor = stance.hips
    }

    func detect(_ image: CVPixelBuffer, at time: Double) -> Pose {
        try? VNImageRequestHandler(cvPixelBuffer: image).perform([request])
        let aspect = Double(CVPixelBufferGetHeight(image)) / Double(CVPixelBufferGetWidth(image))
        let people = (request.results ?? []).map { Self.pose($0, aspect: aspect, time: time) }
        size = max(size * 0.999, people.compactMap(\.torso).max() ?? 0)
        let golfer = people.filter { ($0.torso ?? 0) > size * 0.7 }.min { distance($0) < distance($1) }
        if let hips = golfer?.hips { anchor = hips }
        return golfer ?? Pose(time: time)
    }

    private func distance(_ pose: Pose) -> Double {
        guard let hips = pose.hips else { return .infinity }
        return (hips - (anchor ?? Point(x: 0.5, y: hips.y))).length
    }

    private static func pose(_ person: VNHumanBodyPoseObservation, aspect: Double, time: Double) -> Pose {
        let known = (try? person.recognizedPoints(.all)) ?? [:]
        return Pose(time: time, points: Joint.allCases.map { joint in
            guard let point = known[joint.vision], point.confidence > 0.2 else { return nil }
            return Point(x: point.x, y: point.y * aspect)
        })
    }
}

/// A light pose track made while recording, so the full video need not be scanned afterwards.
final class PoseLog {
    private static let width = 1 + Joint.allCases.count * 2
    private static let interval = 0.1
    private let queue = DispatchQueue(label: "FairwayPair.pose", qos: .utility)
    private let idle = DispatchSemaphore(value: 1)
    private let detector = PoseDetector()
    private let file: FileHandle
    private var next = 0.0

    init(url: URL) throws {
        try Data().write(to: url)
        file = try FileHandle(forWritingTo: url)
    }

    deinit { try? file.close() }

    /// Skips the frame when the previous one is still being read, so recording never waits.
    func offer(_ buffer: CMSampleBuffer, at seconds: Double) {
        guard seconds >= next, let image = CMSampleBufferGetImageBuffer(buffer),
              idle.wait(timeout: .now()) == .success else { return }
        let hot = ProcessInfo.processInfo.thermalState.rawValue >= ProcessInfo.ThermalState.serious.rawValue
        next = seconds + (hot ? Self.interval * 2 : Self.interval)
        queue.async { [self] in
            defer { idle.signal() }
            let pose = detector.detect(image, at: seconds)
            let row = [Float(seconds)] + pose.points.flatMap { [Float($0?.x ?? .nan), Float($0?.y ?? .nan)] }
            try? row.withUnsafeBytes { try file.write(contentsOf: $0) }
        }
    }

    static func load(_ url: URL) -> [Pose] {
        guard let data = try? Data(contentsOf: url) else { return [] }
        let values = data.withUnsafeBytes { raw in
            (0..<raw.count / 4).map { raw.loadUnaligned(fromByteOffset: $0 * 4, as: Float.self) }
        }
        return (0..<values.count / width).map { row in
            let base = row * width
            return Pose(time: Double(values[base]), points: Joint.allCases.map { joint in
                let x = values[base + 1 + joint.rawValue * 2], y = values[base + 2 + joint.rawValue * 2]
                return x.isNaN || y.isNaN ? nil : Point(x: Double(x), y: Double(y))
            })
        }
    }
}
