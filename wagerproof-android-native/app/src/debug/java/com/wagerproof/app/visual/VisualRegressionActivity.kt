package com.wagerproof.app.visual

import com.wagerproof.core.models.EntitlementPreview
import com.wagerproof.core.models.ParlayLeg
import com.wagerproof.core.models.ParlaySport
import com.wagerproof.core.models.ParlayGodCategory
import android.net.Uri
import android.os.Bundle
import androidx.activity.ComponentActivity
import androidx.activity.compose.setContent
import androidx.activity.enableEdgeToEdge
import androidx.compose.foundation.background
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.WindowInsets
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.safeDrawing
import androidx.compose.foundation.layout.safeDrawingPadding
import androidx.compose.runtime.Composable
import androidx.compose.runtime.CompositionLocalProvider
import androidx.compose.runtime.remember
import androidx.compose.ui.Modifier
import androidx.compose.ui.platform.LocalDensity
import androidx.compose.ui.platform.testTag
import androidx.compose.ui.unit.dp
import com.wagerproof.app.WagerproofApplication
import com.wagerproof.app.di.LocalAppGraph
import com.wagerproof.app.di.appGraph
import com.wagerproof.app.features.agents.AgentCreateScreen
import com.wagerproof.app.features.agents.AgentDetailScreen
import com.wagerproof.app.features.agents.AgentSettingsScreen
import com.wagerproof.app.features.agents.AgentsScreen
import com.wagerproof.app.features.agents.LocalAgentForms
import com.wagerproof.app.features.auth.AuthGateScreen
import com.wagerproof.app.features.cfb.CFBGameDetailPage
import com.wagerproof.app.features.chat.WagerBotChatScreen
import com.wagerproof.app.features.games.GamesScreen
import com.wagerproof.app.features.mlb.MLBGameDetailPage
import com.wagerproof.app.features.nba.NBAGameDetailPage
import com.wagerproof.app.features.ncaab.NCAABGameDetailPage
import com.wagerproof.app.features.nfl.NFLGameDetailPage
import com.wagerproof.app.features.outliers.OutliersScreen
import com.wagerproof.core.models.NbaSlateProp
import com.wagerproof.core.models.OutliersTrendsGame
import com.wagerproof.core.models.OutliersTrendsCard
import com.wagerproof.core.models.OutliersTrendsSubjectKind
import com.wagerproof.core.models.OutliersTrendsCardRow
import com.wagerproof.core.models.OutliersTrendsBettingLine
import com.wagerproof.app.features.paywall.PaywallScreen
import com.wagerproof.app.features.props.PropsFixtures
import com.wagerproof.app.features.props.detail.NflPropDetailScreen
import com.wagerproof.app.features.props.detail.PlayerPropDetailScreen
import com.wagerproof.app.features.search.SearchScreen
import com.wagerproof.app.features.settings.SettingsScreen
import com.wagerproof.app.features.watchlist.EstimatePanel
import com.wagerproof.core.services.BetslipLinkRow
import com.wagerproof.core.stores.homefeed.SavedPick
import com.wagerproof.core.stores.homefeed.WatchlistEstimate
import com.wagerproof.app.nav.AppNavigator
import com.wagerproof.app.nav.LocalAppNavigator
import com.wagerproof.app.nav.TabBackStacks
import com.wagerproof.app.ui.theme.WagerproofTheme
import com.wagerproof.core.design.tokens.AppColors
import com.wagerproof.core.stores.DeepLinkRoute
import com.wagerproof.core.stores.GamesStore
import com.wagerproof.core.stores.LoadState
import com.wagerproof.core.stores.MLBBettingTrendsStore
import com.wagerproof.core.stores.MLBBucketAccuracyStore
import com.wagerproof.core.stores.MLBF5SplitsStore
import com.wagerproof.core.stores.MLBRegressionReportStore
import com.wagerproof.core.stores.MainTabStore
import com.wagerproof.core.stores.RevenueCatStore

/**
 * Deterministic, debug-only screenshot host modeled after iOS ScreenshotHarness.
 * The scenario is selected with `--es scenario <slug>`; production RootHost and
 * navigation are never involved.
 */
class VisualRegressionActivity : ComponentActivity() {
    override fun onCreate(savedInstanceState: Bundle?) {
        super.onCreate(savedInstanceState)
        enableEdgeToEdge()
        val scenario = VisualScenario.fromSlug(intent.getStringExtra(EXTRA_SCENARIO))
        val graph = (application as WagerproofApplication).graph
        VisualFixtureSeeder.seed(graph, scenario, intent.getStringExtra(EXTRA_PROPS))

        intent.getStringExtra("entitlementPreview")?.let { name ->
            EntitlementPreview.entries.firstOrNull { it.name == name }?.let { graph.proAccess.previewMode = it }
        }
        setContent {
            CompositionLocalProvider(
                LocalAppGraph provides graph,
                com.wagerproof.app.features.agents.components.LocalPreviewResearch provides
                    androidx.compose.runtime.remember { previewResearch() },
            ) {
                WagerproofTheme {
                    VisualScenarioHost(scenario)
                }
            }
        }
    }

    companion object {
        const val EXTRA_SCENARIO = "scenario"

        /** `--es props "wagerproof://props?sport=nfl"` opens a props link on Home. */
        const val EXTRA_PROPS = "props"
    }
}

@Composable
private fun VisualScenarioHost(scenario: VisualScenario) {
    val graph = appGraph()
    val navigator = remember { AppNavigator(TabBackStacks(), graph.mainTab) }
    val density = LocalDensity.current
    val safeInsets = WindowInsets.safeDrawing
    val detailTopInset = with(density) { safeInsets.getTop(density).toDp() } + 44.dp
    val detailBottomInset = with(density) { safeInsets.getBottom(density).toDp() } + 24.dp
    CompositionLocalProvider(LocalAppNavigator provides navigator) {
        Box(
            Modifier
                .fillMaxSize()
                .background(AppColors.appSurface)
                .testTag("visual-regression-root"),
        ) {
            when (scenario.surface) {
                VisualSurface.Auth -> AuthGateScreen()
                VisualSurface.Home, VisualSurface.Props -> {
                    com.wagerproof.app.nav.MainScaffold()
                    if (scenario.slug == "home-recap") RecapFixture(graph)
                    if (scenario.slug == "home-arrival") {
                        // A delayed batch exercises the same join and animation as an
                        // app-open completion, without invoking the generation endpoint.
                        androidx.compose.runtime.LaunchedEffect(Unit) {
                            val tickets = graph.homeFeed.agentPicks
                            graph.homeFeed.debugSet(emptyList())
                            graph.agentActivity.setFollowing(true, "visual-a1")
                            kotlinx.coroutines.delay(4500)
                            graph.agentActivity.setFollowing(false, "visual-a1")
                            graph.homeFeed.debugSet(tickets.map {
                                if (it.gameId == "1") it.copy(reasoningText = "The model makes Boston a 10.5-point favorite.") else it
                            })
                        }
                    }
                }
                VisualSurface.Games -> GamesScreen()
                VisualSurface.Agents -> CompositionLocalProvider(LocalAgentForms provides VisualFixtures.forms) {
                    AgentsScreen(Modifier.safeDrawingPadding())
                }
                VisualSurface.Outliers -> OutliersScreen()
                VisualSurface.Search -> SearchScreen()
                VisualSurface.NflGame -> NFLGameDetailPage(VisualFixtures.nfl, detailTopInset, detailBottomInset)
                VisualSurface.CfbGame -> CFBGameDetailPage(VisualFixtures.cfb, detailTopInset, detailBottomInset)
                VisualSurface.NbaGame -> NBAGameDetailPage(VisualFixtures.nba, detailTopInset, detailBottomInset)
                VisualSurface.NcaabGame -> NCAABGameDetailPage(VisualFixtures.ncaab, detailTopInset, detailBottomInset)
                VisualSurface.MlbGame -> MLBGameDetailPage(
                    game = VisualFixtures.mlb,
                    topInset = detailTopInset,
                    bottomInset = detailBottomInset,
                    trendsStore = remember { MLBBettingTrendsStore() },
                    f5Store = remember { MLBF5SplitsStore() },
                    propsStore = graph.props,
                    accuracyStore = remember { MLBBucketAccuracyStore() },
                    regressionStore = remember { MLBRegressionReportStore() },
                    onSelectProp = {},
                )
                VisualSurface.MlbProp -> PlayerPropDetailScreen(PropsFixtures.sampleSelection, onBack = {})
                VisualSurface.NflProp -> NflPropDetailScreen(VisualFixtures.nflPropSelection, onBack = {})
                VisualSurface.Onboarding -> OnboardingPreview(scenario.slug)
                VisualSurface.AgentMotion -> AgentMotionBoard(scenario.slug.substringAfterLast('-').toIntOrNull())
                VisualSurface.AgentOwner -> {
                    AgentDetailScreen("visual-owner-agent", isPublic = false)
                    if (scenario.slug == "agent-first-picks") {
                        // No generation endpoint is called. The existing fixture blocks submissions.
                        androidx.compose.runtime.LaunchedEffect(Unit) {
                            kotlinx.coroutines.delay(2600)
                            seedAgentDetail(graph, public = false, working = true, empty = false, firstRun = true)
                            kotlinx.coroutines.delay(4500)
                            seedAgentDetail(graph, public = false, working = false, empty = false, firstRun = true)
                        }
                    }
                    if (scenario.slug == "agent-owner-reveal") {
                        androidx.compose.runtime.LaunchedEffect(Unit) {
                            kotlinx.coroutines.delay(3500)
                            seedAgentDetail(graph, public = false, working = false, empty = false)
                        }
                    }
                }
                VisualSurface.AgentPublic -> AgentDetailScreen("visual-public-agent", isPublic = true)
                VisualSurface.AgentCreate -> AgentCreateScreen()
                VisualSurface.AgentSettings -> AgentSettingsScreen("visual-owner-agent")
                VisualSurface.Chat -> WagerBotChatScreen(onDismiss = {}, onOpenSettings = {})
                VisualSurface.Settings -> if (scenario.slug == "watchlist-coverage") {
                    val picks = remember {
                        val home = SavedPick("nba|1", "NBA", "Boston -3.5", "BOS @ MIA", "spread", "away",
                            -3.5, null, "2099-01-01", null, -110)
                        listOf(home, home.copy(game = "nba|2", title = "Denver +2.5", matchup = "DEN @ LAL", line = 2.5))
                    }
                    Box(Modifier.safeDrawingPadding()) {
                        EstimatePanel(graph.watchlist("coverage-preview"), WatchlistEstimate(picks), picks) { _, game ->
                            if (game == "1") listOf(BetslipLinkRow("draftkings", market = "spreads", selection = "away",
                                point = -4.5, price = -105, link = "https://example.invalid", sid = "1")) else emptyList()
                        }
                    }
                } else if (scenario.slug == "release-tour") {
                    com.wagerproof.app.nav.WhatsNew {}
                } else if (scenario.slug == "widget-export") {
                    WidgetPreviewExport()
                } else if (scenario.slug == "widget-gallery") {
                    com.wagerproof.app.features.settings.WidgetHelpScreen(onDismiss = {}, modifier = Modifier.safeDrawingPadding())
                } else SettingsScreen(onDismiss = {})
                VisualSurface.Paywall -> PaywallScreen(onDismiss = {})
            }
        }
    }
}

private object VisualFixtureSeeder {
    fun seed(graph: com.wagerproof.app.AppGraph, scenario: VisualScenario, props: String?) {
        graph.adminMode.debugSet(isAdmin = false)
        graph.revenueCat.debugSet(
            status = if (scenario.locked) RevenueCatStore.EntitlementStatus.Denied else RevenueCatStore.EntitlementStatus.Granted,
            subscriptionType = if (scenario.locked) null else "visual-pro",
            isLoading = false,
        )
        // Fixture hosts read their slate from memory; Home starts no request.
        graph.homeFeed.isFixture = true
        when (scenario.surface) {
            VisualSurface.Home, VisualSurface.Props -> {
                // Only tiered plans gate props; the legacy free plan never did.
                if (scenario.locked) graph.proAccess.previewMode = com.wagerproof.core.models.EntitlementPreview.STANDARD
                HomeFeedFixtures.seed(graph, scenario)
                // Let the full navigation host exercise the roster-to-detail transition offline.
                graph.agentsLeaderboard.debugSet(VisualFixtures.leaderboard)
                graph.topAgentPicks.debugSet(VisualFixtures.topPicks)
                graph.agents.agents.forEach { row ->
                    seedAgentDetail(graph, public = false, working = false, empty = false, rosterId = row.id)
                }
                // A real link, parsed the way MainActivity does it.
                val link = props ?: if (scenario.surface == VisualSurface.Props) "wagerproof://props" else null
                link?.let { DeepLinkRoute.fromUri(Uri.parse(it)) }?.let(graph.mainTab::apply)
            }
            VisualSurface.Games -> graph.games.debugSet(
                nfl = if (scenario.state == VisualState.Loaded) listOf(VisualFixtures.nfl) else emptyList(),
                cfb = if (scenario.state == VisualState.Loaded) listOf(VisualFixtures.cfb) else emptyList(),
                nba = if (scenario.state == VisualState.Loaded) listOf(VisualFixtures.nba) else emptyList(),
                ncaab = if (scenario.state == VisualState.Loaded) listOf(VisualFixtures.ncaab) else emptyList(),
                mlb = if (scenario.state == VisualState.Loaded) listOf(VisualFixtures.mlb) else emptyList(),
                sport = GamesStore.Sport.mlb,
                state = scenario.loadState,
            )
            VisualSurface.Agents -> {
                graph.mainTab.selected = MainTabStore.Tab.Agents
                graph.agentsLeaderboard.debugSet(VisualFixtures.leaderboard)
                graph.topAgentPicks.debugSet(VisualFixtures.topPicks)
                graph.agents.debugSet(
                    agents = if (scenario.state == VisualState.Loaded) VisualFixtures.agents else emptyList(),
                    state = scenario.loadState,
                )
            }
            VisualSurface.AgentPublic, VisualSurface.AgentOwner, VisualSurface.AgentSettings -> {
                graph.mainTab.selected = MainTabStore.Tab.Agents
                seedAgentDetail(
                    graph, public = scenario.surface == VisualSurface.AgentPublic,
                    working = scenario.state == VisualState.Loading, empty = scenario.state == VisualState.Empty,
                    firstRun = scenario.slug == "agent-first-picks",
                )
            }
            VisualSurface.Outliers -> if (scenario.state == VisualState.Loaded) {
                val game = OutliersTrendsGame("qa", 2026, 16, "DET", "MIN", "Detroit Lions", "Minnesota Vikings",
                    3.5, 47.5, "2026-12-28T21:25:00Z", null, null)
                val team = OutliersTrendsCard("spread", game.id, game.label, OutliersTrendsSubjectKind.TEAM, "Detroit Lions",
                    null, "DET", null, "spread", "Spread", 0.8, 10, null,
                    bettingLines = listOf(OutliersTrendsBettingLine("spread", "Spread", "-3.5", "-110", "FanDuel")),
                    rows = listOf(OutliersTrendsCardRow("1", "Covered 8 of last 10 on the road", null, 0.8, 10)))
                val player = team.copy(id = "yards", subjectKind = OutliersTrendsSubjectKind.PLAYER,
                    subjectName = "Amon-Ra St. Brown", subjectDetail = "DET · WR", playerId = "qa",
                    marketKey = "player_reception_yds", betTypeLabel = "Receiving Yards",
                    bettingLines = listOf(OutliersTrendsBettingLine("over", "Over", "72.5", "-110")),
                    rows = listOf(OutliersTrendsCardRow("2", "Over in 8 of last 10 games", null, 0.8, 10)))
                val total = team.copy(id = "total", marketKey = "total", betTypeLabel = "Total", bettingLines = emptyList(),
                    rows = listOf(OutliersTrendsCardRow("3", "Under in 8 of last 10 games", null, 0.8, 10)))
                graph.outliersTrends.debugSet(listOf(game), listOf(team, player, total))
                fun leg(teamName: String, code: String, matchup: String) = ParlayLeg(
                    kind = ParlayLeg.Kind.TEAM, sport = ParlaySport.NFL, category = ParlayGodCategory.RECENT_FORM,
                    gameKey = matchup, matchupLabel = matchup, gameTimeEt = null, subject = teamName,
                    teamAbbr = code, playerId = null, betText = "$code ML", odds = -110,
                    evidence = "Won 5 straight games", streakN = 5, marketKey = "ml", backedTeamAbbr = code,
                )
                graph.parlayGod.debugSetPool(listOf(
                    leg("Detroit Lions", "DET", "DET @ MIN"), leg("Buffalo Bills", "BUF", "KC @ BUF"),
                    leg("Los Angeles Rams", "LAR", "SF @ LAR").copy(
                        marketKey = "spread", betText = "LAR −2.5", evidence = "Covered 5 straight games",
                    ),
                ))
            }
            VisualSurface.Search -> {
                graph.games.debugSet(
                    nba = if (scenario.state == VisualState.Loaded) listOf(VisualFixtures.nba) else emptyList(),
                    sport = GamesStore.Sport.nba,
                    state = scenario.loadState,
                )
                if (scenario.state == VisualState.Loaded && scenario.slug != "agent-search") {
                    HomeFeedFixtures.seed(graph, scenario)
                    val points = NbaSlateProp(
                        athleteId = "3112335", playerName = "Nikola Jokić", team = "DEN", opponent = "LAL",
                        awayAbbr = "DEN", homeAbbr = "LAL", market = "player_points", marketLabel = "Points",
                        line = 27.5, overPrice = -110.0, underPrice = -115.0,
                    )
                    graph.homeFeed.debugSet(graph.homeFeed.agentPicks, listOf(
                        points,
                        points.copy(market = "player_rebounds", marketLabel = "Rebounds", line = 11.5),
                        points.copy(market = "player_assists", marketLabel = "Assists", line = 9.5),
                        points.copy(market = "player_threes", marketLabel = "Threes", line = 1.5),
                    ))
                    props?.let { graph.search.applyRecent(it) }
                }
                if (scenario.slug == "agent-search") {
                    graph.agents.debugSet(VisualFixtures.agents)
                    graph.search.debugSetPublicAgents(VisualFixtures.leaderboard)
                    graph.search.browseScope = com.wagerproof.core.stores.SearchStore.SearchScope.Agents
                }
                graph.search.debugSetRecent(if (scenario.state == VisualState.Loaded) listOf("Lakers", "Josh Allen") else emptyList())
            }
            else -> Unit
        }
    }
}

private val VisualScenario.loadState: LoadState
    get() = when (state) {
        VisualState.Loaded, VisualState.Empty -> LoadState.Loaded
        VisualState.Loading -> LoadState.Loading
    }
