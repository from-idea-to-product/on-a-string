import CoreMedia
import SwiftUI

/// Two shots side by side, lined up at impact and moved by the same finger.
struct Compare: View {
    @ObservedObject var model: PracticeModel
    let round: Round
    @State var left: UUID
    @State var right: UUID
    /// What these two were picked to show, until one of them is changed.
    @State var lesson: Metric?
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
            VStack(spacing: 18) {
                HStack(spacing: 3) {
                    picture(leftClip, a)
                    picture(rightClip, b)
                }
                .stepsFrames(from: offset(a), frame: leftClip.frame) { show($0, a, b) }
                .onTapGesture { toggle(a, b) }
                .clipShape(UnevenRoundedRectangle(bottomLeadingRadius: 28, bottomTrailingRadius: 28))
                .ignoresSafeArea(edges: .top)
                .overlay(alignment: .top) { header(a, b).padding(.horizontal, 16) }
                .overlay(alignment: .bottom) { labels(a, b).padding(16) }
                controls(a, b).padding(.horizontal, 16)
                if !warning.isEmpty { Text(warning).foregroundStyle(amber) }
                differences(a, b).padding(.horizontal, 20)
            }
            .padding(.bottom, 12)
            .task { await load(a, b) }
            .onChange(of: left) { show(phase: "触球", a, b) }
            .onChange(of: right) { show(phase: "触球", a, b) }
            .onDisappear { pause() }
        }
    }

    private func header(_ a: Side, _ b: Side) -> some View {
        HStack(spacing: 8) {
            Button { dismiss() } label: { Image(systemName: "chevron.left") }.buttonStyle(Tool()).accessibilityLabel(tr("返回"))
            Spacer()
            SpeedChip(clip: leftClip) {
                rightClip.speed = leftClip.speed
                if leftClip.playing || rightClip.playing { play(a, b) }
            }
            if a.swing.motion != nil, b.swing.motion != nil {
                Button(tr("动作")) {
                    showMotion.toggle()
                    if showMotion, phase == nil { show(phase: "触球", a, b) }
                }.buttonStyle(Chip(on: showMotion))
            }
            ShareMenu(what: "\(left) \(right)", exporting: model.exporting, hasSound: leftClip.hasSound) {
                pause()
                Task { await model.export(a.swing, beside: b.swing, speed: leftClip.speed) }
            }.accessibilityLabel(tr("分享并排对比"))
        }
    }

    private func name(_ swing: Swing) -> String {
        let number = model.number(of: swing)
        return swing.kind.map { "\($0.title) \(number)" } ?? tr("第 \(number) 杆")
    }

    private func picture(_ clip: ClipPlayer, _ side: Side) -> some View {
        Closeup(part: model.focus.body) {
            FilmedPose(player: clip.player, skeleton: showMotion ? side.swing.motion?.pose(at: clip.time, within: clip.frame) : nil, line: 2.5)
        }
        .contentShape(Rectangle())
    }

    private func labels(_ a: Side, _ b: Side) -> some View {
        VStack(spacing: 8) {
            if phase == nil {
                Text(moment(offset(a))).font(.callout.weight(.semibold)).monospacedDigit()
                    .padding(.horizontal, 14).padding(.vertical, 6).background(.thinMaterial, in: Capsule())
            }
            HStack {
                label(a, choices: model.kept.filter { $0.kind == .good }) { left = $0; lesson = nil }
                Spacer()
                label(b, choices: model.kept.filter { $0.kind != .good }) { right = $0; lesson = nil }
            }
        }
    }

    private func label(_ side: Side, choices: [Swing], choose: @escaping (UUID) -> Void) -> some View {
        SteadyMenu(key: name(side.swing)) {
            ForEach(choices.filter { $0.impact != nil }) { swing in
                Button("\(name(swing)) · \(clock(swing.moment))") { choose(swing.id) }
            }
        } label: {
            HStack(spacing: 6) {
                Text(name(side.swing))
                Image(systemName: "chevron.down").font(.footnote.weight(.heavy))
            }
            .font(.headline).monospacedDigit().foregroundStyle(ink).padding(.horizontal, 16).frame(minHeight: 44)
            .background(side.swing.kind?.tint ?? .white, in: Capsule())
        }.equatable().buttonStyle(.plain).accessibilityHint(tr("换一杆"))
    }

    private func controls(_ a: Side, _ b: Side) -> some View {
        let playing = leftClip.playing || rightClip.playing
        return HStack(spacing: 10) {
            Button { toggle(a, b) } label: {
                Image(systemName: playing ? "pause.fill" : "play.fill").font(.title2).foregroundStyle(ink)
                    .frame(width: 60, height: 60).background(lime, in: Circle())
            }.accessibilityLabel(playing ? tr("暂停") : tr("两杆一起播放"))
            if let names = a.swing.motion?.keyPoses.map(\.name), b.swing.motion != nil {
                PhaseChips(names: names, chosen: phase) { show(phase: $0, a, b) }
            } else {
                Spacer()
            }
        }
    }

    @ViewBuilder private func differences(_ a: Side, _ b: Side) -> some View {
        let all = MotionReview.differences(from: a.swing, to: b.swing)
        let picked = all.filter { $0.metric == lesson && $0.stands }
        let notes = picked + all.filter { note in !picked.contains { $0.metric == note.metric } }
        if let first = notes.first {
            VStack(alignment: .leading, spacing: 12) {
                Text(first.stands ? tr("\(name(b.swing)) \(first.metric.comparison(first.value, with: first.usual))") : tr("没有明显差别"))
                    .font(.title2.bold())
                Grid(alignment: .trailing, horizontalSpacing: 16, verticalSpacing: 8) {
                    ForEach(notes.prefix(2)) { note in
                        GridRow {
                            Text(note.metric.title).lineLimit(1).minimumScaleFactor(0.7)
                                .frame(maxWidth: .infinity, alignment: .leading)
                            Text(note.metric.text(note.usual)).foregroundStyle(a.swing.kind?.tint ?? .white)
                            Text(note.metric.text(note.value)).foregroundStyle(b.swing.kind?.tint ?? .white)
                        }.monospacedDigit()
                    }
                }
                Text(tr("只是这两杆的差别，先当线索看。")).font(.footnote).foregroundStyle(.secondary)
            }.frame(maxWidth: .infinity, alignment: .leading)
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
            // Two ranges at once are only noise.
            leftClip.player.isMuted = true
            rightClip.player.isMuted = true
            leftClip.speed = 0.5
            rightClip.speed = 0.5
            show(phase: a.swing.motion == nil || b.swing.motion == nil ? "触球" : "顶点", a, b)
        } catch { warning = error.localizedDescription }
    }
}
