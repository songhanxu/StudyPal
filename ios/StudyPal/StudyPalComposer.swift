import AVFoundation
import Speech
import SwiftUI
import UIKit

// MARK: - Speech Recognition (Aligned with Wayfinder)

private final class StudySpeechSession: @unchecked Sendable {
    private let queue = DispatchQueue(label: "studypal.speech", qos: .userInteractive)
    private var engine: AVAudioEngine?
    private var request: SFSpeechAudioBufferRecognitionRequest?
    private var task: SFSpeechRecognitionTask?
    private var observer: NSObjectProtocol?

    private func makeRecognizer() -> SFSpeechRecognizer? {
        let id = AppLanguageManager.currentResolved.speechLocaleIdentifier
        return SFSpeechRecognizer(locale: Locale(identifier: id))
            ?? SFSpeechRecognizer(locale: Locale(identifier: "en-US"))
            ?? SFSpeechRecognizer(locale: Locale(identifier: "zh-CN"))
    }

    func warm() {
        queue.async {
            let session = AVAudioSession.sharedInstance()
            try? session.setCategory(.playAndRecord, mode: .measurement, options: [.duckOthers, .defaultToSpeaker, .allowBluetoothHFP])
            try? session.setAllowHapticsAndSystemSoundsDuringRecording(true)
        }
    }

    func start(
        onText: @escaping @Sendable (String, Bool) -> Void,
        onLevel: @escaping @Sendable (Float) -> Void,
        onFail: @escaping @Sendable (String) -> Void
    ) {
        queue.async { [self] in
            stopEngine()
            task?.cancel()
            task = nil
            guard let recognizer = makeRecognizer(), recognizer.isAvailable else {
                onFail(L("语音识别暂时不可用，可以轻点输入框打字", "Speech recognition is temporarily unavailable. Tap to type instead."))
                return
            }
            do {
                let session = AVAudioSession.sharedInstance()
                if session.category != .playAndRecord {
                    try session.setCategory(.playAndRecord, mode: .measurement, options: [.duckOthers, .defaultToSpeaker, .allowBluetoothHFP])
                }
                try? session.setAllowHapticsAndSystemSoundsDuringRecording(true)
                try session.setActive(true, options: .notifyOthersOnDeactivation)

                let engine = AVAudioEngine()
                let input = engine.inputNode
                let format = input.outputFormat(forBus: 0)
                guard format.sampleRate > 0, format.channelCount > 0 else {
                    onFail(L("没有找到可用的麦克风", "No available microphone found."))
                    return
                }
                let req = SFSpeechAudioBufferRecognitionRequest()
                req.shouldReportPartialResults = true
                input.installTap(onBus: 0, bufferSize: 1024, format: format) { buf, _ in
                    req.append(buf)
                    onLevel(Self.level(of: buf))
                }
                engine.prepare()
                try engine.start()
                self.engine = engine
                self.request = req
                observer = NotificationCenter.default.addObserver(forName: .AVAudioEngineConfigurationChange, object: engine, queue: nil) { [weak self] _ in
                    self?.queue.async { self?.request?.endAudio(); self?.stopEngine() }
                }
                task = recognizer.recognitionTask(with: req) { result, err in
                    if let result { onText(result.bestTranscription.formattedString, result.isFinal) }
                    if err != nil && result == nil { onText("", true) }
                }
            } catch {
                stopEngine()
                onFail(L("无法启动录音：\(error.localizedDescription)", "Could not start recording: \(error.localizedDescription)"))
            }
        }
    }

    func finish() {
        queue.async { [self] in
            request?.endAudio()
            stopEngine()
        }
    }

    func cancel() {
        queue.async { [self] in
            stopEngine()
            task?.cancel()
            task = nil
            request = nil
            try? AVAudioSession.sharedInstance().setActive(false, options: .notifyOthersOnDeactivation)
        }
    }

    private func stopEngine() {
        if let observer { NotificationCenter.default.removeObserver(observer) }
        observer = nil
        guard let engine else { return }
        if engine.isRunning { engine.stop() }
        engine.inputNode.removeTap(onBus: 0)
        self.engine = nil
    }

    private static func level(of buf: AVAudioPCMBuffer) -> Float {
        guard let data = buf.floatChannelData?[0], buf.frameLength > 0 else { return 0 }
        var sum: Float = 0
        for i in 0 ..< Int(buf.frameLength) { sum += data[i] * data[i] }
        let rms = (sum / Float(buf.frameLength)).squareRoot()
        let db = 20 * log10(max(rms, 0.000_01))
        return min(1, max(0, (db + 50) / 40))
    }
}

@MainActor
final class SpeechLevelMeter: ObservableObject {
    @Published private(set) var levels: [Float] = Array(repeating: 0, count: 28)

    func push(_ l: Float) {
        levels.removeFirst()
        levels.append(l)
    }

    func reset() {
        levels = Array(repeating: 0, count: levels.count)
    }
}

@MainActor
final class SpeechRecognizer: ObservableObject {
    private(set) var listening = false
    private(set) var transcript = ""
    let meter = SpeechLevelMeter()
    @Published var error: String?

    private let session: StudySpeechSession
    private var deliver: ((String) -> Void)?
    private var generation = 0
    private var warmed = false

    init() {
        self.session = StudySpeechSession()
    }

    static var authorized: Bool {
        SFSpeechRecognizer.authorizationStatus() == .authorized && AVAudioApplication.shared.recordPermission == .granted
    }

    func prepare() {
        guard !warmed, Self.authorized else { return }
        warmed = true
        session.warm()
    }

    private func requestPermissions() async {
        let speechOK = await withCheckedContinuation { c in
            SFSpeechRecognizer.requestAuthorization { c.resume(returning: $0 == .authorized) }
        }
        let micOK = await AVAudioApplication.requestRecordPermission()
        if speechOK && micOK {
            prepare()
        } else {
            error = L("需要麦克风和语音识别权限，请在「设置」中允许", "Microphone and Speech Recognition permissions are required in Settings.")
        }
    }

    @discardableResult
    func begin() -> Bool {
        if error != nil { error = nil }
        transcript = ""
        guard Self.authorized else {
            let undecided = SFSpeechRecognizer.authorizationStatus() == .notDetermined
                || AVAudioApplication.shared.recordPermission == .undetermined
            if undecided {
                Task { await requestPermissions() }
            } else {
                error = L("需要麦克风和语音识别权限，请在「设置」中允许", "Microphone and Speech Recognition permissions are required in Settings.")
            }
            return false
        }
        generation += 1
        let gen = generation
        deliver = nil
        listening = true
        session.start(
            onText: { [weak self] text, isFinal in
                Task { @MainActor in
                    guard let self, gen == self.generation else { return }
                    if !text.isEmpty { self.transcript = text }
                    if isFinal, self.deliver != nil { self.flush() }
                }
            },
            onLevel: { [weak self] level in
                Task { @MainActor in
                    guard let self, gen == self.generation, self.listening else { return }
                    self.meter.push(level)
                }
            },
            onFail: { [weak self] message in
                Task { @MainActor in
                    guard let self, gen == self.generation else { return }
                    self.error = message
                    self.reset()
                }
            }
        )
        meter.reset()
        return true
    }

    func end(send: Bool, onText: @escaping (String) -> Void) {
        guard listening else { return }
        guard send else {
            session.cancel()
            reset()
            return
        }
        listening = false
        deliver = onText
        session.finish()
        let gen = generation
        Task {
            try? await Task.sleep(for: .milliseconds(1200))
            if gen == generation { flush() }
        }
    }

    func cancel() {
        session.cancel()
        reset()
    }

    private func flush() {
        guard let onText = deliver else { return }
        deliver = nil
        let text = transcript.trimmingCharacters(in: .whitespacesAndNewlines)
        session.cancel()
        reset()
        if text.isEmpty {
            error = L("没听清，再说一次吧", "Didn't catch that — please try again.")
        } else {
            onText(text)
        }
    }

    private func reset() {
        generation += 1
        deliver = nil
        listening = false
        transcript = ""
    }
}

// MARK: - Wayfinder-Style Floating Capsule Composer

/// 悬浮胶囊输入栏（与路书完全一致）：
/// - 轻点：展开键盘打字，输入文字后弹出绿色圆形发送按钮
/// - 按住：说话，实时声波反馈，松手自动转文字发送，上滑取消
struct ChatComposer: View {
    var placeholder: String
    @Binding var input: String
    var busy: Bool = false
    var speech: SpeechRecognizer?
    var backgroundColor: Color = .studyBackground
    var onSend: (String) -> Void

    @FocusState private var focused: Bool
    @State private var typing = false

    var body: some View {
        VStack(spacing: 4) {
            if let speechError = speech?.error {
                Text(speechError)
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .padding(.horizontal, 12)
            }
            HStack(alignment: .bottom, spacing: 8) {
                if typing || speech == nil {
                    textBar
                } else if let speech {
                    VoiceBar(speech: speech, placeholder: placeholder, onTap: startTyping, onText: onSend)
                }
            }
            .padding(.horizontal, 12)
            .padding(.top, 8)
            .padding(.bottom, 6)
        }
        .background(alignment: .top) {
            LinearGradient(colors: [backgroundColor.opacity(0), backgroundColor], startPoint: .top, endPoint: .center)
                .padding(.top, -24)
                .ignoresSafeArea(edges: .bottom)
                .allowsHitTesting(false)
        }
        .onChange(of: focused) { _, f in
            if !f && input.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                withAnimation(.snappy) { typing = false }
            }
        }
        .onChange(of: input) { _, newValue in
            if !newValue.isEmpty && !typing {
                withAnimation(.snappy) { typing = true }
            }
        }
        .animation(.snappy, value: typing)
    }

    private var canSend: Bool {
        !busy && !input.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }

    private var textBar: some View {
        HStack(alignment: .bottom, spacing: 6) {
            TextField(placeholder, text: $input, axis: .vertical)
                .lineLimit(1 ... 5)
                .focused($focused)
                .submitLabel(.send)
                .onSubmit(send)
                .padding(.leading, 18)
                .padding(.vertical, 12)

            if canSend {
                Button(action: send) {
                    Image(systemName: "arrow.up")
                        .font(.body.weight(.bold))
                        .foregroundStyle(.white)
                        .frame(width: 34, height: 34)
                        .background(Color.wechat, in: Circle())
                }
                .accessibilityLabel(L("发送", "Send"))
                .padding(5)
                .transition(.scale.combined(with: .opacity))
            } else if speech != nil {
                Button {
                    focused = false
                    withAnimation(.snappy) { typing = false }
                } label: {
                    Image(systemName: "waveform")
                        .font(.body.weight(.semibold))
                        .foregroundStyle(.secondary)
                        .frame(width: 34, height: 34)
                }
                .accessibilityLabel(L("切换到按住说话", "Switch to voice input"))
                .padding(5)
            } else {
                Color.clear.frame(width: 8, height: 44)
            }
        }
        .studyCapsule()
        .animation(.snappy(duration: 0.2), value: canSend)
    }

    private func startTyping() {
        withAnimation(.snappy) { typing = true }
        focused = true
    }

    private func send() {
        guard canSend else { return }
        focused = false
        onSend(input)
    }
}

private struct VoiceBar: View {
    let speech: SpeechRecognizer
    var placeholder: String
    var onTap: () -> Void
    var onText: (String) -> Void

    @State private var pressStart: Date?
    @State private var recording = false
    @State private var cancelling = false

    private let cancelDistance: CGFloat = 70
    private let tapThreshold: TimeInterval = 0.15

    @State private var impact = UIImpactFeedbackGenerator(style: .medium)
    @State private var heavy = UIImpactFeedbackGenerator(style: .heavy)
    @State private var light = UIImpactFeedbackGenerator(style: .light)
    @State private var notice = UINotificationFeedbackGenerator()

    var body: some View {
        ZStack {
            MeterWave(meter: speech.meter).padding(.horizontal, 28).opacity(recording ? 1 : 0)
            HStack(spacing: 8) {
                Image(systemName: "mic.fill").foregroundStyle(Color.wechatInk)
                Text(L("按住 说话", "Hold to Talk")).font(.body.weight(.medium))
            }
            .opacity(recording ? 0 : 1)
            HStack {
                Spacer(minLength: 0)
                Image(systemName: "keyboard")
                    .font(.subheadline)
                    .foregroundStyle(.tertiary)
                    .padding(.trailing, 18)
            }
            .opacity(recording ? 0 : 1)
        }
        .frame(maxWidth: .infinity, minHeight: 48)
        .background(Capsule().fill(cancelling ? Color.alertRed : Color.wechat).opacity(recording ? 1 : 0))
        .studyCapsule()
        .overlay(alignment: .top) {
            if recording {
                ReleaseHint(cancelling: cancelling)
                    .offset(y: -46)
                    .transition(.asymmetric(
                        insertion: .move(edge: .bottom).combined(with: .opacity).combined(with: .scale(scale: 0.8, anchor: .bottom)),
                        removal: .opacity
                    ))
            }
        }
        .overlay {
            PressSurface(began: pressBegan, moved: pressMoved, ended: pressEnded)
        }
        .animation(.easeOut(duration: 0.12), value: recording)
        .animation(.easeOut(duration: 0.12), value: cancelling)
        .onAppear {
            speech.prepare()
            impact.prepare()
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(placeholder)
        .accessibilityHint(L("轻点打字，按住说话，松开发送，上滑取消", "Tap to type, hold to speak, release to send, slide up to cancel"))
        .accessibilityAddTraits(.isButton)
        .accessibilityAction { onTap() }
    }

    private func pressBegan() {
        pressStart = Date()
        guard SpeechRecognizer.authorized else {
            speech.begin()
            return
        }
        recording = true
        impact.impactOccurred()
        heavy.prepare()
        light.prepare()
        notice.prepare()
        if !speech.begin() { recording = false }
    }

    private func pressMoved(_ dy: CGFloat) {
        guard recording else { return }
        let c = dy < -cancelDistance
        if c != cancelling {
            cancelling = c
            if c { heavy.impactOccurred() } else { light.impactOccurred(intensity: 0.8) }
            heavy.prepare()
            light.prepare()
        }
    }

    private func pressEnded(_ moved: Bool, _ cancelledBySystem: Bool) {
        let held = pressStart.map { Date().timeIntervalSince($0) } ?? 0
        pressStart = nil
        if cancelledBySystem {
            speech.end(send: false) { _ in }
        } else if held < tapThreshold && !moved {
            speech.end(send: false) { _ in }
            if recording || SpeechRecognizer.authorized { onTap() }
        } else if recording {
            if cancelling {
                notice.notificationOccurred(.warning)
                speech.end(send: false) { _ in }
            } else {
                impact.impactOccurred(intensity: 0.6)
                speech.end(send: true, onText: onText)
            }
        }
        recording = false
        cancelling = false
    }
}

private struct MeterWave: View {
    @ObservedObject var meter: SpeechLevelMeter
    var body: some View {
        Waveform(levels: meter.levels, color: .white)
    }
}

private struct PressSurface: UIViewRepresentable {
    var began: () -> Void
    var moved: (CGFloat) -> Void
    var ended: (Bool, Bool) -> Void

    func makeCoordinator() -> Coordinator { Coordinator() }

    func makeUIView(context: Context) -> UIView {
        let v = UIView()
        v.backgroundColor = .clear
        let g = UILongPressGestureRecognizer(target: context.coordinator, action: #selector(Coordinator.handle(_:)))
        g.minimumPressDuration = 0
        g.allowableMovement = .greatestFiniteMagnitude
        g.cancelsTouchesInView = false
        g.delaysTouchesBegan = false
        v.addGestureRecognizer(g)
        return v
    }

    func updateUIView(_ uiView: UIView, context: Context) {
        context.coordinator.parent = self
    }

    final class Coordinator: NSObject {
        var parent: PressSurface?
        private var origin: CGPoint = .zero
        private var moved = false

        @objc func handle(_ g: UILongPressGestureRecognizer) {
            guard let parent, let view = g.view else { return }
            let p = g.location(in: view)
            switch g.state {
            case .began:
                origin = p
                moved = false
                parent.began()
            case .changed:
                if abs(p.x - origin.x) > 10 || abs(p.y - origin.y) > 10 { moved = true }
                parent.moved(p.y - origin.y)
            case .ended:
                parent.ended(moved, false)
            case .cancelled, .failed:
                parent.ended(moved, true)
            default:
                break
            }
        }
    }
}

private struct ReleaseHint: View {
    var cancelling: Bool

    var body: some View {
        HStack(spacing: 6) {
            if cancelling {
                Image(systemName: "xmark.circle.fill")
                    .transition(.scale.combined(with: .opacity))
            } else {
                PhaseAnimator([0.0, 1.0]) { p in
                    VStack(spacing: -5) {
                        Image(systemName: "chevron.up").opacity(0.35 + 0.65 * p)
                        Image(systemName: "chevron.up").opacity(1 - 0.65 * p)
                    }
                    .font(.caption2.weight(.heavy))
                    .offset(y: -3 * p)
                } animation: { _ in .easeInOut(duration: 0.55) }
                .transition(.scale.combined(with: .opacity))
            }
            Text(cancelling ? L("松开手指，取消发送", "Release to cancel") : L("松开发送，上滑取消", "Release to send, slide up to cancel"))
                .font(.footnote.weight(.semibold))
                .contentTransition(.opacity)
        }
        .foregroundStyle(cancelling ? .white : Color.wechatInk)
        .padding(.horizontal, 14)
        .padding(.vertical, 8)
        .background(Capsule().fill(cancelling ? Color.alertRed : Color.chatCard))
        .shadow(color: .black.opacity(0.1), radius: 8, y: 2)
        .scaleEffect(cancelling ? 1.08 : 1)
        .animation(.spring(response: 0.3, dampingFraction: 0.6), value: cancelling)
        .fixedSize()
    }
}

private struct Waveform: View {
    var levels: [Float]
    var color: Color

    var body: some View {
        HStack(spacing: 3) {
            ForEach(Array(levels.enumerated()), id: \.offset) { _, l in
                Capsule().fill(color).frame(width: 3, height: 4 + CGFloat(l) * 22)
            }
        }
        .frame(height: 30)
        .animation(.linear(duration: 0.08), value: levels)
    }
}

private extension View {
    @ViewBuilder
    func studyCapsule() -> some View {
        if #available(iOS 26.0, *) {
            self.glassEffect(.regular, in: Capsule())
        } else {
            self.background(Capsule().fill(Color.chatCard))
                .overlay(Capsule().strokeBorder(Color.primary.opacity(0.06)))
                .shadow(color: .black.opacity(0.08), radius: 10, y: 3)
        }
    }
}

extension View {
    func dismissKeyboardOnTap() -> some View {
        simultaneousGesture(TapGesture().onEnded {
            UIApplication.shared.sendAction(#selector(UIResponder.resignFirstResponder), to: nil, from: nil, for: nil)
        })
    }
}
