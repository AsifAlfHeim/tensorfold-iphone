import Foundation
import SwiftUI

/// The `-tfUITesting` launch argument, for the UI tests in `UITests/`.
///
/// With it the app loads no engine and no model, never asks for the microphone or speech recognition, and opens on a
/// fixed demo conversation with a draft, so the tests run in the Simulator without the model. Debug builds only: in a
/// release build `isOn` is always false, whatever the launch arguments say.
enum TFUITesting {
    static let argument = "-tfUITesting"
    static let bannersArgument = "-tfUIDemoBanners"

    #if DEBUG
    static let isOn = ProcessInfo.processInfo.arguments.contains(argument)
    #else
    static let isOn = false
    #endif

    /// Opens the illustrated reader on its demo chapter. With `-tfUISceneRealPipeline` as well, the reader looks
    /// for a real model instead of using the test double.
    static let opensSceneReader = isOn && ProcessInfo.processInfo.arguments.contains("-tfUISceneReader")

    static let showsBanners = isOn && ProcessInfo.processInfo.arguments.contains(bannersArgument)
    /// Adds the select-last-word control and the selection readout. Only the tests that use them ask for it.
    static let probesSelection = isOn && ProcessInfo.processInfo.arguments.contains("-tfUISelectionProbe")

    enum Screen: String {
        case conversation, empty, downloading, stalled

        var showsDownload: Bool { self == .downloading || self == .stalled }
    }

    static let screen: Screen = {
        let args = ProcessInfo.processInfo.arguments
        guard isOn, let flag = args.firstIndex(of: "-tfUIDemoScreen"), flag + 1 < args.count else {
            return .conversation
        }
        return Screen(rawValue: args[flag + 1]) ?? .conversation
    }()

    static func downloadSnapshot(for manifest: ModelManifest) -> ModelDownloader.Snapshot {
        var snapshot = ModelDownloader.Snapshot()
        snapshot.totalBytes = manifest.totalBytes
        snapshot.fileCount = manifest.files.count
        if screen.showsDownload {
            snapshot.phase = .downloading
            snapshot.doneBytes = (snapshot.totalBytes * 38 + 99) / 100
            if screen == .stalled {
                snapshot.secondsWithoutData = 48
            } else {
                snapshot.bytesPerSecond = 8_000_000
                snapshot.secondsLeft = Double(snapshot.totalBytes - snapshot.doneBytes) / 8_000_000
            }
        }
        return snapshot
    }

    static let messageCount = 40
    static let draft = "Draft from the UI test"
    static let status = "UI test demo · no model loaded"

    static func demoMemories() -> [MemoryItem] {
        (1...30).map { number in
            MemoryItem(text: "Memory \(number) · Helsinki trip notes and café preferences",
                       kind: .note, createdAt: Date(timeIntervalSince1970: Double(31 - number)))
        }
    }

    /// "Demo 01 · ..." to "Demo 40 · ...", user and model in turn. Short lines, so any one of them fits on every screen.
    static func demoMessages() -> [ChatMessage] {
        let topics = ["folding", "the hinge", "tabletop", "the outer display", "landscape", "the keyboard",
                      "a long reply", "the scroll position", "the draft", "an open sheet"]
        return (1...messageCount).map { n in
            let topic = topics[(n - 1) / 2 % topics.count]
            let label = "Demo " + (n < 10 ? "0\(n)" : "\(n)") + " · "
            return n % 2 == 1
                ? ChatMessage(role: .user, text: label + "What happens to \(topic) when I fold the phone?")
                : ChatMessage(role: .assistant, text: label + "Nothing is lost: \(topic) stays as it was, in every layout.")
        }
    }
}

/// Invisible readouts for the UI tests: `tf.layout` (the layout on screen) and `tf.hinge` (the settled app posture).
/// Only in UI-testing mode, so VoiceOver never meets them in normal use.
struct TFUITestReadouts: View {
    let layout: TFLayoutKind
    let posture: TFHingePosture?
    var workspace = false

    var body: some View {
        if TFUITesting.isOn {
            VStack(spacing: 0) {
                TFUITestReadout(id: "tf.layout", value: layout.rawValue)
                TFUITestReadout(id: "tf.hinge", value: posture?.accessibilityCode ?? "none")
                TFUITestReadout(id: "tf.workspace", value: workspace ? "expanded" : "standard")
            }
            .allowsHitTesting(false)
        }
    }
}

struct TFUITestReadout: View {
    let id: String
    let value: String

    var body: some View {
        if TFUITesting.isOn {
            Color.clear
                .frame(width: TFSpace.x1, height: TFSpace.x1)
                .accessibilityElement()
                .accessibilityIdentifier(id)
                .accessibilityLabel(id)
                .accessibilityValue(value)
                .allowsHitTesting(false)
        }
    }
}
