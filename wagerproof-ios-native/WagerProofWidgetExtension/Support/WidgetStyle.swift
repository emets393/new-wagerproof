import SwiftUI

/// Per-league badge colors for the widget's sport chips. Deliberately a
/// small, sport-level (not per-team) table — widgets have tight memory/CPU
/// budgets, so we skip the app target's full per-team color tables
/// (`SportTeamColors.swift`) rather than link them in.
enum WidgetSportBadge {
    static func color(for sport: String) -> Color {
        switch sport.lowercased() {
        case "nfl": Color(widgetRGB: 0x013369)
        case "nba": Color(widgetRGB: 0x1D428A)
        case "cfb": Color(widgetRGB: 0x8B0000)
        case "ncaab": Color(widgetRGB: 0xFF6600)
        case "mlb": Color(widgetRGB: 0x002D72)
        default: Color(widgetRGB: 0x6366F1)
        }
    }
}
