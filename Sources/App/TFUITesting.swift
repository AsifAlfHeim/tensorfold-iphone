import Foundation
import SwiftUI

/// The `-tfUITesting` launch argument, for the UI tests in `UITests/`.
///
/// With it the app loads no engine and no model, never asks for the microphone or speech recognition, and opens on a
/// fixed demo conversation with a draft, so the tests run in the Simulator without the model. Debug builds only: in a
/// release build `isOn` is always false, whatever the launch arguments say.
enum TFUITesting {
    static let argument = "-tfUITesting"

    #if DEBUG
    static let isOn = ProcessInfo.processInfo.arguments.contains(argument)
    #else
    static let isOn = false
    #endif

    static let messageCount = 40
    static let draft = "Draft from the UI test"
    static let status = "UI test demo · no model loaded"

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

    /// The value of the `tf.hinge` readout: hinge status @ whole radians, as XCUITest sees the Duo simulator
    /// (closed 1@0, half open 2@1, open 3@3). From the posture the app settled on, so it shows what the layout used.
    static func hingeCode(_ posture: TFHingePosture?) -> String {
        switch posture {
        case .closed?: return "1@0"
        case .halfOpen?: return "2@1"
        case .open?: return "3@3"
        case nil: return "none"
        }
    }
}

/// Invisible readouts for the UI tests: `tf.layout` (the layout on screen) and `tf.hinge` (see `hingeCode`).
/// Only in UI-testing mode, so VoiceOver never meets them in normal use.
struct TFUITestReadouts: View {
    let layout: TFLayoutKind
    let posture: TFHingePosture?

    var body: some View {
        if TFUITesting.isOn {
            VStack(spacing: 0) {
                readout("tf.layout", layout.rawValue)
                readout("tf.hinge", TFUITesting.hingeCode(posture))
            }
            .allowsHitTesting(false)
        }
    }

    private func readout(_ id: String, _ value: String) -> some View {
        Color.clear
            .frame(width: 4, height: 4)
            .accessibilityElement()
            .accessibilityIdentifier(id)
            .accessibilityLabel(id)
            .accessibilityValue(value)
    }
}
