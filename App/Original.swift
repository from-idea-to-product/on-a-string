import SwiftUI

/// The untouched recording, for finding shots that were missed.
struct Original: View {
    @ObservedObject var model: PracticeModel
    let round: Round
    @Binding var path: [Stop]
    @Environment(\.dismiss) private var dismiss
    @StateObject private var clip = ClipPlayer()
    @State private var warning = ""
    private static let page = 30.0

    private var swings: [Swing] { model.swings.filter { $0.state != .ignored } }
    private var here: Swing? { swings.first { $0.covers(clip.time) } }

    var body: some View {
        VStack(spacing: 8) {
            ClipStage(clip: clip) {
                if clip.playing { clip.pause() } else { clip.play(in: 0...clip.duration) }
            }
            .overlay(alignment: .top) { header.padding(8) }
            .overlay(alignment: .bottom) {
                Text("\(clock(clip.time)) / \(clock(clip.duration))").font(.callout.weight(.semibold)).monospacedDigit()
                    .padding(.horizontal, 14).padding(.vertical, 6).background(.thinMaterial, in: Capsule()).padding(12)
            }
            VStack(spacing: 4) {
                if !warning.isEmpty { Text(warning).foregroundStyle(amber) }
                if clip.duration > 0 {
                    SwingBar(style: .film(round.movie), span: span, swings: swings.filter { $0.end > span.lowerBound && $0.start < span.upperBound },
                             time: clip.time) { clip.show($0) }
                        .frame(height: 46).clipShape(RoundedRectangle(cornerRadius: 12))
                    if clip.duration > Self.page {
                        SwingBar(style: .dots, span: 0...clip.duration, swings: swings, time: clip.time) { clip.show($0) }
                            .frame(height: 30)
                    }
                }
                actions
            }.padding(.horizontal, 16)
        }
        .padding(.bottom, 8)
        .task {
            guard clip.duration == 0 else { return }
            do { try await clip.load(round.movie) } catch { warning = error.localizedDescription }
        }
        .onDisappear { clip.pause() }
    }

    private var span: ClosedRange<Double> {
        guard clip.duration > Self.page else { return 0...clip.duration }
        let start = min((clip.time / Self.page).rounded(.down) * Self.page, clip.duration - Self.page)
        return start...(start + Self.page)
    }

    private var header: some View {
        ZStack {
            Text(tr("原片")).font(.subheadline.weight(.semibold))
                .padding(.horizontal, 14).padding(.vertical, 6).background(.thinMaterial, in: Capsule())
            HStack {
                Button { dismiss() } label: { Image(systemName: "chevron.left") }.accessibilityLabel(tr("返回"))
                Spacer()
                ShareMenu(what: round.id, exporting: model.exporting, hasSound: clip.hasSound) {
                    clip.pause()
                    Task { await model.exportOriginal(of: round) }
                }.accessibilityLabel(tr("保存或发送原片"))
            }.buttonStyle(Tool())
        }
    }

    private var actions: some View {
        let before = swings.last { $0.moment < clip.time - 0.5 }, after = swings.first { $0.moment > clip.time + 0.5 }
        return HStack(spacing: 10) {
            Button { before.map { clip.show($0.moment) } } label: { Image(systemName: "chevron.left") }
                .buttonStyle(Step()).disabled(before == nil).accessibilityLabel(tr("上一杆"))
            if let here {
                Button(here.state == .pending ? tr("是你打的？") : tr("剪辑第 \((model.kept.firstIndex { $0.id == here.id } ?? 0) + 1) 杆")) {
                    path.append(.shot(here.id))
                }.buttonStyle(Wide(tint: nil))
            } else {
                Button(tr("补上这一杆")) { path.append(.shot(model.add(at: clip.time, duration: clip.duration).id)) }
                    .buttonStyle(Wide(tint: lime)).disabled(clip.duration == 0)
            }
            Button { after.map { clip.show($0.moment) } } label: { Image(systemName: "chevron.right") }
                .buttonStyle(Step()).disabled(after == nil).accessibilityLabel(tr("下一杆"))
        }
    }
}

private struct Step: ButtonStyle {
    @Environment(\.isEnabled) private var enabled
    func makeBody(configuration: Configuration) -> some View {
        configuration.label.font(.headline).foregroundStyle(.white)
            .frame(width: 50, height: 50).background(Color.quiet, in: Circle())
            .opacity(enabled ? (configuration.isPressed ? 0.6 : 1) : 0.38)
    }
}
