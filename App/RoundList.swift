import SwiftUI

struct RoundList: View {
    @ObservedObject var model: PracticeModel
    @State private var renaming: Round?
    @State private var name = ""
    @State private var deleting: Round?

    @State private var digests: [String: RoundDigest] = [:]
    @State private var showsProgress = false

    /// The practices of each day, newest first.
    private var days: [[Round]] {
        Dictionary(grouping: model.rounds, by: \.dayID).sorted { $0.key > $1.key }.map(\.value)
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 14) {
                HStack {
                    tab(tr("练习"), progress: false).padding(.leading, 4)
                    tab(tr("进步"), progress: true).padding(.leading, 10)
                    Spacer()
                    SettingsMenu()
                }
                Notice(model: model)
                if showsProgress {
                    ProgressPage(model: model)
                } else {
                    ForEach(days, id: \.first?.dayID) { day in
                        heading(day).padding(.top, 6)
                        ForEach(day) { row($0) }
                    }
                }
            }
            .padding(.horizontal, 16).padding(.top, 8).padding(.bottom, 16)
        }
        .safeAreaInset(edge: .bottom, spacing: 0) {
            MainBar {
                Button { Task { await model.prepare() } } label: { Label(tr("开始练习"), systemImage: "circle.fill").imageScale(.small) }
            }
        }
        .task(id: model.rounds) {
            for round in model.rounds { digests[round.id] = await round.digest() }
        }
        .disabled(model.exporting)
        .overlay { if model.exporting { ProgressView(tr("正在合成…")).padding(24).background(.thinMaterial, in: RoundedRectangle(cornerRadius: 18)) } }
        .sheet(item: $model.share) { SharePanel(url: $0.url) }
        .alert(model.problem ?? "", isPresented: $model.problem.isPresent) { Button(tr("好")) {} }
        .alert(tr("给这次练习起个名字"), isPresented: $renaming.isPresent, presenting: renaming) { round in
            TextField(tr("例如 7 号铁"), text: $name)
            Button(tr("保存")) { model.rename(round, to: name) }
            Button(tr("取消"), role: .cancel) {}
        }
        .alert(tr("删除“\(deleting?.title ?? "")”？"), isPresented: $deleting.isPresent, presenting: deleting) { round in
            Button(tr("删除"), role: .destructive) { model.delete(round) }
            Button(tr("取消"), role: .cancel) {}
        } message: { round in
            Text(tr("原片、切好的每一杆和标记都会永久删除，释放 \(fileSize(round.size))。已存到相册的不受影响。"))
        }
    }

    private func tab(_ name: String, progress: Bool) -> some View {
        let on = showsProgress == progress
        return Button { showsProgress = progress } label: {
            Text(name).font(.system(size: 32, weight: .bold)).lineLimit(1).minimumScaleFactor(0.6)
                .foregroundStyle(on ? .white : .white.opacity(0.45)).frame(minHeight: 44).contentShape(Rectangle())
        }.buttonStyle(.plain).accessibilityAddTraits(on ? [.isHeader, .isSelected] : [])
    }

    private func heading(_ day: [Round]) -> some View {
        let shots = day.compactMap { digests[$0.id]?.kinds?.count }.reduce(0, +)
        return HStack(alignment: .firstTextBaseline) {
            Text(day[0].heading).font(.headline)
            Spacer()
            if day.count > 1 { Text(tr("\(day.count) 次 · \(shots) 杆")).font(.subheadline).foregroundStyle(.secondary) }
        }.padding(.horizontal, 4)
    }

    private func row(_ round: Round) -> some View {
        Group {
            if round == model.rounds.first {
                LatestCard(round: round, digest: digests[round.id], open: { model.open(round) }, rate: { model.open(round, rating: true) })
            } else {
                Button { model.open(round) } label: { RoundRow(round: round, digest: digests[round.id]) }.buttonStyle(.plain)
            }
        }
        .contextMenu {
            Section(tr("原片 \(fileSize(round.size))")) {
                Button(tr("改名"), systemImage: "pencil") {
                    name = round.name
                    renaming = round
                }
                Button(tr("导出原片"), systemImage: "square.and.arrow.up") { Task { await model.exportOriginal(of: round) } }
                Button(tr("删除"), systemImage: "trash", role: .destructive) { deleting = round }
            }
        }
    }
}

/// What the list shows about a practice.
private struct RoundDigest {
    /// Nil until the practice has been analysed.
    var kinds: [ShotKind?]?
    var unanswered = 0
    /// The key moments of the shot on the cover, or only when it was hit if nobody could be seen.
    var moments = [1.0]
    var part = Focus().body
}

private extension Round {
    func digest() async -> RoundDigest {
        guard let swings = try? loadSwings() else { return RoundDigest() }
        let kept = swings.filter { $0.state == .kept }, clear = kept.filter { $0.motion != nil }
        let best = clear.last { $0.kind == .good } ?? clear.last ?? kept.last
        return RoundDigest(kinds: kept.map(\.kind), unanswered: kept.filter { !$0.isAnswered }.count,
                           moments: best.map { $0.motion?.keyPoses.map(\.time) ?? [$0.moment] } ?? [1], part: Focus(swings).body)
    }
}

/// The practice to go on with: one shot from address to finish, how it went, and the shots still to rate.
private struct LatestCard: View {
    let round: Round
    let digest: RoundDigest?
    let open: () -> Void
    let rate: () -> Void

    var body: some View {
        let left = digest?.unanswered ?? 0
        VStack(spacing: 0) {
            Button(action: open) {
                VStack(spacing: 0) {
                    Cover(round: round, digest: digest, whole: true).frame(height: 220)
                    words.padding(18)
                }.contentShape(Rectangle())
            }
            if left > 0 {
                Button(action: rate) {
                    Text(tr("继续分好坏，还剩 \(left) 杆")).font(.headline).frame(maxWidth: .infinity, minHeight: 50)
                        .background(Color.quiet, in: Capsule()).contentShape(Capsule())
                }.padding([.horizontal, .bottom], 18)
            }
        }
        .buttonStyle(.plain).background(Color.quiet).clipShape(RoundedRectangle(cornerRadius: 28))
    }

    private var words: some View {
        let kinds = digest?.kinds ?? []
        return VStack(alignment: .leading, spacing: 14) {
            HStack(alignment: .firstTextBaseline, spacing: 14) {
                Text(round.shortTitle).font(.title2.bold()).lineLimit(1).minimumScaleFactor(0.7).layoutPriority(1)
                Text(digest.summary).foregroundStyle(.secondary).lineLimit(1).minimumScaleFactor(0.7)
                Spacer(minLength: 0)
                ForEach(ShotKind.allCases, id: \.self) { kind in
                    let count = kinds.filter { $0 == kind }.count
                    if count > 0 { Text("\(kind.title) \(count)").font(.headline).monospacedDigit().lineLimit(1).foregroundStyle(kind.tint) }
                }
            }
            if !kinds.isEmpty { KindBars(kinds: kinds).frame(height: 26) }
        }
    }
}

private struct RoundRow: View {
    let round: Round
    let digest: RoundDigest?

    var body: some View {
        HStack(spacing: 14) {
            Cover(round: round, digest: digest).frame(width: 60, height: 64).clipShape(RoundedRectangle(cornerRadius: 14))
            VStack(alignment: .leading, spacing: 9) {
                HStack {
                    Text(round.shortTitle).lineLimit(1)
                    Spacer()
                    Text(digest.summary).monospacedDigit()
                }.font(.headline)
                if let kinds = digest?.kinds, !kinds.isEmpty { KindBars(kinds: kinds).frame(height: 14) }
            }
        }.padding(.horizontal, 4).contentShape(Rectangle())
    }
}

private struct Cover: View {
    let round: Round
    let digest: RoundDigest?
    /// Every key moment side by side, not only the finish.
    var whole = false
    var body: some View {
        if let digest {
            HStack(spacing: 2) {
                ForEach(whole ? digest.moments : digest.moments.suffix(1), id: \.self) {
                    Still(movie: round.movie, time: $0, part: digest.part)
                }
            }
        } else {
            Color.quiet
        }
    }
}

/// One bar for each shot in the order they were hit: tall for good, middling for a miss, low while unrated.
private struct KindBars: View {
    let kinds: [ShotKind?]
    var body: some View {
        GeometryReader { space in
            let gap = min(4, space.size.width / CGFloat(kinds.count) / 3)
            HStack(alignment: .bottom, spacing: gap) {
                ForEach(kinds.indices, id: \.self) { index in
                    let kind = kinds[index]
                    RoundedRectangle(cornerRadius: 3).fill(kind?.tint ?? .white.opacity(0.24))
                        .frame(maxWidth: 14).frame(height: space.size.height * (kind == .good ? 1 : kind == .miss ? 0.62 : 0.38))
                }
            }
            .frame(maxHeight: .infinity, alignment: .bottom)
        }.accessibilityHidden(true)
    }
}

private extension Optional where Wrapped == RoundDigest {
    var summary: String {
        guard let digest = self else { return "" }
        return digest.kinds.map { tr("\($0.count) 杆") } ?? tr("等待分析")
    }
}

extension Optional {
    /// Lets an alert be driven by the thing it is about.
    var isPresent: Bool {
        get { self != nil }
        set { if !newValue { self = nil } }
    }
}
