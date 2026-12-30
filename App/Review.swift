import AVFoundation
import SwiftUI
import UIKit

enum Stop: Hashable {
    case shot(UUID)
    case original
    case compare(left: UUID, right: UUID)
}

struct Review: View {
    @ObservedObject var model: PracticeModel
    let round: Round
    @State private var path: [Stop] = []
    @State private var only: ShotKind?
    @State private var choosing = false
    @State private var length = 0.0

    var body: some View {
        NavigationStack(path: $path) {
            shots.background(ink).toolbar(.hidden, for: .navigationBar)
                .navigationDestination(for: Stop.self) { stop in
                    Group {
                        switch stop {
                        case .shot(let id): SwingDetail(model: model, round: round, path: $path, id: id)
                        case .original: Original(model: model, round: round, path: $path)
                        case .compare(let left, let right):
                            Compare(model: model, round: round, left: left, right: right)
                        }
                    }
                    .background(ink).toolbar(.hidden, for: .navigationBar)
                }
        }
        .disabled(model.exporting)
        .sheet(item: $model.share) { SharePanel(url: $0.url) }
        .alert(model.problem ?? "", isPresented: $model.problem.isPresent) { Button(tr("好")) {} }
    }

    private var shown: [Swing] {
        guard let only else { return model.pending + model.kept }
        return model.kept.filter { $0.kind == only }
    }

    private var shots: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                header.padding(.horizontal, 16)
                if !model.notice.isEmpty { Text(model.notice).font(.footnote).foregroundStyle(amber).padding(.horizontal, 20) }
                filters.padding(.horizontal, 16)
                if shown.isEmpty, only == nil {
                    Text(tr("没有切到击球。打开右上角的原片，可以自己补上。")).foregroundStyle(.secondary).padding(.horizontal, 20)
                }
                LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 3), count: 3), spacing: 3) {
                    ForEach(shown) { swing in
                        Button { path.append(.shot(swing.id)) } label: { cell(swing) }.buttonStyle(.plain)
                    }
                }
                GoodAgainstMiss(notes: MotionReview.goodAgainstMiss(model.swings)).padding(.horizontal, 20)
            }
            .padding(.top, 8).padding(.bottom, 100)
        }
        .overlay(alignment: .bottom) { if !model.kept.isEmpty { share.padding(.bottom, 12) } }
        .task { length = (try? await AVURLAsset(url: round.movie).load(.duration).seconds) ?? 0 }
    }

    private var header: some View {
        HStack(alignment: .bottom) {
            VStack(alignment: .leading, spacing: 4) {
                Button { model.close() } label: { Image(systemName: "chevron.left") }
                    .buttonStyle(Tool()).accessibilityLabel(tr("返回练习列表"))
                Spacer()
                Text(round.title).font(.system(size: 34, weight: .bold)).minimumScaleFactor(0.6).lineLimit(2)
                Text(round.when).foregroundStyle(.secondary)
            }
            Spacer()
            Button { path.append(.original) } label: {
                LoopingClip(movie: round.movie, range: model.kept.last?.range, still: path.isEmpty == false)
                    .frame(width: 116, height: 206)
                    .overlay(alignment: .bottom) {
                        Text(tr("原片 \(clock(length))")).font(.footnote.weight(.semibold)).monospacedDigit().lineLimit(1).minimumScaleFactor(0.6)
                            .frame(maxWidth: .infinity, minHeight: 30).background(ink.opacity(0.78), in: Capsule()).padding(8)
                    }
                    .clipShape(RoundedRectangle(cornerRadius: 20))
            }
            .buttonStyle(.plain).accessibilityLabel(tr("看完整原片"))
        }.frame(height: 206)
    }

    private var filters: some View {
        HStack(spacing: 8) {
            Button(tr("全部 \(model.kept.count)")) { only = nil }.buttonStyle(Chip(on: only == nil, tint: .white))
            ForEach(ShotKind.allCases, id: \.self) { kind in
                Button("\(kind.title) \(model.kept.filter { $0.kind == kind }.count)") { only = kind }
                    .buttonStyle(Chip(on: only == kind, tint: .white))
            }
        }
    }

    private var share: some View {
        Button { choosing = true } label: {
            Label(model.exporting ? tr("正在合成…") : tr("分享"), systemImage: "square.and.arrow.up")
        }
        .buttonStyle(Primary()).frame(width: 180).clipShape(Capsule())
        .confirmationDialog(tr("分享什么？"), isPresented: $choosing, titleVisibility: .visible) {
            if let pair = model.lastPair {
                Button(tr("一好一坏，左右对比")) { Task { await model.export(pair.left, beside: pair.right) } }
            }
            Button(tr("全部 \(model.kept.count) 杆，连成一段")) { Task { await model.export(model.kept) } }
            Button(tr("取消"), role: .cancel) {}
        }
    }

    private func cell(_ swing: Swing) -> some View {
        Still(movie: round.movie, time: swing.motion?.phases.top ?? swing.moment)
            .frame(height: 172)
            .overlay {
                if swing.state == .pending {
                    ink.opacity(0.62).overlay { Text(tr("是你打的？")).font(.callout.weight(.semibold)) }
                }
            }
            .overlay(alignment: .bottomLeading) {
                if let kind = swing.kind {
                    Image(systemName: kind == .good ? "checkmark" : "xmark").font(.system(size: 12, weight: .heavy))
                        .foregroundStyle(ink).frame(width: 24, height: 24).background(kind.tint, in: Circle()).padding(8)
                }
            }
            .accessibilityElement()
            .accessibilityLabel(swing.state == .pending ? tr("待确认，\(clock(swing.moment))")
                                : tr("\(clock(swing.moment)) 的一杆，\(swing.kind?.title ?? tr("未标好坏"))"))
    }
}

/// A few seconds of the practice playing over and over, or one frame when motion is reduced.
private struct LoopingClip: View {
    let movie: URL
    let range: CMTimeRange?
    let still: Bool
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var player = AVQueuePlayer()
    @State private var looper: AVPlayerLooper?

    var body: some View {
        Group {
            if reduceMotion || range == nil {
                Still(movie: movie, time: range?.start.seconds ?? 0)
            } else {
                PlayerSurface(player: player)
            }
        }
        .task(id: range) {
            guard let range, !reduceMotion else { return }
            looper?.disableLooping()
            looper = AVPlayerLooper(player: player, templateItem: AVPlayerItem(url: movie), timeRange: range)
            if !still { player.play() }
        }
        .onChange(of: still) { if still { player.pause() } else if !reduceMotion { player.play() } }
        .onDisappear { player.pause() }
    }
}

private struct GoodAgainstMiss: View {
    let notes: [MotionNote]
    var body: some View {
        let clear = notes.filter(\.stands)
        if !clear.isEmpty {
            VStack(alignment: .leading, spacing: 8) {
                Text(tr("坏球和好球差在哪")).font(.title2.bold())
                ForEach(clear) { note in
                    Text(tr("\(note.metric.title)：坏球 \(note.metric.text(note.value))，好球 \(note.metric.text(note.usual))"))
                }
                Text(tr("按你自己的标记取中位数比较。杆数少时只能当线索，不代表原因。")).font(.caption).foregroundStyle(.secondary)
            }
        }
    }
}

struct SharePanel: UIViewControllerRepresentable {
    let url: URL
    func makeUIViewController(context: Context) -> UIActivityViewController {
        UIActivityViewController(activityItems: [url], applicationActivities: nil)
    }
    func updateUIViewController(_ controller: UIActivityViewController, context: Context) {}
}
