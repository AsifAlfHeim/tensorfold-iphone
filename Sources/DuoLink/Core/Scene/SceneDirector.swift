import Foundation

actor SceneDirector {
    enum Event: Sendable {
        case reset(Int, TFSceneSpec), piece(String), finish
    }

    typealias Infer = @Sendable (String) async -> TFSceneCues?
    typealias Publish = @MainActor @Sendable (Int, TFSceneSpec) -> Void

    private struct Request: Sendable {
        let id: Int
        let text: String
        let fallback: TFSceneSpec
    }

    private let infer: Infer?
    private let modelTimeout: Duration
    private var clauses = TFSceneClauses()
    private var scenes = TFSceneCoalescer()
    private var context = TFSceneSpec.neutral
    private var generation = 0
    private var serial = 0
    private var pending: Request?
    private var modelTask: Task<Void, Never>?
    private var timeout: Task<Void, Never>?
    private var commit: Task<Void, Never>?
    private var publish: Publish?

    init(infer: Infer? = nil, modelTimeout: Duration = .milliseconds(1_500)) {
        self.infer = infer
        self.modelTimeout = modelTimeout
    }

    func run(_ events: AsyncStream<Event>, publish: @escaping Publish) async {
        self.publish = publish
        for await event in events {
            switch event {
            case .reset(let generation, let visibleScene):
                self.generation = generation
                clearWork()
                scenes.reset(to: visibleScene)
                context = visibleScene
            case .piece(let text):
                let completed = clauses.push(text)
                await direct(completed)
            case .finish:
                if let tail = clauses.flush() { await direct([tail]) }
            }
        }
        clearWork()
        self.publish = nil
    }

    private func clearWork() {
        serial += 1
        modelTask?.cancel()
        timeout?.cancel()
        commit?.cancel()
        pending = nil
        scenes.offer(nil)
        context = scenes.current
        clauses = TFSceneClauses()
    }

    private func direct(_ completed: [String]) async {
        guard let latest = completed.last else { return }
        for clause in completed { context = TFSceneLexicon.cues(in: clause).applying(to: context) }

        let superseding = pending != nil || scenes.delay(at: ProcessInfo.processInfo.systemUptime) != nil
        serial += 1
        let request = Request(id: serial, text: latest, fallback: context)
        timeout?.cancel()
        commit?.cancel()
        modelTask?.cancel()
        scenes.offer(nil)
        pending = request

        guard infer != nil else {
            await finishRequest(request.id, cues: nil)
            return
        }
        if superseding {
            // Let a burst advance the scene even if no individual inference gets time to finish.
            scenes.offer(context)
            await publishWhenReady(request.id)
            guard pending?.id == request.id else { return }
        }
        timeout = Task { [weak self, modelTimeout] in
            do { try await Task.sleep(for: modelTimeout) } catch { return }
            await self?.expire(request.id)
        }
        startModelIfIdle()
    }

    private func startModelIfIdle() {
        guard let infer, modelTask == nil, let request = pending else { return }
        modelTask = Task.detached(priority: .utility) { [weak self] in
            let cues = await infer(request.text)
            await self?.modelReturned(request.id, cues: cues)
        }
    }

    private func modelReturned(_ id: Int, cues: TFSceneCues?) async {
        modelTask = nil
        if pending?.id == id {
            await finishRequest(id, cues: cues)
        } else {
            startModelIfIdle()
        }
    }

    private func expire(_ id: Int) async {
        guard pending?.id == id else { return }
        // Keep the model slot occupied until cancellation has actually returned.
        modelTask?.cancel()
        await finishRequest(id, cues: nil)
    }

    private func finishRequest(_ id: Int, cues: TFSceneCues?) async {
        guard let request = pending, request.id == id else { return }
        pending = nil
        timeout?.cancel()
        timeout = nil
        context = cues?.applying(to: request.fallback) ?? request.fallback
        scenes.offer(context)
        await publishWhenReady(id)
    }

    private func publishWhenReady(_ id: Int) async {
        guard id == serial else { return }
        let now = ProcessInfo.processInfo.systemUptime
        guard let delay = scenes.delay(at: now) else { return }
        if let spec = scenes.take(at: now) {
            if pending?.id == id {
                pending = nil
                modelTask?.cancel()
                timeout?.cancel()
                timeout = nil
            }
            await publish?(generation, spec)
        } else {
            commit = Task { [weak self] in
                do { try await Task.sleep(for: .seconds(delay)) } catch { return }
                await self?.publishWhenReady(id)
            }
        }
    }
}
