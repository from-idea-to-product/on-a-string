import AVFoundation
import Speech
import SwiftUI

enum Phase {
    case setup, preparing, ready, starting, recording, finishing, analyzing, review, failed
}

struct ShareItem: Identifiable {
    let id = UUID()
    let url: URL
}

/// How some shots differ from the rest, and two of them that show it, the usual one on the left.
struct Contrast {
    let notes: [MotionNote]
    let pair: (left: Swing, right: Swing)?
    var clearest: MotionNote? { notes.first(where: \.stands) }
}

@MainActor final class PracticeModel: ObservableObject {
    @Published var phase: Phase = .setup
    @Published private(set) var rounds: [Round] = []
    @Published private(set) var round: Round?
    @Published var marks: [Mark] = []
    @Published var swings: [Swing] = []
    @Published private(set) var focus = Focus()
    /// Set to go straight to rating when a practice opens.
    private(set) var rating = false
    @Published var progress = 0.0
    @Published var ball: Point?
    @AppStorage("side") var side = CameraSide.faceOn
    @AppStorage("leftHanded") var leftHanded = false
    /// The club in hand. Nil until the golfer picks one for the first time.
    @AppStorage("club") private(set) var club: Club?
    @AppStorage("bag") private var lately = ""
    private var clubs: [ClubChange] = []
    @Published var seconds = 0.0
    @Published var listening = ""
    @Published var notice = ""
    @Published var exporting = false
    @Published var problem: String?
    @Published var share: ShareItem?
    @AppStorage("confirmSound") var confirmSound = true
    @Published private(set) var message = ""
    private var said = 0.0
    let capture = Capture()
    private let speaker = AVSpeechSynthesizer()
    private var speechAllowed = false
    private var analysis: Task<Void, Never>?
    private var backgroundID: UIBackgroundTaskIdentifier = .invalid

    init() {
        capture.receive = { [weak self] event in
            self?.update(event)
        }
        rounds = Round.all()
        AVAudioSession.playQuietly()
    }

    func prepare() async {
        phase = .preparing
        notice = ""
        // The phone has probably moved since the last practice.
        ball = nil
        guard await AVCaptureDevice.requestAccess(for: .video) else {
            update(.failed(tr("请在 iPhone 设置中允许留两杆访问相机。")))
            return
        }
        let mic = await AVCaptureDevice.requestAccess(for: .audio)
        let permission = await withCheckedContinuation { continuation in
            SFSpeechRecognizer.requestAuthorization { continuation.resume(returning: $0) }
        }
        speechAllowed = mic && permission == .authorized
        if !speechAllowed { notice = tr("麦克风或语音权限关闭，本次可手动标记。") }
        capture.prepare(microphone: mic)
    }

    func leaveCamera() {
        capture.stop()
        showList(notice: "")
    }

    func start() {
        guard phase == .ready else { return }
        let round = Round()
        self.round = round
        seconds = 0
        marks = []
        swings = []
        clubs = club.map { [ClubChange(club: $0, seconds: 0)] } ?? []
        message = ""
        phase = .starting
        capture.begin(round, voice: speechAllowed,
                      setup: PracticeSetup(side: side, leftHanded: leftHanded, ball: ball))
    }

    private func say(_ words: String) {
        message = words
        said = seconds
    }

    /// The clubs used lately, in the order of a golf bag.
    var bag: [Club] {
        let known = lately.split(separator: ",").compactMap { Club(rawValue: String($0)) }
        let usual: [Club] = [.driver, .iron7, .wedge].filter { !known.contains($0) }
        let few = known.prefix(5) + usual.prefix(max(0, 3 - known.count))
        return Club.allCases.filter(few.contains)
    }

    private func use(_ club: Club) {
        let known = lately.split(separator: ",").map(String.init).filter { $0 != club.rawValue }
        lately = ([club.rawValue] + known).prefix(5).joined(separator: ",")
    }

    /// Takes another club, now or in the middle of a recording.
    func take(_ club: Club) {
        use(club)
        guard club != self.club else { return }
        self.club = club
        guard phase == .recording else { return }
        clubs.append(ClubChange(club: club, seconds: seconds))
        try? round?.save(clubs)
        say(tr("从现在起，\(club.title)"))
    }

    /// Corrects the club of a shot, and of those after it that were given the same wrong one.
    func change(_ swing: Swing, to club: Club, onward: Bool) {
        use(club)
        guard let first = swings.firstIndex(where: { $0.id == swing.id }) else { return }
        var updated = swings
        let last = onward ? updated[first...].firstIndex { $0.club != swing.club } ?? updated.endIndex : first + 1
        for index in first..<last { updated[index].club = club }
        replace(updated)
    }

    func interrupt() {
        guard [.starting, .recording, .finishing].contains(phase) else { return }
        if backgroundID == .invalid {
            backgroundID = UIApplication.shared.beginBackgroundTask { [weak self] in
                Task { @MainActor in self?.completeBackgroundTask() }
            }
        }
        capture.end(reason: tr("应用离开前台，本次练习已结束。"))
    }

    private func completeBackgroundTask() {
        if backgroundID != .invalid {
            UIApplication.shared.endBackgroundTask(backgroundID)
            backgroundID = .invalid
        }
    }

    private func update(_ event: CaptureEvent) {
        switch event {
        case .ready: phase = .ready
        case .started:
            phase = .recording
            try? round?.save(clubs)
            UIApplication.shared.isIdleTimerDisabled = true
        case .clock(let time):
            seconds = time
            if seconds - said > 4 { message = "" }
        case .voice(let text): listening = text
        case .marked(let mark):
            marks.append(mark)
            say(tr("已记 · \(mark.kind.title)"))
            if confirmSound {
                let words = AVSpeechUtterance(string: mark.kind == .good ? tr("已记好") : tr("已记坏"))
                words.voice = AVSpeechSynthesisVoice(language: Language.current == .chinese ? "zh-CN" : "en-US")
                words.rate = 0.54
                speaker.speak(words)
            }
        case .finishing:
            phase = .finishing
            speaker.stopSpeaking(at: .immediate)
        case .finished(let reason):
            UIApplication.shared.isIdleTimerDisabled = false
            if let round, round.hasMovie {
                open(round, notice: reason ?? "")
            } else {
                discardEmptyRound()
                showList(notice: reason ?? tr("本次录像未完成。"))
            }
            completeBackgroundTask()
        case .failed(let reason):
            UIApplication.shared.isIdleTimerDisabled = false
            discardEmptyRound()
            showList(notice: reason)
            phase = .failed
            completeBackgroundTask()
        }
    }

    /// A recording that never got a frame leaves only its setup behind.
    private func discardEmptyRound() {
        if let round, !round.hasMovie { try? round.delete() }
    }

    private func showList(notice: String) {
        round = nil
        marks = []
        swings = []
        self.notice = notice
        rounds = Round.all()
        phase = .setup
    }

    func open(_ round: Round, notice: String = "", rating: Bool = false) {
        self.round = round
        self.rating = rating
        self.notice = notice
        do { marks = try round.loadMarks() }
        catch { self.notice = tr("标记文件不可读，可在原片中重新补标。") }
        if let saved = try? round.loadSwings() {
            review(saved, of: round)
        } else {
            analyze(round)
        }
    }

    private func review(_ swings: [Swing], of round: Round) {
        self.swings = swings
        focus = Focus(swings, ball: (try? round.loadSetup())?.ball)
        phase = .review
    }

    func close() { showList(notice: "") }

    func rename(_ round: Round, to name: String) {
        guard let index = rounds.firstIndex(of: round) else { return }
        do { try rounds[index].rename(name) }
        catch { notice = tr("改名失败。\(error.localizedDescription)") }
    }

    func delete(_ round: Round) {
        do {
            try round.delete()
            rounds.removeAll { $0.id == round.id }
        } catch { notice = tr("删除失败。\(error.localizedDescription)") }
    }

    private func analyze(_ round: Round) {
        phase = .analyzing
        progress = 0
        UIApplication.shared.isIdleTimerDisabled = true
        let setup = (try? round.loadSetup()) ?? PracticeSetup()
        let analyzer = SwingAnalyzer(movie: round.movie, setup: setup,
                                     marks: marks, sound: SoundTrack(url: round.sound),
                                     livePoses: PoseLog.load(round.poses),
                                     liveBall: BallTrack(url: round.ball, of: setup.ball))
        analysis = Task {
            do {
                var swings = try await analyzer.run { done in
                    Task { @MainActor in self.progress = done }
                }
                let clubs = (try? round.loadClubs()) ?? []
                for index in swings.indices {
                    swings[index].club = clubs.last { $0.seconds <= swings[index].moment }?.club
                }
                try round.save(swings)
                if !swings.isEmpty, swings.allSatisfy({ $0.motion == nil }) {
                    notice = tr("没有识别到人体动作，这次只按声音和球切分。下次请让全身入镜。")
                }
                review(swings, of: round)
            } catch {
                showList(notice: error is CancellationError ? "" : tr("分析没有完成，原片保留。\(error.localizedDescription)"))
            }
            UIApplication.shared.isIdleTimerDisabled = false
        }
    }

    /// The practice stays in the list as not analysed, and starts over when it is opened again.
    func postponeAnalysis() { analysis?.cancel() }

    var kept: [Swing] { swings.filter { $0.state == .kept } }
    var pending: [Swing] { swings.filter { $0.state == .pending } }
    var unrated: [Swing] { kept.filter { !$0.isAnswered } }

    func number(of swing: Swing) -> Int { (kept.firstIndex { $0.id == swing.id } ?? 0) + 1 }

    /// The next shot that still needs an answer, starting over at the end.
    func next(after swing: Swing? = nil) -> Swing? {
        let open = pending + unrated.filter { $0.moment > (swing?.moment ?? 0) } + unrated
        return open.first { $0.id != swing?.id }
    }

    /// The nearest shot of the other kind, good on the left. Only shots with a known impact can be lined up.
    func pair(for swing: Swing) -> (left: Swing, right: Swing)? {
        guard swing.impact != nil, swing.state == .kept else { return nil }
        let other: ShotKind = swing.kind == .good ? .miss : .good
        let match = Self.nearest(kept.filter { $0.kind == other && $0.club == swing.club && $0.id != swing.id }, to: swing)
        return match.map { swing.kind == .good ? (swing, $0) : ($0, swing) }
    }

    /// The misses against the good shots, or the shots with one flaw against all others the golfer said something about.
    /// Give it shots with one club, since each club swings differently.
    func contrast(_ flaw: Flaw? = nil, among shots: [Swing]) -> Contrast {
        let some = shots.filter { swing in flaw.map(swing.has) ?? (swing.kind == .miss) }
        let rest = shots.filter { swing in flaw.map { swing.isAnswered && !swing.has($0) } ?? (swing.kind == .good) }
        let notes = MotionReview.contrast(some, with: rest)
        let nearby = some.last { $0.impact != nil }.flatMap { last in Self.nearest(rest, to: last).map { ($0, last) } }
        return Contrast(notes: notes, pair: notes.first(where: \.stands).flatMap { Self.pair(rest, some, showing: $0) } ?? nearby)
    }

    private static func nearest(_ swings: [Swing], to swing: Swing) -> Swing? {
        swings.filter { $0.impact != nil }.min { abs($0.moment - swing.moment) < abs($1.moment - swing.moment) }
    }

    /// One of each, both close to what is usual, between which the difference can be seen.
    private static func pair(_ rest: [Swing], _ some: [Swing], showing note: MotionNote) -> (left: Swing, right: Swing)? {
        func nearest(_ swings: [Swing], to value: Double) -> Swing? {
            func distance(_ swing: Swing) -> Double { swing.motion?.values[note.metric].map { abs($0 - value) } ?? .infinity }
            return swings.filter { $0.impact != nil }.min { distance($0) < distance($1) }
        }
        guard let left = nearest(rest, to: note.usual), let usual = left.motion?.values[note.metric] else { return nil }
        let telling = some.filter { swing in
            guard let value = swing.motion?.values[note.metric] else { return false }
            return MotionNote(metric: note.metric, value: value, usual: usual).stands && (value > usual) == (note.value > note.usual)
        }
        return nearest(telling, to: note.value).map { (left, $0) }
    }

    func update(_ swing: Swing) {
        replace(swings.map { $0.id == swing.id ? swing : $0 })
    }

    /// Brings back a swing that was set aside there, or cuts a new one.
    func add(at time: Double, duration: Double) -> Swing {
        // Ignored sounds without a swing cover this time too, and are not what the golfer means.
        let removed = swings.filter { $0.state == .ignored && ($0.motion != nil || $0.impact == nil) && $0.covers(time) }
        if var found = removed.min(by: { abs($0.moment - time) < abs($1.moment - time) }) {
            found.state = .kept
            update(found)
            return found
        }
        var swing = Swing.around(Mark(.good, at: time), duration: duration)
        swing.called = nil
        swing.kind = nil
        swing.club = (kept.last { $0.moment < time } ?? kept.first)?.club
        replace((swings + [swing]).sorted { $0.moment < $1.moment })
        return swing
    }

    private func replace(_ updated: [Swing]) {
        do {
            try round?.save(updated)
            swings = updated
        } catch { problem = tr("更新失败。请检查可用空间。") }
    }

    static let soundSetting = "exportSound"
    private var exportsSound: Bool { UserDefaults.standard.object(forKey: Self.soundSetting) as? Bool ?? true }

    func export(_ swings: [Swing], speed: Double = 1) async {
        await export(from: round) { try await CoachVideo.reel(swings, of: $0, speed: speed, sound: self.exportsSound) }
    }

    func export(_ left: Swing, beside right: Swing, speed: Double = 1) async {
        await export(from: round) { try await CoachVideo.sideBySide(left, right, of: $0, speed: speed, sound: self.exportsSound) }
    }

    func exportOriginal(of round: Round) async {
        await export(from: round) { try await CoachVideo.original($0, sound: self.exportsSound) }
    }

    private func export(from round: Round?, _ make: (Round) async throws -> URL) async {
        guard let round, !exporting else { return }
        exporting = true
        defer { exporting = false }
        do { share = ShareItem(url: try await make(round)) }
        catch { problem = tr("导出失败，原片保留。\(error.localizedDescription)") }
    }
}
