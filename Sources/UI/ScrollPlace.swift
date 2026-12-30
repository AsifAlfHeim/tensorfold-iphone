import SwiftUI
import UIKit

struct ScrollPlaceFrames: PreferenceKey {
    static let space = "alena.scroll.viewport"
    static let defaultValue: [String: CGRect] = [:]
    static func reduce(value: inout [String: CGRect], nextValue: () -> [String: CGRect]) {
        value.merge(nextValue(), uniquingKeysWith: { first, _ in first })
    }
}

extension View {
    func scrollPlace(_ id: String) -> some View {
        background {
            GeometryReader { geometry in
                Color.clear.preference(key: ScrollPlaceFrames.self,
                    value: [id: geometry.frame(in: .named(ScrollPlaceFrames.space))])
            }
        }.id(id)
    }
}

/// SwiftUI 5 exposes a target ID but no pixel offset setter. Keep the system scroll
/// view and its gestures, and correct only the residual movement after a resize.
struct ScrollContainerProbe: UIViewRepresentable {
    let tracker: ScrollPlaceTracker
    func makeUIView(context: Context) -> UIView {
        let view = UIView()
        view.isUserInteractionEnabled = false
        tracker.probe = view
        return view
    }
    func updateUIView(_ view: UIView, context: Context) { tracker.probe = view }
}

@MainActor
final class ScrollPlaceTracker {
    weak var probe: UIView?
    private var size = CGSize.zero
    private var posture: DuoPosture?
    private var bookmark: ScrollBookmark?
    private var latest: [String: CGRect] = [:]
    private var restore: Task<Void, Never>?

    private var scroll: UIScrollView? {
        var parent = probe?.superview
        while let view = parent {
            if let scroll = view as? UIScrollView { return scroll }
            parent = view.superview
        }
        return nil
    }

    func observe(frames: [String: CGRect], size: CGSize, posture: DuoPosture) {
        guard !frames.isEmpty, size.width > 0, size.height > 0 else { return }
        latest = frames
        let resized = self.size != size || self.posture != posture
        self.size = size
        self.posture = posture
        if resized, let bookmark {
            // Multiple geometry passes (rail, dock, safe areas) form one transition.
            // Freeze the original place until the new frames have settled.
            restore?.cancel()
            restore = Task { [weak self] in
                for delay in [30, 100, 180] {
                    do { try await Task.sleep(for: .milliseconds(delay)) } catch { return }
                    guard let self, let scroll = self.scroll, scroll.window != nil,
                          !scroll.isTracking, !scroll.isDragging, !scroll.isDecelerating else { break }
                    guard let delta = bookmark.correction(in: self.latest), abs(delta) >= 0.5 else { continue }
                    let minY = -scroll.adjustedContentInset.top
                    let maxY = scroll.contentSize.height - scroll.bounds.height + scroll.adjustedContentInset.bottom
                    let y = max(minY, min(maxY, scroll.contentOffset.y + delta))
                    scroll.setContentOffset(CGPoint(x: scroll.contentOffset.x, y: y), animated: false)
                }
                guard let self else { return }
                self.restore = nil
                self.bookmark = ScrollBookmark(frames: self.latest, height: self.size.height)
            }
        } else if restore == nil {
            bookmark = ScrollBookmark(frames: frames, height: size.height)
        }
    }
}
