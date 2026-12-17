import Foundation

/// A generated picture, still encoded (PNG from the model, BMP from the test double).
public struct SceneImage: Equatable, Sendable {
    public var data: Data
    public var width: Int
    public var height: Int

    public init(data: Data, width: Int, height: Int) {
        self.data = data
        self.width = width
        self.height = height
    }
}

public struct SceneRenderRequest: Equatable, Sendable {
    public var prompt: ScenePrompt
    public var steps: Int
    public var guidance: Float

    public init(prompt: ScenePrompt, steps: Int = 20, guidance: Float = 7.5) {
        self.prompt = prompt
        self.steps = steps
        self.guidance = guidance
    }
}

/// Set from any thread; the pipeline looks at it between diffusion steps.
public final class SceneCancellation: @unchecked Sendable {
    private let lock = NSLock()
    private var cancelled = false

    public init() {}

    public var isCancelled: Bool {
        lock.lock()
        defer { lock.unlock() }
        return cancelled
    }

    public func cancel() {
        lock.lock()
        cancelled = true
        lock.unlock()
    }
}

public enum ScenePipelineAvailability: Equatable, Sendable {
    case ready
    /// The model files the app looked for and did not find.
    case modelNotInstalled(missing: [String])
    /// This build or device cannot run the model at all.
    case runtimeUnavailable(String)
}

public enum SceneRenderError: Error, Equatable {
    case cancelled
    case modelNotInstalled
    /// The model's safety checker withheld the picture.
    case filtered
    case failed(String)
}

/// Text to picture. The app's implementation is Core ML diffusion; tests use a deterministic double.
public protocol ScenePipeline: Sendable {
    /// Part of the cache key, so pictures from another model are never reused.
    var modelIdentifier: String { get }
    /// True only for the test double. The reader labels its output as not being a real picture.
    var isTestDouble: Bool { get }
    func availability() -> ScenePipelineAvailability
    func render(_ request: SceneRenderRequest, cancellation: SceneCancellation,
                progress: @escaping @Sendable (Double) -> Void) async throws -> SceneImage
    /// Give the model's memory back.
    func unload() async
}

/// What a compiled Core ML Stable Diffusion folder must hold. The safety checker is required too: these pictures
/// come from whatever book the reader imports.
public enum SceneModelLayout {
    public static let folderName = "SceneModel"

    public static func missing(in files: Set<String>) -> [String] {
        var missing = ["TextEncoder.mlmodelc", "VAEDecoder.mlmodelc", "SafetyChecker.mlmodelc",
                       "vocab.json", "merges.txt"].filter { !files.contains($0) }
        let chunked = files.contains("UnetChunk1.mlmodelc") && files.contains("UnetChunk2.mlmodelc")
        if !chunked, !files.contains("Unet.mlmodelc") { missing.insert("Unet.mlmodelc", at: 0) }
        return missing
    }
}

#if DEBUG
/// A deterministic stand-in for tests and UI tests: stripes computed from the prompt. It is not a picture of
/// anything and exists only in Debug builds, so it can never ship as a result.
public final class TestPatternPipeline: ScenePipeline, @unchecked Sendable {
    public let modelIdentifier = "test-pattern"
    public let isTestDouble = true
    private let stepNanoseconds: UInt64
    private let state: ScenePipelineAvailability
    private let lock = NSLock()
    private var prompts: [String] = []

    public init(stepNanoseconds: UInt64 = 0, availability: ScenePipelineAvailability = .ready) {
        self.stepNanoseconds = stepNanoseconds
        self.state = availability
    }

    /// Every prompt that finished rendering, in order.
    public var renderedPrompts: [String] {
        lock.lock()
        defer { lock.unlock() }
        return prompts
    }

    public func availability() -> ScenePipelineAvailability { state }

    public func render(_ request: SceneRenderRequest, cancellation: SceneCancellation,
                       progress: @escaping @Sendable (Double) -> Void) async throws -> SceneImage {
        guard state == .ready else { throw SceneRenderError.modelNotInstalled }
        for step in 1...max(1, request.steps) {
            if cancellation.isCancelled { throw SceneRenderError.cancelled }
            if stepNanoseconds > 0 { try await Task.sleep(nanoseconds: stepNanoseconds) }
            progress(Double(step) / Double(max(1, request.steps)))
        }
        if cancellation.isCancelled { throw SceneRenderError.cancelled }
        record(request.prompt.positive)
        return Self.image(for: request.prompt)
    }

    private func record(_ prompt: String) {
        lock.lock()
        prompts.append(prompt)
        lock.unlock()
    }

    public func unload() async {}

    /// A 64 x 64 bitmap of vertical stripes.
    public static func image(for prompt: ScenePrompt) -> SceneImage {
        let side = 64
        var hash = StableHash.fnv1a(prompt.positive + String(prompt.seed))
        var colors: [[UInt8]] = []
        for _ in 0..<8 {
            colors.append([UInt8(truncatingIfNeeded: hash), UInt8(truncatingIfNeeded: hash >> 8),
                           UInt8(truncatingIfNeeded: hash >> 16)])
            hash = hash &* 0x0000_0100_0000_01b3 &+ 1
        }
        var bytes: [UInt8] = [0x42, 0x4D]
        func put(_ value: Int, _ count: Int = 4) {
            for index in 0..<count { bytes.append(UInt8(truncatingIfNeeded: value >> (8 * index))) }
        }
        put(54 + side * side * 3)
        put(0)
        put(54)
        put(40)
        put(side)
        put(side)
        put(1, 2)
        put(24, 2)
        for _ in 0..<6 { put(0) }
        for _ in 0..<side {
            for x in 0..<side { bytes += colors[x / 8] }
        }
        return SceneImage(data: Data(bytes), width: side, height: side)
    }
}
#endif
