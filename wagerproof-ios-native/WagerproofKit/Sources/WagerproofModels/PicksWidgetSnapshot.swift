import Foundation

/// One of the user's own agents behind a pick. The widget draws a face, so only
/// the face is stored: no agent name or id leaves the app for this widget.
public struct PicksWidgetAgent: Codable, Sendable, Hashable {
    public let color: String
    public let spriteIndex: Int

    public init(color: String, spriteIndex: Int) {
        self.color = color
        self.spriteIndex = spriteIndex
    }
}

/// One Home feed pick, reduced to what a widget row shows.
public struct PicksWidgetItem: Codable, Sendable, Hashable, Identifiable {
    /// The market chip on a Home row: ± for a spread, ML, ↑ over, ↓ under.
    public enum Mark: String, Codable, Sendable {
        case spread, moneyline, over, under
    }

    public let id: String
    /// Display label, for example "NBA".
    public let sport: String
    /// "BOS @ MIA".
    public let matchup: String
    public let title: String
    public let mark: Mark
    public let price: String?
    /// Exact start time. Nil when the slate only knows the day.
    public let startsAt: Date?
    /// `yyyy-MM-dd` in Eastern Time.
    public let dateKey: String
    public let reasonHighlight: String?
    public let reasonDetail: String?
    public let agents: [PicksWidgetAgent]
    /// A route the app already handles. See `DeepLinkRoute`.
    public let url: String

    public init(
        id: String, sport: String, matchup: String, title: String, mark: Mark, price: String?,
        startsAt: Date?, dateKey: String, reasonHighlight: String?, reasonDetail: String?,
        agents: [PicksWidgetAgent], url: String
    ) {
        self.id = id
        self.sport = sport
        self.matchup = matchup
        self.title = title
        self.mark = mark
        self.price = price
        self.startsAt = startsAt
        self.dateKey = dateKey
        self.reasonHighlight = reasonHighlight
        self.reasonDetail = reasonDetail
        self.agents = agents
        self.url = url
    }

    /// A pick leaves the widget when its game starts. With no exact time it
    /// stays through the end of its Eastern day.
    public func isUpcoming(at date: Date) -> Bool {
        if let startsAt { return startsAt > date }
        return dateKey >= WidgetClock.easternDay(date)
    }

    public func timeLabel(at date: Date) -> String {
        WidgetClock.gameTime(startsAt, dateKey: dateKey, now: date)
    }
}

/// The unified Picks feed as last seen in the app, best first.
public struct PicksWidgetSnapshot: Codable, Sendable, Equatable {
    public let items: [PicksWidgetItem]
    public let updatedAt: Date

    public init(items: [PicksWidgetItem], updatedAt: Date) {
        self.items = items
        self.updatedAt = updatedAt
    }

    public func upcoming(at date: Date) -> [PicksWidgetItem] {
        items.filter { $0.isUpcoming(at: date) }
    }
}

/// What the signed-in plan includes. A nil snapshot means the app has not
/// written one yet, and the widgets then behave as they did before it existed.
public struct WidgetAccess: Codable, Sendable, Equatable {
    public let isSignedIn: Bool
    public let picks: Bool
    public let agents: Bool
    public let outliers: Bool

    public init(isSignedIn: Bool, picks: Bool, agents: Bool, outliers: Bool) {
        self.isSignedIn = isSignedIn
        self.picks = picks
        self.agents = agents
        self.outliers = outliers
    }

    public static let signedOut = WidgetAccess(isSignedIn: false, picks: false, agents: false, outliers: false)
}

/// App Group storage for the Picks widget and the plan snapshot. The keys are
/// separate from `widgetPayload` so a write here can never undo a concurrent
/// agents and outliers sync. It lives in Models because that is the only
/// package product the widget extension links.
public enum PicksWidgetCache {
    public static let widgetKind = "PicksFeedWidget"
    /// Same group as `AppGroup.identifier`, which this layer cannot import.
    public static var sharedDefaults: UserDefaults? { UserDefaults(suiteName: "group.com.wagerproof.mobile") }

    private static let picksKey = "picksWidgetSnapshot_v1"
    private static let accessKey = "widgetAccess_v1"

    public static func picks(in defaults: UserDefaults? = sharedDefaults) -> PicksWidgetSnapshot? {
        read(picksKey, from: defaults)
    }

    public static func access(in defaults: UserDefaults? = sharedDefaults) -> WidgetAccess? {
        read(accessKey, from: defaults)
    }

    public static func write(_ snapshot: PicksWidgetSnapshot, to defaults: UserDefaults? = sharedDefaults) {
        write(snapshot, key: picksKey, to: defaults)
    }

    public static func write(_ access: WidgetAccess, to defaults: UserDefaults? = sharedDefaults) {
        write(access, key: accessKey, to: defaults)
    }

    /// Call when the account changes. The next account must never see the last
    /// one's picks, agent faces or plan.
    public static func reset(isSignedIn: Bool, in defaults: UserDefaults? = sharedDefaults) {
        defaults?.removeObject(forKey: picksKey)
        if isSignedIn {
            defaults?.removeObject(forKey: accessKey)
        } else {
            write(WidgetAccess.signedOut, to: defaults)
        }
    }

    private static func read<Value: Decodable>(_ key: String, from defaults: UserDefaults?) -> Value? {
        defaults?.data(forKey: key).flatMap { try? JSONDecoder().decode(Value.self, from: $0) }
    }

    private static func write<Value: Encodable>(_ value: Value, key: String, to defaults: UserDefaults?) {
        guard let data = try? JSONEncoder().encode(value) else { return }
        defaults?.set(data, forKey: key)
    }
}

/// Dates as the widgets state them. Labels are worked out for the timeline
/// entry's own date, so "Today" stays true after midnight without the app.
public enum WidgetClock {
    private static let eastern = TimeZone(identifier: "America/New_York") ?? .current
    private static let dayFormatter = formatter("yyyy-MM-dd")
    private static let timeFormatter = formatter("h:mm a")
    private static let weekdayFormatter = formatter("EEE")
    private static let monthDayFormatter = formatter("MMM d")

    public static func easternDay(_ date: Date) -> String { dayFormatter.string(from: date) }

    /// The next midnight in Eastern Time, when game days roll over.
    public static func nextEasternMidnight(after date: Date) -> Date {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = eastern
        return calendar.dateInterval(of: .day, for: date)?.end ?? date.addingTimeInterval(86_400)
    }

    /// "6:30 PM ET" today, "Sun 1:00 PM ET" this week, "Jan 4" beyond that.
    public static func gameTime(_ start: Date?, dateKey: String, now: Date) -> String {
        guard let start else { return day(dateKey, now: now) }
        let time = timeFormatter.string(from: start) + " ET"
        if easternDay(start) == easternDay(now) { return time }
        if start.timeIntervalSince(now) > 6 * 86_400 { return monthDayFormatter.string(from: start) }
        return "\(weekdayFormatter.string(from: start)) \(time)"
    }

    /// "Today", "Sun" within a week either side, else "Dec 13".
    public static func day(_ dateKey: String, now: Date) -> String {
        guard let day = dayFormatter.date(from: dateKey) else { return "" }
        if dateKey == easternDay(now) { return "Today" }
        return abs(day.timeIntervalSince(now)) > 6 * 86_400 ? monthDayFormatter.string(from: day) : weekdayFormatter.string(from: day)
    }

    /// When the data was fetched, in the user's own time zone.
    public static func updated(_ date: Date, now: Date) -> String {
        Calendar.current.isDate(date, inSameDayAs: now)
            ? date.formatted(date: .omitted, time: .shortened)
            : date.formatted(.dateTime.month(.abbreviated).day())
    }

    /// The moment an outlier's game starts. A value with only a day, or a time
    /// with no zone, counts as the end of that Eastern day: guessing a zone
    /// could hide a game that has not started.
    public static func expiry(ofKickoff raw: String?) -> Date? {
        guard let raw = raw?.trimmingCharacters(in: .whitespaces), !raw.isEmpty else { return nil }
        let iso = ISO8601DateFormatter()
        for options: ISO8601DateFormatter.Options in [[.withInternetDateTime, .withFractionalSeconds], [.withInternetDateTime]] {
            iso.formatOptions = options
            if let date = iso.date(from: raw) { return date }
        }
        return dayFormatter.date(from: String(raw.prefix(10))).map(nextEasternMidnight)
    }

    private static func formatter(_ format: String) -> DateFormatter {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.timeZone = eastern
        formatter.dateFormat = format
        return formatter
    }
}
