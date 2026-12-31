package com.wagerproof.app.visual

internal enum class VisualSurface {
    Auth, Home, Games, Props, Agents, Outliers, Search,
    NflGame, CfbGame, NbaGame, NcaabGame, MlbGame,
    MlbProp, NflProp, Onboarding, AgentMotion, AgentOwner, AgentPublic, AgentCreate, AgentSettings,
    Chat, Settings, Paywall,
}

internal enum class VisualState { Loaded, Empty, Loading }

internal data class VisualScenario(
    val slug: String,
    val surface: VisualSurface,
    val state: VisualState = VisualState.Loaded,
    val locked: Boolean = false,
) {
    companion object {
        val all: List<VisualScenario> = buildList {
            add(VisualScenario("auth-gate", VisualSurface.Auth))
            // The whole tab shell on the Home fixture slate.
            VisualState.entries.forEach { add(VisualScenario("home-${it.name.lowercase()}", VisualSurface.Home, it)) }
            add(VisualScenario("home-thinking", VisualSurface.Home))
            add(VisualScenario("home-recap", VisualSurface.Home))
            add(VisualScenario("home-arrival", VisualSurface.Home))
            add(VisualScenario("home-failed", VisualSurface.Home))
            add(VisualScenario("props-locked", VisualSurface.Props, locked = true))
            listOf(VisualSurface.Games, VisualSurface.Props, VisualSurface.Agents, VisualSurface.Outliers, VisualSurface.Search).forEach { surface ->
                val prefix = surface.name.lowercase()
                VisualState.entries.forEach { state -> add(VisualScenario("$prefix-${state.name.lowercase()}", surface, state)) }
            }
            listOf(
                "nfl" to VisualSurface.NflGame,
                "cfb" to VisualSurface.CfbGame,
                "nba" to VisualSurface.NbaGame,
                "ncaab" to VisualSurface.NcaabGame,
                "mlb" to VisualSurface.MlbGame,
            ).forEach { (sport, surface) ->
                add(VisualScenario("game-$sport-expanded", surface))
                add(VisualScenario("game-$sport-collapsed", surface))
                add(VisualScenario("game-$sport-locked", surface, locked = true))
            }
            add(VisualScenario("prop-mlb-detail", VisualSurface.MlbProp))
            add(VisualScenario("prop-nfl-detail", VisualSurface.NflProp))
            com.wagerproof.core.stores.OnboardingStore.Step.entries.forEach { step ->
                add(VisualScenario("onboarding-${step.raw}", VisualSurface.Onboarding))
            }
            for (preview in listOf("11-2", "11-3", "copy")) {
                add(VisualScenario("onboarding-$preview", VisualSurface.Onboarding))
            }
            add(VisualScenario("agent-motion", VisualSurface.AgentMotion))
            for (page in 1..5) add(VisualScenario("agent-motion-$page", VisualSurface.AgentMotion))
            add(VisualScenario("agent-owner-detail", VisualSurface.AgentOwner))
            add(VisualScenario("agent-owner-reveal", VisualSurface.AgentOwner, VisualState.Loading))
            add(VisualScenario("agent-owner-working", VisualSurface.AgentOwner, VisualState.Loading))
            add(VisualScenario("agent-first-picks", VisualSurface.AgentOwner, VisualState.Empty))
            add(VisualScenario("agent-owner-failed", VisualSurface.AgentOwner, VisualState.Empty))
            add(VisualScenario("agent-owner-empty", VisualSurface.AgentOwner, VisualState.Empty))
            add(VisualScenario("agent-search", VisualSurface.Search))
            add(VisualScenario("agent-public-detail", VisualSurface.AgentPublic))
            add(VisualScenario("agent-create", VisualSurface.AgentCreate))
            add(VisualScenario("agent-settings", VisualSurface.AgentSettings))
            add(VisualScenario("chat", VisualSurface.Chat))
            for (state in listOf("coverage", "full", "changed", "failed", "same-game", "pending", "results", "empty"))
                add(VisualScenario("watchlist-$state", VisualSurface.Settings))
            add(VisualScenario("football-report", VisualSurface.Settings))
            add(VisualScenario("football-report-signed-out", VisualSurface.Settings))
            add(VisualScenario("football-report-failed", VisualSurface.Settings))
            for (kind in listOf("list", "list-empty", "team", "player", "over", "under", "reader", "reader-locked", "reader-several"))
                add(VisualScenario("story-$kind", VisualSurface.Settings))
            add(VisualScenario("release-tour", VisualSurface.Settings))
            add(VisualScenario("settings", VisualSurface.Settings))
            add(VisualScenario("widget-gallery", VisualSurface.Settings))
            add(VisualScenario("widget-export", VisualSurface.Settings))
            add(VisualScenario("paywall", VisualSurface.Paywall))
        }

        fun fromSlug(raw: String?): VisualScenario = all.firstOrNull { it.slug == raw } ?: all.first()
    }
}
