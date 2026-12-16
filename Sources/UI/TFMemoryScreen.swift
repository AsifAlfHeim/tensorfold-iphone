import SwiftUI
import UniformTypeIdentifiers

struct TFAssistantTabs: View {
    @Binding var selection: TFPlaceState.AssistantPane

    var body: some View {
        ViewThatFits(in: .horizontal) {
            HStack(spacing: TFSpace.x2) { buttons }
            VStack(spacing: TFSpace.x1) { buttons }
        }
        .padding(.horizontal, TFSpace.x3)
        .padding(.vertical, TFSpace.x1)
        .background(TFTheme.surface)
    }

    @ViewBuilder private var buttons: some View {
        tab("Assistant", icon: "sparkles", pane: .chat, id: "tf.assistant.chatTab")
        tab("Memory", icon: "tray.full", pane: .memory, id: "tf.assistant.memoryTab")
    }

    private func tab(_ title: LocalizedStringKey, icon: String, pane: TFPlaceState.AssistantPane, id: String) -> some View {
        Button {
            selection = pane
        } label: {
            Label(title, systemImage: icon)
                .font(.subheadline.weight(.semibold))
                .padding(.horizontal, TFSpace.x2)
                .frame(maxWidth: .infinity, minHeight: TFSpace.touch)
                .background(selection == pane ? TFTheme.surfaceRaised : Color.clear,
                            in: RoundedRectangle(cornerRadius: TFRadius.control))
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .foregroundStyle(selection == pane ? .white : TFTheme.textSoft)
        .accessibilityAddTraits(selection == pane ? .isSelected : [])
        .accessibilityIdentifier(id)
    }
}

struct TFMemoryScreen: View {
    @ObservedObject var memory: MemoryLibrary
    let place: TFPlaceState
    @State private var confirmDeleteAll = false
    @State private var exportFile: TFMemoryExport?
    @State private var showingExporter = false

    var body: some View {
        GeometryReader { room in
            VStack(spacing: 0) {
                header
                Divider()
                TFAnchoredScrollView(identifier: "tf.memory", position: memory.readingPosition,
                                     maxWidth: 700, horizontalPadding: TFSpace.x3) { rows, _ in
                    VStack(spacing: 0) {
                        if memory.items.isEmpty {
                            emptyState
                                .padding(TFSpace.x3)
                        } else {
                            ForEach(memory.items) { item in
                                rows.row(item.id, length: item.text.utf8.count) {
                                    memoryRow(item)
                                        .padding(.horizontal, TFSpace.x3)
                                        .padding(.top, TFSpace.x2)
                                }
                            }
                        }
                        Color.clear
                            .frame(height: TFSpace.x3)
                            .id(TFScrollMark.end)
                            .accessibilityHidden(true)
                    }
                }
            }
            .tfAccessibilityHidden(when: room.size.height < TFSpace.touch)
            .allowsHitTesting(room.size.height >= TFSpace.touch)
        }
        .background(TFTheme.surface.opacity(0.7))
        .clipped()
        .confirmationDialog("Delete all saved memory?", isPresented: $confirmDeleteAll, titleVisibility: .visible) {
            Button("Delete All Memory", role: .destructive) { memory.deleteAll() }
            Button("Cancel", role: .cancel) {}
        } message: {
            Text("This permanently removes every item saved in Memory on this device.")
        }
        .fileExporter(isPresented: $showingExporter, document: exportFile, contentType: .json,
                      defaultFilename: "TensorFold-Memory.json") { result in
            exportFile = nil
            if case .failure = result { memory.alert = "TensorFold couldn’t export Memory. Try again." }
        }
    }

    private var header: some View {
        HStack(spacing: TFSpace.x1) {
            Text("Memory")
                .font(.headline)
                .accessibilityAddTraits(.isHeader)
            if memory.hasLoaded {
                Text(memory.items.count, format: .number)
                    .font(TFType.caption.monospacedDigit())
                    .foregroundStyle(TFTheme.textMuted)
                    .accessibilityLabel(memory.items.count == 1 ? "1 saved item" : "\(memory.items.count) saved items")
            }
            Spacer(minLength: 0)
            Button {
                place.assistantPane = .memory
                memory.add()
            } label: {
                actionIcon("plus")
            }
            .disabled(!memory.hasLoaded)
            .accessibilityLabel("Add memory")
            .accessibilityIdentifier("tf.memory.add")
            Menu {
                Button("Export Memory as JSON", systemImage: "square.and.arrow.up") {
                    guard let data = memory.export() else { return }
                    exportFile = TFMemoryExport(data: data)
                    showingExporter = true
                }
                .disabled(!memory.hasLoaded)
                Button("Delete All Memory", systemImage: "trash", role: .destructive) {
                    confirmDeleteAll = true
                }
                .disabled(memory.hasLoaded && memory.items.isEmpty)
            } label: {
                actionIcon("ellipsis.circle")
            }
            .accessibilityLabel("Memory actions")
        }
        .padding(.leading, TFSpace.x3)
        .padding(.trailing, TFSpace.x1)
        .foregroundStyle(TFTheme.lavender)
    }

    private var emptyState: some View {
        Group {
            if memory.hasLoaded {
                TFStateCard(tone: .neutral, symbol: "tray", title: "No saved memory",
                            message: "Add a fact, preference, result, or note.")
            } else {
                TFStateCard(tone: .warning, title: "Memory unavailable", message: "Try opening your saved memory again.") {
                    Button("Try again") { memory.loadIfNeeded() }
                        .buttonStyle(TFButtonStyle())
                }
            }
        }
    }

    private func memoryRow(_ item: MemoryItem) -> some View {
        let isSelected = memory.selectedID == item.id
        return HStack(alignment: .top, spacing: TFSpace.x1) {
            Button {
                place.assistantPane = .memory
                memory.edit(item)
            } label: {
                VStack(alignment: .leading, spacing: TFSpace.x1) {
                    Label(item.kind.displayName, systemImage: item.pinned ? "pin.fill" : item.kind.icon)
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(TFTheme.lavender)
                    Text(item.text)
                        .font(.body)
                        .foregroundStyle(.white)
                        .lineLimit(4)
                        .multilineTextAlignment(.leading)
                }
                .padding(TFSpace.x3)
                .frame(maxWidth: .infinity, minHeight: TFSpace.touch, alignment: .leading)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel(item.text)
            .accessibilityValue(item.pinned ? "\(item.kind.displayName), pinned" : item.kind.displayName)
            .accessibilityHint("Edits this memory")
            .accessibilityAddTraits(isSelected ? .isSelected : [])
            Menu {
                Button(item.pinned ? "Unpin" : "Pin", systemImage: item.pinned ? "pin.slash" : "pin") {
                    memory.togglePin(item)
                }
                Button("Delete", systemImage: "trash", role: .destructive) { memory.delete(item) }
            } label: {
                actionIcon("ellipsis")
            }
            .accessibilityLabel("Actions for \(String(item.text.prefix(60)))")
            .padding(.top, TFSpace.x1)
        }
        .background(isSelected ? TFTheme.surfaceRaised : TFTheme.surface,
                    in: RoundedRectangle(cornerRadius: TFRadius.control))
        .overlay(RoundedRectangle(cornerRadius: TFRadius.control)
            .strokeBorder(isSelected ? TFTheme.lavender : TFTheme.border))
    }

    private func actionIcon(_ icon: String) -> some View {
        Image(systemName: icon)
            .font(.body.weight(.semibold))
            .frame(width: TFSpace.touch, height: TFSpace.touch)
            .contentShape(Rectangle())
    }
}

struct TFMemoryEditor: View {
    @ObservedObject var memory: MemoryLibrary
    @ObservedObject var editor: MemoryLibrary.Editor
    @ObservedObject var place: TFPlaceState

    var body: some View {
        NavigationStack {
            Form {
                Section("Memory text") {
                    TextEditor(text: $editor.draft.text)
                        .frame(minHeight: 132)
                        .accessibilityLabel("Memory text")
                        .accessibilityIdentifier("tf.memory.text")
                    if editor.draft.text.count > MemoryItem.maximumTextLength {
                        Text("Use at most \(MemoryItem.maximumTextLength) characters.")
                            .foregroundStyle(TFTheme.textSoft)
                    }
                }
                Picker("Kind", selection: $editor.draft.kind) {
                    ForEach(MemoryItem.Kind.allCases) { kind in
                        Label(kind.displayName, systemImage: kind.icon).tag(kind)
                    }
                }
                Toggle("Pinned", isOn: $editor.draft.pinned)
                if let alert = memory.alert {
                    Text(alert).foregroundStyle(.red)
                }
            }
            .navigationTitle(editor.isExisting ? "Edit Memory" : "Add Memory")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel") {
                        memory.alert = nil
                        memory.editor = nil
                    }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Save") { memory.save(editor.draft) }
                        .disabled(!editor.draft.canSave)
                }
            }
        }
        .overlay(alignment: .topLeading) {
            TFUITestReadout(id: "tf.editor.hinge", value: place.posture?.accessibilityCode ?? "none")
        }
        .interactiveDismissDisabled(editor.draft != editor.original)
    }
}

private struct TFMemoryExport: FileDocument {
    static var readableContentTypes: [UTType] { [.json] }
    let data: Data

    init(data: Data) { self.data = data }

    init(configuration: ReadConfiguration) throws {
        guard let data = configuration.file.regularFileContents else { throw CocoaError(.fileReadCorruptFile) }
        self.data = data
    }

    func fileWrapper(configuration: WriteConfiguration) throws -> FileWrapper {
        FileWrapper(regularFileWithContents: data)
    }
}

private extension MemoryItem.Kind {
    var displayName: String {
        switch self {
        case .fact: return "Fact"
        case .preference: return "Preference"
        case .result: return "Result"
        case .note: return "Note"
        }
    }

    var icon: String {
        switch self {
        case .fact: return "text.book.closed"
        case .preference: return "slider.horizontal.3"
        case .result: return "chart.bar.xaxis"
        case .note: return "note.text"
        }
    }
}
