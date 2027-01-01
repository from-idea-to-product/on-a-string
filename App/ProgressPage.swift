import SwiftUI

/// What one club did on one day, over all practices of that day.
struct ClubDay: Identifiable {
    let id: String
    let label: String
    let shots: [Filmed]

    private var rated: [Swing] { shots.map(\.swing).filter { $0.kind != nil } }
    var isTelling: Bool { rated.count >= MotionReview.enough }
    var goodShare: Double { Double(rated.filter { $0.kind == .good }.count) / Double(max(1, rated.count)) }

    /// A shot worth looking at, a good one if there is any.
    var example: Filmed? {
        let clear = shots.filter { $0.swing.motion != nil && $0.swing.impact != nil }
        return clear.last { $0.swing.kind == .good } ?? clear.last
    }

    /// Out of ten shots the golfer said something about. Nil on days when no flaw was noted at all.
    func tenths(_ flaw: Flaw) -> Int? {
        let answered = shots.map(\.swing).filter(\.isJudged)
        guard answered.contains(where: \.hasFlaws) else { return nil }
        return Int((Double(answered.filter { $0.has(flaw) }.count) / Double(answered.count) * 10).rounded())
    }

    func usual(_ metric: Metric) -> Double? { MotionReview.usual(shots.map(\.swing), metric) }

    /// Whether the share of good shots changed by more than chance would explain nine times out of ten.
    func differs(from other: ClubDay) -> Bool {
        let n = Double(rated.count), m = Double(other.rated.count)
        let share = (goodShare * n + other.goodShare * m) / (n + m)
        return abs(goodShare - other.goodShare) > 1.64 * (share * (1 - share) * (1 / n + 1 / m)).squareRoot()
    }
}

struct ClubProgress {
    let club: Club
    let days: [ClubDay]
    var shots: Int { days.map(\.shots.count).reduce(0, +) }
    /// The first day and the latest ones, as many as fit side by side.
    var telling: [ClubDay] {
        let all = days.filter(\.isTelling)
        return all.count > 6 ? all.prefix(1) + all.suffix(5) : all
    }

    static func load(_ rounds: [Round]) async -> [ClubProgress] {
        var shots: [Club: [Filmed]] = [:]
        for round in rounds.reversed() {
            guard let swings = try? round.loadSwings() else { continue }
            let focus = round.focus(on: swings)
            for swing in swings where swing.state == .kept {
                if let club = swing.club { shots[club, default: []].append(Filmed(round: round, swing: swing, focus: focus)) }
            }
        }
        return shots.map { club, shots in
            let days = Dictionary(grouping: shots, by: \.round.dayID).sorted { $0.key < $1.key }
            return ClubProgress(club: club, days: days.map { ClubDay(id: $0.key, label: $0.value[0].round.shortDay, shots: $0.value) })
        }.sorted { $0.shots > $1.shots }
    }
}

/// How the golfer changes from day to day, only against themselves and with the same club.
struct ProgressPage: View {
    @ObservedObject var model: PracticeModel
    @State private var all: [ClubProgress]?
    @State private var club: Club?
    @State private var day: String?
    @State private var comparing: Pair?
    @State private var histories: [ClubHistory]?
    @State private var training = false

    private struct Pair: Identifiable {
        let left: Filmed, right: Filmed
        var id: UUID { right.swing.id }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            if let histories { training(histories) }
            if let all, let progress = all.first(where: { $0.club == club }) ?? all.first {
                clubs(all, chosen: progress.club)
                page(progress)
            } else if all != nil {
                Text(tr("录制前选好球杆，这里就会按球杆记下你的变化。\n以前的练习也能补：打开一杆，点上面的“第 1 杆”，选球杆。"))
                    .foregroundStyle(.secondary).padding(.horizontal, 4).padding(.top, 8)
            }
        }
        .task(id: model.rounds) {
            histories = await ClubHistory.load(model.rounds)
            all = await ClubProgress.load(model.rounds)
        }
        .fullScreenCover(isPresented: $training) {
            TrainPage(model: model, all: histories ?? [], club: club.map { .some($0) }).preferredColorScheme(.dark)
        }
        .fullScreenCover(item: $comparing) { pair in
            Compare(model: model, round: pair.left.round, left: pair.left.swing.id, right: pair.right.swing.id, across: [pair.left, pair.right])
                .background(ink).preferredColorScheme(.dark)
        }
    }

    /// The way to what to work on, showing the first drill.
    private func training(_ histories: [ClubHistory]) -> some View {
        let first = (histories.first { $0.club == club } ?? histories.first)?.plan.first?.drill
        return Button { training = true } label: {
            HStack(spacing: 14) {
                Image((first ?? Drill.basics[0]).picture).resizable().scaledToFill().frame(width: 96, height: 84).clipped()
                    .scaleEffect(x: model.leftHanded ? -1 : 1).accessibilityHidden(true)
                VStack(alignment: .leading, spacing: 4) {
                    Text(tr("练什么")).font(.subheadline.weight(.semibold)).foregroundStyle(lime)
                    Text(first?.title ?? tr("先练谁都用得上的")).font(.title3.weight(.heavy)).lineLimit(2).minimumScaleFactor(0.8)
                }.multilineTextAlignment(.leading)
                Spacer(minLength: 0)
                Image(systemName: "chevron.right").foregroundStyle(.secondary).padding(.trailing, 18)
            }.background(Color.quiet).clipShape(RoundedRectangle(cornerRadius: 26)).contentShape(Rectangle())
        }.buttonStyle(.plain)
    }

    private func clubs(_ all: [ClubProgress], chosen: Club) -> some View {
        ChipRow(names: all.map { ($0.club, $0.club.title) }, chosen: chosen) {
            club = $0
            day = nil
        }
    }

    @ViewBuilder private func page(_ progress: ClubProgress) -> some View {
        let days = progress.telling
        let sub = [progress.club.title, tr("\(progress.days.count) 天"), tr("\(progress.shots) 杆")].joined(separator: " · ")
        if days.count >= MotionReview.enough, let first = days.first, let now = days.first(where: { $0.id == day }) ?? days.last {
            pictures(first, now)
            words(headline(first, now), sub)
            bars(days, now)
            table(first, now)
        } else {
            if let last = progress.days.last { pictures(nil, last) }
            words(tr("再练 \(MotionReview.enough - days.count) 天，就能看变化"), sub)
            Text(tr("每天至少给 3 杆分好坏，这一天才算数。")).font(.subheadline).foregroundStyle(.secondary).padding(.horizontal, 4)
        }
    }

    private func headline(_ first: ClubDay, _ now: ClubDay) -> String {
        let before = Int((first.goodShare * 10).rounded()), after = Int((now.goodShare * 10).rounded())
        if now.id == first.id { return tr("第一天，好球 \(before) 成") }
        return now.differs(from: first) ? tr("好球从 \(before) 成到 \(after) 成") : tr("好球还看不出变化")
    }

    private func words(_ headline: String, _ sub: String) -> some View {
        VStack(alignment: .leading, spacing: 3) {
            Text(headline).font(.title2.weight(.heavy))
            Text(sub).font(.subheadline.weight(.semibold)).foregroundStyle(.secondary)
        }.padding(.horizontal, 4)
    }

    private func pictures(_ first: ClubDay?, _ now: ClubDay) -> some View {
        let left = first.flatMap { $0.id == now.id ? nil : $0.example }, right = now.example
        return Button {
            if let left, let right { comparing = Pair(left: left, right: right) }
        } label: {
            HStack(spacing: 2) {
                if let left, let first { picture(left, tr("第一天 \(first.label)")) }
                if let right { picture(right, now.label) }
            }.clipShape(RoundedRectangle(cornerRadius: 26))
        }
        .buttonStyle(.plain).allowsHitTesting(left != nil)
        .accessibilityLabel(tr("左右对比第一天和 \(now.label)"))
    }

    private func picture(_ shot: Filmed, _ name: String) -> some View {
        Still(movie: shot.round.movie, time: shot.swing.motion?.phases.top ?? shot.swing.moment, part: shot.focus.body).frame(height: 160)
            .overlay(alignment: .topLeading) {
                Text(name).font(.footnote.weight(.heavy)).monospacedDigit()
                    .padding(.horizontal, 12).padding(.vertical, 5).background(ink.opacity(0.82), in: Capsule()).padding(10)
            }
    }

    private func bars(_ days: [ClubDay], _ now: ClubDay) -> some View {
        HStack(alignment: .bottom, spacing: 0) {
            ForEach(days) { each in
                let on = each.id == now.id
                Button { day = each.id } label: {
                    VStack(spacing: 6) {
                        Text(each.goodShare.formatted(.percent.precision(.fractionLength(0)))).font(.callout.weight(.heavy)).opacity(on ? 1 : 0)
                        UnevenRoundedRectangle(topLeadingRadius: 4, topTrailingRadius: 4).fill(lime.opacity(on ? 1 : 0.42))
                            .frame(width: 22, height: max(3, 100 * each.goodShare))
                        Color.quiet.frame(height: 1)
                        Text(each.label).font(.caption.weight(.bold)).foregroundStyle(on ? .white : .secondary)
                    }
                    .monospacedDigit().lineLimit(1).frame(maxWidth: .infinity).frame(height: 152, alignment: .bottom).contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel(tr("\(each.label)，好球 \(each.goodShare.formatted(.percent.precision(.fractionLength(0))))"))
                .accessibilityAddTraits(on ? .isSelected : [])
            }
        }
        .sensoryFeedback(.selection, trigger: day)
    }

    private func table(_ first: ClubDay, _ now: ClubDay) -> some View {
        let metric = clearest(first, now)
        return Grid(alignment: .trailing, horizontalSpacing: 18, verticalSpacing: 8) {
            GridRow {
                Text(tr("每 10 杆里")).frame(maxWidth: .infinity, alignment: .leading)
                Text(tr("第一天"))
                Text(now.label)
            }.font(.footnote.weight(.semibold)).foregroundStyle(.secondary)
            ForEach(Flaw.allCases, id: \.self) { flaw in
                row(flaw.title, first.tenths(flaw).map { tr("\($0) 杆") }, now.tenths(flaw).map { tr("\($0) 杆") })
            }
            if let metric { row(metric.title, first.usual(metric).map(metric.text), now.usual(metric).map(metric.text)) }
        }.monospacedDigit().padding(.horizontal, 4)
    }

    private func row(_ name: String, _ before: String?, _ after: String?) -> some View {
        GridRow {
            Text(name).fontWeight(.semibold).lineLimit(1).minimumScaleFactor(0.7).frame(maxWidth: .infinity, alignment: .leading)
            Text(before ?? "—").foregroundStyle(.secondary)
            Text(after ?? "—").fontWeight(.heavy)
        }
    }

    /// The measurement that changed the most, as long as one camera can see the difference.
    private func clearest(_ first: ClubDay, _ now: ClubDay) -> Metric? {
        let notes = Metric.allCases.compactMap { metric -> MotionNote? in
            guard let usual = first.usual(metric), let value = now.usual(metric) else { return nil }
            return MotionNote(metric: metric, value: value, usual: usual)
        }
        return notes.filter(\.stands).max { $0.weight < $1.weight }?.metric
    }
}

/// Choices in one line, which scrolls when they do not fit.
struct ChipRow<Value: Hashable>: View {
    let names: [(value: Value, name: String)]
    let chosen: Value
    let choose: (Value) -> Void

    var body: some View {
        ScrollView(.horizontal) {
            HStack(spacing: 8) {
                ForEach(names, id: \.value) { each in
                    Button(each.name) { choose(each.value) }.buttonStyle(Plain(on: each.value == chosen))
                        .accessibilityAddTraits(each.value == chosen ? .isSelected : [])
                }
            }
        }.scrollIndicators(.hidden).scrollBounceBehavior(.basedOnSize, axes: .horizontal)
    }

    private struct Plain: ButtonStyle {
        let on: Bool
        func makeBody(configuration: Configuration) -> some View {
            configuration.label.font(.callout.weight(.bold)).monospacedDigit().padding(.horizontal, 16).frame(minHeight: 44)
                .background(on ? .white : .quiet, in: Capsule()).foregroundStyle(on ? ink : .white)
                .opacity(configuration.isPressed ? 0.6 : 1)
        }
    }
}
