import AVFoundation
import SwiftUI

private extension AVAssetImageGenerator {
    convenience init(_ movie: URL, height: CGFloat, tolerance: Double) {
        self.init(asset: AVURLAsset(url: movie))
        maximumSize = CGSize(width: height, height: height)
        requestedTimeToleranceBefore = CMTime(seconds: tolerance, preferredTimescale: 600)
        requestedTimeToleranceAfter = requestedTimeToleranceBefore
    }
}

/// One frame of the practice video, with the golfer filling whatever space it is given.
struct Still: View {
    let movie: URL
    let time: Double
    let part: CGRect
    @State private var image: CGImage?

    var body: some View {
        Color.white.opacity(0.07)
            .overlay {
                if let image {
                    Closeup(part: part) { Image(decorative: image, scale: 1).resizable().scaledToFill() }
                }
            }
            .contentShape(Rectangle())
            .task(id: time) {
                let generator = AVAssetImageGenerator(movie, height: 800, tolerance: 0.02)
                image = try? await generator.image(at: CMTime(seconds: max(0, time), preferredTimescale: 600)).image
            }
    }
}

struct Filmstrip: View {
    let movie: URL
    let span: ClosedRange<Double>
    @State private var images: [CGImage?] = []
    private let count = 9

    var body: some View {
        HStack(spacing: 0) {
            ForEach(0..<count, id: \.self) { index in
                Color.white.opacity(0.07).overlay {
                    if index < images.count, let image = images[index] {
                        Image(decorative: image, scale: 1).resizable().scaledToFill()
                    }
                }.clipped()
            }
        }
        .allowsHitTesting(false)
        .task(id: span) {
            let step = (span.upperBound - span.lowerBound) / Double(count)
            let generator = AVAssetImageGenerator(movie, height: 200, tolerance: step / 2)
            var found: [CGImage?] = []
            for index in 0..<count {
                let time = CMTime(seconds: span.lowerBound + (Double(index) + 0.5) * step, preferredTimescale: 600)
                found.append(try? await generator.image(at: time).image)
                guard !Task.isCancelled else { return }
            }
            images = found
        }
    }
}

private struct Playhead: View {
    var body: some View {
        Capsule().fill(.white).frame(width: 4).shadow(color: .black, radius: 1).allowsHitTesting(false)
    }
}

/// Drag either end to change where the clip starts and stops, or the middle to look around.
struct TrimBar: View {
    private enum Grip { case start, end, playhead }

    let movie: URL
    let span: ClosedRange<Double>
    let time: Double
    @Binding var kept: ClosedRange<Double>
    let show: (Double) -> Void
    let finished: () -> Void
    @GestureState private var touching = false
    @State private var held: (grip: Grip, from: Double)?

    private static let handle: CGFloat = 18
    private static let shortest = 1.0

    var body: some View {
        GeometryReader { frame in
            let width = frame.size.width - 2 * Self.handle
            let scale = width / (span.upperBound - span.lowerBound)
            let left = Self.handle + (kept.lowerBound - span.lowerBound) * scale
            let right = Self.handle + (kept.upperBound - span.lowerBound) * scale
            ZStack(alignment: .topLeading) {
                Filmstrip(movie: movie, span: span).frame(width: width).offset(x: Self.handle)
                ink.opacity(0.74).frame(width: max(0, left))
                ink.opacity(0.74).frame(width: max(0, frame.size.width - right)).offset(x: right)
                RoundedRectangle(cornerRadius: 12).strokeBorder(lime, lineWidth: 4)
                    .frame(width: right - left + 2 * Self.handle).offset(x: left - Self.handle)
                Playhead().offset(x: Self.handle + (min(max(time, span.lowerBound), span.upperBound) - span.lowerBound) * scale - 2)
                grip(tr("起点"), value: kept.lowerBound, at: left - Self.handle, corners: .init(topLeading: 12, bottomLeading: 12)) { move(.start, to: kept.lowerBound + $0) }
                grip(tr("终点"), value: kept.upperBound, at: right, corners: .init(bottomTrailing: 12, topTrailing: 12)) { move(.end, to: kept.upperBound + $0) }
            }
            .contentShape(Rectangle())
            .highPriorityGesture(
                DragGesture(minimumDistance: 0)
                    .updating($touching) { _, touching, _ in touching = true }
                    .onChanged { drag in
                        let x = drag.startLocation.x
                        let now = held ?? grab(x, left: left, right: right, scale: scale)
                        held = now
                        move(now.grip, to: now.from + drag.translation.width / scale)
                    }
            )
        }
        .clipShape(RoundedRectangle(cornerRadius: 12))
        // A cancelled gesture never reports its end, but it does reset this.
        .onChange(of: touching) {
            guard !touching, let held else { return }
            self.held = nil
            if held.grip != .playhead { finished() }
        }
    }

    private func grip(_ name: String, value: Double, at x: CGFloat, corners: RectangleCornerRadii,
                      nudge: @escaping (Double) -> Void) -> some View {
        UnevenRoundedRectangle(cornerRadii: corners).fill(lime)
            .overlay { Capsule().fill(ink).frame(width: 3, height: 20) }
            .frame(width: Self.handle).offset(x: x)
            .accessibilityElement()
            .accessibilityLabel(name)
            .accessibilityValue(tr("\(String(format: "%.1f", value)) 秒"))
            .accessibilityAdjustableAction { direction in
                nudge(direction == .increment ? 0.1 : -0.1)
                finished()
            }
    }

    private func grab(_ x: CGFloat, left: CGFloat, right: CGFloat, scale: CGFloat) -> (grip: Grip, from: Double) {
        let toStart = abs(x - (left - Self.handle / 2)), toEnd = abs(x - (right + Self.handle / 2))
        if min(toStart, toEnd) < 24 {
            return toStart < toEnd ? (.start, kept.lowerBound) : (.end, kept.upperBound)
        }
        return (.playhead, span.lowerBound + (x - Self.handle) / scale)
    }

    private func move(_ grip: Grip, to time: Double) {
        let time = min(max(time, span.lowerBound), span.upperBound)
        switch grip {
        case .start:
            kept = min(time, kept.upperBound - Self.shortest)...kept.upperBound
            show(kept.lowerBound)
        case .end:
            kept = kept.lowerBound...max(time, kept.lowerBound + Self.shortest)
            show(kept.upperBound)
        case .playhead:
            show(time)
        }
    }
}

/// A stretch of the whole practice, with the shots marked on it.
struct SwingBar: View {
    enum Style { case film(URL), dots }

    let style: Style
    let span: ClosedRange<Double>
    let swings: [Swing]
    let time: Double
    let show: (Double) -> Void

    private var isFilm: Bool { if case .film = style { true } else { false } }

    var body: some View {
        GeometryReader { frame in
            let scale = frame.size.width / (span.upperBound - span.lowerBound)
            ZStack(alignment: .leading) {
                switch style {
                case .film(let movie):
                    Filmstrip(movie: movie, span: span)
                    ForEach(swings) { swing in
                        RoundedRectangle(cornerRadius: 10).strokeBorder(swing.barTint, lineWidth: 4)
                            .frame(width: max(8, (swing.end - swing.start) * scale))
                            .offset(x: (swing.start - span.lowerBound) * scale)
                    }
                case .dots:
                    Capsule().fill(.white.opacity(0.22)).frame(height: 2)
                    ForEach(swings) { swing in
                        Circle().fill(swing.barTint).frame(width: 6, height: 6)
                            .offset(x: (swing.moment - span.lowerBound) * scale - 3)
                    }
                }
                Playhead().offset(x: (time - span.lowerBound) * scale - 2)
            }
            .frame(maxHeight: .infinity)
            .contentShape(Rectangle())
            .gesture(DragGesture(minimumDistance: 0).onChanged { drag in
                show(min(max(span.lowerBound + drag.location.x / scale, span.lowerBound), span.upperBound))
            })
        }
        .accessibilityElement()
        .accessibilityLabel(isFilm ? tr("附近 30 秒") : tr("整场位置"))
        .accessibilityValue(clock(time))
        .accessibilityAdjustableAction { direction in
            let step = (span.upperBound - span.lowerBound) / 20 * (direction == .increment ? 1 : -1)
            show(min(max(time + step, span.lowerBound), span.upperBound))
        }
    }
}

private extension Swing {
    var barTint: Color { state == .pending ? amber : lime }
}
