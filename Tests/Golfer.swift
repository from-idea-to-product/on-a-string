import SceneKit

typealias Vector = SIMD3<Double>

func mix(_ a: Vector, _ b: Vector, _ share: Double) -> Vector { a + (b - a) * share }
func ease(_ x: Double) -> Double { let x = min(1, max(0, x)); return x * x * (3 - 2 * x) }

/// Meters. The target is towards -z, the ball lies towards +x, y points up. A right-handed golfer.
struct Body {
    var joints: [Joint: Vector]
    var clubHead: Vector

    subscript(_ joint: Joint) -> Vector { joints[joint]! }
    var grip: Vector { mix(self[.leftWrist], self[.rightWrist], 0.5) }

    func moved(_ change: (Vector) -> Vector) -> Body { Body(joints: joints.mapValues(change), clubHead: change(clubHead)) }

    static func between(_ a: Body, _ b: Body, _ share: Double) -> Body {
        Body(joints: a.joints.merging(b.joints) { mix($0, $1, share) }, clubHead: mix(a.clubHead, b.clubHead, share))
    }

    static func turned(_ body: Body, by angle: Double, step: Vector = .zero) -> Body {
        let center = mix(body[.leftHip], body[.rightHip], 0.5)
        return body.moved { point in
            let p = point - center
            return center + step + Vector(p.x * cos(angle) + p.z * sin(angle), p.y, -p.x * sin(angle) + p.z * cos(angle))
        }
    }
}

/// The typical swing of 100 real ones filmed from behind: where each joint appears in the picture, in frame
/// widths. Known bone lengths give the distance from the camera, `lean` says which end is closer to the target.
enum Swing3D {
    static let ball = Vector(0.95, 0.021, 0.1)

    private struct Key {
        let time: Double
        let hips, shoulders, knees, ankles, elbows, wrists: [(Double, Double)]
        let head: (Double, Double)
        let club: (Double, Double)
        /// Towards the target: left hip, left shoulder, left elbow, right elbow, hands, club.
        let lean: [Double]
    }

    // Left first, then right.
    private static let keys: [Key] = [
        Key(time: -1.6, hips: [(0.35, 0.68), (0.32, 0.67)], shoulders: [(0.47, 0.84), (0.44, 0.84)],
            knees: [(0.39, 0.53), (0.36, 0.51)], ankles: [(0.37, 0.38), (0.35, 0.33)],
            elbows: [(0.46, 0.74), (0.44, 0.73)], wrists: [(0.48, 0.655), (0.48, 0.64)],
            head: (0.54, 0.88), club: (0.715, 0.315), lean: [1, 1, -0.4, 0.4, 0, 0]),
        Key(time: -1.2, hips: [(0.38, 0.68), (0.32, 0.68)], shoulders: [(0.48, 0.83), (0.42, 0.86)],
            knees: [(0.41, 0.53), (0.36, 0.51)], ankles: [(0.37, 0.38), (0.35, 0.33)],
            elbows: [(0.45, 0.76), (0.37, 0.78)], wrists: [(0.41, 0.73), (0.39, 0.73)],
            head: (0.54, 0.89), club: (0.14, 0.92), lean: [1, 0.8, -1, -0.6, -0.7, -0.4]),
        Key(time: -0.6, hips: [(0.39, 0.67), (0.32, 0.69)], shoulders: [(0.49, 0.83), (0.39, 0.89)],
            knees: [(0.42, 0.53), (0.35, 0.51)], ankles: [(0.38, 0.385), (0.35, 0.33)],
            elbows: [(0.45, 0.80), (0.31, 0.84)], wrists: [(0.37, 0.87), (0.34, 0.88)],
            head: (0.545, 0.90), club: (0.24, 1.07), lean: [1, 0.4, -1, -0.4, -0.3, 1]),
        Key(time: -0.42, hips: [(0.39, 0.67), (0.32, 0.68)], shoulders: [(0.49, 0.83), (0.39, 0.89)],
            knees: [(0.42, 0.53), (0.35, 0.51)], ankles: [(0.38, 0.385), (0.35, 0.33)],
            elbows: [(0.44, 0.81), (0.31, 0.84)], wrists: [(0.37, 0.89), (0.34, 0.89)],
            head: (0.545, 0.90), club: (0.25, 1.08), lean: [1, 0.4, -1, -0.4, -0.3, 1]),
        Key(time: -0.2, hips: [(0.39, 0.67), (0.34, 0.69)], shoulders: [(0.49, 0.83), (0.41, 0.87)],
            knees: [(0.40, 0.53), (0.37, 0.52)], ankles: [(0.38, 0.38), (0.35, 0.33)],
            elbows: [(0.48, 0.76), (0.35, 0.80)], wrists: [(0.46, 0.79), (0.44, 0.78)],
            head: (0.545, 0.885), club: (0.20, 0.98), lean: [1, 0.7, -1, -0.4, -0.5, -1]),
        Key(time: -0.1, hips: [(0.37, 0.70), (0.35, 0.70)], shoulders: [(0.49, 0.84), (0.44, 0.84)],
            knees: [(0.38, 0.54), (0.40, 0.53)], ankles: [(0.38, 0.385), (0.36, 0.35)],
            elbows: [(0.49, 0.74), (0.40, 0.73)], wrists: [(0.51, 0.70), (0.48, 0.68)],
            head: (0.55, 0.875), club: (0.38, 0.45), lean: [1, 1, -0.6, 0.5, -0.4, -1]),
        Key(time: 0, hips: [(0.35, 0.71), (0.36, 0.69)], shoulders: [(0.47, 0.86), (0.46, 0.81)],
            knees: [(0.36, 0.54), (0.40, 0.53)], ankles: [(0.37, 0.39), (0.38, 0.36)],
            elbows: [(0.48, 0.745), (0.46, 0.70)], wrists: [(0.50, 0.66), (0.49, 0.64)],
            head: (0.55, 0.87), club: (0.727, 0.315), lean: [1, 1, 0.3, 1, 0, 0]),
        Key(time: 0.1, hips: [(0.33, 0.70), (0.38, 0.68)], shoulders: [(0.45, 0.88), (0.48, 0.81)],
            knees: [(0.36, 0.53), (0.40, 0.52)], ankles: [(0.37, 0.39), (0.39, 0.37)],
            elbows: [(0.42, 0.79), (0.45, 0.73)], wrists: [(0.41, 0.74), (0.43, 0.72)],
            head: (0.55, 0.87), club: (0.30, 0.86), lean: [1, 1, 1, 1, 0.8, 1]),
        Key(time: 0.25, hips: [(0.325, 0.71), (0.395, 0.68)], shoulders: [(0.43, 0.905), (0.50, 0.83)],
            knees: [(0.35, 0.54), (0.415, 0.525)], ankles: [(0.365, 0.385), (0.415, 0.38)],
            elbows: [(0.34, 0.87), (0.44, 0.80)], wrists: [(0.36, 0.86), (0.38, 0.86)],
            head: (0.54, 0.91), club: (0.43, 1.12), lean: [0.8, 0.8, 0.5, 1, 0.5, 0.6]),
        Key(time: 0.6, hips: [(0.355, 0.71), (0.43, 0.70)], shoulders: [(0.42, 0.91), (0.49, 0.89)],
            knees: [(0.35, 0.54), (0.42, 0.535)], ankles: [(0.37, 0.385), (0.44, 0.385)],
            elbows: [(0.335, 0.90), (0.43, 0.91)], wrists: [(0.36, 0.95), (0.38, 0.94)],
            head: (0.48, 0.955), club: (0.68, 0.84), lean: [-0.6, -0.5, 0.8, 1, 0.3, -0.6]),
        Key(time: 1.3, hips: [(0.35, 0.71), (0.42, 0.70)], shoulders: [(0.39, 0.91), (0.47, 0.89)],
            knees: [(0.36, 0.54), (0.43, 0.53)], ankles: [(0.37, 0.39), (0.42, 0.38)],
            elbows: [(0.32, 0.89), (0.45, 0.88)], wrists: [(0.36, 0.94), (0.40, 0.94)],
            head: (0.46, 0.97), club: (0.66, 0.88), lean: [-0.5, -0.5, 0.8, 1, 0.3, -0.6]),
        Key(time: 2.0, hips: [(0.36, 0.71), (0.435, 0.70)], shoulders: [(0.375, 0.90), (0.475, 0.89)],
            knees: [(0.37, 0.54), (0.43, 0.53)], ankles: [(0.37, 0.39), (0.42, 0.38)],
            elbows: [(0.34, 0.80), (0.48, 0.79)], wrists: [(0.39, 0.77), (0.41, 0.76)],
            head: (0.44, 0.98), club: (0.45, 1.13), lean: [-0.2, -0.2, 0.4, 0.4, 1, 0.4])
    ]

    private static let bodies = keys.map(solve)

    /// `size` is 1 for a full swing, about a third for a chip.
    static func body(at time: Double, size: Double = 1) -> Body {
        var body = full(at: time)
        guard size < 1 else { return body }
        body = Body.between(address, body, time < 0 ? size : size + (1 - size) * ease((time - 0.8) / 1.5) * 0.9)
        body.clubHead = body.grip + simd_normalize(body.clubHead - body.grip) * clubLength
        return body
    }

    private static func full(at time: Double) -> Body {
        guard let next = keys.firstIndex(where: { $0.time > time }) else { return bodies.last! }
        guard next > 0 else { return bodies[0] }
        let a = keys[next - 1], b = keys[next], share = (time - a.time) / (b.time - a.time)
        // Hands and club keep their speed through the ball. Everything else stops and starts gently.
        let through = (-0.2...0.25).contains(time)
        var body = Body.between(bodies[next - 1], bodies[next], through ? share : ease(share))
        body.clubHead = body.grip + simd_normalize(body.clubHead - body.grip) * clubLength
        return body
    }

    static let address = bodies[0]
    static let watching = bodies.last!
    private static let clubLength = 1.02

    /// Follows each bone out from the hips. Each is as long as a real one, so what the picture does not
    /// show of its length must point away from or towards the camera.
    private static func solve(_ key: Key) -> Body {
        // The weight moves onto the front foot through the ball.
        let ahead = -0.2 * ease((key.time + 0.03) / 0.16)
        func along(_ from: Vector, _ picture: (Double, Double), _ length: Double, _ lean: Double) -> Vector {
            let flat = Camera.behind.point(picture, depth: from.z)
            let across = flat - from
            let seen = simd_length(across)
            if seen >= length { return from + across / seen * length }
            let hidden = (length * length - seen * seen).squareRoot() * min(1, abs(lean))
            let depth = from.z + (lean < 0 ? hidden : -hidden)
            let there = Camera.behind.point(picture, depth: depth) - from
            return from + simd_normalize(there) * length
        }
        func pair(_ pictures: [(Double, Double)], around z: Double, width: Double, lean: Double) -> [Vector] {
            let left = Camera.behind.point(pictures[0], depth: z), right = Camera.behind.point(pictures[1], depth: z)
            let middle = mix(left, right, 0.5), across = left - right
            let hidden = max(0, width * width - simd_length_squared(across)).squareRoot() * lean
            let half = simd_normalize(across + Vector(0, 0, -hidden)) * width / 2
            return [middle + half, middle - half]
        }
        let hip = pair(key.hips, around: ahead, width: 0.27, lean: key.lean[0])
        let shoulder = pair(key.shoulders, around: ahead, width: 0.38, lean: key.lean[1])
        let ankle = key.ankles.enumerated().map { i, picture in Camera.behind.point(picture, depth: i == 0 ? -0.2 : 0.2) }
        let knee = key.knees.enumerated().map { i, picture in
            Camera.behind.point(picture, depth: (hip[i].z + ankle[i].z) / 2)
        }
        let elbow = [along(shoulder[0], key.elbows[0], 0.29, key.lean[2]), along(shoulder[1], key.elbows[1], 0.29, key.lean[3])]
        let reach = [along(elbow[0], key.wrists[0], 0.26, key.lean[4]), along(elbow[1], key.wrists[1], 0.26, key.lean[4])]
        // Both hands hold the same grip.
        let grip = mix(reach[0], reach[1], 0.5), apart = reach[0] - reach[1]
        let hold = apart / max(0.09, simd_length(apart)) * 0.045
        let head = Camera.behind.point(key.head, depth: (shoulder[0].z + shoulder[1].z) / 2)
        let hands = grip
        let club = key.time == 0 || key.time < -1.5 ? ball + Vector(-0.02, 0.02, 0.03) : along(hands, key.club, clubLength, key.lean[5])
        return Body(joints: [
            .leftHip: hip[0], .rightHip: hip[1], .leftShoulder: shoulder[0], .rightShoulder: shoulder[1],
            .leftKnee: knee[0], .rightKnee: knee[1], .leftAnkle: ankle[0], .rightAnkle: ankle[1],
            .leftElbow: elbow[0], .rightElbow: elbow[1], .leftWrist: grip + hold, .rightWrist: grip - hold, .nose: head
        ], clubHead: club)
    }
}

/// The phone on its stand.
struct Camera {
    var side = CameraSide.downTheLine
    var position: Vector
    /// Level. The tilt comes on top.
    var forward: Vector
    var tilt = 6.9 * .pi / 180
    var verticalView = 66.0

    /// Down the target line, 3.4 m away, as in the real recordings.
    static let behind = Camera(position: Vector(0.42, 0.99, 3.4), forward: Vector(0, 0, -1))
    /// Facing the golfer, from behind the ball.
    static let facing = Camera(side: .faceOn, position: Vector(3.5, 0.99, 0), forward: Vector(-1, 0, 0))

    /// Standing at `position`, with `place` in the middle of the picture.
    static func looking(from position: Vector, at place: Vector, side: CameraSide, verticalView: Double) -> Camera {
        let ray = place - position, level = Vector(ray.x, 0, ray.z)
        return Camera(side: side, position: position, forward: simd_normalize(level),
                      tilt: atan2(ray.y, simd_length(level)), verticalView: verticalView)
    }

    /// Where a left-handed golfer has what a right-handed one has at `place`.
    func mirrored(_ place: Vector) -> Vector {
        side == .downTheLine ? Vector(0.84 - place.x, place.y, place.z) : Vector(place.x, place.y, -place.z)
    }

    private var focal: Double { 8.0 / 9 / tan(verticalView * .pi / 360) }
    private var right: Vector { simd_cross(forward, Vector(0, 1, 0)) }
    private var up: Vector { Vector(0, cos(tilt), 0) - forward * sin(tilt) }
    var direction: Vector { forward * cos(tilt) + Vector(0, sin(tilt), 0) }

    /// The place seen at this point of the picture, given in frame widths from the bottom left.
    func point(_ picture: (Double, Double), depth z: Double) -> Vector {
        let ray = direction + right * ((picture.0 - 0.5) / focal) + up * ((picture.1 - 8.0 / 9) / focal)
        return position + ray * ((z - position.z) / ray.z)
    }

    /// Fractions of the frame from the top left, as the golfer would tap it.
    func tap(_ place: Vector) -> Point {
        let ray = place - position, far = simd_dot(ray, direction)
        return Point(x: 0.5 + simd_dot(ray, right) / far * focal, y: 0.5 - simd_dot(ray, up) / far * focal * 9 / 16)
    }
}
