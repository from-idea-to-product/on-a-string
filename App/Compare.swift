import CoreMedia
import SwiftUI

/// Two shots side by side, lined up at impact and moved by the same finger.
struct Compare: View {
    @ObservedObject var model: PracticeModel
    let round: Round
    @State var left: UUID
    @State var right: UUID
    @Environment(\.dismiss) private var dismiss
    @StateObject private var leftClip = ClipPlayer()
    @StateObject private var rightClip = ClipPlayer()
    /// Set while each side shows its own moment of that name.
    @State private var phase: String?
    @State private var showMotion = false
    @State private var warning = ""

    private struct Side {
        let swing: Swing
        let impact: Double
    }

    private func side(_ id: UUID) -> Side? {
        model.swings.first { $0.id == id }.flatMap { swing in swing.impact.map { Side(swing: swing, impact: $0) } }
    }

    var body: some View {
        if let a = side(left), let b = side(right) {
            VStack(spacing: 0) {
                header(a, b).padding(8)
                HStack(spacing: 2) {
                    picture(leftClip, a, choices: model.kept.filter { $0.kind == .good }) { left = $0 }
                    picture(rightClip, b, choices: model.kept.filter { $0.kind != .good }) { right = $0 }
                }
                .stepsFrames(from: offset(a), frame: leftClip.frame) { show($0, a, b) }
                .onTapGesture { toggle(a, b) }
                Text(warning.isEmpty ? phase.map { tr(saved: $0) } ?? moment(offset(a)) : warning).font(.headline).monospacedDigit().padding(.top, 14)
                Slider(value: Binding(get: { offset(a) }, set: { show($0, a, b) }), in: window(a, b)).tint(.white)
                    .padding(.horizontal, 20).padding(.vertical, 6).accessibilityLabel(tr("两杆一起移动"))
                if let names = a.swing.motion?.keyPoses.map(\.name), b.swing.motion != nil {
                    PhaseChips(names: names, chosen: phase) { show(phase: $0, a, b) }.padding(.horizontal, 16)
                }
                difference(a, b).padding(20)
                Spacer(minLength: 0)
                controls(a, b).padding(.horizontal, 16).padding(.bottom, 8)
            }
            .task { await load(a, b) }
            .onChange(of: left) { show(phase: "触球", a, b) }
            .onChange(of: right) { show(phase: "触球", a, b) }
            .onDisappear { pause() }
        }
    }

    private func header(_ a: Side, _ b: Side) -> some View {
        ZStack {
            Text(tr("对比")).font(.headline)
            HStack {
                Button { dismiss() } label: { Image(systemName: "chevron.left") }.accessibilityLabel(tr("返回"))
                Spacer()
                Button {
                    pause()
                    Task { await model.export(a.swing, beside: b.swing, speed: leftClip.speed) }
                } label: {
                    if model.exporting { ProgressView() } else { Image(systemName: "square.and.arrow.up") }
                }.accessibilityLabel(tr("分享并排对比"))
            }.buttonStyle(Tool())
        }
    }

    private func name(_ swing: Swing) -> String {
        let number = (model.kept.firstIndex { $0.id == swing.id } ?? 0) + 1
        return swing.kind.map { "\($0.title) \(number)" } ?? tr("第 \(number) 杆")
    }

    private func picture(_ clip: ClipPlayer, _ side: Side, choices: [Swing], choose: @escaping (UUID) -> Void) -> some View {
        let pose = showMotion ? side.swing.motion?.pose(at: clip.time, within: clip.frame) : nil
        return PlayerSurface(player: clip.player)
            .overlay { if let pose { Skeleton(points: pose).stroke(lime, style: StrokeStyle(lineWidth: 2.5, lineCap: .round)) } }
            .aspectRatio(9.0 / 16.0, contentMode: .fit)
            .overlay(alignment: .topLeading) {
                Menu {
                    ForEach(choices.filter { $0.impact != nil }) { swing in
                        Button("\(name(swing)) · \(clock(swing.moment))") { choose(swing.id) }
                    }
                } label: {
                    Text(name(side.swing)).font(.callout.bold()).foregroundStyle(ink).padding(.horizontal, 14).frame(minHeight: 44)
                        .background(side.swing.kind?.tint ?? .white, in: Capsule())
                }.padding(8).accessibilityHint(tr("换一杆"))
            }
    }

    @ViewBuilder private func difference(_ a: Side, _ b: Side) -> some View {
        if let note = MotionReview.difference(from: a.swing, to: b.swing) {
            VStack(alignment: .leading, spacing: 2) {
                if note.stands {
                    Text(note.metric.title).font(.footnote).foregroundStyle(.secondary)
                    Text("\(name(b.swing)) \(note.metric.comparison(note.value, with: note.usual))").font(.title3.bold())
                    Text(tr("左 \(note.metric.text(note.usual))，右 \(note.metric.text(note.value))")).font(.subheadline).foregroundStyle(.secondary)
                } else {
                    Text(tr("没有明显差别")).font(.title3.bold())
                }
            }.frame(maxWidth: .infinity, alignment: .leading)
        }
    }

    private func controls(_ a: Side, _ b: Side) -> some View {
        let playing = leftClip.playing || rightClip.playing
        return HStack {
            SpeedChip(clip: leftClip) {
                rightClip.speed = leftClip.speed
                if playing { play(a, b) }
            }.frame(width: 84, alignment: .leading)
            Spacer()
            Button { toggle(a, b) } label: {
                Image(systemName: playing ? "pause.fill" : "play.fill").font(.title2).foregroundStyle(ink)
                    .frame(width: 64, height: 64).background(lime, in: Circle())
            }.accessibilityLabel(playing ? tr("暂停") : tr("两杆一起播放"))
            Spacer()
            Group {
                if a.swing.motion != nil, b.swing.motion != nil {
                    Button(tr("动作")) {
                        showMotion.toggle()
                        if showMotion, phase == nil { show(phase: "触球", a, b) }
                    }.buttonStyle(Chip(on: showMotion))
                }
            }.frame(width: 84, alignment: .trailing)
        }
    }

    /// Seconds from impact, as long as both sides have footage.
    private func window(_ a: Side, _ b: Side) -> ClosedRange<Double> {
        a.swing.window(with: b.swing, duration: leftClip.duration) ?? 0...1
    }

    private func offset(_ a: Side) -> Double { leftClip.time - a.impact }

    private func show(_ offset: Double, _ a: Side, _ b: Side) {
        let window = window(a, b)
        let offset = min(max(offset, window.lowerBound), window.upperBound)
        phase = nil
        leftClip.show(a.impact + offset)
        rightClip.show(b.impact + offset)
    }

    private func show(phase name: String, _ a: Side, _ b: Side) {
        func time(_ side: Side) -> Double {
            side.swing.motion?.keyPoses.first { $0.name == name }?.time ?? side.impact
        }
        leftClip.show(time(a))
        rightClip.show(time(b))
        phase = name
    }

    private func toggle(_ a: Side, _ b: Side) {
        if leftClip.playing || rightClip.playing { pause() } else { play(a, b) }
    }

    private func play(_ a: Side, _ b: Side) {
        let window = window(a, b)
        let from = window.contains(offset(a)) && offset(a) < window.upperBound - 0.05 ? offset(a) : window.lowerBound
        let host = CMClockGetTime(CMClockGetHostTimeClock()) + CMTime(value: 1, timescale: 10)
        phase = nil
        leftClip.play(from: a.impact + from, to: a.impact + window.upperBound, at: host)
        rightClip.play(from: b.impact + from, to: b.impact + window.upperBound, at: host)
    }

    private func pause() {
        leftClip.pause()
        rightClip.pause()
    }

    private func load(_ a: Side, _ b: Side) async {
        guard leftClip.duration == 0 else { return }
        do {
            try await leftClip.load(round.movie)
            try await rightClip.load(round.movie)
            leftClip.speed = 0.5
            rightClip.speed = 0.5
            show(phase: a.swing.motion == nil || b.swing.motion == nil ? "触球" : "顶点", a, b)
        } catch { warning = error.localizedDescription }
    }
}
