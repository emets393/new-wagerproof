import Foundation

/// The clock behind the "How Agent Swarm works" illustration. It is an example
/// on a loop: it holds no research, reads no store and never starts a review.
///
/// A value describes one moment. `advanced(by:)` gives any later one, so the
/// view keeps no timers and a pause is simply a value that stops moving.
public struct AgentSwarmDemo: Equatable, Sendable {
    public enum Step: Int, CaseIterable, Sendable {
        case scanning, shortlist, firstLook, fullBoard, strategy, history, odds, news, picks

        public var duration: Double {
            switch self {
            case .scanning: 0.78
            case .shortlist: 0.80
            case .firstLook: 0.85
            case .fullBoard: 0.87
            case .strategy: 1.10
            case .history, .odds, .news: 0.79
            // Three deliveries, then a hold on the finished picks.
            case .picks: 5.08
            }
        }

        public var next: Step { Step(rawValue: rawValue + 1) ?? .scanning }

        /// The agent asks one of these sources and hears back.
        public var isTwoWay: Bool {
            switch self {
            case .fullBoard, .history, .odds, .news: true
            case .scanning, .shortlist, .firstLook, .strategy, .picks: false
            }
        }
    }

    /// Where one ticket is on its way from the agent to the pile.
    public enum Ticket: Equatable, Sendable {
        case waiting
        case flying(Double)
        case landed
    }

    public static let ticketCount = 3
    /// How long one ticket is in the air, and the gap between departures.
    public static let flight = 0.44, spacing = 0.68
    /// Finish the landing before the next ticket takes off. Manual steps
    /// stop here so the visible stack always agrees with the displayed count.
    public static let settled = spacing - flight - 0.02
    public static let loop = Step.allCases.reduce(0) { $0 + $1.duration }

    public private(set) var step: Step = .scanning
    /// Seconds into the current step.
    public private(set) var elapsed = 0.0
    /// Seconds since the illustration began. Agent Swarm runs on this clock, so
    /// no step of a review interrupts it.
    public private(set) var clock = 0.0

    public init() {}

    public var progress: Double { min(1, elapsed / step.duration) }

    /// The source has started to answer.
    public var isAnswering: Bool { step.isTwoWay && progress > 0.48 }

    // MARK: Time

    public func advanced(by seconds: Double) -> Self {
        guard seconds > 0 else { return self }
        var next = self
        next.clock += seconds
        // Whole loops change nothing, however long the sheet stays open.
        next.elapsed += seconds.truncatingRemainder(dividingBy: Self.loop)
        while next.elapsed >= next.step.duration {
            next.elapsed -= next.step.duration
            next.step = next.step.next
        }
        return next
    }

    // MARK: Controls

    /// Jumps to a step. A stopped illustration opens on a telling moment of it,
    /// because nothing would move afterwards.
    public mutating func select(_ step: Step, playing: Bool) {
        self.step = step
        elapsed = playing ? 0 : step == .picks ? Self.landing(0) + Self.settled : step.duration * 0.32
    }

    /// One tap forward while stopped. Each pick is a tap of its own.
    public mutating func stepForward() {
        if step == .picks, delivered < Self.ticketCount {
            elapsed = Self.landing(delivered) + Self.settled
        } else {
            select(step.next, playing: false)
        }
    }

    // MARK: Tickets

    /// Picks on the pile. Zero everywhere except the last step.
    public var delivered: Int {
        guard step == .picks else { return 0 }
        return (0..<Self.ticketCount).filter { elapsed >= Self.landing($0) }.count
    }

    public func ticket(_ index: Int) -> Ticket {
        guard step == .picks else { return .waiting }
        let age = elapsed - Double(index) * Self.spacing
        if age < 0 { return .waiting }
        return age < Self.flight ? .flying(age / Self.flight) : .landed
    }

    /// Seconds since the newest ticket landed.
    public var sinceLanding: Double? {
        delivered == 0 ? nil : elapsed - Self.landing(delivered - 1)
    }

    /// How far the pile has opened to make room for ticket `index`, 0 to 1. It
    /// parts in the second half of the flight, just before the ticket arrives.
    public func opening(for index: Int) -> Double {
        guard step == .picks else { return 0 }
        let lead = 0.145
        let t = min(1, max(0, (elapsed - Double(index) * Self.spacing - lead) / (Self.flight - lead)))
        return t * t * (3 - 2 * t)
    }

    private static func landing(_ index: Int) -> Double { Double(index) * spacing + flight }
}
