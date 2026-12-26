import AVFoundation
import Speech
import SwiftUI

@MainActor
final class AnswerDictation: ObservableObject {
    enum Phase {
        case idle, authorizing, recording, finishing
    }

    @Published private(set) var phase = Phase.idle
    @Published private(set) var transcript = ""
    @Published private(set) var error: String?

    private func makeRecognizer() -> SFSpeechRecognizer? {
        let id = AppLanguageManager.currentResolved.speechLocaleIdentifier
        return SFSpeechRecognizer(locale: Locale(identifier: id))
            ?? SFSpeechRecognizer(locale: Locale(identifier: "en-US"))
            ?? SFSpeechRecognizer(locale: Locale(identifier: "zh-CN"))
    }
    private var engine: AVAudioEngine?
    private var ownsAudioSession = false
    private var request: SFSpeechAudioBufferRecognitionRequest?
    private var recognitionTask: SFSpeechRecognitionTask?
    private var resultTask: Task<Void, Never>?
    private var transcriptBuffer = DictationTranscript()
    private var timeout: Task<Void, Never>?
    private var sessionID: UUID?
    private var deliver: ((String) -> Void)?

    func start(appending completion: @escaping (String) -> Void) async {
        guard phase == .idle else { return }
        let id = UUID()
        sessionID = id
        phase = .authorizing
        error = nil
        deliver = completion

        let speechAllowed = await withCheckedContinuation { continuation in
            SFSpeechRecognizer.requestAuthorization {
                continuation.resume(returning: $0 == .authorized)
            }
        }
        guard sessionID == id else { return }
        guard speechAllowed else {
            fail(L("请在系统设置中允许语音识别。", "Please allow Speech Recognition in Settings."))
            return
        }

        let microphoneAllowed = await AVAudioApplication.requestRecordPermission()
        guard sessionID == id else { return }
        guard microphoneAllowed else {
            fail(L("请在系统设置中允许使用麦克风。", "Please allow Microphone access in Settings."))
            return
        }

        guard let recognizer = makeRecognizer(), recognizer.isAvailable else {
            fail(L("语音识别暂时不可用，请稍后重试。", "Speech recognition is temporarily unavailable."))
            return
        }

        guard recognizer.supportsOnDeviceRecognition else {
            fail(L("此设备暂不支持离线语音识别，请使用键盘作答。", "On-device speech recognition is unavailable on this device. Please use the keyboard."))
            return
        }

        do {
            let audioSession = AVAudioSession.sharedInstance()
            try audioSession.setCategory(.record, mode: .measurement)
            try audioSession.setActive(true)
            ownsAudioSession = true

            let engine = AVAudioEngine()
            let input = engine.inputNode
            let format = input.outputFormat(forBus: 0)
            guard format.sampleRate > 0, format.channelCount > 0 else {
                fail(L("没有找到可用的麦克风。", "No available microphone found."))
                return
            }

            let request = SFSpeechAudioBufferRecognitionRequest()
            request.shouldReportPartialResults = true
            request.taskHint = .dictation
            request.contextualStrings = ["Agent", "RAG", "MCP", "Tool Calling", "LangGraph", "上下文工程", "幂等"]
            request.requiresOnDeviceRecognition = true
            input.installTap(onBus: 0, bufferSize: 1024, format: format) { buffer, _ in
                request.append(buffer)
            }
            self.engine = engine
            self.request = request

            engine.prepare()
            try engine.start()
            phase = .recording
            let (updates, results) = AsyncStream<DictationTranscript.Update>.makeStream()
            recognitionTask = recognizer.recognitionTask(with: request) { result, failure in
                if let result {
                    let best = result.bestTranscription
                    let timedSegments = best.segments.filter { $0.duration > 0 }
                    results.yield(.init(
                        text: best.formattedString,
                        startTime: timedSegments.first?.timestamp,
                        endTime: timedSegments.last.map { $0.timestamp + $0.duration },
                        hasMetadata: result.speechRecognitionMetadata != nil
                    ))
                }
                if result?.isFinal == true || failure != nil { results.finish() }
            }
            resultTask = Task { [weak self] in
                for await update in updates {
                    guard let self, self.sessionID == id else { return }
                    self.transcriptBuffer.receive(update)
                    self.transcript = self.transcriptBuffer.text
                }
                guard let self, self.sessionID == id else { return }
                self.complete()
            }
            scheduleTimeout(for: id, delay: .seconds(55)) { $0.finish() }
        } catch {
            fail(L("无法开始录音。\(error.localizedDescription)", "Could not start recording: \(error.localizedDescription)"))
        }
    }

    func finish() {
        guard phase == .recording, let sessionID else { return }
        phase = .finishing
        stopRecording()
        request?.endAudio()
        scheduleTimeout(for: sessionID, delay: .seconds(2)) { $0.complete() }
    }

    func cancel() {
        sessionID = nil
        timeout?.cancel()
        timeout = nil
        stopRecording()
        resultTask?.cancel()
        resultTask = nil
        recognitionTask?.cancel()
        recognitionTask = nil
        request = nil
        deliver = nil
        transcriptBuffer = DictationTranscript()
        transcript = ""
        error = nil
        phase = .idle
        if ownsAudioSession {
            try? AVAudioSession.sharedInstance().setActive(false, options: .notifyOthersOnDeactivation)
            ownsAudioSession = false
        }
    }

    private func stopRecording() {
        guard let engine else { return }
        engine.stop()
        engine.inputNode.removeTap(onBus: 0)
        self.engine = nil
    }

    private func complete() {
        let text = transcript.trimmingCharacters(in: .whitespacesAndNewlines)
        let completion = deliver
        cancel()
        if text.isEmpty {
            error = L("没有识别到文字，请重试或使用键盘输入。", "No speech detected. Please try again or type.")
        } else {
            completion?(text)
        }
    }

    private func fail(_ message: String) {
        cancel()
        error = message
    }

    private func scheduleTimeout(for id: UUID, delay: Duration, action: @escaping (AnswerDictation) -> Void) {
        timeout?.cancel()
        timeout = Task { [weak self] in
            do { try await Task.sleep(for: delay) } catch { return }
            guard let self, self.sessionID == id else { return }
            action(self)
        }
    }
}
