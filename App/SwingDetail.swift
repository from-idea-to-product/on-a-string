import SwiftUI

struct SwingDetail: View {
    @ObservedObject var model: PracticeModel
    let round: Round
    @Binding var path: [Stop]
    @State var id: UUID
    @Environment(\.dismiss) private var dismiss
    @StateObject private var clip = ClipPlayer()
    @State private var span = 0.0...1.0
    @State private var kept = 0.0...1.0
    @State private var showMotion = false
    @State private var showNumbers = false
    @State private var confirmRemove = false
    @State private var warning = ""

    private var swing: Swing? { model.swings.first { $0.id == id } }

    var body: some View {
        if let swing {
            VStack(spacing: 10) {
                ClipStage(clip: clip, skeleton: showMotion ? swing.motion?.pose(at: clip.time, within: clip.frame) : nil) {
                    if clip.playing { clip.pause() } else { clip.play(in: kept) }
                }
                .overlay(alignment: .top) { header(swing).padding(8) }
                .overlay(alignment: .bottom) { tools(swing).padding(8) }
                VStack(spacing: 10) {
                    if !warning.isEmpty { Text(warning).foregroundStyle(amber) }
                    if showMotion, let motion = swing.motion {
                        motionPanel(swing, motion).frame(height: 116)
                    } else {
                        TrimBar(movie: round.movie, span: span, time: clip.time, kept: $kept, show: { clip.show($0) }, finished: saveTrim)
                            .frame(height: 56)
                        if swing.state == .pending { question(swing) } else { verdict(swing) }
                    }
                }.padding(.horizontal, 16)
            }
            .padding(.bottom, 8)
            .task { await load() }
            .onChange(of: id) { present() }
            .onDisappear { clip.pause() }
            .sheet(isPresented: $showNumbers) { SwingNumbers(swing: swing, others: model.swings) }
        }
    }

    private func header(_ swing: Swing) -> some View {
        let row = swing.state == .pending ? model.pending : model.kept
        let place = row.firstIndex { $0.id == id } ?? 0
        return ZStack {
            HStack {
                Button { dismiss() } label: { Image(systemName: "chevron.left") }.accessibilityLabel(tr("返回"))
                Spacer()
                if swing.state == .kept {
                    Button { confirmRemove = true } label: { Image(systemName: "trash") }.accessibilityLabel(tr("不是我打的"))
                        .confirmationDialog(tr("不是你打的？"), isPresented: $confirmRemove, titleVisibility: .visible) {
                            Button(tr("移出列表"), role: .destructive) { save { $0.state = .ignored }; dismiss() }
                            Button(tr("取消"), role: .cancel) {}
                        } message: { Text(tr("原片不变，之后可以在原片里补回来。")) }
                }
                Button { Task { clip.pause(); await model.export([swing], speed: clip.speed) } } label: {
                    if model.exporting { ProgressView() } else { Image(systemName: "square.and.arrow.up") }
                }.accessibilityLabel(tr("分享这一杆"))
            }.buttonStyle(Tool())
            HStack(spacing: 0) {
                Button { id = row[place - 1].id } label: { Image(systemName: "chevron.left").frame(width: 40, height: 44) }
                    .disabled(place == 0).accessibilityLabel(tr("上一杆"))
                Text(swing.state == .pending ? tr("待确认") : "\(place + 1) / \(row.count)").monospacedDigit().frame(minWidth: 50)
                Button { id = row[place + 1].id } label: { Image(systemName: "chevron.right").frame(width: 40, height: 44) }
                    .disabled(place + 1 >= row.count).accessibilityLabel(tr("下一杆"))
            }
            .font(.subheadline.weight(.semibold)).tint(.white).background(.thinMaterial, in: Capsule())
            .offset(x: swing.state == .kept ? -26 : 0)
        }
    }

    private func tools(_ swing: Swing) -> some View {
        VStack(spacing: 8) {
            if clip.inspecting, let impact = swing.impact {
                Text(moment(clip.time - impact)).font(.callout.weight(.semibold)).monospacedDigit()
                    .padding(.horizontal, 14).padding(.vertical, 6).background(.thinMaterial, in: Capsule())
            }
            HStack(spacing: 8) {
                SpeedChip(clip: clip)
                Spacer(minLength: 0)
                if swing.start != swing.autoStart || swing.end != swing.autoEnd {
                    Button {
                        save { $0.start = $0.autoStart; $0.end = $0.autoEnd }
                        present()
                    } label: {
                        Label(tr("\(String(format: "%.1f", kept.upperBound - kept.lowerBound)) 秒"), systemImage: "arrow.uturn.backward")
                    }.buttonStyle(Chip()).accessibilityLabel(tr("恢复自动起止"))
                    Spacer(minLength: 0)
                }
                if let pair = model.pair(for: swing) {
                    Button(tr("对比")) { path.append(.compare(left: pair.left.id, right: pair.right.id)) }.buttonStyle(Chip())
                }
                if let motion = swing.motion {
                    Button(tr("动作")) {
                        showMotion.toggle()
                        if showMotion { clip.show(motion.closestPose(to: clip.time)) }
                    }.buttonStyle(Chip(on: showMotion)).accessibilityAddTraits(showMotion ? .isSelected : [])
                }
            }
        }
    }

    private func motionPanel(_ swing: Swing, _ motion: SwingMotion) -> some View {
        let notes = MotionReview.notes(for: swing, among: model.swings)
        let clear = notes.filter(\.stands).max { $0.weight < $1.weight }
        let metric = clear?.metric ?? (motion.values[.tempo] == nil ? .downswing : .tempo)
        return VStack(spacing: 12) {
            PhaseChips(names: motion.keyPoses.map(\.name), chosen: motion.keyPoses.first { abs($0.time - clip.time) < clip.frame }?.name) { name in
                if let pose = motion.keyPoses.first(where: { $0.name == name }) { clip.show(pose.time) }
            }
            Button { showNumbers = true } label: {
                HStack {
                    VStack(alignment: .leading) {
                        Text(metric.title).font(.footnote).foregroundStyle(.secondary)
                        Text(motion.values[metric].map(metric.text) ?? "—").font(.title2.bold()).monospacedDigit()
                    }
                    Spacer()
                    Text(clear.map { tr("比平时\($0.metric.comparison($0.value, with: $0.usual))") } ?? (notes.isEmpty ? tr("满 3 杆后可比较") : tr("和平时一样")))
                        .foregroundStyle(clear == nil ? lime : amber)
                    Image(systemName: "chevron.right").foregroundStyle(.secondary)
                }.contentShape(Rectangle())
            }.buttonStyle(.plain)
        }
    }

    private func verdict(_ swing: Swing) -> some View {
        HStack(spacing: 10) {
            ForEach(ShotKind.allCases, id: \.self) { kind in
                Button { save { $0.kind = $0.kind == kind ? nil : kind } } label: {
                    HStack(spacing: 6) {
                        Text(kind.title)
                        if swing.called == kind { Image(systemName: "mic.fill").font(.footnote).accessibilityLabel(tr("当时判断")) }
                    }
                }
                .buttonStyle(Wide(tint: swing.kind == kind ? kind.tint : nil))
                .accessibilityAddTraits(swing.kind == kind ? .isSelected : [])
            }
        }
    }

    private func question(_ swing: Swing) -> some View {
        VStack(spacing: 8) {
            Text(tr("是你打的？") + " " + swing.clues.map { tr(saved: $0) }.joined(separator: " · ")).font(.footnote).foregroundStyle(.secondary).lineLimit(1)
            HStack(spacing: 10) {
                Button(tr("是")) { answer(.kept) }.buttonStyle(Wide(tint: lime))
                Button(tr("不是")) { answer(.ignored) }.buttonStyle(Wide(tint: nil))
            }
        }
    }

    private func answer(_ state: SwingState) {
        let next = model.pending.first { $0.id != id }
        save { $0.state = state }
        guard state == .ignored else { return }
        if let next { id = next.id } else { dismiss() }
    }

    private func save(_ change: (inout Swing) -> Void) {
        guard var changed = swing else { return }
        change(&changed)
        model.update(changed)
    }

    private func saveTrim() {
        save { $0.start = kept.lowerBound; $0.end = kept.upperBound }
        if kept.lowerBound - span.lowerBound < 1 || span.upperBound - kept.upperBound < 1 { widen() }
    }

    private func load() async {
        guard clip.duration == 0 else { return }
        do {
            try await clip.load(round.movie)
            present()
        } catch { warning = error.localizedDescription }
    }

    private func present() {
        guard let swing, clip.duration > 0 else { return }
        kept = swing.start...max(swing.start, swing.end)
        widen()
        clip.pause()
        clip.play(in: kept)
    }

    /// Shows a few seconds on both sides of the clip, so there is something to drag into.
    private func widen() {
        span = max(0, kept.lowerBound - 3)...max(kept.upperBound, min(clip.duration, kept.upperBound + 3))
    }
}

func moment(_ offset: Double) -> String {
    let seconds = String(format: "%.2f", abs(offset))
    if abs(offset) < 0.005 { return tr("触球") }
    return offset < 0 ? tr("触球前 \(seconds) 秒") : tr("触球后 \(seconds) 秒")
}

/// A full-width answer. Without a tint it is the choice not taken.
struct Wide: ButtonStyle {
    let tint: Color?
    func makeBody(configuration: Configuration) -> some View {
        configuration.label.font(.headline).frame(maxWidth: .infinity, minHeight: 50)
            .background(tint ?? .quiet, in: Capsule()).foregroundStyle(tint == nil ? .white : ink)
            .opacity(configuration.isPressed ? 0.7 : 1)
    }
}

struct SpeedChip: View {
    @ObservedObject var clip: ClipPlayer
    var changed: () -> Void = {}
    private static let steps = [1, 0.5, 0.25]

    var body: some View {
        Button("\(clip.speed.formatted())×") {
            let next = (Self.steps.firstIndex(of: clip.speed) ?? 0) + 1
            clip.speed = Self.steps[next % Self.steps.count]
            changed()
        }
        .buttonStyle(Chip()).accessibilityLabel(tr("播放速度")).accessibilityValue(tr("\(clip.speed.formatted()) 倍"))
    }
}

struct PhaseChips: View {
    let names: [String]
    let chosen: String?
    let choose: (String) -> Void
    var body: some View {
        HStack(spacing: 8) {
            ForEach(names, id: \.self) { name in
                Button { choose(name) } label: {
                    Text(tr(saved: name)).font(.callout.weight(.semibold)).lineLimit(1).minimumScaleFactor(0.6).padding(.horizontal, 6).frame(maxWidth: .infinity, minHeight: 44)
                        .background(name == chosen ? .white : .quiet, in: Capsule())
                        .foregroundStyle(name == chosen ? ink : .white)
                }
                .buttonStyle(.plain).accessibilityAddTraits(name == chosen ? .isSelected : [])
            }
        }
    }
}

private struct SwingNumbers: View {
    let swing: Swing
    let others: [Swing]

    var body: some View {
        let notes = MotionReview.notes(for: swing, among: others)
        ScrollView {
            VStack(alignment: .leading, spacing: 14) {
                Text(tr("动作数据")).font(.title2.bold())
                ForEach(Metric.allCases.filter { swing.motion?.values[$0] != nil }, id: \.self) { metric in
                    let value = swing.motion!.values[metric]!
                    HStack(alignment: .firstTextBaseline) {
                        Text(metric.title)
                        Spacer()
                        VStack(alignment: .trailing) {
                            Text(metric.text(value)).monospacedDigit().bold()
                            if let note = notes.first(where: { $0.metric == metric }), note.stands {
                                Text(tr("平时 \(metric.text(note.usual))，这杆\(metric.comparison(value, with: note.usual))"))
                                    .font(.caption).foregroundStyle(amber)
                            }
                        }
                    }
                }
                if swing.motion?.phases.addressIsClear == false {
                    Text(tr("起杆前手没有停稳或被挡住，上杆用时无法可靠测量。")).font(.caption).foregroundStyle(.secondary)
                }
                Text(tr("单机位画面估算，只适合和自己同机位的挥杆比较。有 3 杆以上可比时才提示差别。"))
                    .font(.caption).foregroundStyle(.secondary)
            }.padding(24)
        }
        .presentationDetents([.medium, .large]).presentationBackground(ink)
    }
}
