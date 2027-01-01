import SwiftUI

/// Where the golfer stands in the picture. The phone does not move, so one place fits a whole practice.
struct Focus {
    private(set) var body = CGRect(x: 0, y: 0, width: 1, height: 1)
    /// Leaves room for the club and the ball.
    private(set) var stage = CGRect(x: 0, y: 0, width: 1, height: 1)

    init(_ swings: [Swing] = [], ball: Point? = nil) {
        let bodies = swings.filter { $0.state == .kept }.compactMap(\.motion?.outline)
        func usual(_ edge: (CGRect) -> CGFloat) -> CGFloat? { bodies.map { Double(edge($0)) }.median.map { CGFloat($0) } }
        guard let left = usual(\.minX), let right = usual(\.maxX), let top = usual(\.minY), let bottom = usual(\.maxY) else { return }
        let height = bottom - top, across = height * 16 / 9
        body = CGRect(x: left, y: top, width: right - left, height: height)
        stage = body.insetBy(dx: -0.25 * across, dy: 0)
        if let ball { stage = stage.union(CGRect(x: ball.x - 0.05, y: ball.y, width: 0.1, height: 0)) }
        stage = stage.grown(top: 0.58 * height, bottom: 0.34 * height)
        body = body.insetBy(dx: -0.1 * across, dy: 0).grown(top: 0.12 * height, bottom: 0.08 * height)
    }
}

private extension CGRect {
    func grown(top: CGFloat, bottom: CGFloat) -> CGRect {
        CGRect(x: minX, y: minY - top, width: width, height: height + top + bottom)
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
    @ViewBuilder let picture: Picture

    var body: some View {
        GeometryReader { space in
            let place = place(in: space.size)
            picture.frame(width: place.width, height: place.height).offset(x: place.minX, y: place.minY)
        }.clipped()
    }

    private func place(in space: CGSize) -> CGRect {
        let filling = max(space.width, space.height * 9 / 16)
        let fitting = min(space.width / max(part.width, 0.1), space.height * 9 / 16 / max(part.height, 0.1))
        let width = min(max(filling, fitting), 3 * filling), height = width * 16 / 9
        // Too tall to fit: keep the head and lose the feet.
        let middle = part.height < 1 ? min(part.midY * height, part.minY * height + space.height / 2) : height / 2
        return CGRect(x: min(0, max(space.width - width, space.width / 2 - part.midX * width)),
                      y: min(0, max(space.height - height, space.height / 2 - middle)),
                      width: width, height: height)
    }
}
