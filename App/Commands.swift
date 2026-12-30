import AVFoundation
import Speech

/// Called only from Capture's serial queue. Every request has its own audio origin.
final class Commands {
    private let queue: DispatchQueue
    private var recognizer: SFSpeechRecognizer?
    private var task: SFSpeechRecognitionTask?
    private var request: SFSpeechAudioBufferRecognitionRequest?
    private var generation = 0
    private var origin: Double?
    private var lastMatch = -Double.infinity
    private var retryAfter = 0.0
    private var enabled = false
    private var failures = 0
    var status: (String) -> Void = { _ in }
    var found: (ShotKind, Double) -> Void = { _, _ in }

    init(queue: DispatchQueue) { self.queue = queue }

    func start(authorized: Bool) {
        stop()
        guard authorized else {
            status(tr("语音未授权 · 请手动标记"))
            return
        }
        guard let recognizer = SFSpeechRecognizer(locale: Language.current.locale),
              recognizer.supportsOnDeviceRecognition else {
            status(tr("本机语音识别不可用 · 请手动标记"))
            return
        }
        self.recognizer = recognizer
        failures = 0
        lastMatch = -Double.infinity
        enabled = true
        retryAfter = 0
        status(tr("等待麦克风"))
    }

    func stop() {
        enabled = false
        reset()
    }

    private func reset() {
        generation += 1
        request?.endAudio()
        task?.cancel()
        task = nil
        request = nil
        origin = nil
    }

    func receive(_ buffer: CMSampleBuffer, at seconds: Double) {
        guard enabled, seconds >= retryAfter else { return }
        if let origin, seconds - origin > 48 { reset() }
        if request == nil {
            guard let recognizer, recognizer.isAvailable else {
                status(tr("语音识别暂不可用 · 自动重试中"))
                retryAfter = seconds + 3
                return
            }
            let input = SFSpeechAudioBufferRecognitionRequest()
            input.requiresOnDeviceRecognition = true
            input.shouldReportPartialResults = true
            input.taskHint = .confirmation
            input.contextualStrings = ShotKind.allCases.map(\.command)
            request = input
            origin = seconds
            let token = generation
            task = recognizer.recognitionTask(with: input) { [weak self] result, error in
                self?.queue.async { [weak self] in
                    guard let self, self.generation == token else { return }
                    self.handle(result, failed: error != nil)
                }
            }
            status(tr("口令监听中"))
        }
        request?.appendAudioSampleBuffer(buffer)
        lastAudio = seconds
    }

    private var lastAudio = 0.0

    private func handle(_ result: SFSpeechRecognitionResult?, failed: Bool) {
        if let result, let origin {
            failures = 0
            let segments = result.bestTranscription.segments
            // Map characters to segment times even if the recognizer splits the phrase.
            var text = ""
            var times: [Double] = []
            for segment in segments {
                for character in segment.substring where character.isLetter {
                    text += character == "壞" ? "坏" : character.lowercased()
                    times.append(segment.timestamp)
                }
            }
            if let (kind, length) = ShotKind.match(text) {
                let offset = times[times.count - length]
                // Partial results sometimes have zero or stale timing.
                let estimated = origin + offset
                let at = (0...3).contains(lastAudio - estimated) ? estimated : max(0, lastAudio - 1)
                if lastAudio - lastMatch > 3 {
                    lastMatch = lastAudio
                    found(kind, at)
                }
                reset()
                return
            }
        }
        if failed || result?.isFinal == true {
            reset()
            if failed {
                failures += 1
                retryAfter = lastAudio + min(6, Double(failures))
                status(tr("语音重连中 · 可手动标记"))
            }
        }
    }
}
