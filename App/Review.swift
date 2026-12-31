import AVFoundation
import SwiftUI
import UIKit

enum Stop: Hashable {
    case shot(UUID)
    case original
    case compare(left: UUID, right: UUID, lesson: Metric? = nil)
    case reference(UUID)
}

private enum Filter: Hashable {
    /// Without a kind it means the shots with a tag but no verdict.
    case all, unrated, kind(ShotKind?), flaw(ShotKind?, Flaw)

    var isKind: Bool { if case .kind = self { true } else { false } }
    var flaw: Flaw? { if case .flaw(_, let flaw) = self { flaw } else { nil } }
}

struct Review: View {
    @ObservedObject var model: PracticeModel
    let round: Round
    @State private var path: [Stop] = []
    @State private var only = Filter.all
    @State private var picked: Club?
    @State private var length = 0.0
    @State private var hasSound = false

    var body: some View {
        NavigationStack(path: $path) {
            shots.background(ink).toolbar(.hidden, for: .navigationBar)
                .navigationDestination(for: Stop.self) { stop in
                    Group {
                        switch stop {
                        case .shot(let id): SwingDetail(model: model, round: round, path: $path, id: id)
                        case .original: Original(model: model, round: round, path: $path)
                        case .compare(let left, let right, let lesson):
                            Compare(model: model, round: round, left: left, right: right, lesson: lesson)
                        case .reference(let id):
                            if let swing = model.swings.first(where: { $0.id == id }) {
                                ReferencePage(model: model, shot: Filmed(round: round, swing: swing, part: model.focus.body))
                            }
                        }
                    }
                    .background(ink).toolbar(.hidden, for: .navigationBar)
                }
        }
        .onAppear { if model.rating, let first = model.next() { path = [.shot(first.id)] } }
        .disabled(model.exporting)
        .sheet(item: $model.share) { SharePanel(url: $0.url) }
        .alert(model.problem ?? "", isPresented: $model.problem.isPresent) { Button(tr("好")) {} }
    }

    /// In the order they were used. Nil stands for shots whose club nobody noted.
    private var clubs: [Club?] {
        model.kept.reduce(into: []) { if !$0.contains($1.club) { $0.append($1.club) } }
    }

    /// Clubs swing differently, so this page shows one at a time.
    private var club: Club? { clubs.contains(picked) ? picked : clubs.first ?? nil }
    private var kept: [Swing] { clubs.count > 1 ? model.kept.filter { $0.club == club } : model.kept }

    private func swings(_ filter: Filter) -> [Swing] {
        switch filter {
        case .all: return model.pending + kept
        case .unrated: return kept.filter { !$0.isAnswered }
        case .kind(let kind): return kept.filter { $0.kind == kind && $0.isAnswered }
        case .flaw(let kind, let flaw): return kept.filter { $0.kind == kind && $0.has(flaw) }
        }
    }

    private var shots: some View {
        VStack(spacing: 0) {
            header.padding(.horizontal, 16).padding(.bottom, 8)
            ScrollView {
                VStack(alignment: .leading, spacing: 16) {
                    if !model.notice.isEmpty { Text(model.notice).font(.footnote).foregroundStyle(amber).padding(.horizontal, 4) }
                    if clubs.count > 1 {
                        ChipRow(names: clubs.map { club in
                            (club, [club?.title ?? tr("没记球杆"), tr("\(model.kept.filter { $0.club == club }.count) 杆")].joined(separator: " · "))
                        }, chosen: club) {
                            picked = $0
                            only = .all
                        }
                    }
                    let contrast = model.contrast(only.flaw, among: kept)
                    if let pair = contrast.pair {
                        Button {
                            path.append(.compare(left: pair.left.id, right: pair.right.id, lesson: contrast.clearest?.metric))
                        } label: {
                            Lesson(movie: round.movie, part: model.focus.body, contrast: contrast, pair: pair, flaw: only.flaw)
                        }.buttonStyle(.plain)
                    }
                    if model.pending.isEmpty, model.kept.isEmpty {
                        Text(tr("没有切到击球。打开右上角菜单里的原片，可以自己补上。")).foregroundStyle(.secondary)
                    } else {
                        if kept.contains(where: \.hasFlaws) { flawFilters } else { filters }
                    }
                    LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 8), count: 3), spacing: 8) {
                        ForEach(swings(only)) { swing in
                            Button { path.append(.shot(swing.id)) } label: { cell(swing) }.buttonStyle(.plain)
                        }
                    }
                }.padding(.horizontal, 16).padding(.vertical, 8)
            }
        }
        .safeAreaInset(edge: .bottom, spacing: 0) { if !model.kept.isEmpty || !model.pending.isEmpty { MainBar { mainButton } } }
        .task {
            let movie = AVURLAsset(url: round.movie)
            length = (try? await movie.load(.duration).seconds) ?? 0
            hasSound = (try? await movie.loadTracks(withMediaType: .audio).isEmpty) == false
        }
    }

    private var header: some View {
        HStack(spacing: 8) {
            Button { model.close() } label: { Image(systemName: "chevron.left") }.accessibilityLabel(tr("返回练习列表"))
            Text([round.title, model.kept.isEmpty ? nil : tr("\(model.kept.count) 杆")].compactMap { $0 }.joined(separator: " · "))
                .font(.headline).monospacedDigit().lineLimit(1).minimumScaleFactor(0.7).frame(maxWidth: .infinity)
            Menu {
                Button(tr("原片 \(clock(length))"), systemImage: "film") { path.append(.original) }
                if !model.kept.isEmpty { Section(tr("分享")) { shareChoices } }
            } label: {
                if model.exporting { ProgressView() } else { Image(systemName: "ellipsis") }
            }.menuStyle(.button).accessibilityLabel(tr("更多"))
        }.buttonStyle(Tool())
    }

    private var filters: some View {
        HStack(spacing: 0) {
            choice(tr("全部 \(kept.count)"), .all)
            choice(tr("没分 \(swings(.unrated).count)"), .unrated)
            ForEach(ShotKind.allCases, id: \.self) { choice("\($0.title) \(swings(.kind($0)).count)", .kind($0)) }
        }.padding(4).background(Color.quiet, in: Capsule())
    }

    /// Good shots and misses with what was off in each. Tapping the chosen one again shows everything.
    private var flawFilters: some View {
        VStack(spacing: 10) {
            ForEach([.good, .miss, nil].filter { $0 != nil || !swings(.kind(nil)).isEmpty }, id: \.self) { (kind: ShotKind?) in
                HStack(spacing: 6) {
                    choice("\(kind?.title ?? tr("没判")) \(swings(.kind(kind)).count)", .kind(kind), plain: kind?.tint ?? .white.opacity(0.7))
                    ForEach(Flaw.allCases, id: \.self) { flaw in
                        choice("\(flaw.title) \(swings(.flaw(kind, flaw)).count)", .flaw(kind, flaw), plain: .quiet)
                    }
                }
            }
            HStack {
                Text(tr("\(swings(only).count) 杆")).foregroundStyle(.secondary)
                Spacer()
                if only != .all {
                    Button { only = .all } label: { Text(tr("看全部")).frame(minHeight: 44).contentShape(Rectangle()) }
                } else if !swings(.unrated).isEmpty {
                    Button { only = .unrated } label: {
                        Text(tr("只看没分的 \(swings(.unrated).count)")).frame(minHeight: 44).contentShape(Rectangle())
                    }
                }
            }.font(.subheadline).monospacedDigit().padding(.horizontal, 4).frame(minHeight: 44).padding(.vertical, -6)
        }
    }

    private func choice(_ name: String, _ filter: Filter, plain: Color? = nil) -> some View {
        let on = only == filter
        return Button { only = on && plain != nil ? .all : filter } label: {
            Text(name).font(plain == nil ? .subheadline.weight(.semibold) : .footnote.weight(.semibold))
                .monospacedDigit().lineLimit(1).minimumScaleFactor(0.7)
                .padding(.horizontal, 6).frame(maxWidth: .infinity, minHeight: 44)
                .background(on ? .white : plain ?? .clear, in: Capsule())
                .foregroundStyle(on || filter.isKind && plain != nil ? ink : .white)
                .contentShape(Capsule())
        }.buttonStyle(.plain).accessibilityAddTraits(on ? .isSelected : [])
    }

    @ViewBuilder private var mainButton: some View {
        if let next = model.next() {
            Button(model.pending.isEmpty ? tr("继续分好坏，还剩 \(model.unrated.count) 杆") : tr("先确认 \(model.pending.count) 杆是不是你打的")) {
                path.append(.shot(next.id))
            }
        } else {
            Menu { shareChoices } label: {
                Label(model.exporting ? tr("正在合成…") : tr("分享"), systemImage: "square.and.arrow.up")
            }.menuStyle(.button)
        }
    }

    @ViewBuilder private var shareChoices: some View {
        if let pair = model.contrast(among: kept).pair {
            Button(tr("一好一坏，左右对比")) { Task { await model.export(pair.left, beside: pair.right) } }
        }
        Button(tr("全部 \(model.kept.count) 杆，连成一段")) { Task { await model.export(model.kept) } }
        if hasSound { SoundToggle() }
    }

    private func cell(_ swing: Swing) -> some View {
        let number = model.number(of: swing)
        return Still(movie: round.movie, time: swing.motion?.phases.top ?? swing.moment, part: model.focus.body)
            .frame(height: 132)
            .overlay {
                if swing.state == .pending {
                    ink.opacity(0.62).overlay { Text(tr("是你打的？")).font(.callout.weight(.semibold)) }
                }
            }
            .overlay(alignment: .bottomLeading) {
                if swing.state == .kept {
                    Text("\(number)").font(.system(size: 16, weight: .heavy)).monospacedDigit()
                        .foregroundStyle(swing.kind == nil ? .white : ink)
                        .padding(.horizontal, 8).frame(minWidth: 32, minHeight: 32)
                        .background(swing.kind?.tint ?? ink.opacity(0.82), in: Capsule()).padding(7)
                }
            }
            .overlay(alignment: .bottomTrailing) {
                if swing.isLiked { Image(systemName: "heart.fill").foregroundStyle(lime).shadow(radius: 3).padding(12) }
            }
            .clipShape(RoundedRectangle(cornerRadius: 18))
            .accessibilityElement()
            .accessibilityValue(swing.isLiked ? tr("喜欢") : "")
            .accessibilityLabel(swing.state == .pending ? tr("待确认，\(clock(swing.moment))")
                                : tr("第 \(number) 杆，\(swing.kind?.title ?? tr("未标好坏"))"))
    }
}

/// Holds the main button of a page below its list, so that it never covers anything.
struct MainBar<Content: View>: View {
    @ViewBuilder let button: Content
    var body: some View {
        button.buttonStyle(Primary()).padding(.horizontal, 16).padding(.top, 12).padding(.bottom, 8)
            .frame(maxWidth: .infinity).background(ink)
            .overlay(alignment: .top) { Color.quiet.frame(height: 1) }
    }
}

/// What the misses, or the shots with one flaw, do differently, with one of each at impact.
private struct Lesson: View {
    let movie: URL
    let part: CGRect
    let contrast: Contrast
    let pair: (left: Swing, right: Swing)
    let flaw: Flaw?

    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: 2) {
                picture(pair.left, flaw == nil ? ShotKind.good.title : tr("其他"), flaw == nil ? lime : ink.opacity(0.82))
                picture(pair.right, flaw?.title ?? ShotKind.miss.title, flaw == nil ? amber : .white)
            }
            HStack(spacing: 12) {
                VStack(alignment: .leading, spacing: 4) {
                    Text(headline).font(.title3.bold())
                    if let detail { Text(detail).font(.subheadline).foregroundStyle(.secondary) }
                }
                Spacer(minLength: 0)
                Image(systemName: "chevron.right").fontWeight(.bold)
            }.padding(.horizontal, 18).padding(.vertical, 14)
        }
        .background(Color.quiet).clipShape(RoundedRectangle(cornerRadius: 26)).contentShape(Rectangle())
    }

    private var headline: String {
        if let note = contrast.clearest {
            let difference = note.metric.comparison(note.value, with: note.usual)
            return flaw.map { tr("你说\($0.title)的，\(difference)") } ?? tr("坏球\(difference)")
        }
        if contrast.notes.isEmpty { return flaw.map { tr("看看\($0.title)的") } ?? tr("看看好球和坏球") }
        return flaw.map { tr("\($0.title)的，动作没有明显差别") } ?? tr("好球和坏球没有明显差别")
    }

    private var detail: String? {
        if let note = contrast.clearest {
            let title = note.metric.title, usual = note.metric.text(note.usual), value = note.metric.text(note.value)
            return flaw == nil ? tr("\(title)：好球 \(usual)，坏球 \(value)") : tr("\(title)：其他 \(usual)，这些 \(value)")
        }
        if contrast.notes.isEmpty { return flaw == nil ? tr("好坏各满 3 杆，就告诉你差在哪") : tr("满 3 杆，就告诉你差在哪") }
        return nil
    }

    private func picture(_ swing: Swing, _ name: String, _ tint: Color) -> some View {
        Still(movie: movie, time: swing.moment, part: part).frame(height: 180)
            .overlay(alignment: .topLeading) {
                Text(name).font(.footnote.bold()).foregroundStyle(tint == ink.opacity(0.82) ? .white : ink)
                    .padding(.horizontal, 12).padding(.vertical, 5).background(tint, in: Capsule()).padding(10)
            }
    }
}

/// Whether exported videos keep the sound of the range.
struct SoundToggle: View {
    @AppStorage(PracticeModel.soundSetting) private var sound = true
    var body: some View {
        Toggle(tr("导出带现场声音"), systemImage: sound ? "speaker.wave.2" : "speaker.slash", isOn: $sound)
            .menuActionDismissBehavior(.disabled)
    }
}

/// A menu that is rebuilt only when its key changes. On a page that follows a playing video it would
/// otherwise be rebuilt with every frame, and taps on it get lost.
struct SteadyMenu<Content: View, Symbol: View>: View, Equatable {
    let key: String
    @ViewBuilder let content: () -> Content
    @ViewBuilder let label: () -> Symbol

    nonisolated static func == (a: Self, b: Self) -> Bool { a.key == b.key }

    var body: some View { Menu(content: content, label: label).menuStyle(.button) }
}

/// Shares at once, or lets the golfer choose about the sound first where there is any.
struct ShareMenu: View {
    let what: String
    let exporting: Bool
    let hasSound: Bool
    let share: () -> Void

    var body: some View {
        Group {
            if hasSound {
                SteadyMenu(key: "\(what) \(exporting)") {
                    Button(tr("分享"), systemImage: "square.and.arrow.up", action: share)
                    SoundToggle()
                } label: { symbol }.equatable()
            } else {
                Button(action: share) { symbol }
            }
        }.buttonStyle(Tool())
    }

    @ViewBuilder private var symbol: some View {
        if exporting { ProgressView() } else { Image(systemName: "square.and.arrow.up") }
    }
}

struct SharePanel: UIViewControllerRepresentable {
    let url: URL
    func makeUIViewController(context: Context) -> UIActivityViewController {
        UIActivityViewController(activityItems: [url], applicationActivities: nil)
    }
    func updateUIViewController(_ controller: UIActivityViewController, context: Context) {}
}
