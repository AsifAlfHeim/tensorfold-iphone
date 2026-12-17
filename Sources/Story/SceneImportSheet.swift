import SwiftUI
import UniformTypeIdentifiers

/// Paste a chapter, or pick a .txt or .epub file. A book with several chapters asks which one.
struct SceneImportSheet: View {
    @ObservedObject var studio: SceneStudio
    @Environment(\.dismiss) private var dismiss
    @State private var title = ""
    @State private var text = ""
    @State private var choosingFile = false
    @State private var reading = false
    @State private var found: [Chapter] = []
    @State private var error: String?

    private static let types = [UTType.plainText, UTType(filenameExtension: "epub") ?? .data]

    var body: some View {
        NavigationStack {
            Form {
                if let error {
                    Text(error).foregroundStyle(TFTone.critical.color).accessibilityIdentifier("tf.scene.import.error")
                }
                if reading {
                    ProgressView("Reading the file…")
                } else if !found.isEmpty {
                    Section("Choose a chapter") {
                        ForEach(found) { chapter in
                            Button { use(chapter) } label: {
                                VStack(alignment: .leading, spacing: TFSpace.x1) {
                                    Text(chapter.title)
                                    Text("\(chapter.wordCount) words").font(TFType.caption).foregroundStyle(.secondary)
                                }
                            }
                        }
                    }
                } else {
                    Section {
                        Button { choosingFile = true } label: {
                            Label("Choose .txt or .epub file", systemImage: "doc")
                        }
                    }
                    Section("Or paste the chapter") {
                        TextField("Title (optional)", text: $title)
                        TextEditor(text: $text)
                            .frame(minHeight: 160)
                            .accessibilityLabel("Chapter text")
                            .accessibilityIdentifier("tf.scene.import.text")
                    }
                }
            }
            .navigationTitle("Import chapter")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Read") {
                        do {
                            use(try ChapterImporter.fromText(text, title: title))
                        } catch {
                            self.error = error.localizedDescription
                        }
                    }
                    .disabled(text.isEmpty || !found.isEmpty)
                    .accessibilityIdentifier("tf.scene.import.read")
                }
            }
            .fileImporter(isPresented: $choosingFile, allowedContentTypes: Self.types) { load($0) }
        }
    }

    private func use(_ chapter: Chapter) {
        studio.add(chapter)
        dismiss()
    }

    private func load(_ result: Result<URL, Error>) {
        guard case .success(let url) = result else { return }
        reading = true
        error = nil
        Task {
            let loaded = await Task.detached(priority: .userInitiated) {
                Result { () throws -> [Chapter] in
                    let scoped = url.startAccessingSecurityScopedResource()
                    defer { if scoped { url.stopAccessingSecurityScopedResource() } }
                    let size = try url.resourceValues(forKeys: [.fileSizeKey]).fileSize ?? 0
                    guard size <= ChapterImporter.fileLimit else { throw ChapterImportError.tooLarge }
                    return try ChapterImporter.chapters(data: Data(contentsOf: url), filename: url.lastPathComponent)
                }
            }.value
            reading = false
            switch loaded {
            case .success(let chapters):
                if chapters.count == 1, let only = chapters.first { use(only) } else { found = chapters }
            case .failure(let failure):
                error = failure.localizedDescription
            }
        }
    }
}

/// How the recurring characters look, so they are drawn alike from scene to scene.
struct SceneCharactersSheet: View {
    @ObservedObject var studio: SceneStudio
    @Environment(\.dismiss) private var dismiss
    @State private var notes = ""

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    TextEditor(text: $notes)
                        .frame(minHeight: 160)
                        .accessibilityLabel("Character notes")
                } header: {
                    Text("One per line: Name: how they look")
                } footer: {
                    if let chapter = studio.chapter {
                        let names = ScenePromptBuilder.recurringNames(in: chapter)
                        if !names.isEmpty { Text("Names that recur: \(names.joined(separator: ", "))") }
                    }
                }
            }
            .navigationTitle("Characters")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Save") {
                        studio.setCast(notes)
                        dismiss()
                    }
                }
            }
            .onAppear { notes = studio.settings.castNotes }
        }
    }
}
