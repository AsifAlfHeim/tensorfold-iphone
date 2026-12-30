#if canImport(SwiftUI)
import SwiftUI
#if canImport(UIKit)
import UIKit
#endif

/// Native Screenshot Review workspace: SwiftUI Canvas markup drawing (pen, highlight, box, undo, clear),
/// fix notes TextEditor, Compare/Diff mode (single, side-by-side, interactive split slider),
/// Bonjour/Handoff transfer status & Share `.pfreview` button, and review session list.
/// Tabletop posture puts the canvas in the top half and markup toolbar/notes in the bottom half.
struct FleetReviewView: View {
    @ObservedObject var fm: FleetManagerViewModel
    @EnvironmentObject private var layout: LayoutCoordinator

    @State private var activeTool: String = "pen" // "pen" | "highlight" | "box"
    @State private var activeColorHex: String = "#FF453A"
    @State private var activeLineWidth: Double = 3.0
    @State private var currentPoints: [ReviewStrokePoint] = []
    @State private var strokes: [ReviewStroke] = []
    @State private var notes: String = ""
    @State private var sessionStatus: String = "open"
    @State private var diffMode: ReviewDiffMode = .single
    @State private var splitRatio: Double = 0.5
    @State private var isSaving: Bool = false
    @StateObject private var handoff = ReviewHandoffManager()
    @State private var statusBanner: String? = nil

    private let colorPalette: [(name: String, hex: String, color: Color)] = [
        ("Red", "#FF453A", Alena.red),
        ("Cyan", "#64D2FF", Alena.cyan),
        ("Amber", "#FFB020", Alena.amber),
        ("Green", "#30D158", Alena.green),
        ("Violet", "#BF8BFF", Alena.violet)
    ]

    private var activeSession: FleetReviewSession? {
        if fm.selectedReviewID != nil {
            return fm.selectedReview
        }
        return fm.snapshot.reviews.first
    }

    var body: some View {
        Group {
            switch layout.posture {
            case .tabletop:
                tabletopLayout
            case .landscape:
                landscapeLayout
            case .portrait:
                portraitLayout
            case .compact:
                compactLayout
            }
        }
        .monospacedDigit()
        .onChange(of: activeSession?.id, initial: true) { _, _ in syncFromActiveSession() }
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("alena.fm.review")
    }

    private func syncFromActiveSession() {
        guard let session = activeSession else { return }
        if fm.selectedReviewID == nil { fm.selectedReviewID = session.id }
        strokes = session.strokes
        notes = session.notes
        sessionStatus = session.status
        diffMode = session.diffMode
    }

    // MARK: - Posture Layouts

    private var compactLayout: some View {
        VStack(spacing: 12) {
            sessionStripCard
            diffModeBar
            reviewCanvasCard(height: 260)
            markupToolbarCard
            notesEditorCard(minHeight: 90)
            handoffAndShareCard
        }
    }

    private var portraitLayout: some View {
        VStack(spacing: 12) {
            sessionStripCard
            diffModeBar
            reviewCanvasCard(height: 310)
            AdaptivePairGrid(items: [0, 1], columns: 2) { idx in
                if idx == 0 {
                    markupToolbarCard
                } else {
                    handoffAndShareCard
                }
            }
            notesEditorCard(minHeight: 100)
        }
    }

    private var landscapeLayout: some View {
        HStack(alignment: .top, spacing: 12) {
            sessionListSidebar
                .frame(width: 240)

            VStack(spacing: 12) {
                diffModeBar
                reviewCanvasCard(height: 360)
            }
            .frame(maxWidth: .infinity)

            VStack(spacing: 12) {
                markupToolbarCard
                notesEditorCard(minHeight: 120)
                handoffAndShareCard
            }
            .frame(width: 300)
        }
    }

    private var tabletopLayout: some View {
        VStack(spacing: 10) {
            // Top half: Interactive Markup Canvas + Diff Mode
            VStack(spacing: 8) {
                diffModeBar
                reviewCanvasCard(height: 180)
            }
            .accessibilityIdentifier("alena.fm.review.tabletop.top")

            Rectangle().fill(Alena.hairline).frame(height: 1)

            // Bottom half: Markup toolbar + Fix notes + Share/Save
            HStack(alignment: .top, spacing: 10) {
                VStack(spacing: 8) {
                    markupToolbarCard
                    handoffAndShareCard
                }
                .frame(maxWidth: .infinity)

                notesEditorCard(minHeight: 110)
                    .frame(maxWidth: .infinity)
            }
            .accessibilityIdentifier("alena.fm.review.tabletop.bottom")
        }
    }

    // MARK: - Sessions List & Strip

    private var sessionStripCard: some View {
        VStack(alignment: .leading, spacing: 8) {
            SectionTitle(text: "Review Sessions", trailing: "\(fm.snapshot.reviews.count) sessions")
            if fm.snapshot.reviews.isEmpty {
                EmptyState(icon: "photo.on.rectangle.angled", title: "No review sessions", detail: "Capture or receive a screenshot via Bonjour to begin.")
            } else {
                InsetHScroll(spacing: 8) {
                    ForEach(fm.snapshot.reviews) { session in
                        let sel = activeSession?.id == session.id
                        Button {
                            fm.selectedReviewID = session.id
                        } label: {
                            HStack(spacing: 6) {
                                Circle().fill(reviewStatusColor(session.status)).frame(width: 7, height: 7)
                                Text(session.title).font(.caption.weight(.semibold)).lineLimit(1)
                                Text("(\(session.strokes.count))").font(.caption2.monospacedDigit()).foregroundStyle(sel ? Color.black.opacity(0.7) : Alena.textDim)
                            }
                            .foregroundStyle(sel ? Color.black : Alena.text)
                            .padding(.horizontal, 12)
                            .frame(minHeight: 36)
                            .background(Capsule().fill(sel ? Alena.cyan : Alena.cardRaised))
                        }
                        .buttonStyle(.plain)
                        .accessibilityIdentifier("alena.fm.review.session.\(session.id)")
                    }
                }
            }
        }
        .alenaCard()
    }

    private var sessionListSidebar: some View {
        VStack(alignment: .leading, spacing: 8) {
            SectionTitle(text: "Sessions", trailing: "\(fm.snapshot.reviews.count)")
            if fm.snapshot.reviews.isEmpty {
                EmptyState(icon: "photo", title: "Empty")
            } else {
                ForEach(fm.snapshot.reviews) { session in
                    let sel = activeSession?.id == session.id
                    Button {
                        fm.selectedReviewID = session.id
                    } label: {
                        VStack(alignment: .leading, spacing: 4) {
                            HStack {
                                Text(session.title)
                                    .font(.subheadline.weight(.semibold))
                                    .foregroundStyle(Alena.text)
                                    .lineLimit(1)
                                Spacer(minLength: 4)
                                Badge(text: session.status.replacingOccurrences(of: "_", with: " "), color: reviewStatusColor(session.status))
                            }
                            Text("\(session.strokes.count) strokes · \(session.updatedAt.shortClock)")
                                .font(.caption2.monospacedDigit())
                                .foregroundStyle(Alena.textDim)
                        }
                        .padding(10)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .background(RoundedRectangle(cornerRadius: 10, style: .continuous).fill(sel ? Alena.cyan.opacity(0.18) : Alena.cardRaised))
                        .overlay(RoundedRectangle(cornerRadius: 10, style: .continuous).strokeBorder(sel ? Alena.cyan : Color.clear, lineWidth: 1))
                    }
                    .buttonStyle(.plain)
                    .accessibilityIdentifier("alena.fm.review.session.\(session.id)")
                }
            }
        }
        .alenaCard()
    }

    // MARK: - Compare / Diff Mode Selector

    private var diffModeBar: some View {
        HStack(spacing: 4) {
            ForEach(ReviewDiffMode.allCases, id: \.rawValue) { m in
                let sel = diffMode == m
                Button {
                    diffMode = m
                } label: {
                    Text(diffModeTitle(m))
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(sel ? Color.black : Alena.text)
                        .frame(maxWidth: .infinity, minHeight: 34)
                        .background(RoundedRectangle(cornerRadius: 8, style: .continuous).fill(sel ? Alena.cyan : Color.clear))
                }
                .buttonStyle(.plain)
                .accessibilityIdentifier("alena.fm.review.diffMode.\(m.rawValue)")
            }
        }
        .padding(3)
        .background(RoundedRectangle(cornerRadius: 10, style: .continuous).fill(Alena.cardRaised))
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("alena.fm.review.diffBar").scrollPlace("review-diffBar")
    }

    // MARK: - Interactive SwiftUI Canvas Markup Surface

    private func reviewCanvasCard(height: CGFloat) -> some View {
        let labelA = activeSession?.imageALabel ?? "Before Capture"
        let labelB = activeSession?.imageBLabel ?? "After Capture"

        return VStack(alignment: .leading, spacing: 8) {
            HStack {
                SectionTitle(text: activeSession?.title ?? "Screenshot Review", trailing: "\(strokes.count) annotations")
            }

            GeometryReader { geo in
                let size = geo.size
                ZStack {
                    // Comparison background layers
                    switch diffMode {
                    case .single:
                        screenshotPlaceholder(label: labelA, accent: Alena.cyan, badge: "A")
                    case .sideBySide:
                        HStack(spacing: 2) {
                            screenshotPlaceholder(label: labelA, accent: Alena.cyan, badge: "A")
                            screenshotPlaceholder(label: labelB, accent: Alena.violet, badge: "B")
                        }
                    case .slider:
                        ZStack {
                            screenshotPlaceholder(label: labelB, accent: Alena.violet, badge: "B")
                            screenshotPlaceholder(label: labelA, accent: Alena.cyan, badge: "A")
                                .mask(
                                    HStack(spacing: 0) {
                                        Rectangle().frame(width: max(0, size.width * CGFloat(splitRatio)))
                                        Spacer(minLength: 0)
                                    }
                                )
                            // Vertical split divider handle
                            Rectangle()
                                .fill(Alena.cyan)
                                .frame(width: 2)
                                .position(x: size.width * CGFloat(splitRatio), y: size.height / 2)
                        }
                    }

                    // Native SwiftUI Canvas for vector strokes (pen, highlight, box)
                    Canvas { context, canvasSize in
                        for stroke in strokes {
                            drawStroke(stroke, in: &context, size: canvasSize)
                        }
                        if !currentPoints.isEmpty {
                            let liveStroke = ReviewStroke(
                                id: "live",
                                tool: activeTool,
                                colorHex: activeColorHex,
                                lineWidth: activeTool == "highlight" ? max(12, activeLineWidth * 4) : activeLineWidth,
                                points: currentPoints
                            )
                            drawStroke(liveStroke, in: &context, size: canvasSize)
                        }
                    }
                    .contentShape(Rectangle())
                    .gesture(
                        DragGesture(minimumDistance: 0)
                            .onChanged { value in
                                let nx = min(1.0, max(0.0, Double(value.location.x / max(1, size.width))))
                                let ny = min(1.0, max(0.0, Double(value.location.y / max(1, size.height))))
                                currentPoints.append(ReviewStrokePoint(x: nx, y: ny))
                            }
                            .onEnded { _ in
                                if !currentPoints.isEmpty {
                                    let newStroke = ReviewStroke(
                                        id: UUID().uuidString,
                                        tool: activeTool,
                                        colorHex: activeColorHex,
                                        lineWidth: activeTool == "highlight" ? max(12, activeLineWidth * 4) : activeLineWidth,
                                        points: currentPoints
                                    )
                                    strokes.append(newStroke)
                                    currentPoints = []
                                }
                            }
                    )
                }
                .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
                .overlay(RoundedRectangle(cornerRadius: 12, style: .continuous).strokeBorder(Alena.hairline, lineWidth: 1))
            }
            .frame(height: height)

            if diffMode == .slider {
                HStack(spacing: 8) {
                    Text(labelA).font(.caption2).foregroundStyle(Alena.cyan).lineLimit(1)
                    Slider(value: $splitRatio, in: 0.05...0.95)
                        .tint(Alena.cyan)
                        .accessibilityIdentifier("alena.fm.review.splitSlider")
                    Text(labelB).font(.caption2).foregroundStyle(Alena.violet).lineLimit(1)
                }
            }
        }
        .alenaCard()
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("alena.fm.review.canvas").scrollPlace("review-canvas")
    }

    private func screenshotPlaceholder(label: String, accent: Color, badge: String) -> some View {
        ZStack(alignment: .topLeading) {
            LinearGradient(
                colors: [Alena.cardRaised, Alena.bg],
                startPoint: .topLeading,
                endPoint: .bottomTrailing
            )
            VStack(spacing: 6) {
                Image(systemName: "macwindow.on.rectangle")
                    .font(.title2)
                    .foregroundStyle(accent.opacity(0.6))
                Text(label)
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(Alena.textMuted)
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)

            Badge(text: "\(badge) · \(label)", color: accent)
                .padding(8)
        }
    }

    private func drawStroke(_ stroke: ReviewStroke, in context: inout GraphicsContext, size: CGSize) {
        guard let first = stroke.points.first else { return }
        let baseColor = colorFromHex(stroke.colorHex)
        let color = stroke.tool == "highlight" ? baseColor.opacity(0.35) : baseColor

        if stroke.tool == "box", let last = stroke.points.last {
            let x1 = CGFloat(first.x) * size.width
            let y1 = CGFloat(first.y) * size.height
            let x2 = CGFloat(last.x) * size.width
            let y2 = CGFloat(last.y) * size.height
            let rect = CGRect(x: min(x1, x2), y: min(y1, y2), width: abs(x2 - x1), height: abs(y2 - y1))
            context.stroke(Path(roundedRect: rect, cornerRadius: 4), with: .color(color), lineWidth: CGFloat(stroke.lineWidth))
        } else {
            var path = Path()
            path.move(to: CGPoint(x: CGFloat(first.x) * size.width, y: CGFloat(first.y) * size.height))
            for pt in stroke.points.dropFirst() {
                path.addLine(to: CGPoint(x: CGFloat(pt.x) * size.width, y: CGFloat(pt.y) * size.height))
            }
            context.stroke(
                path,
                with: .color(color),
                style: StrokeStyle(lineWidth: CGFloat(stroke.lineWidth), lineCap: .round, lineJoin: .round)
            )
        }
    }

    // MARK: - Markup Toolbar

    private var markupToolbarCard: some View {
        VStack(alignment: .leading, spacing: 10) {
            SectionTitle(text: "Markup Tools")
            HStack(spacing: 6) {
                toolButton("Pen", tool: "pen", icon: "pencil.tip")
                toolButton("Highlight", tool: "highlight", icon: "highlighter")
                toolButton("Box", tool: "box", icon: "rectangle.dashed")
            }

            HStack(spacing: 8) {
                ForEach(colorPalette, id: \.hex) { entry in
                    let sel = activeColorHex == entry.hex
                    Button {
                        activeColorHex = entry.hex
                    } label: {
                        Circle()
                            .fill(entry.color)
                            .frame(width: 24, height: 24)
                            .overlay(Circle().strokeBorder(Color.white, lineWidth: sel ? 2.5 : 0))
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel(entry.name)
                    .accessibilityIdentifier("alena.fm.review.color.\(entry.name.lowercased())")
                }

                Spacer(minLength: 4)

                Button {
                    if !strokes.isEmpty { _ = strokes.removeLast() }
                } label: {
                    Label("Undo", systemImage: "arrow.uturn.backward")
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(strokes.isEmpty ? Alena.textDim : Alena.text)
                        .padding(.horizontal, 10)
                        .frame(minHeight: 34)
                        .background(RoundedRectangle(cornerRadius: 8, style: .continuous).fill(Alena.cardRaised))
                }
                .buttonStyle(.plain)
                .disabled(strokes.isEmpty)
                .accessibilityIdentifier("alena.fm.review.undo")

                Button {
                    strokes.removeAll()
                } label: {
                    Label("Clear", systemImage: "trash")
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(strokes.isEmpty ? Alena.textDim : Alena.red)
                        .padding(.horizontal, 10)
                        .frame(minHeight: 34)
                        .background(RoundedRectangle(cornerRadius: 8, style: .continuous).fill(Alena.red.opacity(0.14)))
                }
                .buttonStyle(.plain)
                .disabled(strokes.isEmpty)
                .accessibilityIdentifier("alena.fm.review.clear")
            }
        }
        .alenaCard()
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("alena.fm.review.toolbar").scrollPlace("review-toolbar")
    }

    private func toolButton(_ title: String, tool: String, icon: String) -> some View {
        let sel = activeTool == tool
        return Button {
            activeTool = tool
        } label: {
            HStack(spacing: 4) {
                Image(systemName: icon)
                Text(title).font(.caption.weight(.bold))
            }
            .foregroundStyle(sel ? Color.black : Alena.text)
            .frame(maxWidth: .infinity, minHeight: 36)
            .background(RoundedRectangle(cornerRadius: 8, style: .continuous).fill(sel ? Alena.cyan : Alena.cardRaised))
        }
        .buttonStyle(.plain)
        .accessibilityIdentifier("alena.fm.review.tool.\(tool)")
    }

    // MARK: - Fix Notes Editor & Save

    private func notesEditorCard(minHeight: CGFloat) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                SectionTitle(text: "Fix Notes")
                Spacer()
                Menu {
                    Button("Open") { sessionStatus = "open" }
                    Button("Needs Fix") { sessionStatus = "needs_fix" }
                    Button("Approved") { sessionStatus = "approved" }
                } label: {
                    Badge(text: sessionStatus.replacingOccurrences(of: "_", with: " "), color: reviewStatusColor(sessionStatus), filled: true)
                }
                .accessibilityIdentifier("alena.fm.review.statusPicker")
            }

            TextEditor(text: $notes)
                .scrollContentBackground(.hidden)
                .font(.footnote)
                .foregroundStyle(Alena.text)
                .frame(minHeight: minHeight)
                .padding(8)
                .background(RoundedRectangle(cornerRadius: 10, style: .continuous).fill(Alena.cardRaised))
                .overlay(RoundedRectangle(cornerRadius: 10, style: .continuous).strokeBorder(Alena.hairline, lineWidth: 1))
                .accessibilityIdentifier("alena.fm.review.notes").scrollPlace("review-notes")

            HStack(spacing: 8) {
                if let msg = statusBanner {
                    Text(msg).font(.caption2).foregroundStyle(Alena.green).lineLimit(1)
                }
                Spacer(minLength: 4)
                Button {
                    saveCurrentSession()
                } label: {
                    HStack(spacing: 5) {
                        if isSaving { ProgressView().tint(.black) }
                        Text(isSaving ? "Saving…" : "Save Review")
                            .font(.caption.weight(.bold))
                    }
                    .foregroundStyle(Color.black)
                    .padding(.horizontal, 14)
                    .frame(minHeight: 36)
                    .background(RoundedRectangle(cornerRadius: 8, style: .continuous).fill(Alena.green))
                }
                .buttonStyle(.plain)
                .disabled(isSaving || activeSession == nil)
                .accessibilityIdentifier("alena.fm.review.save")
            }
        }
        .alenaCard()
    }

    private func saveCurrentSession() {
        guard var updated = activeSession else { return }
        updated.strokes = strokes
        updated.notes = notes
        updated.status = sessionStatus
        updated.diffMode = diffMode
        updated.updatedAt = Date()
        isSaving = true
        Task {
            let saved = await fm.saveReview(updated)
            isSaving = false
            statusBanner = saved ? "Saved \(Date().shortClock)" : "Unsaved · \(fm.statusMessage ?? "Try again")"
        }
    }

    // MARK: - Bonjour / Handoff & Share .pfreview

    private var handoffAndShareCard: some View {
        let session = activeSession
        let deepLink = session.map { "alena://fleet/review?id=\($0.id)" } ?? "alena://fleet/review"
        let pfreviewPayload = encodePFReviewPayload(session)

        return VStack(alignment: .leading, spacing: 8) {
            SectionTitle(text: "Bonjour & Handoff", trailing: handoff.state.label.uppercased())
            HStack(spacing: 8) {
                Image(systemName: "bonjour").foregroundStyle(Alena.cyan)
                VStack(alignment: .leading, spacing: 2) {
                    Text(handoff.state.label)
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(Alena.text)
                    Text(deepLink)
                        .font(.caption2.monospaced())
                        .foregroundStyle(Alena.textDim)
                        .lineLimit(1)
                }
                Spacer(minLength: 4)
                Button(handoff.state == .advertising ? "Stop" : "Advertise") {
                    if handoff.state == .advertising {
                        handoff.stop()
                    } else if let session {
                        try? handoff.share(session)
                    }
                }
                .font(.caption2.weight(.bold))
                .foregroundStyle(Color.black)
                .padding(.horizontal, 10)
                .padding(.vertical, 6)
                .background(Capsule().fill(handoff.state == .advertising ? Alena.amber : Alena.cyan))
                .buttonStyle(.plain)
                .accessibilityIdentifier("alena.fm.review.handoff")
            }

            HStack(spacing: 8) {
                ShareLink(
                    item: pfreviewPayload,
                    subject: Text("\(session?.title ?? "Review").pfreview"),
                    message: Text("Alena Fleet Screenshot Review (.pfreview)")
                ) {
                    Label("Share .pfreview", systemImage: "square.and.arrow.up")
                        .font(.caption.weight(.bold))
                        .foregroundStyle(Color.black)
                        .frame(maxWidth: .infinity, minHeight: 38)
                        .background(RoundedRectangle(cornerRadius: 8, style: .continuous).fill(Alena.cyan))
                }
                .buttonStyle(.plain)
                .accessibilityIdentifier("alena.fm.review.share")

                Button {
                    #if canImport(UIKit)
                    UIPasteboard.general.string = pfreviewPayload
                    #endif
                    statusBanner = "Copied .pfreview JSON"
                } label: {
                    Image(systemName: "doc.on.doc")
                        .foregroundStyle(Alena.text)
                        .frame(width: 40, height: 38)
                        .background(RoundedRectangle(cornerRadius: 8, style: .continuous).fill(Alena.cardRaised))
                }
                .buttonStyle(.plain)
                .accessibilityLabel("Copy .pfreview JSON")
                .accessibilityIdentifier("alena.fm.review.copyJSON")
            }
        }
        .alenaCard()
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("alena.fm.review.handoff")
    }

    private func encodePFReviewPayload(_ session: FleetReviewSession?) -> String {
        guard var current = session else { return "{}" }
        current.strokes = strokes
        current.notes = notes
        current.status = sessionStatus
        current.diffMode = diffMode
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        encoder.dateEncodingStrategy = .iso8601
        if let data = try? encoder.encode(current), let str = String(data: data, encoding: .utf8) {
            return str
        }
        return "{}"
    }

    // MARK: - Helpers

    private func diffModeTitle(_ mode: ReviewDiffMode) -> String {
        switch mode {
        case .single: return "Single"
        case .sideBySide: return "Side-by-Side"
        case .slider: return "Split Slider"
        }
    }

    private func reviewStatusColor(_ status: String) -> Color {
        switch status {
        case "approved": return Alena.green
        case "needs_fix": return Alena.red
        default: return Alena.amber
        }
    }

    private func colorFromHex(_ hex: String) -> Color {
        switch hex.uppercased() {
        case "#64D2FF": return Alena.cyan
        case "#FFB020": return Alena.amber
        case "#30D158": return Alena.green
        case "#BF8BFF": return Alena.violet
        default: return Alena.red
        }
    }
}
#endif
