import AVFoundation
import Combine
import SwiftUI

/// Plays one stretch of the practice video and follows a finger without queuing up seeks.
@MainActor final class ClipPlayer: ObservableObject {
    @Published private(set) var time = 0.0
    @Published private(set) var duration = 0.0
    @Published private(set) var hasSound = false
    @Published private(set) var playing = false
    /// True after the picture was moved by hand, until it plays again.
    @Published private(set) var inspecting = false
    @Published var speed = 1.0 {
        didSet { if playing { player.rate = Float(speed) } }
    }
    let player = AVPlayer()
    private(set) var movie: URL?
    private(set) var frame = 1.0 / 60
    private var observer: Any?
    private var wanted: Double?
    private var seeking = false

    init() {
        // The file is local, and two players can only share a clock with this off.
        player.automaticallyWaitsToMinimizeStalling = false
        player.publisher(for: \.timeControlStatus).map { $0 != .paused }
            .receive(on: DispatchQueue.main).assign(to: &$playing)
        observer = player.addPeriodicTimeObserver(forInterval: CMTime(value: 1, timescale: 30), queue: .main) {
            [weak self] now in
            MainActor.assumeIsolated {
                guard let self, self.playing, !self.seeking else { return }
                self.time = now.seconds
            }
        }
    }

    deinit {
        if let observer { player.removeTimeObserver(observer) }
    }

    func load(_ movie: URL) async throws {
        let asset = AVURLAsset(url: movie)
        let length = try await asset.load(.duration).seconds
        guard length.isFinite, length > 0, let track = try await asset.loadTracks(withMediaType: .video).first
        else { throw PracticeError(tr("原片不可读。")) }
        let rate = try await track.load(.nominalFrameRate)
        if rate > 0 { frame = 1 / Double(rate) }
        duration = length
        hasSound = try await !asset.loadTracks(withMediaType: .audio).isEmpty
        player.replaceCurrentItem(with: AVPlayerItem(asset: asset))
        self.movie = movie
    }

    func show(_ seconds: Double) {
        inspecting = true
        jump(to: seconds)
    }

    func play(in range: ClosedRange<Double>) {
        if time < range.lowerBound || time > range.upperBound - 2 * frame { jump(to: range.lowerBound) }
        inspecting = false
        player.currentItem?.forwardPlaybackEndTime = Self.at(range.upperBound)
        player.playImmediately(atRate: Float(speed))
    }

    /// Starts at an exact moment of the host clock, so that two players stay together.
    func play(from start: Double, to end: Double, at host: CMTime) {
        wanted = nil
        inspecting = false
        time = start
        player.currentItem?.forwardPlaybackEndTime = Self.at(end)
        player.setRate(Float(speed), time: Self.at(start), atHostTime: host)
    }

    func pause() { player.pause() }

    private func jump(to seconds: Double) {
        player.pause()
        time = min(max(0, seconds), duration)
        wanted = time
        chase()
    }

    private func chase() {
        guard !seeking, let next = wanted else { return }
        wanted = nil
        seeking = true
        player.seek(to: Self.at(next), toleranceBefore: .zero, toleranceAfter: .zero) { [weak self] _ in
            Task { @MainActor in
                self?.seeking = false
                self?.chase()
            }
        }
    }

    private static func at(_ seconds: Double) -> CMTime { CMTime(seconds: seconds, preferredTimescale: 6000) }
}

private final class PlayerView: UIView {
    override class var layerClass: AnyClass { AVPlayerLayer.self }
    var surface: AVPlayerLayer { layer as! AVPlayerLayer }
}

struct PlayerSurface: UIViewRepresentable {
    let player: AVPlayer
    func makeUIView(context: Context) -> UIView {
        let view = PlayerView()
        view.surface.player = player
        view.surface.videoGravity = .resizeAspectFill
        return view
    }
    func updateUIView(_ view: UIView, context: Context) {}
}

/// Dragging sideways steps through single frames, however fast the swing was, unless a flick means something else.
private struct SideDrag: ViewModifier {
    let time: Double
    let frame: Double
    let flick: ((Int) -> Void)?
    let show: (Double) -> Void
    @State private var from: Double?

    func body(content: Content) -> some View {
        content.contentShape(Rectangle()).gesture(
            DragGesture(minimumDistance: 6)
                .onChanged { drag in
                    guard flick == nil else { return }
                    let start = from ?? time
                    from = start
                    show(start + (drag.translation.width / 6).rounded() * frame)
                }
                .onEnded { drag in
                    from = nil
                    let move = drag.translation
                    if abs(move.width) > max(40, abs(move.height)) { flick?(move.width < 0 ? 1 : -1) }
                }
        )
    }
}

extension View {
    func stepsFrames(from time: Double, frame: Double, flick: ((Int) -> Void)? = nil,
                     show: @escaping (Double) -> Void) -> some View {
        modifier(SideDrag(time: time, frame: frame, flick: flick, show: show))
    }
}

struct Skeleton: Shape {
    let points: [Point?]
    func path(in frame: CGRect) -> Path {
        var path = Path()
        for (a, b) in Joint.bones {
            guard let from = points[a.rawValue], let to = points[b.rawValue] else { continue }
            path.move(to: CGPoint(x: from.x * frame.width, y: frame.height - from.y * frame.width))
            path.addLine(to: CGPoint(x: to.x * frame.width, y: frame.height - to.y * frame.width))
        }
        return path
    }
}

/// The moving picture. A tap plays or pauses it, a sideways drag steps through frames or, with `flick`, goes to another shot.
struct ClipStage: View {
    @ObservedObject var clip: ClipPlayer
    var skeleton: [Point?]?
    /// Fills the space with this part. Without one the whole picture is shown.
    var part: CGRect?
    var flick: ((Int) -> Void)?
    let toggle: () -> Void

    var body: some View {
        Group {
            if let part {
                Closeup(part: part) { picture }
            } else {
                picture.aspectRatio(9.0 / 16.0, contentMode: .fit)
                    .clipShape(RoundedRectangle(cornerRadius: 22))
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            }
        }
        .overlay {
            if !clip.playing, !clip.inspecting {
                Image(systemName: "play.fill").font(.system(size: 30))
                    .frame(width: 76, height: 76).background(ink.opacity(0.66), in: Circle())
                    .allowsHitTesting(false)
            }
        }
        .stepsFrames(from: clip.time, frame: clip.frame, flick: flick) { clip.show($0) }
        .onTapGesture(perform: toggle)
        .accessibilityElement()
        .accessibilityLabel(clip.playing ? tr("暂停") : tr("播放"))
        .accessibilityAddTraits(.isButton)
        .accessibilityAction(.default, toggle)
    }

    private var picture: some View { FilmedPose(player: clip.player, skeleton: skeleton, line: 3) }
}

/// The video with the joints found in it drawn on top.
struct FilmedPose: View {
    let player: AVPlayer
    let skeleton: [Point?]?
    let line: CGFloat

    var body: some View {
        PlayerSurface(player: player).overlay {
            if let skeleton { Skeleton(points: skeleton).stroke(lime, style: StrokeStyle(lineWidth: line, lineCap: .round)) }
        }
    }
}
