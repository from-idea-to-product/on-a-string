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
    @State private var mode: Mode?
    @State private var showNumbers = false
    @State private var confirmRemove = false
    @State private var warning = ""
    @State private var moving: Task<Void, Never>?
    /// True right after a verdict, when the golfer may add what was off.
    @State private var asking = false
    @State private var choosingClub = false
    @State private var onward = true
    /// How much of the time to do so is left. Nil when there is no hurry.
    @State private var left: Double?
    @Environment(\.accessibilityVoiceOverEnabled) private var voiceOver

    /// What the lower part of the screen is used for, other than rating.
    private enum Mode { case motion, trim }

    private var swing: Swing? { model.swings.first { $0.id == id } }

    var body: some View {
        if let swing {
            let motion = mode == .motion ? swing.motion : nil
            VStack(spacing: 10) {
                ClipStage(clip: clip, skeleton: motion?.pose(at: clip.time, within: clip.frame), part: model.focus.stage,
                          flick: mode == nil ? { move($0) } : nil) {
                    stay()
                    if clip.playing { clip.pause() } else { clip.play(in: kept) }
                }
                .clipShape(UnevenRoundedRectangle(bottomLeadingRadius: 28, bottomTrailingRadius: 28))
                .ignoresSafeArea(edges: .top)
                .overlay { arrows }
                .overlay(alignment: .top) {
                    VStack(spacing: 8) {
                        header(swing)
                        if choosingClub { clubs(swing) }
                    }.padding(.horizontal, 16)
                }
                .overlay(alignment: .bottom) { tools(swing).padding(16) }
                VStack(spacing: 10) {
                    if !warning.isEmpty { Text(warning).foregroundStyle(amber) }
                    if swing.state == .pending {
                        question(swing)
                    } else if let motion {
                        motionPanel(swing, motion)
                    } else if mode == .trim {
                        trimPanel(swing)
                    } else {
                        Group {
                            if asking, let kind = swing.kind {
                                flaws(swing, kind)
                            } else {
                                ShotStrip(swings: model.kept, chosen: id) { go(to: $0) }
                            }
                        }.frame(minHeight: model.kept.count > ShotStrip.across ? 113 : 96, alignment: .top)
                        verdict(swing)
                    }
                }
                .frame(minHeight: model.kept.count > ShotStrip.across ? 169 : 152, alignment: .top)
                .padding(.horizontal, 16)
            }
            .padding(.bottom, 4)
            .task { await load() }
            .onChange(of: id) { present() }
            .onDisappear {
                stay()
                clip.pause()
            }
            .sensoryFeedback(.selection, trigger: id)
            .sheet(isPresented: $showNumbers) { SwingNumbers(swing: swing, others: model.swings) }
        }
    }

    private var row: [Swing] { swing?.state == .pending ? model.pending : model.kept }

    private func neighbour(_ step: Int) -> Swing? {
        guard let place = row.firstIndex(where: { $0.id == id }), row.indices.contains(place + step) else { return nil }
        return row[place + step]
    }

    private func move(_ step: Int) {
        if let next = neighbour(step) { go(to: next.id) }
    }

    private func go(to next: UUID) {
        stay()
        asking = false
        choosingClub = false
        id = next
    }

    private var arrows: some View {
        HStack {
            Button { move(-1) } label: { Image(systemName: "chevron.left") }
                .disabled(neighbour(-1) == nil).accessibilityLabel(tr("上一杆"))
            Spacer()
            Button { move(1) } label: { Image(systemName: "chevron.right") }
                .disabled(neighbour(1) == nil).accessibilityLabel(tr("下一杆"))
        }.buttonStyle(Arrow()).padding(.horizontal, 12)
    }

    private func header(_ swing: Swing) -> some View {
        ZStack {
            HStack {
                Button { dismiss() } label: { Image(systemName: "chevron.left") }.accessibilityLabel(tr("返回"))
                Spacer()
                SteadyMenu(key: "\(id) \(swing.state) \(model.exporting) \(clip.hasSound)") {
                    // Opening the menu must not let the next shot slip under it.
                    Button(tr("分享这一杆"), systemImage: "square.and.arrow.up", action: share).onAppear(perform: stay)
                    if clip.hasSound { SoundToggle() }
                    if swing.state == .kept {
                        Button(tr("不是我打的"), systemImage: "trash", role: .destructive) { stay(); confirmRemove = true }
                    }
                } label: {
                    if model.exporting { ProgressView() } else { Image(systemName: "ellipsis") }
                }.equatable().accessibilityLabel(tr("更多"))
            }
            .buttonStyle(Tool())
            .confirmationDialog(tr("第 \(model.number(of: swing)) 杆不是你打的？"), isPresented: $confirmRemove, titleVisibility: .visible) {
                Button(tr("移出列表"), role: .destructive) { remove() }
                Button(tr("取消"), role: .cancel) {}
            } message: { Text(tr("原片不变，之后可以在原片里补回来。")) }
            if swing.state == .pending {
                Text(tr("待确认")).modifier(Title())
            } else {
                Button {
                    stay()
                    onward = true
                    choosingClub.toggle()
                } label: {
                    HStack(spacing: 7) {
                        Text(tr("第 \(model.number(of: swing)) 杆")) + Text(verbatim: swing.club.map { " · " + $0.title } ?? " / \(model.kept.count)")
                        Image(systemName: "chevron.down").font(.footnote.weight(.heavy)).rotationEffect(.degrees(choosingClub ? 180 : 0))
                    }.lineLimit(1).modifier(Title())
                }.buttonStyle(.plain).accessibilityHint(tr("换球杆"))
            }
        }
    }

    private struct Title: ViewModifier {
        func body(content: Content) -> some View {
            content.font(.headline.weight(.bold)).monospacedDigit().padding(.horizontal, 18).frame(minHeight: 44)
                .background(.thinMaterial, in: Capsule())
        }
    }

    private func clubs(_ swing: Swing) -> some View {
        VStack(spacing: 8) {
            ClubPicker(model: model, chosen: swing.club) { club in
                model.change(swing, to: club, onward: onward)
                choosingClub = false
            }
            Button { onward.toggle() } label: {
                HStack(spacing: 8) {
                    Image(systemName: onward ? "checkmark.circle.fill" : "circle").foregroundStyle(onward ? lime : .white)
                    Text(tr("后面几杆一起改"))
                }
                .font(.callout.weight(.bold)).padding(.horizontal, 16).frame(minHeight: 44)
                .background(ink.opacity(0.72), in: Capsule())
            }.buttonStyle(.plain).accessibilityAddTraits(onward ? .isSelected : [])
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
                if let motion = swing.motion {
                    choice(tr("动作"), .motion) { clip.show(motion.closestPose(to: clip.time)) }
                }
                if swing.state == .kept { choice(tr("剪辑"), .trim) {} }
                if let pair = model.pair(for: swing) {
                    Button(tr("对比")) { path.append(.compare(left: pair.left.id, right: pair.right.id)) }.buttonStyle(Chip())
                }
            }
        }
    }

    private func choice(_ name: String, _ choice: Mode, opened: @escaping () -> Void) -> some View {
        Button(name) {
            stay()
            asking = false
            mode = mode == choice ? nil : choice
            if mode == choice { opened() }
        }.buttonStyle(Chip(on: mode == choice)).accessibilityAddTraits(mode == choice ? .isSelected : [])
    }

    private func trimPanel(_ swing: Swing) -> some View {
        VStack(spacing: 14) {
            TrimBar(movie: round.movie, span: span, time: clip.time, kept: $kept, show: { clip.show($0) }, finished: saveTrim)
                .frame(height: 64)
            HStack {
                Text(tr("\(String(format: "%.1f", kept.upperBound - kept.lowerBound)) 秒")).monospacedDigit().foregroundStyle(.secondary)
                Spacer()
                if swing.start != swing.autoStart || swing.end != swing.autoEnd {
                    Button {
                        save { $0.start = $0.autoStart; $0.end = $0.autoEnd }
                        present()
                    } label: { Label(tr("恢复自动起止"), systemImage: "arrow.uturn.backward") }.buttonStyle(Chip())
                }
            }.frame(minHeight: 44)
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
                Button { rate(kind) } label: {
                    HStack(spacing: 8) {
                        Image(systemName: kind == .good ? "checkmark" : "xmark").fontWeight(.heavy).accessibilityHidden(true)
                        Text(kind.title)
                        if swing.called == kind { Image(systemName: "mic.fill").font(.footnote).accessibilityLabel(tr("当时判断")) }
                    }
                }
                .buttonStyle(Wide(tint: swing.kind == kind ? kind.tint : nil, plain: kind.tint, height: 46))
                .accessibilityAddTraits(swing.kind == kind ? .isSelected : [])
            }
        }
    }

    private func flaws(_ swing: Swing, _ kind: ShotKind) -> some View {
        VStack(spacing: 10) {
            HStack(alignment: .firstTextBaseline) {
                Text(kind == .good ? tr("好球，还差一点什么？") : tr("坏球，差在哪？")).font(.headline)
                Spacer()
                Text(tr("不点也行")).font(.footnote).foregroundStyle(.secondary)
            }
            HStack(spacing: 8) {
                ForEach(Flaw.allCases, id: \.self) { flaw in
                    Button(flaw.title) {
                        save { $0.toggle(flaw) }
                        moveOn(after: 1.6)
                    }
                    .buttonStyle(Chip(on: swing.has(flaw), tint: .white))
                    .accessibilityAddTraits(swing.has(flaw) ? .isSelected : [])
                }
                Spacer(minLength: 0)
            }
            Capsule().fill(Color.quiet).frame(height: 3)
                .overlay { if let left { Capsule().fill(.secondary).scaleEffect(x: left, anchor: .leading) } }
                .clipShape(Capsule())
                .accessibilityHidden(true)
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
        save { $0.state = state }
        guard state == .ignored else { return }
        if let next = model.next(after: swing) { go(to: next.id) } else { dismiss() }
    }

    /// The first tap rates, the second opens the flaws again, and one more takes the verdict back.
    private func rate(_ kind: ShotKind) {
        if swing?.kind != kind {
            save { $0.kind = kind }
            asking = true
            moveOn(after: 2)
        } else if asking {
            stay()
            asking = false
            save { $0.kind = nil }
        } else {
            asking = true
        }
    }

    /// Goes to the next shot without a verdict, unless the golfer does something else before the time is up.
    private func moveOn(after seconds: Double) {
        stay()
        guard !voiceOver else { return }
        left = 1
        withAnimation(.linear(duration: seconds)) { left = 0 }
        moving = Task {
            try? await Task.sleep(for: .seconds(seconds))
            guard !Task.isCancelled else { return }
            if let next = model.next(after: swing) { go(to: next.id) } else { asking = false }
        }
    }

    private func stay() {
        moving?.cancel()
        left = nil
    }

    private func share() {
        guard let swing else { return }
        stay()
        clip.pause()
        Task { await model.export([swing], speed: clip.speed) }
    }

    private func remove() {
        let next = neighbour(1) ?? neighbour(-1)
        save { $0.state = .ignored }
        if let next { go(to: next.id) } else { dismiss() }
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
    var plain = Color.white
    var height: CGFloat = 50
    func makeBody(configuration: Configuration) -> some View {
        configuration.label.font(height > 50 ? .title3.bold() : .headline).frame(maxWidth: .infinity, minHeight: height)
            .background(tint ?? .quiet, in: Capsule()).foregroundStyle(tint == nil ? plain : ink)
            .opacity(configuration.isPressed ? 0.7 : 1)
    }
}

/// The way to the next picture, easy to see on any background and to hit with a glove on.
private struct Arrow: ButtonStyle {
    @Environment(\.isEnabled) private var enabled
    func makeBody(configuration: Configuration) -> some View {
        configuration.label.font(.system(size: 28, weight: .heavy)).foregroundStyle(.white)
            .frame(width: 64, height: 64).background(ink.opacity(0.5), in: Circle())
            .overlay { Circle().strokeBorder(.white.opacity(0.35), lineWidth: 1) }
            .opacity(enabled ? (configuration.isPressed ? 0.7 : 1) : 0.3)
    }
}

/// Every shot by number, coloured by its verdict.
private struct ShotStrip: View {
    static let across = 11
    let swings: [Swing]
    let chosen: UUID
    let choose: (UUID) -> Void

    var body: some View {
        VStack(spacing: 8) {
            HStack {
                let said = swings.first { $0.id == chosen }?.flaws ?? []
                Text(said.isEmpty ? tr("左右滑换一杆") : said.map(\.title).joined(separator: " · ")).lineLimit(1)
                Spacer()
                let left = swings.filter { $0.kind == nil }.count
                Text(left == 0 ? tr("都分好了") : tr("还有 \(left) 杆没分"))
            }.font(.footnote).foregroundStyle(.secondary)
            ScrollViewReader { reader in
                ScrollView {
                    LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 5), count: Self.across), spacing: 5) {
                        ForEach(Array(swings.enumerated()), id: \.element.id) { index, swing in
                            Button { choose(swing.id) } label: { number(index + 1, swing) }.buttonStyle(.plain)
                        }
                    }.padding(3)
                }
                .scrollBounceBehavior(.basedOnSize).scrollIndicators(.hidden)
                .frame(height: swings.count > Self.across ? 85 : 45).padding(.horizontal, -3)
                .onAppear { reader.scrollTo(chosen) }
                .onChange(of: chosen) { withAnimation { reader.scrollTo(chosen) } }
            }
        }
    }

    private func number(_ number: Int, _ swing: Swing) -> some View {
        Text("\(number)").font(.system(size: 15, weight: .bold)).monospacedDigit()
            .foregroundStyle(swing.kind == nil ? .white : ink)
            .frame(maxWidth: .infinity, minHeight: 37)
            .background(swing.kind?.tint ?? .quiet, in: RoundedRectangle(cornerRadius: 11))
            .overlay(alignment: .bottom) {
                if swing.flaws?.isEmpty == false { Circle().fill(ink).frame(width: 5, height: 5).padding(.bottom, 3) }
            }
            .overlay { if swing.id == chosen { RoundedRectangle(cornerRadius: 13).stroke(.white, lineWidth: 2.5).padding(-2) } }
            .accessibilityLabel(tr("第 \(number) 杆，\(swing.kind?.title ?? tr("未标好坏"))"))
            .accessibilityAddTraits(swing.id == chosen ? .isSelected : [])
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
