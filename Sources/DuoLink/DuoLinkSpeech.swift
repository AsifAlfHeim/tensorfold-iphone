import AVFoundation
import Combine
import UIKit

@MainActor
final class DuoLinkSpeech: NSObject, ObservableObject, AVSpeechSynthesizerDelegate {
    @Published private(set) var viseme: DuoLinkViseme = .rest
    @Published private(set) var speaking = false
    @Published private(set) var reason: DuoLinkSpeechPolicy.Reason?

    var onDrained: (() -> Void)?

    private var synth: AVSpeechSynthesizer?
    private var chunker = SentenceChunker()
    private var queue: [String] = []
    private var current: ObjectIdentifier?
    private var finishReceived = false
    private var active = false
    private var muted = false
    private var foreground = true
    private var dryRun = false
    private var lease = TFAudioSessionLease()
    private var volumeObservation: NSKeyValueObservation?
    private var speechStartTimeout: Task<Void, Never>?
    private var releaseRetry: Task<Void, Never>?

    func begin(muted: Bool, foreground: Bool, dryRun: Bool) {
        stop()
        self.muted = muted
        self.foreground = foreground
        self.dryRun = dryRun
        finishReceived = false
        reason = policy()
        active = true
        guard !dryRun else { return }
        volumeObservation = AVAudioSession.sharedInstance().observe(\.outputVolume, options: [.new]) { [weak self] _, _ in
            Task { @MainActor in self?.refreshPolicy() }
        }
    }

    func setMuted(_ muted: Bool) {
        self.muted = muted
        refreshPolicy()
    }

    func refreshPolicy() {
        let environment = policy()
        if active, let environment, reason != environment {
            useCaptions(environment)
        } else if !active {
            if environment == .thermal || environment == .lowPower {
                reason = environment
            } else if reason == .thermal || reason == .lowPower {
                reason = nil
            }
        }
    }

    func push(_ text: String, formatted: Bool) {
        guard active else { return }
        refreshPolicy()
        if formatted, reason == nil { useCaptions(.formatted) }
        guard !dryRun, reason == nil else { return }
        queue += chunker.push(text)
        playNext()
    }

    func finish() {
        guard active else { return }
        finishReceived = true
        if reason == nil, !dryRun, let last = chunker.flush() { queue.append(last) }
        playNext()
    }

    func stop() {
        active = false
        finishReceived = false
        reason = nil
        volumeObservation = nil
        clearAudio()
    }

    func interrupted() {
        if active { useCaptions(.unavailable) }
    }

    func receive(_ cue: DuoLinkViseme) {
        if speaking, reason == nil { viseme = cue }
    }

    private func policy() -> DuoLinkSpeechPolicy.Reason? {
        let info = ProcessInfo.processInfo
        let quiet = muted || (!dryRun && AVAudioSession.sharedInstance().outputVolume == 0)
        return DuoLinkSpeechPolicy.reason(muted: quiet, lowPower: !dryRun && info.isLowPowerModeEnabled,
                                          hot: !dryRun && info.thermalState.rawValue >= ProcessInfo.ThermalState.serious.rawValue,
                                          foreground: foreground)
    }

    private func playNext() {
        guard active, current == nil else { return }
        if reason != nil || dryRun || queue.isEmpty {
            releaseAudio()
            if finishReceived {
                active = false
                volumeObservation = nil
                onDrained?()
            }
            return
        }

        let text = queue.removeFirst()
        let language = SpokenLanguage.base(SpokenLanguage.detect(text) ?? Locale.current.identifier)
        guard let voice = AVSpeechSynthesisVoice.speechVoices().first(where: {
            $0.identifier.hasPrefix("com.apple.voice.") && $0.quality == .default
                && !$0.voiceTraits.contains(.isNoveltyVoice) && SpokenLanguage.base($0.language) == language
        }) else {
            useCaptions(.unavailable)
            return
        }

        releaseRetry?.cancel()
        do {
            try lease.acquire {
                let session = AVAudioSession.sharedInstance()
                // Ambient audio follows the device's Silent Mode and mixes with the current output.
                try session.setCategory(.ambient, mode: .default)
                try session.setActive(true)
            }
        } catch {
            useCaptions(.unavailable)
            return
        }
        let synth = self.synth ?? AVSpeechSynthesizer()
        self.synth = synth
        synth.usesApplicationAudioSession = true
        synth.delegate = self
        let utterance = AVSpeechUtterance(string: text)
        utterance.voice = voice
        let id = ObjectIdentifier(utterance)
        current = id
        synth.speak(utterance)
        speechStartTimeout = Task { [weak self] in
            try? await Task.sleep(for: .seconds(5))
            guard !Task.isCancelled, let self, self.current == id, !self.speaking else { return }
            self.useCaptions(.unavailable)
        }
    }

    private func useCaptions(_ reason: DuoLinkSpeechPolicy.Reason) {
        self.reason = reason
        clearAudio()
        playNext()
    }

    private func clearAudio() {
        current = nil
        speaking = false
        viseme = .rest
        queue.removeAll()
        chunker.reset()
        speechStartTimeout?.cancel()
        synth?.stopSpeaking(at: .immediate)
        releaseAudio()
    }

    private func releaseAudio() {
        releaseRetry?.cancel()
        guard tryRelease() == .retry else { return }
        releaseRetry = Task { [weak self] in
            for _ in 0..<20 {
                try? await Task.sleep(for: .milliseconds(150))
                guard let self, !Task.isCancelled else { return }
                if self.tryRelease() == .done { return }
            }
        }
    }

    private func tryRelease() -> TFAudioSessionLease.Release {
        let session = AVAudioSession.sharedInstance()
        return lease.release(stillOurs: session.category == .ambient && session.mode == .default) {
            try session.setActive(false, options: .notifyOthersOnDeactivation)
        }
    }

    nonisolated func speechSynthesizer(_ synthesizer: AVSpeechSynthesizer, didStart utterance: AVSpeechUtterance) {
        let id = ObjectIdentifier(utterance)
        DispatchQueue.main.async {
            guard self.current == id else { return }
            self.speechStartTimeout?.cancel()
            self.speaking = true
        }
    }

    nonisolated func speechSynthesizer(_ synthesizer: AVSpeechSynthesizer, willSpeakRangeOfSpeechString range: NSRange,
                                      utterance: AVSpeechUtterance) {
        let id = ObjectIdentifier(utterance)
        guard let span = Range(range, in: utterance.speechString) else { return }
        let cue = DuoLinkViseme(word: String(utterance.speechString[span]))
        DispatchQueue.main.async {
            guard self.current == id, self.speaking else { return }
            self.viseme = cue
        }
    }

    nonisolated func speechSynthesizer(_ synthesizer: AVSpeechSynthesizer, didFinish utterance: AVSpeechUtterance) {
        let id = ObjectIdentifier(utterance)
        DispatchQueue.main.async {
            guard self.current == id else { return }
            self.current = nil
            self.speaking = false
            self.viseme = .rest
            self.speechStartTimeout?.cancel()
            self.playNext()
        }
    }

    nonisolated func speechSynthesizer(_ synthesizer: AVSpeechSynthesizer, didCancel utterance: AVSpeechUtterance) {
        let id = ObjectIdentifier(utterance)
        DispatchQueue.main.async {
            if self.current == id { self.useCaptions(.unavailable) }
        }
    }
}
