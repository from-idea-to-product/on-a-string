import AVFoundation
import SwiftUI
import UIKit

enum Stop: Hashable {
    case shot(UUID)
    case original
    case compare(left: UUID, right: UUID, lesson: Metric? = nil)
}

private enum Filter: Hashable, CaseIterable {
    case all, unrated, good, miss

    func name(_ count: Int) -> String {
        switch self {
        case .all: return tr("全部 \(count)")
        case .unrated: return tr("没分 \(count)")
        case .good: return "\(ShotKind.good.title) \(count)"
        case .miss: return "\(ShotKind.miss.title) \(count)"
        }
    }
}

struct Review: View {
    @ObservedObject var model: PracticeModel
    let round: Round
    @State private var path: [Stop] = []
    @State private var only = Filter.all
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

    private func swings(_ filter: Filter) -> [Swing] {
        switch filter {
        case .all: return model.pending + model.kept
        case .unrated: return model.unrated
        case .good: return model.kept.filter { $0.kind == .good }
        case .miss: return model.kept.filter { $0.kind == .miss }
        }
    }

    private var shots: some View {
        VStack(spacing: 0) {
            header.padding(.horizontal, 16).padding(.bottom, 8)
            ScrollView {
                VStack(alignment: .leading, spacing: 16) {
                    if !model.notice.isEmpty { Text(model.notice).font(.footnote).foregroundStyle(amber).padding(.horizontal, 4) }
                    if let pair = model.typicalPair {
                        let notes = MotionReview.goodAgainstMiss(model.swings)
                        Button {
                            path.append(.compare(left: pair.left.id, right: pair.right.id, lesson: notes.first(where: \.stands)?.metric))
                        } label: {
                            Lesson(movie: round.movie, part: model.focus.body, pair: pair, notes: notes)
                        }.buttonStyle(.plain)
                    }
                    if model.pending.isEmpty, model.kept.isEmpty {
                        Text(tr("没有切到击球。打开右上角菜单里的原片，可以自己补上。")).foregroundStyle(.secondary)
                    } else {
                        filters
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
            ForEach(Filter.allCases, id: \.self) { filter in
                Button { only = filter } label: {
                    Text(filter.name(filter == .all ? model.kept.count : swings(filter).count))
                        .font(.subheadline.weight(.semibold)).monospacedDigit().lineLimit(1).minimumScaleFactor(0.7)
                        .padding(.horizontal, 6).frame(maxWidth: .infinity, minHeight: 44)
                        .background(only == filter ? .white : .clear, in: Capsule())
                        .foregroundStyle(only == filter ? ink : .white)
                        .contentShape(Capsule())
                }.buttonStyle(.plain).accessibilityAddTraits(only == filter ? .isSelected : [])
            }
        }.padding(4).background(Color.quiet, in: Capsule())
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
        if let pair = model.typicalPair {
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
            .clipShape(RoundedRectangle(cornerRadius: 18))
            .accessibilityElement()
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

/// What the misses do differently, with one of each kind at impact.
private struct Lesson: View {
    let movie: URL
    let part: CGRect
    let pair: (left: Swing, right: Swing)
    let notes: [MotionNote]

    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: 2) {
                picture(pair.left)
                picture(pair.right)
            }
            HStack(spacing: 12) {
                VStack(alignment: .leading, spacing: 4) {
                    if let note = notes.first(where: \.stands) {
                        Text(note.headline).font(.title3.bold())
                        Text(tr("\(note.metric.title)：好球 \(note.metric.text(note.usual))，坏球 \(note.metric.text(note.value))"))
                            .font(.subheadline).foregroundStyle(.secondary)
                    } else {
                        Text(notes.isEmpty ? tr("看看好球和坏球") : tr("好球和坏球没有明显差别")).font(.title3.bold())
                        if notes.isEmpty {
                            Text(tr("好坏各满 3 杆，就告诉你差在哪")).font(.subheadline).foregroundStyle(.secondary)
                        }
                    }
                }
                Spacer(minLength: 0)
                Image(systemName: "chevron.right").fontWeight(.bold)
            }.padding(.horizontal, 18).padding(.vertical, 14)
        }
        .background(Color.quiet).clipShape(RoundedRectangle(cornerRadius: 26)).contentShape(Rectangle())
    }

    private func picture(_ swing: Swing) -> some View {
        Still(movie: movie, time: swing.moment, part: part).frame(height: 180)
            .overlay(alignment: .topLeading) {
                if let kind = swing.kind {
                    Text(kind.title).font(.footnote.bold()).foregroundStyle(ink)
                        .padding(.horizontal, 12).padding(.vertical, 5).background(kind.tint, in: Capsule()).padding(10)
                }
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
