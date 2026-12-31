import SceneKit

struct Paint {
    var red, green, blue: Double
    init(_ red: Double, _ green: Double, _ blue: Double) { (self.red, self.green, self.blue) = (red, green, blue) }

    func material(glow: Double = 0) -> SCNMaterial {
        let material = SCNMaterial()
        material.lightingModel = .lambert
        let color = CGColor(srgbRed: red, green: green, blue: blue, alpha: 1)
        material.diffuse.contents = color
        if glow > 0 {
            material.emission.contents = color
            material.emission.intensity = glow
        }
        return material
    }
}

/// How one person looks. The defaults resemble the golfer in the real recordings.
struct Looks {
    var height = 1.0
    var girth = 1.0
    var skin = Paint(0.78, 0.56, 0.44)
    var shirt = Paint(0.80, 0.74, 0.68)
    var stripes: Paint? = Paint(0.10, 0.11, 0.16)
    var trousers = Paint(0.23, 0.23, 0.24)
    var hair = Paint(0.10, 0.11, 0.16)
    var shoes = Paint(0.10, 0.11, 0.16)
}

/// The bay, the light and the picture quality. The defaults are a covered bay at night.
struct Place {
    var night = true
    var lamp = Vector(-0.55, 2.75, -0.52)
    var lampLight = 1400.0
    var fillLight = 420.0
    var softness = 9.0
    var grain = 0.22
    var mat = Paint(0.48, 0.45, 0.23)
    var floor = Paint(0.62, 0.48, 0.40)
    var ball = Paint(0.88, 0.87, 0.84)
    /// Other balls lying around, as offsets from the ball that is played.
    var spareBalls: [Vector] = []

    static let daylight = Place(night: false, lamp: Vector(-0.5, 5, 1.5), lampLight: 700, fillLight: 600, grain: 0.05)
}

private extension SCNNode {
    @discardableResult func add(_ geometry: SCNGeometry, _ material: SCNMaterial, at place: Vector = .zero) -> SCNNode {
        geometry.materials = [material]
        let node = SCNNode(geometry: geometry)
        node.simdPosition = SIMD3<Float>(place)
        addChildNode(node)
        return node
    }
}

/// One person with a club.
final class Figure {
    let node = SCNNode()
    private var bones: [(node: SCNNode, from: (Body) -> Vector, to: (Body) -> Vector)] = []
    private var lumps: [(node: SCNNode, place: (Body) -> Vector)] = []
    private var slices: [(node: SCNNode, share: Double)] = []
    private let head = SCNNode()
    private let clubFace: SCNNode

    init(_ looks: Looks, hasClub: Bool = true) {
        let skin = looks.skin.material(), shirt = looks.shirt.material(), stripes = (looks.stripes ?? looks.shirt).material()
        let trousers = looks.trousers.material(), hair = looks.hair.material(), shoes = looks.shoes.material()
        let sole = Paint(0.72, 0.42, 0.22).material(), wide = looks.girth
        clubFace = node.add(SCNBox(width: 0.085, height: 0.05, length: 0.025, chamferRadius: 0), Paint(0.35, 0.36, 0.38).material())
        clubFace.isHidden = !hasClub
        func bone(_ from: @escaping (Body) -> Vector, _ to: @escaping (Body) -> Vector, _ thick: Double, _ thin: Double, _ material: SCNMaterial) {
            bones.append((node.add(SCNCone(topRadius: thin * wide, bottomRadius: thick * wide, height: 1), material), from, to))
            lumps.append((node.add(SCNSphere(radius: thin * wide), material), to))
            lumps.append((node.add(SCNSphere(radius: thick * wide), material), from))
        }
        for (hip, knee, ankle, shoulder, elbow, wrist) in [
            (Joint.leftHip, Joint.leftKnee, Joint.leftAnkle, Joint.leftShoulder, Joint.leftElbow, Joint.leftWrist),
            (.rightHip, .rightKnee, .rightAnkle, .rightShoulder, .rightElbow, .rightWrist)
        ] {
            bone({ $0[hip] }, { $0[knee] }, 0.095, 0.07, trousers)
            bone({ $0[knee] }, { $0[ankle] }, 0.07, 0.055, trousers)
            bone({ $0[shoulder] }, { $0[elbow] }, 0.072, 0.056, shirt)
            bone({ $0[elbow] }, { mix($0[elbow], $0[wrist], 0.85) }, 0.056, 0.042, shirt)
            lumps.append((node.add(SCNSphere(radius: 0.045), skin), { $0[wrist] }))
            bones.append((node.add(SCNCone(topRadius: 0.04, bottomRadius: 0.05, height: 1), shoes),
                          { $0[ankle] - Vector(0.06, 0.05, 0) }, { Self.toe($0, ankle) }))
            bones.append((node.add(SCNCone(topRadius: 0.035, bottomRadius: 0.042, height: 1), sole),
                          { $0[ankle] - Vector(0.06, 0.072, 0) }, { Self.toe($0, ankle) - Vector(0, 0.02, 0) }))
        }
        for i in 0...10 {
            let striped = i == 6 || i == 8
            let half = [0.165, 0.165, 0.16, 0.158, 0.16, 0.168, 0.178, 0.186, 0.188, 0.175, 0.13][i] * wide
            let slice = node.add(SCNSphere(radius: 1), i == 0 ? trousers : striped ? stripes : shirt)
            slice.simdScale = SIMD3(Float(half), striped && looks.stripes != nil ? 0.03 : 0.062, Float(0.118 * wide))
            slices.append((slice, Double(i) / 10))
        }
        bones.append((node.add(SCNCylinder(radius: 0.05, height: 1), skin),
                      { mix($0[.leftShoulder], $0[.rightShoulder], 0.5) }, { $0[.nose] }))
        node.addChildNode(head)
        head.add(SCNSphere(radius: 1), skin).simdScale = SIMD3(0.076, 0.112, 0.092)
        head.add(SCNSphere(radius: 1), hair, at: Vector(0, 0.045, 0.03)).simdScale = SIMD3(0.082, 0.082, 0.082)
        head.add(SCNSphere(radius: 1), skin, at: Vector(0, -0.01, -0.095)).simdScale = SIMD3(0.013, 0.02, 0.018)
        for side in [-1.0, 1] {
            head.add(SCNSphere(radius: 1), skin, at: Vector(side * 0.08, -0.005, 0.01)).simdScale = SIMD3(0.012, 0.03, 0.02)
            head.add(SCNSphere(radius: 1), hair, at: Vector(side * 0.032, 0.012, -0.082)).simdScale = SIMD3(0.012, 0.007, 0.01)
        }
        if hasClub {
            bones.append((node.add(SCNCylinder(radius: 0.008, height: 1), Paint(0.55, 0.55, 0.56).material()), { $0.grip }, { $0.clubHead }))
        }
    }

    private static func toe(_ body: Body, _ ankle: Joint) -> Vector {
        // The back foot rolls onto its toe once the hips have turned to the target.
        let across = body[.rightHip] - body[.leftHip]
        let ahead = simd_normalize(Vector(across.z, 0, -across.x))
        return body[ankle] + ahead * 0.17 - Vector(0, 0.055, 0)
    }

    func show(_ body: Body, looking: Vector) {
        for (node, from, to) in bones { Self.stretch(node, from(body), to(body)) }
        for (node, place) in lumps { node.simdPosition = SIMD3<Float>(place(body)) }
        let hips = mix(body[.leftHip], body[.rightHip], 0.5), shoulders = mix(body[.leftShoulder], body[.rightShoulder], 0.5)
        for (node, share) in slices {
            let across = simd_normalize(mix(body[.rightHip] - body[.leftHip], body[.rightShoulder] - body[.leftShoulder], share))
            let up = simd_normalize(shoulders - hips), out = simd_normalize(simd_cross(across, up))
            node.simdPosition = SIMD3<Float>(mix(hips, shoulders, share))
            node.simdOrientation = simd_quatf(simd_float3x3(SIMD3<Float>(across), SIMD3<Float>(simd_cross(out, across)), SIMD3<Float>(out)))
        }
        head.simdPosition = SIMD3<Float>(body[.nose])
        head.simdLook(at: SIMD3<Float>(body[.nose] + looking))
        clubFace.simdPosition = SIMD3<Float>(body.clubHead)
        clubFace.simdLook(at: SIMD3<Float>(body.clubHead + Vector(0, 0, -1)))
    }

    private static func stretch(_ node: SCNNode, _ from: Vector, _ to: Vector) {
        let bone = SIMD3<Float>(to - from), length = max(simd_length(bone), 0.001)
        node.simdPosition = SIMD3<Float>(mix(from, to, 0.5))
        node.simdScale = SIMD3(1, length, 1)
        node.simdOrientation = simd_quatf(from: SIMD3(0, 1, 0), to: bone / length)
    }
}

final class Stage {
    let scene = SCNScene()
    let camera = SCNNode()
    private let view: Camera
    private let ball: SCNNode
    private let golfer: Figure
    private let neighbor: Figure?
    private let walker: Figure?

    init(_ view: Camera, _ place: Place, golfer looks: Looks, leftHanded: Bool, neighbor: Looks?, walker: Looks?) {
        self.view = view
        // Left-handed is the mirror image.
        let world = SCNNode()
        if leftHanded {
            world.simdScale = view.side == .downTheLine ? SIMD3(-1, 1, 1) : SIMD3(1, 1, -1)
            world.simdPosition = SIMD3<Float>(view.mirrored(.zero))
        }
        scene.rootNode.addChildNode(world)
        golfer = Figure(looks)
        world.addChildNode(golfer.node)
        self.neighbor = neighbor.map { Figure($0) }
        self.walker = walker.map { Figure($0, hasClub: false) }
        ball = world.add(SCNSphere(radius: 0.0214), place.ball.material())
        for figure in [self.neighbor, self.walker] { figure.map { scene.rootNode.addChildNode($0.node) } }
        for spare in place.spareBalls { world.add(SCNSphere(radius: 0.0214), place.ball.material(), at: Swing3D.ball + spare) }
        Self.build(place, in: world)
        light(place)

        scene.background.contents = place.night ? CGColor(srgbRed: 0.07, green: 0.07, blue: 0.11, alpha: 1)
            : CGColor(srgbRed: 0.62, green: 0.74, blue: 0.88, alpha: 1)
        camera.camera = SCNCamera()
        camera.camera!.fieldOfView = view.verticalView
        camera.camera!.projectionDirection = .vertical
        camera.camera!.zNear = 0.1
        camera.camera!.zFar = 400
        camera.camera!.grainIntensity = place.grain
        scene.rootNode.addChildNode(camera)
        aim(shake: .zero)
    }

    private static func build(_ place: Place, in bay: SCNNode) {
        func box(_ width: Double, _ height: Double, _ length: Double) -> SCNBox {
            SCNBox(width: width, height: height, length: length, chamferRadius: 0)
        }
        bay.add(box(14, 0.02, 9), place.floor.material(), at: Vector(0, -0.04, 1.5))
        bay.add(box(1.9, 0.03, 1.75), place.mat.material(), at: Vector(0.75, -0.015, 0.05))
        bay.add(box(14, 0.05, 0.06), Paint(0.9, 0.62, 0.1).material(), at: Vector(0, -0.02, -3))
        bay.add(box(400, 0.02, 300), Paint(0.13, 0.30, 0.22).material(glow: place.night ? 0.35 : 0.8), at: Vector(0, -3, -153))
        bay.add(box(14, 0.1, 9), Paint(0.12, 0.12, 0.14).material(), at: Vector(0, 2.9, 1.5)).castsShadow = false
        bay.add(SCNCylinder(radius: 0.012, height: 0.045), Paint(0.9, 0.88, 0.75).material(), at: Swing3D.ball + Vector(0.13, 0.01, 0))
        for i in 0..<14 {
            let side = i % 2 == 0 ? -1.0 : 1.0, far = -25.0 - Double(i) * 9
            bay.add(SCNCylinder(radius: 0.15, height: 30), Paint(0.5, 0.55, 0.62).material(glow: 0.6), at: Vector(side * 32, 9, far))
        }
        var dice = Dice(state: 7)
        for _ in 0..<500 {
            let spot = Vector(.random(in: -30...30, using: &dice), -2.95, .random(in: -120 ... -8, using: &dice))
            bay.add(SCNSphere(radius: 0.05), Paint(0.8, 0.85, 0.85).material(glow: 0.5), at: spot)
        }
    }

    private func light(_ place: Place) {
        let lamp = SCNNode(), light = SCNLight()
        lamp.light = light
        light.type = place.night ? .spot : .directional
        light.intensity = place.lampLight
        light.color = place.night ? CGColor(srgbRed: 1, green: 0.86, blue: 0.70, alpha: 1) : CGColor(gray: 1, alpha: 1)
        light.castsShadow = true
        light.shadowMode = .forward
        light.shadowMapSize = CGSize(width: 2048, height: 2048)
        light.shadowSampleCount = 16
        light.shadowRadius = place.softness
        light.shadowColor = CGColor(gray: 0, alpha: place.night ? 0.95 : 0.6)
        light.orthographicScale = 4
        if place.night {
            // The lamp hangs close by, so the shadow is large and sweeps over the ball as the golfer swings through.
            light.spotInnerAngle = 150
            light.spotOuterAngle = 160
            light.zNear = 0.3
            light.zFar = 12
        }
        lamp.simdPosition = SIMD3<Float>(place.lamp)
        lamp.simdLook(at: SIMD3(0.5, 0, 0))
        scene.rootNode.addChildNode(lamp)
        let fill = SCNNode()
        fill.light = SCNLight()
        fill.light!.type = .ambient
        fill.light!.intensity = place.fillLight
        scene.rootNode.addChildNode(fill)
    }

    private func aim(shake: Vector) {
        camera.simdPosition = SIMD3<Float>(view.position)
        camera.simdLook(at: SIMD3<Float>(view.position + view.direction + shake))
    }

    func show(_ now: Moment) {
        SCNTransaction.begin()
        SCNTransaction.disableActions = true
        // Nothing runs a run loop here, so the changes must be handed over by hand.
        defer {
            SCNTransaction.commit()
            SCNTransaction.flush()
        }
        golfer.show(now.body, looking: now.looking)
        now.neighbor.map { neighbor?.show($0, looking: Vector(0.3, -0.6, 0)) }
        now.walker.map { walker?.show($0.body, looking: $0.looking) }
        walker?.node.isHidden = now.walker == nil
        ball.isHidden = now.ball == nil
        if let place = now.ball { ball.simdPosition = SIMD3<Float>(place) }
        aim(shake: now.shake)
    }
}
