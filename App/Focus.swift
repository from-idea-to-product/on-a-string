import SwiftUI

/// Where the golfer stands in the picture, found from the joints of all shots filmed from the same place.
struct Focus {
    private(set) var body = CGRect(x: 0, y: 0, width: 1, height: 1)
    /// Leaves room for the club and the ball.
    private(set) var stage = CGRect(x: 0, y: 0, width: 1, height: 1)
    /// The same for a picture half as wide, next to another one.
    private(set) var pair = CGRect(x: 0, y: 0, width: 1, height: 1)
    /// How much of the picture's height the golfer takes.
    private(set) var height: CGFloat = 1
    private let outlines: [UUID: CGRect]
    private let ball: Point?

    init(_ swings: [Swing] = [], ball: Point? = nil) {
        let seen = swings.filter { $0.state == .kept }.compactMap { swing in swing.motion?.outline.map { (swing.id, $0) } }
        self.init(Dictionary(seen) { first, _ in first }, ball)
    }

    private init(_ outlines: [UUID: CGRect], _ ball: Point?) {
        self.outlines = outlines
        self.ball = ball
        func usual(_ edge: (CGRect) -> CGFloat) -> CGFloat? { outlines.values.map { Double(edge($0)) }.median.map { CGFloat($0) } }
        guard let left = usual(\.minX), let right = usual(\.maxX), let top = usual(\.minY), let bottom = usual(\.maxY) else { return }
        let height = bottom - top, across = height * 16 / 9
        let outline = CGRect(x: left, y: top, width: right - left, height: height)
        func around(sides: CGFloat, top: CGFloat, bottom: CGFloat, ball: Point? = nil) -> CGRect {
            var part = outline.insetBy(dx: -sides * across, dy: 0)
            if let ball { part = part.union(CGRect(x: ball.x - 0.05, y: ball.y, width: 0.1, height: 0)) }
            return part.grown(top: top * height, bottom: bottom * height)
        }
        self.height = height
        body = around(sides: 0.1, top: 0.12, bottom: 0.08)
        stage = around(sides: 0.25, top: 0.58, bottom: 0.34, ball: ball)
        pair = around(sides: 0.2, top: 0.6, bottom: 0.3, ball: ball)
    }

    /// Only from the shots where the golfer stands as in this one, in case the phone was moved during the practice.
    func near(_ swing: Swing) -> Focus {
        guard let own = outlines[swing.id] else { return self }
        return Focus(outlines.filter { $0.value.isBeside(own) }, ball)
    }
}

extension Round {
    func focus(on swings: [Swing]) -> Focus { Focus(swings, ball: (try? loadSetup())?.ball) }
}

private extension CGRect {
    func grown(top: CGFloat, bottom: CGFloat) -> CGRect {
        CGRect(x: minX, y: minY - top, width: width, height: height + top + bottom)
    }

    /// The feet are on the same spot and the size is the same, give or take how much one swing differs from the next.
    func isBeside(_ other: CGRect) -> Bool {
        abs(maxY - other.maxY) < 0.1 * height && abs(midX - other.midX) < 0.2 * height * 16 / 9
            && abs(height - other.height) < 0.2 * height
    }
}

private extension SwingMotion {
    /// Everything the body reached, in fractions of the frame from its top left.
    var outline: CGRect? {
        let points = keyPoses.flatMap(\.points).compactMap { $0 }
        guard let left = points.map(\.x).min(), let right = points.map(\.x).max(),
              let low = points.map(\.y).min(), let high = points.map(\.y).max() else { return nil }
        return CGRect(x: left, y: 1 - high * 9 / 16, width: right - left, height: (high - low) * 9 / 16)
    }
}

/// Enlarges an upright 9:16 picture so that one part of it fills the space, without showing its edges.
struct Closeup<Picture: View>: View {
    let part: CGRect
    /// The golfer here and the one in a picture of the same size next to this, who should look equally tall.
    var twins: (own: Focus, other: Focus)?
    @ViewBuilder let picture: Picture

    var body: some View {
        GeometryReader { space in
            let place = Framing.place(part, twins, in: space.size)
            picture.frame(width: place.width, height: place.height).offset(x: place.minX, y: place.minY)
        }.clipped()
    }
}

enum Framing {
    static func place(_ part: CGRect, _ twins: (own: Focus, other: Focus)? = nil, in space: CGSize) -> CGRect {
        let filling = max(space.width, space.height * 9 / 16)
        func fitted(_ part: CGRect) -> CGFloat {
            let fitting = min(space.width / max(part.width, 0.1), space.height * 9 / 16 / max(part.height, 0.1))
            return min(max(filling, fitting), 3 * filling)
        }
        var width = fitted(part)
        if let (own, other) = twins {
            let tall = min(width * own.height, fitted(other.pair) * other.height)
            width = max(tall, filling * max(own.height, other.height)) / own.height
        }
        let height = width * 16 / 9
        // Too tall to fit: keep the head and lose the feet.
        let middle = part.height < 1 ? min(part.midY * height, part.minY * height + space.height / 2) : height / 2
        return CGRect(x: min(0, max(space.width - width, space.width / 2 - part.midX * width)),
                      y: min(0, max(space.height - height, space.height / 2 - middle)),
                      width: width, height: height)
    }
}
