import AVFoundation
import Combine
import UIKit

/// Explicit playback only. No capture, permissions, downloads, language initializer, or default-voice fallback.
@MainActor
final class TFAvatarSpeech: NSObject, ObservableObject, AVSpeechSynthesizerDelegate {
    @Published private var status = TFSpeechStatus()
    var isSpeaking: Bool { status.isSpeaking }
    var isPending: Bool { status.isPending }
    var notice: String? { status.notice }

    private var synthesizer: AVSpeechSynthesizer?
    private var lease = TFAudioSessionLease()
    private var timeout: Task<Void, Never>?
    private var releasing: Task<Void, Never>?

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
            status.fail("No local voice is available for this reply. You can keep reading here.")
            return
        }
        // A retry left over from the previous read must not deactivate the session under this one.
        releasing?.cancel()
        releasing = nil
        do {
            try lease.acquire {
                let session = AVAudioSession.sharedInstance()
                try session.setCategory(.playback, mode: .spokenAudio, options: [.duckOthers])
                try session.setActive(true)
            }
        } catch {
            releaseSession()
            status.fail("Audio is unavailable. You can keep reading here.")
            return
        }
        let synth = synthesizer ?? AVSpeechSynthesizer()
        synthesizer = synth
        synth.delegate = self
        let utterance = AVSpeechUtterance(string: text)
        utterance.voice = voice
        let id = ObjectIdentifier(utterance)
        status.queued(id)
        synth.speak(utterance)
        timeout = Task { [weak self] in
            try? await Task.sleep(for: .seconds(5))
            guard !Task.isCancelled, let self, self.status.isPending, self.status.current == id else { return }
            self.stop()
            self.status.fail("The local voice did not start. You can keep reading here.")
        }
    }

    /// Ends playback, clears any notice and gives the audio session back.
    func stop() {
        timeout?.cancel()
        timeout = nil
        if status != TFSpeechStatus() { status.stop() }
        synthesizer?.stopSpeaking(at: .immediate)
        releaseSession()
    }

    private func releaseSession() {
        releasing?.cancel()
        releasing = nil
        guard tryRelease() == .retry else { return }
        releasing = Task { [weak self] in
            for _ in 0..<20 {
                try? await Task.sleep(for: .milliseconds(150))
                guard !Task.isCancelled, let self else { return }
                if self.tryRelease() == .done { return }
            }
        }
    }

    private func tryRelease() -> TFAudioSessionLease.Release {
        let session = AVAudioSession.sharedInstance()
        return lease.release(stillOurs: session.category == .playback && session.mode == .spokenAudio) {
            try session.setActive(false, options: .notifyOthersOnDeactivation)
        }
    }

    @objc private nonisolated func interrupted(_ notification: Notification) {
        if notification.name == AVAudioSession.interruptionNotification,
           let raw = notification.userInfo?[AVAudioSessionInterruptionTypeKey] as? UInt,
           AVAudioSession.InterruptionType(rawValue: raw) != .began {
            return
        }
        Task { @MainActor in self.stop() }
    }

    nonisolated func speechSynthesizer(_ synthesizer: AVSpeechSynthesizer, didStart utterance: AVSpeechUtterance) {
        let id = ObjectIdentifier(utterance)
        Task { @MainActor in
            guard self.status.current == id else { return }
            self.timeout?.cancel()
            self.status.started(id)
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
            if self.status.current == id {
                self.stop()
            } else if self.status.current == nil {
                // The callback of an utterance we stopped ourselves. Audio has wound down now; keep any notice.
                self.releaseSession()
            }
        }
    }
}
