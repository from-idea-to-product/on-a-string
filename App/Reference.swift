import PhotosUI
import SwiftUI

/// One shot next to a swing worth looking up to: a professional's, the golfer's own best, or one from the photo library.
struct ReferencePage: View {
    @ObservedObject var model: PracticeModel
    let shot: Filmed
    /// What to watch for, when something is being worked on.
    var look: String?
    @AppStorage("reference") private var source = Source.pro
    @State private var pro: ProSwing?
    @State private var best: Filmed?
    @State private var imported: Filmed?
    @State private var searched = false
    @State private var picking = false
    @State private var picked: PhotosPickerItem?
    @State private var progress: Double?
    @State private var problem: String?
    @Environment(\.dismiss) private var dismiss

    private enum Source: String, CaseIterable {
        case pro, best, photos
        var title: String {
            switch self {
            case .pro: return tr("职业球员")
            case .best: return tr("我喜欢的")
            case .photos: return tr("相册")
            }
        }
    }

    private var setup: PracticeSetup { (try? shot.round.loadSetup()) ?? PracticeSetup() }

    var body: some View {
        let pros = ProSwing.like(setup, with: shot.swing.club)
        let sources = Source.allCases.filter { $0 != .pro || !pros.isEmpty }
        let source = sources.contains(source) ? source : .best
        VStack(spacing: 12) {
            header
            Picker("", selection: $source) { ForEach(sources, id: \.self) { Text($0.title) } }
                .pickerStyle(.segmented).controlSize(.large).padding(.horizontal, 16)
            switch source {
            case .pro: beside(pro ?? pros[0], of: pros)
            case .best:
                if let best { compare(best) } else if searched { empty(tr("看一杆时点“喜欢”，它就会出现在这里。")) }
            case .photos:
                if let progress { working(progress) } else if let imported { compare(imported) } else { invitation }
            }
            Spacer(minLength: 0)
        }
        .toolbar(.hidden, for: .navigationBar)
        .task {
            best = Self.best(for: shot, setup, among: model.rounds)
            imported = Self.imported(.reference(for: shot.swing.club, setup))
            searched = true
        }
        .photosPicker(isPresented: $picking, selection: $picked, matching: .videos)
        .task(id: picked) { await take(picked) }
        .alert(problem ?? "", isPresented: $problem.isPresent) { Button(tr("好")) {} }
    }

    private var header: some View {
        HStack(spacing: 12) {
            Button { dismiss() } label: { Image(systemName: "chevron.left") }.buttonStyle(Tool()).accessibilityLabel(tr("返回"))
            Text(tr("参考挥杆")).font(.title2.weight(.heavy)).lineLimit(1).minimumScaleFactor(0.7)
            Spacer()
            Text([shot.swing.club?.title, setup.side.title].compactMap { $0 }.joined(separator: " · "))
                .font(.subheadline.weight(.semibold)).foregroundStyle(.secondary).lineLimit(1)
        }.padding(.horizontal, 16).padding(.top, 8)
    }

    // The professional

    private func beside(_ pro: ProSwing, of pros: [ProSwing]) -> some View {
        VStack(spacing: 12) {
            GeometryReader { space in
                let width = min(max(200, space.size.width * 0.54), space.size.height * 9 / 16)
                HStack(spacing: 3) {
                    Tube(video: pro.id).frame(width: width)
                    LoopedShot(shot: shot)
                }.frame(height: min(space.size.height, width * 16 / 9))
            }.aspectRatio(390.0 / 374, contentMode: .fit)
            HStack {
                Label("YouTube · " + tr("静音"), systemImage: "play.rectangle.fill")
                Spacer()
                Text(tr("你"))
            }.font(.subheadline.weight(.semibold)).foregroundStyle(.secondary).padding(.horizontal, 16)
            ScrollView(.horizontal) {
                HStack(spacing: 8) {
                    ForEach(pros) { each in
                        Button(each.name) { self.pro = each }.buttonStyle(Chip(on: each.id == pro.id))
                            .accessibilityAddTraits(each.id == pro.id ? .isSelected : [])
                    }
                }.padding(.horizontal, 16)
            }.scrollIndicators(.hidden)
            HStack(alignment: .firstTextBaseline, spacing: 12) {
                Text(tr("看这里")).fontWeight(.heavy).foregroundStyle(lime)
                Text(look ?? tr("先比准备，再比触球那一下。")).fixedSize(horizontal: false, vertical: true)
                Spacer(minLength: 0)
            }.padding(16).background(Color.quiet, in: RoundedRectangle(cornerRadius: 20)).padding(.horizontal, 16)
        }
    }

    // The golfer's own and imported swings

    private func compare(_ other: Filmed) -> some View {
        VStack(spacing: 0) {
            Compare(model: model, round: shot.round, left: other.swing.id, right: shot.swing.id,
                    across: [other, shot.named(tr("这一杆"))], embedded: true)
                .id(other.swing.id)
            if source == .photos { Button(tr("换一段视频")) { picking = true }.buttonStyle(Chip()).padding(.top, 8) }
        }
    }

    private var invitation: some View {
        VStack(spacing: 14) {
            Image(systemName: "photo.on.rectangle").font(.system(size: 40)).foregroundStyle(.secondary)
            Text(tr("选一段挥杆视频")).font(.title3.weight(.heavy))
            Text(tr("教练拍的，或自己存的，机位和惯用手要和你一样。\n不超过 1 分钟，只留在这台手机里。")).foregroundStyle(.secondary)
            Button(tr("打开相册")) { picking = true }.buttonStyle(Primary()).frame(maxWidth: 220)
        }.multilineTextAlignment(.center).padding(28).frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    private func working(_ done: Double) -> some View {
        ProgressView(value: done) { Text(tr("正在找挥杆…")) }.padding(40).frame(maxHeight: .infinity)
    }

    private func empty(_ text: String) -> some View {
        Text(text).foregroundStyle(.secondary).multilineTextAlignment(.center).padding(40).frame(maxHeight: .infinity)
    }

    private func take(_ item: PhotosPickerItem?) async {
        guard let item else { return }
        progress = 0
        do {
            guard let movie = try await item.loadTransferable(type: PickedMovie.self) else { throw PracticeError(tr("这段视频打不开，请换一段。")) }
            defer { try? FileManager.default.removeItem(at: movie.url) }
            imported = Self.imported(try await ReferenceVideo.bring(movie.url, for: shot.swing.club, setup) { done in
                Task { @MainActor in if progress != nil { progress = done } }
            })
        } catch is CancellationError {
        } catch { problem = error.localizedDescription }
        progress = nil
        picked = nil
    }

    private static func imported(_ round: Round) -> Filmed? {
        (try? round.loadSwings())?.first.map { Filmed(round: round, swing: $0, part: Focus([$0]).body, name: tr("参考")) }
    }

    /// The latest favourite with the same club from the same place, or the latest good shot.
    private static func best(for shot: Filmed, _ setup: PracticeSetup, among rounds: [Round]) -> Filmed? {
        var good: Filmed?
        for round in rounds {
            let other = (try? round.loadSetup()) ?? PracticeSetup()
            guard other.side == setup.side, other.leftHanded == setup.leftHanded, let swings = try? round.loadSwings() else { continue }
            let fitting = swings.filter {
                $0.state == .kept && $0.club == shot.swing.club && $0.motion != nil && $0.impact != nil && $0.id != shot.swing.id
            }
            func filmed(_ swing: Swing, _ name: String) -> Filmed {
                Filmed(round: round, swing: swing, part: Focus(swings).body, name: "\(name) · \(round.shortDay)")
            }
            if let liked = fitting.last(where: \.isLiked) { return filmed(liked, tr("喜欢")) }
            if good == nil { good = fitting.last { $0.kind == .good }.map { filmed($0, ShotKind.good.title) } }
        }
        return good
    }
}

/// The golfer's own shot, over and over.
private struct LoopedShot: View {
    let shot: Filmed
    @StateObject private var clip = ClipPlayer()

    var body: some View {
        Closeup(part: shot.part) { PlayerSurface(player: clip.player) }
            .contentShape(Rectangle())
            .accessibilityElement().accessibilityLabel(tr("你"))
            .task {
                guard (try? await clip.load(shot.round.movie)) != nil else { return }
                clip.player.isMuted = true
                while !Task.isCancelled {
                    if !clip.playing { clip.play(in: shot.swing.start...max(shot.swing.start, shot.swing.end)) }
                    try? await Task.sleep(for: .seconds(0.5))
                }
            }
            .onDisappear { clip.pause() }
    }
}

private struct PickedMovie: Transferable {
    let url: URL
    static var transferRepresentation: some TransferRepresentation {
        FileRepresentation(importedContentType: .movie) { file in
            let copy = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString + "." + file.file.pathExtension)
            try FileManager.default.copyItem(at: file.file, to: copy)
            return PickedMovie(url: copy)
        }
    }
}
