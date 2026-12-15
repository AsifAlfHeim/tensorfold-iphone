import SwiftUI

/// Reports how far the phone is open.
///
/// SwiftUI's `onHingeChange` needs iOS 27.1. On older systems and on phones without a hinge there is no posture, and
/// the window alone decides the layout. Building with an SDK older than 27.1 needs `TF_NO_HINGE_SDK` in
/// SWIFT_ACTIVE_COMPILATION_CONDITIONS.
///
/// A view of its own, to go behind the app: the `#available` branches then never touch the conversation's identity.
struct TFHingeObserver: View {
    /// Called for every degree the hinge moves, so most calls repeat the last posture.
    let onReading: (TFHingePosture?) -> Void

    var body: some View {
        #if DEBUG
        if let forced = TFDebugLayout.posture {
            Color.clear.onAppear { onReading(forced) }
        } else {
            hinge
        }
        #else
        hinge
        #endif
    }

    @ViewBuilder
    private var hinge: some View {
        #if TF_NO_HINGE_SDK
        Color.clear
        #else
        if #available(iOS 27.1, *) {
            Color.clear.onHingeChange { _, now in onReading(TFHingePosture(now.hinge)) }
        } else {
            Color.clear
        }
        #endif
    }
}

#if !TF_NO_HINGE_SDK
@available(iOS 27.1, *)
private extension TFHingePosture {
    init?(_ hinge: DeviceHinge?) {
        guard let hinge else { return nil }
        switch hinge.status {
        case .closed: self = .closed
        case .partiallyOpen: self = .halfOpen
        case .fullyOpen: self = .open
        default: return nil
        }
    }
}
#endif

#if DEBUG
/// Forces a layout on any device, for screenshots. Set in the scheme, or with `devicectl device process launch
/// --environment-variables '{"TF_LAYOUT":"tabletop","TF_HINGE_POSTURE":"halfOpen"}'`. Not in release builds.
enum TFDebugLayout {
    static let kind = value("TF_LAYOUT").flatMap(TFLayoutKind.init(rawValue:))
    static let posture = value("TF_HINGE_POSTURE").flatMap(TFHingePosture.init(rawValue:))

    private static func value(_ name: String) -> String? {
        ProcessInfo.processInfo.environment[name]
    }
}
#endif
