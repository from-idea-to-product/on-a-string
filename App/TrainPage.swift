import SwiftUI

/// The latest practices with one club, as far as they tell what to work on.
struct ClubHistory {
    /// Nil stands for shots whose club nobody noted.
    let club: Club?
    let practices: [(round: Round, swings: [Swing])]

    private var swings: [Swing] { practices.flatMap(\.swings) }
    func count(_ kind: ShotKind) -> Int { swings.filter { $0.kind == kind }.count }
    /// How many more shots have to be rated before good ones and misses can be compared.
    var missing: Int { ShotKind.allCases.map { max(0, MotionReview.enough - count($0)) }.reduce(0, +) }
    var unrated: Round? { practices.first { $0.swings.contains { !$0.isAnswered } }?.round }

    /// The clearest habits of the misses, each with its own drill.
    var plan: [(drill: Drill, note: MotionNote)] {
        var plan: [(drill: Drill, note: MotionNote)] = []
        for note in MotionReview.contrast(over: practices.map(\.swings)) {
            if let drill = Drill(against: note), !plan.contains(where: { $0.drill == drill }) { plan.append((drill, note)) }
        }
        return Array(plan.prefix(3))
    }

    /// The last shot that can be held against a reference.
    var latest: Filmed? {
        practices.lazy.compactMap { practice in
            practice.swings.last { $0.motion != nil && $0.impact != nil }
                .map { Filmed(round: practice.round, swing: $0, focus: practice.round.focus(on: practice.swings)) }
        }.first
    }

    /// The most used club first.
    static func load(_ rounds: [Round]) async -> [ClubHistory] {
        var all: [Club?: [(round: Round, swings: [Swing])]] = [:]
        for round in rounds {
            let kept = (try? round.loadSwings())?.filter { $0.state == .kept } ?? []
            for (club, swings) in Dictionary(grouping: kept, by: \.club) { all[club, default: []].append((round, swings)) }
        }
        return all.map { ClubHistory(club: $0.key, practices: Array($0.value.prefix(10))) }
            .sorted { ($0.swings.count, $0.club?.rawValue ?? "") > ($1.swings.count, $1.club?.rawValue ?? "") }
    }
}

/// What to work on next, read from the golfer's own misses. Those without enough rated shots get what suits everyone.
struct TrainPage: View {
    @ObservedObject var model: PracticeModel
    let all: [ClubHistory]
    /// Nothing until a club is chosen, which may also be the unknown one.
    @State var club: Club??
    @State private var chosen: Drill?
    @State private var watching = false
    @State private var comparing = false
    @Environment(\.dismiss) private var dismiss

    private var history: ClubHistory? { all.first { $0.club == club } ?? all.first }

    var body: some View {
        let plan = history?.plan ?? []
        let drills = plan.isEmpty ? Drill.basics : plan.map(\.drill)
        let open = chosen ?? plan.first?.drill
        ScrollView {
            VStack(alignment: .leading, spacing: 12) {
                header
                if let open {
                    card(open, plan.first { $0.drill == open }?.note)
                } else {
                    unknown
                    Text(tr("先练谁都用得上的")).font(.headline).padding(.horizontal, 4).padding(.top, 8)
                }
                ForEach(drills.filter { $0 != open }) { row($0) }
                if history?.latest != nil {
                    Button { comparing = true } label: {
                        line(tr("参考挥杆"), tr("和职业球员或自己最好的一杆比")) { Image(systemName: "figure.golf").font(.title2).foregroundStyle(lime).frame(width: 64, height: 64) }
                    }.buttonStyle(.plain)
                }
            }.padding(.horizontal, 16).padding(.top, 8).padding(.bottom, 16)
        }
        .safeAreaInset(edge: .bottom, spacing: 0) { MainBar { mainButton(rated: !plan.isEmpty || history?.missing == 0) } }
        .background(ink)
        .fullScreenCover(isPresented: $comparing) {
            if let shot = history?.latest {
                ComparePage(model: model, shot: shot, look: open?.look, source: .pro).background(ink).preferredColorScheme(.dark)
            }
        }
    }

    private var header: some View {
        HStack(spacing: 12) {
            Button { dismiss() } label: { Image(systemName: "chevron.left") }.buttonStyle(Tool()).accessibilityLabel(tr("返回"))
            Text(tr("练什么")).font(.title2.weight(.heavy)).lineLimit(1).minimumScaleFactor(0.7)
            Spacer()
            if all.count > 1, let history {
                Menu {
                    ForEach(all.map(\.club), id: \.self) { each in
                        Button(each?.title ?? tr("没记球杆")) {
                            club = .some(each)
                            chosen = nil
                            watching = false
                        }
                    }
                } label: {
                    HStack(spacing: 6) {
                        Text(history.club?.title ?? tr("没记球杆"))
                        Image(systemName: "chevron.down").font(.footnote.weight(.heavy))
                    }
                }.menuStyle(.button).buttonStyle(Chip())
            }
        }
    }

    private func card(_ drill: Drill, _ note: MotionNote?) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            if watching {
                Tube(video: drill.lesson).aspectRatio(16.0 / 9, contentMode: .fit).frame(minHeight: 200)
            } else {
                picture(drill).aspectRatio(358.0 / 220, contentMode: .fit)
            }
            VStack(alignment: .leading, spacing: 8) {
                Text(drill.title).font(.title2.weight(.heavy))
                if let note { Text(tr("坏球\(note.metric.comparison(note.value, with: note.usual))")).foregroundStyle(amber) }
                Text(drill.steps).font(.body.weight(.medium)).fixedSize(horizontal: false, vertical: true)
                HStack {
                    Text(drill.amount).foregroundStyle(.secondary)
                    Spacer()
                    Button(watching ? tr("看图") : tr("看示范"), systemImage: watching ? "photo" : "play.fill") { watching.toggle() }
                        .buttonStyle(Chip())
                }
            }.padding(18)
        }.background(Color.quiet).clipShape(RoundedRectangle(cornerRadius: 28))
    }

    /// The drawings show a right-handed golfer.
    private func picture(_ drill: Drill) -> some View {
        Image(drill.picture).resizable().scaleEffect(x: model.leftHanded ? -1 : 1).accessibilityHidden(true)
    }

    private var unknown: some View {
        VStack(alignment: .leading, spacing: 16) {
            let missing = history?.missing ?? 2 * MotionReview.enough
            Text(missing > 0 ? tr("再标 \(missing) 杆，就知道你该练什么") : tr("好球和坏球没有明显差别"))
                .font(.title3.weight(.heavy)).fixedSize(horizontal: false, vertical: true)
            if missing > 0 {
                ForEach(ShotKind.allCases, id: \.self) { kind in
                    HStack(spacing: 6) {
                        Text(kind.title).font(.callout.weight(.bold)).foregroundStyle(kind.tint).frame(width: 52, alignment: .leading)
                        ForEach(0..<MotionReview.enough, id: \.self) { index in
                            Capsule().fill(index < history?.count(kind) ?? 0 ? kind.tint : .white.opacity(0.14)).frame(height: 14)
                        }
                    }.accessibilityElement().accessibilityLabel("\(kind.title) \(min(history?.count(kind) ?? 0, MotionReview.enough))/\(MotionReview.enough)")
                }
            }
        }.padding(20).frame(maxWidth: .infinity, alignment: .leading).background(Color.quiet, in: RoundedRectangle(cornerRadius: 28))
    }

    private func row(_ drill: Drill) -> some View {
        Button {
            chosen = drill
            watching = false
        } label: {
            line(drill.title, drill.short) { picture(drill).scaledToFill().frame(width: 84, height: 72).clipped() }
        }.buttonStyle(.plain)
    }

    private func line(_ title: String, _ text: String, @ViewBuilder picture: () -> some View) -> some View {
        HStack(spacing: 14) {
            picture()
            VStack(alignment: .leading, spacing: 3) {
                Text(title).font(.headline)
                Text(text).font(.subheadline).foregroundStyle(.secondary)
            }.multilineTextAlignment(.leading)
            Spacer(minLength: 0)
            Image(systemName: "chevron.right").foregroundStyle(.secondary).padding(.trailing, 16)
        }
        .frame(minHeight: 72).background(Color.quiet).clipShape(RoundedRectangle(cornerRadius: 20)).contentShape(Rectangle())
    }

    @ViewBuilder private func mainButton(rated: Bool) -> some View {
        if !rated, let round = history?.unrated {
            Button(tr("去标好坏")) {
                dismiss()
                model.open(round, rating: true)
            }
        } else {
            Button(tr("练完了，录几杆看看")) {
                dismiss()
                if let club = history?.club { model.take(club) }
                Task { await model.prepare() }
            }
        }
    }
}
