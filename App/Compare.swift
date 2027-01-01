import CoreMedia
import SwiftUI

/// A shot together with the practice it is from.
struct Filmed {
    let round: Round
    let swing: Swing
    /// Where the golfer stands in that shot.
    let focus: Focus
    /// What to call it, when the day alone does not say enough.
    var name: String?

    init(round: Round, swing: Swing, focus: Focus, name: String? = nil) {
        self.round = round
        self.swing = swing
        self.focus = focus.near(swing)
        self.name = name
    }

    func named(_ name: String) -> Filmed { Filmed(round: round, swing: swing, focus: focus, name: name) }
}

/// Two shots side by side, lined up at impact and moved by the same finger.
struct Compare: View {
    @ObservedObject var model: PracticeModel
    let round: Round
    @State var left: UUID
    @State var right: UUID
    /// What these two were picked to show, until one of them is changed.
    @State var lesson: Metric?
    /// The two shots, when they are from different practices and cannot be changed or exported together.
    var across: [Filmed] = []
    /// Shots from other practices that can take either side.
    var favourites: [Filmed] = []
    /// Set inside a page that has its own way back.
    var embedded = false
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
        let shot: Filmed
    }

    private func side(_ id: UUID) -> Side? {
        let shot = (across + favourites).first { $0.swing.id == id }
            ?? model.swings.first { $0.id == id }.map { Filmed(round: round, swing: $0, focus: model.focus) }
        return shot.flatMap { shot in shot.swing.impact.map { Side(swing: shot.swing, impact: $0, shot: shot) } }
    }

    var body: some View {
        if let a = side(left), let b = side(right) {
            VStack(spacing: 18) {
                HStack(spacing: 3) {
                    picture(leftClip, a, beside: b)
                    picture(rightClip, b, beside: a)
                }
                .stepsFrames(from: offset(a), frame: leftClip.frame) { show($0, a, b) }
                .onTapGesture { toggle(a, b) }
                .clipShape(UnevenRoundedRectangle(bottomLeadingRadius: 28, bottomTrailingRadius: 28))
                .ignoresSafeArea(edges: embedded ? [] : .top)
                .overlay(alignment: .top) { header(a, b).padding(.horizontal, 16).padding(.top, embedded ? 12 : 0) }
                .overlay(alignment: .bottom) { labels(a, b).padding(16) }
                controls(a, b).padding(.horizontal, 16)
                if !warning.isEmpty { Text(warning).foregroundStyle(amber) }
                differences(a, b).padding(.horizontal, 20)
            }
            .padding(.bottom, 12)
            .task { await load(a, b) }
            .onChange(of: left) { Task { await load(a, b, at: "触球") } }
            .onChange(of: right) { Task { await load(a, b, at: "触球") } }
            .onDisappear { pause() }
        }
    }

    private func header(_ a: Side, _ b: Side) -> some View {
        HStack(spacing: 8) {
            if !embedded {
                Button { dismiss() } label: { Image(systemName: "chevron.left") }.buttonStyle(Tool()).accessibilityLabel(tr("返回"))
            }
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
            if a.shot.round == round, b.shot.round == round, across.isEmpty {
                ShareMenu(what: "\(left) \(right)", exporting: model.exporting, hasSound: leftClip.hasSound) {
                    pause()
                    Task { await model.export(a.swing, beside: b.swing, speed: leftClip.speed) }
                }.accessibilityLabel(tr("分享并排对比"))
            }
        }
    }

    private func name(_ swing: Swing) -> String {
        if let shot = (across + favourites).first(where: { $0.swing.id == swing.id }) { return shot.name ?? shot.round.shortDay }
        let number = model.number(of: swing)
        return swing.kind.map { "\($0.title) \(number)" } ?? tr("第 \(number) 杆")
    }

    private func picture(_ clip: ClipPlayer, _ side: Side, beside other: Side) -> some View {
        Closeup(part: side.shot.focus.pair, twins: (side.shot.focus, other.shot.focus)) {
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
                label(a, beside: b) { left = $0; lesson = nil }
                Spacer()
                label(b, beside: a) { right = $0; lesson = nil }
            }
        }
    }

    @ViewBuilder private func label(_ side: Side, beside other: Side, choose: @escaping (UUID) -> Void) -> some View {
        if across.isEmpty {
            menu(side, beside: other, choose: choose)
        } else {
            Text(name(side.swing)).font(.headline).monospacedDigit().foregroundStyle(ink).padding(.horizontal, 16).frame(minHeight: 44)
                .background(side.swing.kind?.tint ?? .white, in: Capsule())
        }
    }

    private func menu(_ side: Side, beside other: Side, choose: @escaping (UUID) -> Void) -> some View {
        let fitting = model.kept.filter { $0.impact != nil && $0.club == side.swing.club && $0.id != other.swing.id }
        let liked = fitting.filter(\.isLiked), others = favourites.filter { $0.swing.id != other.swing.id }
        return SteadyMenu(key: "\(name(side.swing)) \(other.swing.id) \(others.count)") {
            if !liked.isEmpty || !others.isEmpty {
                Section(tr("喜欢")) {
                    ForEach(liked) { swing in Button("\(name(swing)) · \(clock(swing.moment))") { choose(swing.id) } }
                    ForEach(others, id: \.swing.id) { shot in Button(name(shot.swing)) { choose(shot.swing.id) } }
                }
            }
            ForEach(fitting.filter { !$0.isLiked && ($0.kind == .good) == (side.swing.kind == .good) }) { swing in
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
        a.swing.window(with: b.swing, duration: leftClip.duration, otherDuration: rightClip.duration) ?? 0...1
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

    /// The two sides may be from different videos, and either can change.
    private func load(_ a: Side, _ b: Side, at phase: String? = nil) async {
        let speed = leftClip.movie == nil ? 0.5 : leftClip.speed
        do {
            for (clip, side) in [(leftClip, a), (rightClip, b)] where clip.movie != side.shot.round.movie {
                try await clip.load(side.shot.round.movie)
                // Two ranges at once are only noise.
                clip.player.isMuted = true
                clip.speed = speed
            }
            show(phase: phase ?? (a.swing.motion == nil || b.swing.motion == nil ? "触球" : "顶点"), a, b)
        } catch { warning = error.localizedDescription }
    }
}
