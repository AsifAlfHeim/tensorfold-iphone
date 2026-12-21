import Foundation

#if canImport(ActivityKit)
import ActivityKit

/// Shared Live Activity attributes compiled into both the main app target and
/// the `AlenaWidgets` extension target.
public struct AlenaJobActivityAttributes: ActivityAttributes, Sendable {
    public struct ContentState: Codable, Hashable, Sendable {
        /// Human-readable session title shown on the Lock Screen and Dynamic Island.
        public var sessionTitle: String
        /// One of: "RDMA Reasoning", "ROGSTER Video", "Media Forge", "Code Agent", "Multi-Model Race".
        public var jobKind: String
        /// Compute node display name (e.g., "Studio", "RDMA", "ROGSTER").
        public var nodeName: String
        /// Active model or engine label (e.g., "Qwen3 32B", "Wan 2.1", "Claude Code").
        public var modelName: String
        /// Completion fraction in the range `0...1`.
        public var progress: Double
        /// Live throughput readout in tokens per second (0 for non-token media jobs).
        public var tokensPerSec: Double
        /// Concise status line (e.g., "Synthesizing draft...", "Rendering frame 42/96").
        public var statusText: String
        /// Whether the job is currently paused.
        public var isPaused: Bool

        public init(
            sessionTitle: String,
            jobKind: String,
            nodeName: String,
            modelName: String,
            progress: Double,
            tokensPerSec: Double,
            statusText: String,
            isPaused: Bool = false
        ) {
            self.sessionTitle = sessionTitle
            self.jobKind = jobKind
            self.nodeName = nodeName
            self.modelName = modelName
            self.progress = min(max(progress, 0.0), 1.0)
            self.tokensPerSec = max(tokensPerSec, 0.0)
            self.statusText = statusText
            self.isPaused = isPaused
        }

        /// Progress clamped to `0...1` for safe rendering even after decoding external payloads.
        public var clampedProgress: Double {
            min(max(progress, 0.0), 1.0)
        }
    }

    /// Stable job identifier (matches SSE `jobId`).
    public var jobId: String
    /// Owning session identifier (matches Hub `sessionId`).
    public var sessionId: String

    public init(jobId: String, sessionId: String) {
        self.jobId = jobId
        self.sessionId = sessionId
    }
}

/// Lifecycle helper for starting, updating, and ending `AlenaJobActivityAttributes` Live Activities.
/// Safely no-ops when Live Activities are disabled or unavailable on the current device.
@available(iOSApplicationExtension, unavailable)
@MainActor
public enum AlenaLiveActivityManager {
    /// Starts a new Live Activity for `jobId` or updates the existing one if already active.
    public static func startOrUpdate(
        jobId: String,
        sessionId: String,
        state: AlenaJobActivityAttributes.ContentState,
        staleDate: Date? = nil
    ) async {
        guard ActivityAuthorizationInfo().areActivitiesEnabled else {
            return
        }

        let content = ActivityContent(state: state, staleDate: staleDate)

        if let existing = Activity<AlenaJobActivityAttributes>.activities.first(where: {
            $0.attributes.jobId == jobId
        }) {
            await existing.update(content)
            return
        }

        let attributes = AlenaJobActivityAttributes(jobId: jobId, sessionId: sessionId)
        do {
            _ = try Activity.request(
                attributes: attributes,
                content: content,
                pushType: nil
            )
        } catch {
            // Safely no-op if Live Activities are throttled, unsupported, or denied at runtime.
        }
    }

    /// Ends all active Live Activities matching `jobId`.
    public static func end(
        jobId: String,
        finalState: AlenaJobActivityAttributes.ContentState? = nil,
        dismissalPolicy: ActivityUIDismissalPolicy = .default
    ) async {
        let matching = Activity<AlenaJobActivityAttributes>.activities.filter {
            $0.attributes.jobId == jobId
        }

        for activity in matching {
            let state = finalState ?? activity.content.state
            let content = ActivityContent(state: state, staleDate: nil)
            await activity.end(content, dismissalPolicy: dismissalPolicy)
        }
    }
}
#endif
