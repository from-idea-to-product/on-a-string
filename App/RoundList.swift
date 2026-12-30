import SwiftUI

struct RoundList: View {
    @ObservedObject var model: PracticeModel
    @State private var renaming: Round?
    @State private var name = ""
    @State private var deleting: Round?
    @State private var sharing: ShareItem?

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 18) {
                HStack {
                    Text(tr("练习")).font(.system(size: 36, weight: .bold)).padding(.leading, 4)
                    Spacer()
                    LanguageMenu()
                }
                Notice(model: model)
                ForEach(model.rounds) { round in
                    Button { model.open(round) } label: { RoundRow(round: round, large: round == model.rounds.first) }
                        .buttonStyle(.plain)
                        .contextMenu {
                            Section(tr("原片 \(fileSize(round.size))")) {
                                Button(tr("改名"), systemImage: "pencil") {
                                    name = round.name
                                    renaming = round
                                }
                                Button(tr("导出原片"), systemImage: "square.and.arrow.up") { sharing = ShareItem(url: round.movie) }
                                Button(tr("删除"), systemImage: "trash", role: .destructive) { deleting = round }
                            }
                        }
                }
            }
            .padding(.horizontal, 16).padding(.top, 20).padding(.bottom, 100)
        }
        .overlay(alignment: .bottom) {
            Button(tr("开始练习")) { Task { await model.prepare() } }
                .buttonStyle(Primary()).frame(width: 180).clipShape(Capsule()).padding(.bottom, 12)
        }
        .sheet(item: $sharing) { SharePanel(url: $0.url) }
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
}

private struct RoundRow: View {
    let round: Round
    let large: Bool
    @State private var digest: RoundDigest?

    var body: some View {
        Group {
            if large {
                VStack(alignment: .leading, spacing: 14) {
                    HStack(spacing: 0) {
                        ForEach(cover, id: \.self) { Still(movie: round.movie, time: $0).aspectRatio(9.0 / 16.0, contentMode: .fit) }
                    }
                    .clipShape(RoundedRectangle(cornerRadius: 24))
                    words(title: .title2.bold())
                }.padding(.bottom, 8)
            } else {
                HStack(spacing: 16) {
                    Still(movie: round.movie, time: cover[1]).frame(width: 72, height: 72)
                        .clipShape(RoundedRectangle(cornerRadius: 18))
                    words(title: .headline)
                }
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .contentShape(Rectangle())
        .task(id: round) { digest = await round.digest() }
    }

    private var cover: [Double] {
        guard let times = digest?.cover, times.count == 4 else { return [0, 0.5, 1, 1.5] }
        return times
    }

    private func words(title font: Font) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(round.title).font(font)
            Text([round.when, summary].filter { !$0.isEmpty }.joined(separator: " · ")).foregroundStyle(.secondary)
        }.padding(.leading, large ? 4 : 0)
    }

    private var summary: String {
        guard let digest else { return "" }
        return digest.count.map { tr("\($0) 杆") } ?? tr("等待分析")
    }
}

extension Optional {
    /// Lets an alert be driven by the thing it is about.
    var isPresent: Bool {
        get { self != nil }
        set { if !newValue { self = nil } }
    }
}
