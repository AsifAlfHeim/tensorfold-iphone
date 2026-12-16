import AVFoundation
import Combine
import UIKit

/// Explicit playback only. No capture, permissions, downloads, language initializer, or default-voice fallback.
@MainActor
final class TFAvatarSpeech: NSObject, ObservableObject, AVSpeechSynthesizerDelegate {
    @Published private(set) var isSpeaking = false
    @Published private(set) var isPending = false
    @Published private(set) var notice: String?
    private var synthesizer: AVSpeechSynthesizer?
    private var current: ObjectIdentifier?
    private var timeout: Task<Void, Never>?

    override init() {
        super.init()
        for name in [UIApplication.didEnterBackgroundNotification, AVAudioSession.interruptionNotification] {
            NotificationCenter.default.addObserver(self, selector: #selector(interrupted), name: name, object: nil)
        }
    }

    func read(_ text: String) {
        stop()
        guard !TFUITesting.isOn, !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return }
        let language = SpokenLanguage.detect(text) ?? SpokenLanguage.base(Locale.current.identifier)
        // speechVoices enumerates voices available on this device. Restrict to Apple's standard voices;
        // custom speech providers and Personal Voice are deliberately excluded.
        guard let voice = AVSpeechSynthesisVoice.speechVoices().first(where: {
            $0.identifier.hasPrefix("com.apple.voice.") && $0.quality == .default
                && !$0.voiceTraits.contains(.isNoveltyVoice)
                && SpokenLanguage.base($0.language) == SpokenLanguage.base(language)
        }) else {
            notice = "No local voice is available for this reply. You can keep reading here."
            return
        }
        do {
            let session = AVAudioSession.sharedInstance()
            try session.setCategory(.playback, mode: .spokenAudio, options: [.duckOthers])
            try session.setActive(true)
        } catch {
            notice = "Audio is unavailable. You can keep reading here."
            return
        }
        let synth = synthesizer ?? AVSpeechSynthesizer()
        synthesizer = synth
        synth.delegate = self
        let utterance = AVSpeechUtterance(string: text)
        utterance.voice = voice
        current = ObjectIdentifier(utterance)
        isPending = true
        notice = nil
        synth.speak(utterance)
        timeout = Task { [weak self] in
            try? await Task.sleep(for: .seconds(5))
            guard !Task.isCancelled, let self, self.isPending, !self.isSpeaking else { return }
            self.stop()
            self.notice = "The local voice did not start. You can keep reading here."
        }
    }

    func stop() {
        timeout?.cancel()
        timeout = nil
        let hadPlayback = current != nil
        current = nil
        isSpeaking = false
        isPending = false
        synthesizer?.stopSpeaking(at: .immediate)
        if hadPlayback {
            try? AVAudioSession.sharedInstance().setActive(false, options: .notifyOthersOnDeactivation)
        }
    }

    @objc private nonisolated func interrupted(_ notification: Notification) {
        Task { @MainActor in self.stop() }
    }

    nonisolated func speechSynthesizer(_ synthesizer: AVSpeechSynthesizer, didStart utterance: AVSpeechUtterance) {
        let id = ObjectIdentifier(utterance)
        Task { @MainActor in
            guard self.current == id else { return }
            self.timeout?.cancel()
            self.isPending = false
            self.isSpeaking = true
        }
    }

    nonisolated func speechSynthesizer(_ synthesizer: AVSpeechSynthesizer, didFinish utterance: AVSpeechUtterance) {
        ended(ObjectIdentifier(utterance))
    }

    nonisolated func speechSynthesizer(_ synthesizer: AVSpeechSynthesizer, didCancel utterance: AVSpeechUtterance) {
        ended(ObjectIdentifier(utterance))
    }

    private nonisolated func ended(_ id: ObjectIdentifier) {
        Task { @MainActor in
            guard self.current == id else { return }
            self.stop()
        }
    }
}
