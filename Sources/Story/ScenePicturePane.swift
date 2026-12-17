import SwiftUI

/// The illustration for the current scene, or an honest account of why there is none, above a strip showing how
/// far ahead the drawing has got.
struct ScenePicturePane: View {
    @ObservedObject var studio: SceneStudio
    let importText: () -> Void

    var body: some View {
        VStack(spacing: TFSpace.x2) {
            picture
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            if studio.availability == .ready, !studio.beats.isEmpty { strip }
        }
        .padding(TFSpace.x2)
    }

    @ViewBuilder
    private var picture: some View {
        let index = studio.sceneIndex
        if studio.chapter == nil {
            card("tf.scene.empty", "book", "No chapter yet",
                 "Paste a chapter or choose a .txt or .epub file.") {
                Button("Import chapter", action: importText).buttonStyle(.borderedProminent)
            }
        } else if let image = studio.picture(for: index) {
            drawn(image, index)
        } else {
            switch studio.availability {
            case .modelNotInstalled(let missing):
                card("tf.scene.noModel", "square.and.arrow.down", "Scene model not installed",
                     noModelAdvice(missing)) {
                    Button("Check again") { studio.kick() }.buttonStyle(.bordered)
                }
            case .runtimeUnavailable(let reason):
                card("tf.scene.unavailable", "exclamationmark.triangle", "Cannot draw on this device", reason) {
                    EmptyView()
                }
            case .ready:
                waiting(index)
            }
        }
    }

    private func noModelAdvice(_ missing: [String]) -> String {
        var advice = "Pictures are drawn on this device by an image model that is not part of the app. "
        advice += "In Files, put a compiled Stable Diffusion folder named \(SceneModelLayout.folderName) "
        advice += "in On My \(UIDevice.current.model) › TF Duo."
        if !missing.isEmpty { advice += " Missing: \(missing.joined(separator: ", "))." }
        return advice
    }

    private func drawn(_ image: UIImage, _ index: Int) -> some View {
        Image(uiImage: image)
            .resizable()
            .interpolation(studio.isTestPattern ? .none : .high)
            .scaledToFit()
            .clipShape(RoundedRectangle(cornerRadius: TFRadius.card, style: .continuous))
            .overlay(alignment: .bottom) {
                if studio.isTestPattern {
                    Text("TEST PATTERN · not a generated picture")
                        .font(TFType.label)
                        .foregroundStyle(.white)
                        .padding(TFSpace.x2)
                        .background(.black.opacity(0.75))
                }
            }
            .accessibilityElement()
            .accessibilityAddTraits(.isImage)
            .accessibilityLabel(description(index))
            .accessibilityIdentifier("tf.scene.image")
    }

    private func description(_ index: Int) -> String {
        let text = studio.beats.indices.contains(index)
            ? ScenePromptBuilder.keySentence(of: studio.beats[index].text) : ""
        let note = studio.isTestPattern ? " Test pattern, not a generated picture." : ""
        return "Illustration for scene \(index + 1) of \(studio.beats.count): \(text)\(note)"
    }

    @ViewBuilder
    private func waiting(_ index: Int) -> some View {
        let status = studio.snapshot.statuses.indices.contains(index) ? studio.snapshot.statuses[index] : .queued
        if let pause = studio.snapshot.pause {
            card("tf.scene.paused", "pause.circle", "Drawing paused", pause.message) {
                Button("Try again") { studio.kick() }.buttonStyle(.bordered)
            }
        } else {
            switch status {
            case .rendering(let fraction):
                card("tf.scene.drawing", "paintbrush", "Drawing scene \(index + 1)",
                     "The first picture also loads the model, which takes longer.") {
                    ProgressView(value: fraction)
                        .tint(TFTheme.hotpink)
                        .accessibilityLabel("Drawing progress")
                }
            case .filtered:
                card("tf.scene.filtered", "eye.slash", "Picture withheld",
                     "The model's safety checker did not allow this one.") { EmptyView() }
            case .failed(let message):
                card("tf.scene.failed", "xmark.octagon", "This scene could not be drawn", message) {
                    Button("Try again") { studio.retry() }.buttonStyle(.bordered)
                }
            case .ready, .queued, .later:
                card("tf.scene.queued", "hourglass", "Scene \(index + 1) is waiting",
                     "It is drawn as soon as the ones before it are done.") { ProgressView() }
            }
        }
    }

    private func card<Action: View>(_ identifier: String, _ symbol: String, _ title: String, _ detail: String,
                                    @ViewBuilder action: () -> Action) -> some View {
        ScrollView {
            VStack(spacing: TFSpace.x3) {
                Image(systemName: symbol)
                    .font(TFType.display)
                    .foregroundStyle(TFTheme.lavender)
                    .accessibilityHidden(true)
                Text(title)
                    .font(TFType.title)
                    .foregroundStyle(.white)
                    .accessibilityIdentifier(identifier)
                Text(detail)
                    .font(TFType.note)
                    .foregroundStyle(TFTheme.textMuted)
                action()
            }
            .multilineTextAlignment(.center)
            .frame(maxWidth: .infinity)
            .padding(TFSpace.x4)
        }
        .scrollBounceBehavior(.basedOnSize)
        .background(TFTheme.surface, in: RoundedRectangle(cornerRadius: TFRadius.card, style: .continuous))
    }

    // MARK: Upcoming scenes

    private var strip: some View {
        ScrollViewReader { proxy in
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: TFSpace.x2) {
                    ForEach(studio.snapshot.statuses.indices, id: \.self) { chip($0) }
                }
            }
            .onAppear { proxy.scrollTo(studio.sceneIndex, anchor: .center) }
            .onChange(of: studio.sceneIndex) { _, index in proxy.scrollTo(index, anchor: .center) }
        }
        .accessibilityIdentifier("tf.scene.strip")
    }

    private func chip(_ index: Int) -> some View {
        let (symbol, note) = state(studio.snapshot.statuses[index])
        return Button { studio.jump(toScene: index) } label: {
            HStack(spacing: TFSpace.x1) {
                Image(systemName: symbol)
                Text("\(index + 1)")
                if case .rendering(let fraction) = studio.snapshot.statuses[index] {
                    Text("\(Int(fraction * 100))%")
                }
            }
            .font(TFType.meta)
            .padding(.horizontal, TFSpace.x3)
            .frame(minHeight: TFSpace.touch)
            .background(index == studio.sceneIndex ? TFTheme.surfaceRaised : TFTheme.surface, in: Capsule())
            .overlay(Capsule().stroke(index == studio.sceneIndex ? TFTheme.hotpink : TFTheme.border, lineWidth: 1))
        }
        .tint(TFTheme.lavender)
        .id(index)
        .accessibilityLabel("Scene \(index + 1), \(note)")
        .accessibilityIdentifier("tf.scene.chip.\(index)")
    }

    private func state(_ status: SceneBeatStatus) -> (String, String) {
        switch status {
        case .ready: return ("checkmark.circle.fill", "drawn")
        case .rendering(let fraction): return ("paintbrush.fill", "drawing, \(Int(fraction * 100)) percent")
        case .queued: return ("hourglass", "queued")
        case .later: return ("circle.dotted", "not queued yet")
        case .filtered: return ("eye.slash", "withheld")
        case .failed: return ("exclamationmark.triangle", "failed")
        }
    }
}
