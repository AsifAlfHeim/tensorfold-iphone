import AVFoundation
import Combine

/// Listen mode: reads the chapter aloud one paragraph at a time and reports where it is.
@MainActor
final class SceneNarrator: NSObject, ObservableObject, AVSpeechSynthesizerDelegate {
    @Published private(set) var isSpeaking = false

    private let synthesizer = AVSpeechSynthesizer()
    private var paragraphs: [String] = []
    private var current = 0
    private var utterance: AVSpeechUtterance?
    var onParagraph: ((Int) -> Void)?

    override init() {
        super.init()
        synthesizer.delegate = self
    }

    func start(_ paragraphs: [String], from index: Int) {
        stop()
        self.paragraphs = paragraphs
        try? AVAudioSession.sharedInstance().setCategory(.playback, mode: .spokenAudio)
        try? AVAudioSession.sharedInstance().setActive(true)
        isSpeaking = true
        speak(index)
    }

    func stop() {
        guard isSpeaking else { return }
        utterance = nil
        isSpeaking = false
        synthesizer.stopSpeaking(at: .immediate)
        try? AVAudioSession.sharedInstance().setActive(false, options: .notifyOthersOnDeactivation)
    }

    private func speak(_ index: Int) {
        var index = index
        while index < paragraphs.count, SceneSegmenter.isSeparator(paragraphs[index]) { index += 1 }
        guard index < paragraphs.count else { return stop() }
        current = index
        onParagraph?(index)
        let next = AVSpeechUtterance(string: paragraphs[index])
        utterance = next
        synthesizer.speak(next)
    }

    nonisolated func speechSynthesizer(_ synthesizer: AVSpeechSynthesizer, didFinish finished: AVSpeechUtterance) {
        let done = ObjectIdentifier(finished)
        Task { @MainActor in
            // A stopped or replaced utterance may still report: only the one being read moves on.
            guard let utterance = self.utterance, ObjectIdentifier(utterance) == done else { return }
            self.speak(self.current + 1)
        }
    }
}
