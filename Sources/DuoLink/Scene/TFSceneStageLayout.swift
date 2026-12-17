import SwiftUI

enum TFSceneStageMode: String, CaseIterable {
    case live, avatar

    var title: String {
        switch self {
        case .live: return "Live Scene"
        case .avatar: return "Lantern Avatar"
        }
    }
}

/// Positions the artwork, controls and one caption viewport. Moving that viewport keeps its identity.
struct TFSceneStageLayout: Layout {
    var mode: TFSceneStageMode
    var kind: TFLayoutKind
    var columns: Bool
    var separateCaptions: Bool
    var artworkHeight: CGFloat
    var availableWidth: CGFloat

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        let width = min(proposal.width ?? availableWidth, availableWidth)
        guard subviews.count == 3 else { return CGSize(width: width, height: 0) }
        let frames = frames(width: width, subviews: subviews)
        return CGSize(width: width, height: max(frames.art.maxY, frames.controls.maxY, frames.captions.maxY))
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        guard subviews.count == 3 else { return }
        let frames = frames(width: bounds.width, subviews: subviews)
        for (index, frame) in [frames.art, frames.controls, frames.captions].enumerated() {
            subviews[index].place(at: CGPoint(x: bounds.minX + frame.minX, y: bounds.minY + frame.minY),
                                  anchor: .topLeading, proposal: ProposedViewSize(frame.size))
        }
    }

    private func frames(width: CGFloat, subviews: Subviews) -> (art: CGRect, controls: CGRect, captions: CGRect) {
        let gap: CGFloat = kind == .compact ? 12 : 24
        let useColumns = columns && width > gap * 2
        if mode == .avatar {
            let rail = useColumns ? min(480, (width - gap) / 2) : width
            let artWidth = useColumns ? max(1, width - rail - gap) : width
            let artwork = subviews[0].sizeThatFits(ProposedViewSize(width: artWidth, height: nil)).height
            let controls = subviews[1].sizeThatFits(ProposedViewSize(width: rail, height: nil)).height
            let captions = subviews[2].sizeThatFits(ProposedViewSize(width: rail, height: nil)).height
            let content = controls + 16 + captions
            let sideY = useColumns ? max(0, (artwork - content) / 2) : artwork + gap
            return (CGRect(x: 0, y: useColumns ? max(0, (content - artwork) / 2) : 0, width: artWidth, height: artwork),
                    CGRect(x: useColumns ? artWidth + gap : 0, y: sideY, width: rail, height: controls),
                    CGRect(x: useColumns ? artWidth + gap : 0, y: sideY + controls + 16, width: rail, height: captions))
        }

        let rail = useColumns ? min(340, width * 0.32) : width
        let artWidth = useColumns ? max(1, width - rail - gap) : width
        let inset: CGFloat = kind == .compact ? 8 : 16
        let captionWidth = max(1, min(480, artWidth - inset * 2))
        let captionHeight = subviews[2].sizeThatFits(ProposedViewSize(width: captionWidth, height: nil)).height
        let viewHeight = separateCaptions ? artworkHeight : max(artworkHeight, captionHeight + inset + 124)
        let captionTop = separateCaptions ? viewHeight + inset : viewHeight - captionHeight - inset
        let captionX = kind == .tabletop ? artWidth - inset - captionWidth : (artWidth - captionWidth) / 2
        let controlHeight = subviews[1].sizeThatFits(ProposedViewSize(width: rail, height: nil)).height
        return (CGRect(x: 0, y: 0, width: artWidth, height: viewHeight),
                CGRect(x: useColumns ? artWidth + gap : 0,
                       y: useColumns ? 0 : max(viewHeight, captionTop + captionHeight) + gap,
                       width: rail, height: controlHeight),
                CGRect(x: max(0, captionX), y: captionTop, width: captionWidth, height: captionHeight))
    }
}
