import Foundation

/// One side of a book's offer. The two best prices need not be at the same line.
public struct PropLinePrice: Sendable, Equatable {
    public let line: Double
    public let odds: Int
    public let book: String?

    public init?(line: Double?, odds: Int?, book: String? = nil) {
        guard let line, line.isFinite, let odds, (100...1_000_000).contains(odds.magnitude) else { return nil }
        self.line = line
        self.odds = odds
        self.book = book
    }
}

public struct PropLineAdjustment: Sendable, Equatable {
    public let line: Double
    public let over: PropLinePrice?
    public let under: PropLinePrice?
    public var isPreview: Bool { over == nil && under == nil }
}

/// A half-point threshold for each distinct integer outcome, plus every exact
/// quote (including whole-number lines). Slider positions are indices so no
/// floating-point rounding can accidentally attach a price to a nearby line.
public struct PropLineScale: Sendable {
    public let base: Double?
    public let lines: [Double]
    private let overs: [PropLinePrice]
    private let unders: [PropLinePrice]

    public init(base: Double?, recent: [Double], overs: [PropLinePrice] = [], unders: [PropLinePrice] = []) {
        self.base = base
        self.overs = overs
        self.unders = unders
        guard let base, base.isFinite else { lines = []; return }
        var options = Set(overs.map(\.line) + unders.map(\.line) + [base])
        let sample = recent.filter(\.isFinite)
        if let low = sample.min(), let high = sample.max() {
            // Bound the generated range even for an outlier in a yardage feed.
            let lower = max(min(0.5, base, floor(low) + 0.5), floor(min(base - 2, low - 1)) + 0.5)
            let upper = ceil(max(base + 2, high)) + 0.5
            let center = floor(base) + 0.5
            for offset in -150...150 {
                let value = center + Double(offset)
                if value >= lower && value <= upper { options.insert(value) }
            }
        }
        lines = options.sorted()
    }

    public func adjustment(at line: Double?) -> PropLineAdjustment? {
        guard let line, line != base, lines.contains(line) else { return nil }
        func best(_ prices: [PropLinePrice]) -> PropLinePrice? {
            prices.filter { $0.line == line }.max { $0.odds < $1.odds }
        }
        return PropLineAdjustment(line: line, over: best(overs), under: best(unders))
    }
}
