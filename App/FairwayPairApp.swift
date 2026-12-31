import SwiftUI
import AVFoundation
import AVKit
import UIKit

let ink = Color(red: 0.035, green: 0.095, blue: 0.088)
let lime = Color(red: 0.80, green: 0.98, blue: 0.45)
let amber = Color(red: 1, green: 0.77, blue: 0.48)

extension ShotKind {
    var tint: Color { self == .good ? lime : amber }
}

@main
@MainActor
struct FairwayPairApp: App {
    @StateObject private var model = PracticeModel()
    @Environment(\.scenePhase) private var scenePhase
    @AppStorage(Language.setting) private var language = Language.current

    var body: some Scene {
        WindowGroup {
            ZStack {
                ink.ignoresSafeArea()
                switch model.phase {
                case .setup, .failed:
                    if model.rounds.isEmpty { Welcome(model: model) } else { RoundList(model: model) }
                case .ready, .starting, .recording:
                    CameraScreen(model: model)
                case .review:
                    if let round = model.round { Review(model: model, round: round) }
                case .analyzing:
                    Analyzing(model: model)
                case .preparing, .finishing:
                    ProgressView(model.phase == .preparing ? tr("准备相机") : tr("正在保存练习"))
                }
            }
            .id(language)
            .environment(\.locale, language.locale)
            .preferredColorScheme(.dark)
            .tint(lime)
            .onChange(of: scenePhase) {
                if scenePhase == .background { model.interrupt() }
            }
        }
    }
}

struct Primary: ButtonStyle {
    @Environment(\.isEnabled) var enabled
    func makeBody(configuration: Configuration) -> some View {
        configuration.label.font(.headline)
            .frame(maxWidth: .infinity, minHeight: 56)
            .background(lime, in: RoundedRectangle(cornerRadius: 17))
            .foregroundStyle(ink)
            .opacity(enabled ? (configuration.isPressed ? 0.7 : 1) : 0.38)
    }
}

/// A round button that stays readable on top of a picture.
struct Tool: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label.font(.system(size: 17, weight: .semibold)).foregroundStyle(.white)
            .frame(width: 44, height: 44).background(.thinMaterial, in: Circle())
            .opacity(configuration.isPressed ? 0.6 : 1)
    }
}

struct Chip: ButtonStyle {
    var on = false
    var tint = lime
    func makeBody(configuration: Configuration) -> some View {
        configuration.label.font(.callout.weight(.semibold)).monospacedDigit().lineLimit(1).minimumScaleFactor(0.7)
            .dynamicTypeSize(...DynamicTypeSize.xLarge)
            .padding(.horizontal, 14).frame(minWidth: 44, minHeight: 44)
            .background(on ? AnyShapeStyle(tint) : AnyShapeStyle(.thinMaterial), in: Capsule())
            .foregroundStyle(on ? ink : .white)
            .opacity(configuration.isPressed ? 0.6 : 1)
    }
}

extension Color {
    static let quiet = Color.white.opacity(0.10)
}

private struct LanguagePicker: View {
    @AppStorage(Language.setting) private var language = Language.current
    var body: some View {
        Picker(tr("语言"), selection: $language) {
            ForEach(Language.allCases, id: \.self) { Text($0.name) }
        }
    }
}

struct LanguageMenu: View {
    var body: some View {
        Menu { LanguagePicker() } label: { Image(systemName: "globe") }
            .menuStyle(.button).buttonStyle(Tool()).accessibilityLabel(tr("语言"))
    }
}

struct SettingsMenu: View {
    @AppStorage("confirmSound") private var confirmSound = true
    var body: some View {
        Menu {
            Section(tr("语言")) { LanguagePicker() }
            SoundToggle()
            Toggle(tr("语音确认标记"), systemImage: "waveform", isOn: $confirmSound).menuActionDismissBehavior(.disabled)
        } label: { Image(systemName: "slider.horizontal.3") }
            .menuStyle(.button).buttonStyle(Tool()).accessibilityLabel(tr("设置"))
    }
}

/// Why the camera could not be used, or what went wrong with the last recording.
struct Notice: View {
    @ObservedObject var model: PracticeModel
    var body: some View {
        if !model.notice.isEmpty {
            VStack(alignment: .leading, spacing: 8) {
                Text(model.notice).foregroundStyle(amber)
                if model.phase == .failed {
                    Button(tr("打开系统设置")) {
                        if let url = URL(string: UIApplication.openSettingsURLString) {
                            UIApplication.shared.open(url)
                        }
                    }
                }
            }
        }
    }
}

private struct Welcome: View {
    @ObservedObject var model: PracticeModel
    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 20) {
                HStack { Spacer(); LanguageMenu() }.padding(.bottom, 40)
                Image("Logo").resizable().frame(width: 80, height: 80)
                    .clipShape(RoundedRectangle(cornerRadius: 18)).accessibilityHidden(true)
                Text(tr("留两杆")).font(.system(size: 48, weight: .bold))
                Text(tr("把手机竖放在 2–3 米外，拍到全身。\n练完自动切出每一杆，也可以当场说好坏。"))
                    .foregroundStyle(.secondary).lineSpacing(5)
                ForEach(ShotKind.allCases, id: \.self) { kind in
                    Label(kind.command, systemImage: "waveform")
                        .font(.title2.bold()).foregroundStyle(kind.tint)
                }
                Notice(model: model)
                Text(tr("整场录像和现场声音只存在这台手机，删除练习时一起删除。请保持应用在前台。"))
                    .font(.footnote).foregroundStyle(.secondary)
            }.padding(24)
        }
        .safeAreaInset(edge: .bottom) {
            Button(tr("开始练习")) { Task { await model.prepare() } }.buttonStyle(Primary()).padding(.horizontal, 24).padding(.bottom, 12)
        }
    }
}

private final class CameraView: UIView {
    override class var layerClass: AnyClass { AVCaptureVideoPreviewLayer.self }
    var preview: AVCaptureVideoPreviewLayer { layer as! AVCaptureVideoPreviewLayer }
}

private struct Preview: UIViewRepresentable {
    let session: AVCaptureSession
    func makeUIView(context: Context) -> CameraView {
        let view = CameraView()
        view.preview.session = session
        view.preview.videoGravity = .resizeAspect
        return view
    }
    func updateUIView(_ view: CameraView, context: Context) {}
}

private struct Analyzing: View {
    @ObservedObject var model: PracticeModel
    var body: some View {
        VStack(spacing: 20) {
            Text(tr("正在切出每一杆")).font(.title2.bold())
            ProgressView(value: model.progress)
            Text(tr("请保持应用在前台。原片不会改动。")).font(.footnote).foregroundStyle(.secondary)
            Button(tr("稍后再说")) { model.postponeAnalysis() }
        }.padding(40)
    }
}

/// Shows where the ball is and lets the golfer move it with a tap.
private struct BallPicker: View {
    @Binding var ball: Point?
    let enabled: Bool
    @State private var landing = false

    var body: some View {
        GeometryReader { frame in
            ZStack {
                Color.clear.contentShape(Rectangle())
                if let ball {
                    Circle().stroke(lime, lineWidth: 3)
                        .shadow(color: .black.opacity(0.5), radius: 4)
                        .frame(width: frame.size.width * 0.104)
                        .scaleEffect(landing ? 1.7 : 1)
                        .position(x: ball.x * frame.size.width, y: ball.y * frame.size.height)
                }
            }
            .onTapGesture { place in
                guard enabled else { return }
                ball = Point(x: place.x / frame.size.width, y: place.y / frame.size.height)
                landing = true
                withAnimation(.spring(duration: 0.35, bounce: 0.4)) { landing = false }
            }
        }
        .sensoryFeedback(.impact, trigger: ball?.x)
    }
}

/// Where the phone stands, seen from above. The picture that explains a place is also the button that chooses it.
private struct PlaceButton: View {
    let side: CameraSide
    let leftHanded: Bool
    let chosen: Bool
    let choose: () -> Void

    private var place: String {
        switch side {
        case .faceOn: return tr("手机在你胸口正对的方向，隔着球拍你。")
        case .downTheLine: return leftHanded ? tr("手机在目标的反方向，朝目标拍，站好后在你左手边。") : tr("手机在目标的反方向，朝目标拍，站好后在你右手边。")
        }
    }

    var body: some View {
        Button(action: choose) {
            VStack(spacing: 6) {
                SetupDiagram(side: side, leftHanded: leftHanded).frame(height: 76)
                HStack(spacing: 6) {
                    if chosen { Image(systemName: "checkmark").font(.footnote.weight(.heavy)) }
                    Text(side.title).font(.subheadline.weight(.semibold))
                }.foregroundStyle(chosen ? lime : .white)
            }
            .padding(.vertical, 8).padding(.horizontal, 6).frame(maxWidth: .infinity)
            .background(.white.opacity(chosen ? 0.12 : 0.05), in: RoundedRectangle(cornerRadius: 16))
            .overlay { RoundedRectangle(cornerRadius: 16).strokeBorder(chosen ? lime : .clear, lineWidth: 2) }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityElement().accessibilityLabel(side.title).accessibilityHint(place)
        .accessibilityAddTraits(chosen ? [.isButton, .isSelected] : .isButton)
        .accessibilityAction(.default, choose)
    }
}

private struct SetupDiagram: View {
    let side: CameraSide
    let leftHanded: Bool

    var body: some View {
        Canvas { context, size in
            // Laid out for a right-handed golfer facing down the page; a left-handed one is the mirror image.
            func at(_ x: Double, _ y: Double) -> CGPoint {
                CGPoint(x: (leftHanded ? 1 - x : x) * size.width, y: y * size.height)
            }
            func line(_ points: CGPoint...) -> Path {
                Path { $0.addLines(points) }
            }
            func disc(_ center: CGPoint, _ width: Double, _ height: Double) -> Path {
                Path(ellipseIn: CGRect(x: center.x - width / 2, y: center.y - height / 2, width: width, height: height))
            }

            let phone = side == .faceOn ? at(0.5, 0.92) : at(0.08, 0.42)
            let view = side == .faceOn ? line(phone, at(0.3, 0.06), at(0.7, 0.06)) : line(phone, at(0.68, 0.04), at(0.68, 0.8))
            context.fill(view, with: .color(lime.opacity(0.16)))

            context.stroke(line(at(0.57, 0.62), at(0.8, 0.62)), with: .color(.secondary),
                           style: StrokeStyle(lineWidth: 1.5, dash: [4, 3]))
            context.draw(Text(Image(systemName: "flag.fill")).font(.system(size: 12)).foregroundColor(.white), at: at(0.88, 0.56))
            for (name, place) in [(tr("目标"), at(0.88, 0.78)), (tr("你"), at(0.3, 0.2)),
                                  (tr("手机"), side == .faceOn ? at(0.69, 0.9) : at(0.13, 0.66))] {
                context.draw(Text(name).font(.system(size: 10)).foregroundColor(.secondary), at: place)
            }

            context.stroke(line(at(0.42, 0.24), at(0.5, 0.44), at(0.58, 0.24)), with: .color(.white.opacity(0.7)), lineWidth: 3)
            context.stroke(line(at(0.5, 0.44), at(0.5, 0.6)), with: .color(.white.opacity(0.7)), lineWidth: 1.5)
            context.fill(disc(at(0.5, 0.22), 32, 13), with: .color(.gray))
            context.fill(disc(at(0.5, 0.24), 13, 13), with: .color(.white))
            context.fill(disc(at(0.5, 0.62), 6, 6), with: .color(.white))

            let body = side == .faceOn ? CGSize(width: 18, height: 5) : CGSize(width: 5, height: 18)
            context.fill(Path(roundedRect: CGRect(origin: CGPoint(x: phone.x - body.width / 2, y: phone.y - body.height / 2), size: body),
                              cornerRadius: 2), with: .color(lime))
        }
    }
}

private struct CameraScreen: View {
    @ObservedObject var model: PracticeModel
    /// The explanation opens by itself only until the golfer has once gone on from it.
    @AppStorage("knowsSetup") private var knowsSetup = false
    @State private var explaining = false
    private var recording: Bool { model.phase == .recording }

    var body: some View {
        VStack(spacing: 8) {
            Preview(session: model.capture.session)
                .aspectRatio(9.0 / 16.0, contentMode: .fit)
                .overlay { BallPicker(ball: $model.ball, enabled: model.phase == .ready) }
                .clipShape(RoundedRectangle(cornerRadius: 18))
                .overlay {
                    if !model.message.isEmpty {
                        Text(model.message).font(.title.bold()).padding()
                            .background(ink.opacity(0.9), in: Capsule())
                    }
                }
                .overlay(alignment: .top) { header.padding(12) }
                .overlay(alignment: .bottom) { if recording { marks.padding(12) } }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            if !model.notice.isEmpty { Text(model.notice).font(.caption).foregroundStyle(amber).padding(.horizontal, 16) }
            Group {
                if recording {
                    Button(tr("结束练习")) { model.capture.end() }
                } else {
                    Button(tr("开始录制")) {
                        understood()
                        model.start()
                    }.disabled(model.phase == .starting)
                }
            }.buttonStyle(Primary()).padding(.horizontal, 16)
        }
        .padding(.bottom, 4)
        .onAppear { explaining = !knowsSetup }
        .onChange(of: model.ball?.x) { if model.ball != nil { understood() } }
    }

    private func understood() {
        knowsSetup = true
        withAnimation(.snappy) { explaining = false }
    }

    /// Everything to read stays up here, away from the ball.
    @ViewBuilder private var header: some View {
        if recording {
            HStack {
                HStack(spacing: 8) {
                    Circle().fill(.red).frame(width: 10, height: 10)
                    Text(clock(model.seconds)).monospacedDigit().bold()
                }.modifier(Pill())
                Spacer()
                if !model.listening.isEmpty { Text(model.listening).font(.footnote).modifier(Pill()) }
            }
        } else {
            VStack(spacing: 10) {
                ZStack {
                    Button { model.leaveCamera() } label: { Image(systemName: "chevron.left") }
                        .buttonStyle(Tool()).disabled(model.phase == .starting).accessibilityLabel(tr("返回"))
                        .frame(maxWidth: .infinity, alignment: .leading)
                    Button { withAnimation(.snappy) { explaining.toggle() } } label: {
                        HStack(spacing: 6) {
                            Text("\(model.side.title) · \(model.leftHanded ? tr("左手") : tr("右手"))")
                            Image(systemName: "chevron.down").font(.footnote.weight(.bold)).rotationEffect(.degrees(explaining ? 180 : 0))
                        }
                    }.buttonStyle(Chip()).accessibilityHint(tr("机位"))
                }
                if explaining {
                    setup.transition(.opacity.combined(with: .move(edge: .top)))
                } else if model.ball == nil {
                    hint.modifier(Pill())
                }
            }
        }
    }

    private var hint: some View {
        Text(tr("点一下球，切得更准")).font(.subheadline.weight(.semibold)).foregroundStyle(lime)
    }

    private var marks: some View {
        HStack(spacing: 10) {
            ForEach(ShotKind.allCases, id: \.self) { kind in
                let count = model.marks.filter { $0.kind == kind }.count
                Button { model.capture.manual(kind) } label: {
                    Text("\(kind.command)  \(count)").bold().monospacedDigit().foregroundStyle(kind.tint)
                        .frame(maxWidth: .infinity, minHeight: 52).background(.thinMaterial, in: Capsule())
                }
            }
        }
    }

    private var setup: some View {
        VStack(spacing: 10) {
            HStack(spacing: 10) {
                ForEach(CameraSide.allCases, id: \.self) { side in
                    PlaceButton(side: side, leftHanded: model.leftHanded, chosen: side == model.side) {
                        model.side = side
                        if model.ball != nil { understood() }
                    }
                }
            }
            HStack(spacing: 12) {
                Picker(tr("惯用手"), selection: $model.leftHanded) {
                    Text(tr("右手")).tag(false)
                    Text(tr("左手")).tag(true)
                }.pickerStyle(.segmented).frame(width: 130)
                Text(model.leftHanded ? tr("站好后右肩朝目标") : tr("站好后左肩朝目标"))
                    .font(.footnote).foregroundStyle(.secondary).frame(maxWidth: .infinity, alignment: .leading)
            }
            if model.ball == nil { hint }
        }
        .padding(12).background(ink.opacity(0.9), in: RoundedRectangle(cornerRadius: 24))
    }
}

private struct Pill: ViewModifier {
    func body(content: Content) -> some View {
        content.padding(.horizontal, 14).frame(minHeight: 36).background(.thinMaterial, in: Capsule())
    }
}
