import CoreGraphics
import CoreML
import Foundation
import ImageIO
import UniformTypeIdentifiers
#if canImport(StableDiffusion)
import StableDiffusion
#endif

/// Stable Diffusion on the Neural Engine, through Apple's ml-stable-diffusion package. The app ships no weights:
/// it loads a compiled model folder the user put in place (docs/SCENE-MODEL-SETUP.md).
final class CoreMLScenePipeline: ScenePipeline, @unchecked Sendable {
    let isTestDouble = false
    private let queue = DispatchQueue(label: "tf.scene.diffusion", qos: .utility)
    #if canImport(StableDiffusion)
    private var loaded: (folder: URL, pipeline: StableDiffusionPipeline)?
    #endif

    /// Documents first: it shows up in Files and in Finder, so the folder can be dropped in by hand.
    static var candidateFolders: [URL] {
        var folders = [URL.documentsDirectory, URL.applicationSupportDirectory]
            .map { $0.appendingPathComponent(SceneModelLayout.folderName, isDirectory: true) }
        if let bundled = Bundle.main.url(forResource: SceneModelLayout.folderName, withExtension: nil) {
            folders.append(bundled)
        }
        return folders
    }

    private static func files(in folder: URL) -> Set<String> {
        Set((try? FileManager.default.contentsOfDirectory(atPath: folder.path)) ?? [])
    }

    private static func installedFolder() -> URL? {
        candidateFolders.first { SceneModelLayout.missing(in: files(in: $0)).isEmpty }
    }

    /// The UNet's weight size tells one model from another, so pictures are redrawn after a swap.
    var modelIdentifier: String {
        guard let folder = Self.installedFolder() else { return "coreml" }
        let size = ["Unet.mlmodelc", "UnetChunk1.mlmodelc"].lazy.compactMap { name in
            try? FileManager.default.attributesOfItem(
                atPath: folder.appendingPathComponent(name + "/weights/weight.bin").path)[.size] as? Int
        }.first ?? 0
        return "coreml-\(size)"
    }

    func availability() -> ScenePipelineAvailability {
        #if canImport(StableDiffusion)
        if Self.installedFolder() != nil { return .ready }
        // Report against the folder that has the most of a model in it.
        let missing = Self.candidateFolders.map { SceneModelLayout.missing(in: Self.files(in: $0)) }
            .min { $0.count < $1.count } ?? []
        return .modelNotInstalled(missing: missing)
        #else
        return .runtimeUnavailable("This build does not include the image model runtime.")
        #endif
    }

    func render(_ request: SceneRenderRequest, cancellation: SceneCancellation,
                progress: @escaping @Sendable (Double) -> Void) async throws -> SceneImage {
        #if canImport(StableDiffusion)
        return try await withCheckedThrowingContinuation { continuation in
            // Core ML prediction blocks for seconds: never on the cooperative pool.
            queue.async {
                continuation.resume(with: Result {
                    try self.draw(request, cancellation: cancellation, progress: progress)
                })
            }
        }
        #else
        throw SceneRenderError.modelNotInstalled
        #endif
    }

    func unload() async {
        #if canImport(StableDiffusion)
        await withCheckedContinuation { (continuation: CheckedContinuation<Void, Never>) in
            queue.async {
                self.loaded?.pipeline.unloadResources()
                self.loaded = nil
                continuation.resume()
            }
        }
        #endif
    }

    #if canImport(StableDiffusion)
    private func loadedPipeline() throws -> StableDiffusionPipeline {
        guard let folder = Self.installedFolder() else { throw SceneRenderError.modelNotInstalled }
        if let loaded, loaded.folder == folder { return loaded.pipeline }
        let configuration = MLModelConfiguration()
        // No GPU: background tasks may not submit GPU work, and split_einsum models are built for the ANE.
        configuration.computeUnits = .cpuAndNeuralEngine
        // reduceMemory loads each stage as it is needed; Apple recommends it on iOS.
        let pipeline = try StableDiffusionPipeline(resourcesAt: folder, controlNet: [], configuration: configuration,
                                                   disableSafety: false, reduceMemory: true)
        try pipeline.loadResources()
        loaded = (folder, pipeline)
        return pipeline
    }

    private func draw(_ request: SceneRenderRequest, cancellation: SceneCancellation,
                      progress: @escaping @Sendable (Double) -> Void) throws -> SceneImage {
        if cancellation.isCancelled { throw SceneRenderError.cancelled }
        let pipeline = try loadedPipeline()
        var configuration = StableDiffusionPipeline.Configuration(prompt: request.prompt.positive)
        configuration.negativePrompt = request.prompt.negative
        configuration.seed = request.prompt.seed
        configuration.stepCount = request.steps
        configuration.guidanceScale = request.guidance
        configuration.schedulerType = .dpmSolverMultistepScheduler
        configuration.disableSafety = false
        let images = try pipeline.generateImages(configuration: configuration) { step in
            progress(Double(step.step + 1) / Double(max(step.stepCount, 1)))
            return !cancellation.isCancelled
        }
        // A stopped run returns nothing; a withheld picture returns a nil entry.
        if cancellation.isCancelled { throw SceneRenderError.cancelled }
        guard let first = images.first else { throw SceneRenderError.failed("The model returned no picture.") }
        guard let image = first else { throw SceneRenderError.filtered }
        let data = NSMutableData()
        guard let destination = CGImageDestinationCreateWithData(data, UTType.png.identifier as CFString, 1, nil)
        else { throw SceneRenderError.failed("The picture could not be saved.") }
        CGImageDestinationAddImage(destination, image, nil)
        guard CGImageDestinationFinalize(destination) else {
            throw SceneRenderError.failed("The picture could not be saved.")
        }
        return SceneImage(data: data as Data, width: image.width, height: image.height)
    }
    #endif
}
