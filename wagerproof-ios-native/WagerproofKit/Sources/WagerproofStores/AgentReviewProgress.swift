import Foundation
import WagerproofServices

/// Where one review stands, reduced from the phases the worker publishes.
///
/// Steps only move forward within a run: the worker returns to `analyzing` when
/// a submission is rejected, and a finished step must not come undone.
public struct AgentReviewProgress: Sendable, Equatable {
    public enum Step: Int, CaseIterable, Sendable, Comparable {
        case odds, strategy, finalizing

        public static func < (a: Step, b: Step) -> Bool { a.rawValue < b.rawValue }
    }

    public private(set) var runId: String?
    public private(set) var step = Step.odds
    /// The worker has picked up the run. Until then there is nothing to report.
    public private(set) var hasStarted = false
    /// Tool calls the worker has reported.
    public private(set) var checks = 0
    /// The separate week-long parlay pass.
    public let isWeekly: Bool
    /// The run came from Autopilot or an app open, not from this owner's swipe.
    public let isAutomatic: Bool

    public init(isWeekly: Bool = false, isAutomatic: Bool = false) {
        self.isWeekly = isWeekly
        self.isAutomatic = isAutomatic
    }

    public mutating func update(_ run: TriggerV3RunStatus) {
        if run.id != runId {
            if runId != nil { self = Self(isWeekly: isWeekly, isAutomatic: isAutomatic) }
            runId = run.id
        }
        checks = max(checks, run.metadata.toolCalls ?? 0)
        guard let next = Self.step(phase: run.metadata.phase, checks: checks) else { return }
        hasStarted = true
        step = max(step, next)
    }

    /// Nil while the run waits for a worker, and for a phase this version does
    /// not know.
    static func step(phase: String?, checks: Int) -> Step? {
        switch phase {
        case "loading_slate": return .odds
        // The first model turn reads the slate it was given. Its own research
        // starts with the first tool call.
        case "analyzing": return checks > 0 ? .strategy : .odds
        case "finalizing", "submitting", "done": return .finalizing
        default: return nil
        }
    }
}
