import AVFoundation
import UIKit

enum CaptureEvent {
    case ready
    case started
    case clock(Double)
    case voice(String)
    case marked(Mark)
    case finishing
    case finished(String?)
    case failed(String)
}

final class Capture: NSObject, AVCaptureVideoDataOutputSampleBufferDelegate,
                     AVCaptureAudioDataOutputSampleBufferDelegate {
    let session = AVCaptureSession()
    private let queue = DispatchQueue(label: "FairwayPair.capture", qos: .userInitiated)
    private let video = AVCaptureVideoDataOutput()
    private let audio = AVCaptureAudioDataOutput()
    private lazy var commands = Commands(queue: queue)
    private var configured = false
    private var hasAudio = false
    private var writer: AVAssetWriter?
    private var track: AVAssetWriterInput?
    private var audioTrack: AVAssetWriterInput?
    private var origin: CMTime?
    private var elapsed = 0.0
    private var round: Round?
    private var marked: [Mark] = []
    private var sound: SoundMeter?
    private var poses: PoseLog?
    private var ball: BallLog?
    private var finishing = false
    private var observers: [NSObjectProtocol] = []
    var receive: (CaptureEvent) -> Void = { _ in }

    override init() {
        super.init()
        commands.status = { [weak self] in self?.send(.voice($0)) }
        commands.found = { [weak self] kind, seconds in self?.mark(kind, seconds: seconds) }
        for name in [AVCaptureSession.wasInterruptedNotification, AVCaptureSession.runtimeErrorNotification] {
            let observer = NotificationCenter.default.addObserver(forName: name, object: session, queue: nil) {
                [weak self] _ in
                self?.end(reason: tr("相机中断，已结束本次练习。"))
            }
            observers.append(observer)
        }
    }

    deinit {
        for observer in observers { NotificationCenter.default.removeObserver(observer) }
    }

    private func send(_ event: CaptureEvent) {
        DispatchQueue.main.async { [weak self] in self?.receive(event) }
    }

    func prepare(microphone: Bool) {
        queue.async {
            do {
                if !self.configured {
                    try self.configure(microphone: microphone)
                    self.configured = true
                }
                if self.hasAudio {
                    let route = AVAudioSession.sharedInstance()
                    try route.setCategory(.playAndRecord, mode: .default, options: [.defaultToSpeaker])
                    try route.setActive(true)
                }
                self.session.startRunning()
                guard self.session.isRunning else { throw PracticeError(tr("无法开启相机，请重新打开应用。")) }
                self.send(.ready)
            } catch {
                self.send(.failed(error.localizedDescription))
            }
        }
    }

    private func configure(microphone: Bool) throws {
        session.beginConfiguration()
        defer { session.commitConfiguration() }
        session.automaticallyConfiguresApplicationAudioSession = false
        guard let camera = AVCaptureDevice.default(.builtInWideAngleCamera, for: .video, position: .back)
        else { throw PracticeError(tr("找不到后置相机，请在 iPhone 真机上运行。")) }
        let input = try AVCaptureDeviceInput(device: camera)
        guard session.canAddInput(input) else { throw PracticeError(tr("相机输入不可用。")) }
        session.addInput(input)
        guard session.canSetSessionPreset(.hd1920x1080) else { throw PracticeError(tr("需要 1080p 相机。")) }
        session.sessionPreset = .hd1920x1080
        video.alwaysDiscardsLateVideoFrames = true
        video.videoSettings = [kCVPixelBufferPixelFormatTypeKey as String:
                                kCVPixelFormatType_420YpCbCr8BiPlanarVideoRange]
        video.setSampleBufferDelegate(self, queue: queue)
        guard session.canAddOutput(video) else { throw PracticeError(tr("无法读取相机画面。")) }
        session.addOutput(video)
        guard let connection = video.connection(with: .video), connection.isVideoOrientationSupported
        else { throw PracticeError(tr("无法设置竖屏。")) }
        connection.videoOrientation = .portrait
        try setFrameRate(camera)
        if microphone, let mic = AVCaptureDevice.default(for: .audio),
           let micInput = try? AVCaptureDeviceInput(device: mic), session.canAddInput(micInput) {
            session.addInput(micInput)
            audio.setSampleBufferDelegate(self, queue: queue)
            if session.canAddOutput(audio) {
                session.addOutput(audio)
                hasAudio = true
            }
        }
    }

    /// 60 fps where the camera has it, since the club moves too fast for 30.
    private func setFrameRate(_ camera: AVCaptureDevice) throws {
        func top(_ format: AVCaptureDevice.Format) -> Double {
            format.videoSupportedFrameRateRanges.map(\.maxFrameRate).max() ?? 0
        }
        let fast = camera.formats.filter {
            let size = CMVideoFormatDescriptionGetDimensions($0.formatDescription)
            return size.width == 1920 && size.height == 1080 && top($0) >= 60
                && CMFormatDescriptionGetMediaSubType($0.formatDescription) == kCVPixelFormatType_420YpCbCr8BiPlanarVideoRange
        }.min { top($0) < top($1) }
        try camera.lockForConfiguration()
        defer { camera.unlockForConfiguration() }
        if let fast { camera.activeFormat = fast }
        let rate = fast == nil ? min(30, top(camera.activeFormat)) : 60
        camera.activeVideoMinFrameDuration = CMTime(value: 1, timescale: CMTimeScale(rate))
        camera.activeVideoMaxFrameDuration = CMTime(value: 1, timescale: CMTimeScale(rate))
    }

    func begin(_ round: Round, voice: Bool, setup: PracticeSetup) {
        queue.async {
            guard self.writer == nil, !self.finishing else { return }
            do {
                guard self.session.isRunning else { throw PracticeError(tr("相机暂停，请重新准备。")) }
                if let available = try Round.availableCapacity(), available < 1_000_000_000 {
                    throw PracticeError(tr("存储空间不足，请先腾出至少 1 GB。可删除不要的旧练习。"))
                }
                try round.create()
                let writer = try AVAssetWriter(outputURL: round.movie, fileType: .mov)
                writer.movieFragmentInterval = CMTime(seconds: 5, preferredTimescale: 600)
                let input = AVAssetWriterInput(mediaType: .video, outputSettings: [
                    AVVideoCodecKey: AVVideoCodecType.hevc,
                    AVVideoWidthKey: 1080, AVVideoHeightKey: 1920,
                    AVVideoCompressionPropertiesKey: [
                        AVVideoAverageBitRateKey: 8_000_000,
                        AVVideoExpectedSourceFrameRateKey: 60,
                        AVVideoMaxKeyFrameIntervalKey: 30
                    ]
                ])
                input.expectsMediaDataInRealTime = true
                guard writer.canAdd(input) else { throw PracticeError(tr("视频编码器不可用。")) }
                writer.add(input)
                let audioInput = self.hasAudio ? self.addAudio(to: writer) : nil
                try round.save([Mark]())
                try round.save(setup)
                self.sound = self.hasAudio ? try SoundMeter(url: round.sound) : nil
                self.poses = try PoseLog(url: round.poses)
                self.ball = try setup.ball.map { try BallLog(url: round.ball, ball: $0) }
                guard writer.startWriting() else { throw writer.error ?? PracticeError(tr("录像无法启动。")) }
                self.track = input
                self.audioTrack = audioInput
                self.writer = writer
                self.round = round
                self.marked = []
                self.origin = nil
                self.elapsed = 0
                self.commands.start(authorized: voice && self.hasAudio)
                self.send(.started)
            } catch {
                self.send(.failed(error.localizedDescription))
            }
        }
    }

    /// Without it the practice is still worth recording, only silent.
    private func addAudio(to writer: AVAssetWriter) -> AVAssetWriterInput? {
        guard let settings = audio.recommendedAudioSettingsForAssetWriter(writingTo: .mov) else { return nil }
        let input = AVAssetWriterInput(mediaType: .audio, outputSettings: settings)
        input.expectsMediaDataInRealTime = true
        guard writer.canAdd(input) else { return nil }
        writer.add(input)
        return input
    }

    func manual(_ kind: ShotKind) {
        queue.async { self.mark(kind, seconds: self.elapsed) }
    }

    private func mark(_ kind: ShotKind, seconds: Double) {
        guard writer != nil, origin != nil else { return }
        let mark = Mark(kind, at: min(seconds, elapsed))
        do {
            try round?.save(marked + [mark])
            marked.append(mark)
            send(.marked(mark))
        } catch {
            finish(tr("标记写入失败，请检查存储空间。"))
        }
    }

    func captureOutput(_ output: AVCaptureOutput, didOutput sampleBuffer: CMSampleBuffer,
                       from connection: AVCaptureConnection) {
        guard let writer, let track else { return }
        let pts = CMSampleBufferGetPresentationTimeStamp(sampleBuffer)
        guard pts.isNumeric else { return }
        if output === audio {
            if let origin, pts >= origin {
                let seconds = CMTimeSubtract(pts, origin).seconds
                commands.receive(sampleBuffer, at: seconds)
                sound?.append(sampleBuffer, at: seconds)
                if let audioTrack, audioTrack.isReadyForMoreMediaData { audioTrack.append(sampleBuffer) }
            }
            return
        }
        guard writer.status == .writing else { finish(tr("录像写入中断。")); return }
        guard track.isReadyForMoreMediaData else { return }
        if origin == nil {
            writer.startSession(atSourceTime: pts)
            origin = pts
        }
        guard let origin, track.append(sampleBuffer) else { finish(tr("写入画面失败。")); return }
        let seconds = CMTimeSubtract(pts, origin).seconds
        poses?.offer(sampleBuffer, at: seconds)
        if let image = CMSampleBufferGetImageBuffer(sampleBuffer) { ball?.offer(image, at: seconds) }
        let updated = Int(seconds) > Int(elapsed)
        elapsed = seconds
        if updated {
            send(.clock(seconds))
            if Int(seconds).isMultiple(of: 10),
               let available = try? Round.availableCapacity(), available < 300_000_000 {
                finish(tr("可用空间偏低，已停止录像。"))
            }
        }
    }

    func end(reason: String? = nil) {
        queue.async { self.finish(reason) }
    }

    /// Leaves the viewfinder without recording.
    func stop() {
        queue.async {
            guard self.writer == nil, !self.finishing else { return }
            self.stopSession()
        }
    }

    private func stopSession() {
        if session.isRunning { session.stopRunning() }
        guard hasAudio else { return }
        try? AVAudioSession.sharedInstance().setActive(false, options: .notifyOthersOnDeactivation)
        AVAudioSession.playQuietly()
    }

    private func finish(_ reason: String?) {
        guard let writer, !finishing else { return }
        finishing = true
        send(.finishing)
        commands.stop()
        self.writer = nil
        track?.markAsFinished()
        track = nil
        audioTrack?.markAsFinished()
        audioTrack = nil
        sound = nil
        poses = nil
        ball = nil
        stopSession()
        guard origin != nil, writer.status == .writing else {
            if writer.status == .writing { writer.cancelWriting() }
            finishing = false
            send(.finished(writer.error?.localizedDescription ?? tr("本次录像未完成。")))
            return
        }
        writer.finishWriting {
            self.queue.async {
                self.finishing = false
                self.send(.finished(writer.status == .completed ? reason : (writer.error?.localizedDescription ?? tr("录像未完成。"))))
            }
        }
    }
}

extension AVAudioSession {
    /// Watching a practice obeys the silent switch and leaves the golfer's music on.
    static func playQuietly() { try? sharedInstance().setCategory(.ambient) }
}
