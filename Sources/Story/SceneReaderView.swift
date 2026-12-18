import SwiftUI

/// Chapter text with the illustration for the scene being read. The window alone decides where each goes; the two
/// panes are the same views in every arrangement, so folding the phone keeps the place and the queue.
struct SceneReaderView: View {
    @ObservedObject var studio: SceneStudio
    @ObservedObject var place: TFPlaceState
    @ObservedObject private var narrator: SceneNarrator
    @Environment(\.dismiss) private var dismiss
    @Environment(\.scenePhase) private var scenePhase
    @State private var sheet: Sheet?
    @State private var redrawSaveFailed = false

    private enum Sheet: String, Identifiable {
        case importText, characters
        var id: String { rawValue }
    }

    init(studio: SceneStudio, place: TFPlaceState) {
        self.studio = studio
        self.place = place
        _narrator = ObservedObject(wrappedValue: studio.narrator)
    }

    var body: some View {
        GeometryReader { geo in
            let insets = geo.safeAreaInsets
            let layout = SceneReaderLayout.resolve(
                width: geo.size.width + insets.leading + insets.trailing,
                height: geo.size.height + insets.top + insets.bottom,
                top: insets.top, leading: insets.leading, bottom: insets.bottom, trailing: insets.trailing,
                isHalfOpen: place.posture == .halfOpen)
            ZStack(alignment: .topLeading) {
                pane(ScenePicturePane(studio: studio, importText: { sheet = .importText }), layout.scene, insets)
                pane(textPane(height: layout.text.height), layout.text, insets)
                readouts(layout)
            }
        }
        .background(TFTheme.bg.ignoresSafeArea())
        .background(TFHingeObserver { [place] reading in place.hingeMoved(to: reading) })
        .preferredColorScheme(.dark)
        .onAppear { studio.readerOpened() }
        .onDisappear { studio.readerClosed() }
        .onChange(of: scenePhase) { _, phase in
            if phase == .background { studio.enteredBackground() }
            if phase == .active { studio.kick() }
        }
        .sheet(item: $sheet) { sheet in
            switch sheet {
            case .importText: SceneImportSheet(studio: studio)
            case .characters: SceneCharactersSheet(studio: studio)
            }
        }
        .alert("Couldn’t save the redraw", isPresented: $redrawSaveFailed) {
            Button("OK", role: .cancel) {}
        }
    }

    private func pane<Content: View>(_ content: Content, _ rect: SceneRect, _ insets: EdgeInsets) -> some View {
        content
            .frame(width: rect.width, height: rect.height)
            .clipped()
            .offset(x: rect.x - insets.leading, y: rect.y - insets.top)
    }

    private func readouts(_ layout: SceneReaderLayout) -> some View {
        VStack(spacing: 0) {
            TFUITestReadout(id: "tf.scene.layout", value: layout.arrangement.rawValue)
            TFUITestReadout(id: "tf.scene.hinge", value: place.posture?.accessibilityCode ?? "none")
            TFUITestReadout(id: "tf.scene.place",
                            value: "p\(studio.paragraph) s\(studio.sceneIndex) n\(studio.beats.count)")
        }
        .allowsHitTesting(false)
    }

    // MARK: Words and controls

    private func textPane(height: CGFloat) -> some View {
        VStack(spacing: 0) {
            header
            if let chapter = studio.chapter {
                words(chapter, height: height)
                controls
            } else {
                Spacer()
            }
        }
    }

    private var header: some View {
        HStack(spacing: TFSpace.x2) {
            iconButton("xmark", "Close reader", "tf.scene.close") { dismiss() }
            Text(studio.chapter?.title ?? "Illustrated reader")
                .font(TFType.title)
                .foregroundStyle(.white)
                .lineLimit(1)
                .frame(maxWidth: .infinity)
                .accessibilityAddTraits(.isHeader)
            Menu {
                Button { sheet = .importText } label: { Label("Import chapter", systemImage: "square.and.arrow.down") }
                if studio.chapter != nil {
                    Picker("Style", selection: Binding(get: { studio.settings.style }, set: { studio.setStyle($0) })) {
                        ForEach(SceneStyle.allCases, id: \.self) { Text($0.displayName).tag($0) }
                    }
                    Button { sheet = .characters } label: { Label("Characters", systemImage: "person.2") }
                    Button { studio.retry() } label: { Label("Try failed scenes again", systemImage: "arrow.clockwise") }
                }
                let others = studio.library.chapterIDs.filter { $0 != studio.chapter?.id }
                if !others.isEmpty {
                    Menu("Recent chapters") {
                        ForEach(others.prefix(8), id: \.self) { id in
                            Button(studio.library.titles[id] ?? "Chapter") { studio.open(id) }
                        }
                    }
                }
            } label: {
                Image(systemName: "ellipsis.circle")
                    .font(TFType.body.weight(.medium))
                    .foregroundStyle(TFTheme.lavender)
                    .frame(width: TFSpace.touch, height: TFSpace.touch)
            }
            .accessibilityLabel("Reader options: import, style, characters")
            .accessibilityIdentifier("tf.scene.menu")
        }
        .padding(.horizontal, TFSpace.x2)
    }

    private func words(_ chapter: Chapter, height: CGFloat) -> some View {
        TFAnchoredScrollView(identifier: "tf.scene.text", position: studio.reading, maxWidth: 640,
                             horizontalPadding: TFSpace.x4) { rows, proxy in
            VStack(alignment: .leading, spacing: TFSpace.x3) {
                ForEach(Array(zip(studio.paragraphIDs, chapter.paragraphs.indices)), id: \.0) { id, index in
                    rows.row(id, length: chapter.paragraphs[index].utf16.count) {
                        paragraph(chapter.paragraphs[index], index)
                    }
                }
                // Room for the last paragraph to reach the top, so any scene can be jumped to.
                Color.clear.frame(height: max(0, height * 0.5))
                Color.clear.frame(height: 1).id(TFScrollMark.end)
            }
            .padding(.horizontal, TFSpace.x4)
            .padding(.vertical, TFSpace.x2)
            .onAppear { scroll(proxy, to: studio.scrollRequest) }
            .onChange(of: studio.scrollRequest) { _, request in scroll(proxy, to: request) }
        }
        .onAppear { studio.reading.onPlace = { studio.scrolled(to: $0) } }
    }

    private func scroll(_ proxy: ScrollViewProxy, to request: SceneStudio.ScrollRequest?) {
        guard let request, studio.paragraphIDs.indices.contains(request.paragraph) else { return }
        // On reopening, the anchored scroll view restores the exact spot; a paragraph top would lose it.
        if case .message(let anchor) = studio.reading.keeper.place,
           anchor.messageID == studio.paragraphIDs[request.paragraph] { return }
        proxy.scrollTo(TFScrollMark.row(studio.paragraphIDs[request.paragraph]), anchor: .top)
    }

    private func paragraph(_ text: String, _ index: Int) -> some View {
        let inScene = studio.beats.indices.contains(studio.sceneIndex)
            && studio.beats[studio.sceneIndex].paragraphs.contains(index)
        return Text(text)
            .font(TFType.message)
            .foregroundStyle(inScene ? .white : TFTheme.textSoft)
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.leading, TFSpace.x3)
            .overlay(alignment: .leading) {
                Rectangle().fill(inScene ? TFTheme.hotpink : .clear).frame(width: TFSpace.x1)
            }
            .contentShape(Rectangle())
            .onTapGesture { studio.select(paragraph: index, scroll: false) }
            .accessibilityIdentifier("tf.scene.paragraph.\(index)")
            .accessibilityAddTraits(index == studio.paragraph ? .isSelected : [])
    }

    /// Under the words in every arrangement, so on a table it is on the flat half with the other controls.
    private var controls: some View {
        HStack(spacing: TFSpace.x2) {
            iconButton("chevron.left", "Previous scene", "tf.scene.previous") {
                studio.jump(toScene: studio.sceneIndex - 1)
            }
            .disabled(studio.sceneIndex == 0)
            iconButton(narrator.isSpeaking ? "pause.fill" : "play.fill",
                       narrator.isSpeaking ? "Stop listening" : "Listen from here", "tf.scene.listen") {
                studio.toggleListening()
            }
            Text("Scene \(studio.sceneIndex + 1) of \(studio.beats.count)")
                .font(TFType.meta)
                .foregroundStyle(TFTheme.textMuted)
                .lineLimit(1)
                .minimumScaleFactor(0.7)
                .frame(maxWidth: .infinity)
                .accessibilityIdentifier("tf.scene.count")
            iconButton("arrow.triangle.2.circlepath", "Redraw this scene", "tf.scene.reroll") {
                do {
                    try studio.reroll()
                } catch {
                    redrawSaveFailed = true
                }
            }
            .disabled(!studio.canReroll)
            iconButton("chevron.right", "Next scene", "tf.scene.next") {
                studio.jump(toScene: studio.sceneIndex + 1)
            }
            .disabled(studio.sceneIndex + 1 >= studio.beats.count)
        }
        .padding(.horizontal, TFSpace.x3)
        .padding(.vertical, TFSpace.x1)
    }

    private func iconButton(_ symbol: String, _ label: String, _ identifier: String,
                            action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: symbol)
                .font(TFType.body.weight(.semibold))
                .frame(width: TFSpace.touch, height: TFSpace.touch)
                .contentShape(Rectangle())
        }
        .tint(TFTheme.lavender)
        .accessibilityLabel(label)
        .accessibilityIdentifier(identifier)
    }
}
