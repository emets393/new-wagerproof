package com.wagerproof.app.features.analytics

import androidx.compose.foundation.background
import androidx.compose.foundation.border
import androidx.compose.foundation.clickable
import androidx.compose.foundation.horizontalScroll
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.ColumnScope
import androidx.compose.foundation.layout.IntrinsicSize
import androidx.compose.foundation.layout.PaddingValues
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.Spacer
import androidx.compose.foundation.layout.fillMaxHeight
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.height
import androidx.compose.foundation.layout.heightIn
import androidx.compose.foundation.layout.navigationBarsPadding
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.layout.width
import androidx.compose.foundation.lazy.LazyColumn
import androidx.compose.foundation.lazy.LazyListScope
import androidx.compose.foundation.lazy.items
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.selection.selectable
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.foundation.text.BasicTextField
import androidx.compose.foundation.verticalScroll
import androidx.compose.material3.CircularProgressIndicator
import androidx.compose.material3.Icon
import androidx.compose.material3.Text
import androidx.compose.material3.TextButton
import androidx.compose.runtime.Composable
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableIntStateOf
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.saveable.rememberSaveable
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.graphics.SolidColor
import androidx.compose.ui.platform.testTag
import androidx.compose.ui.semantics.Role
import androidx.compose.ui.semantics.contentDescription
import androidx.compose.ui.semantics.heading
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.text.TextStyle
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import com.wagerproof.app.features.chat.WagerBotMarkdownText
import com.wagerproof.app.features.gamecards.GameCardTeamAvatar
import com.wagerproof.core.design.components.AppModalBottomSheet
import com.wagerproof.core.design.components.liquidGlassCapsule
import com.wagerproof.core.design.icons.AppIcon
import com.wagerproof.core.design.tokens.AppColors
import com.wagerproof.core.models.FootballRecordSplit
import com.wagerproof.core.models.FootballRegressionCopy
import com.wagerproof.core.models.FootballRegressionPayload
import com.wagerproof.core.models.FootballSignalDef
import com.wagerproof.core.models.FootballSignalRow
import com.wagerproof.core.models.FootballStoryline
import com.wagerproof.core.models.FootballUpcomingFlag
import com.wagerproof.core.services.FootballReportService
import kotlinx.coroutines.CancellationException
import java.time.OffsetDateTime
import java.time.ZoneId
import java.time.format.DateTimeFormatter
import java.util.Locale

private val CardShape = RoundedCornerShape(16.dp)
private val TileShape = RoundedCornerShape(14.dp)

/** iOS `FootballRegressionReportView`: signals, model splits and the week's storylines. */
@Composable
internal fun FootballReportScreen(
    sport: String, modifier: Modifier = Modifier, load: suspend (String) -> FootballRegressionPayload? = FootballReportService::load,
) {
    var retry by remember(sport) { mutableIntStateOf(0) }
    var payload by remember(sport) { mutableStateOf<FootballRegressionPayload?>(null) }
    var loading by remember(sport) { mutableStateOf(true) }
    var failed by remember(sport) { mutableStateOf(false) }
    var edgeMarket by rememberSaveable(sport) { mutableStateOf("fg_spread") }
    var teamMarket by rememberSaveable(sport) { mutableStateOf("fg_spread") }
    var teamQuery by rememberSaveable(sport) { mutableStateOf("") }
    var showAllTeams by rememberSaveable(sport) { mutableStateOf(false) }
    var selected by remember(sport) { mutableStateOf<FootballSignalRow?>(null) }
    val league = if (sport == "nfl") "NFL" else "College Football"

    LaunchedEffect(sport, retry) {
        loading = true
        failed = false
        try {
            payload = load(sport)
        } catch (e: CancellationException) {
            throw e
        } catch (_: Exception) {
            failed = true
        }
        loading = false
    }

    val data = payload
    LazyColumn(
        modifier.fillMaxSize().background(AppColors.appSurface).testTag("football.report"),
        contentPadding = PaddingValues(start = 16.dp, end = 16.dp, top = 8.dp, bottom = 120.dp),
        verticalArrangement = Arrangement.spacedBy(10.dp),
    ) {
        if (data == null) {
            item {
                Column(Modifier.fillMaxWidth().padding(vertical = 40.dp), horizontalAlignment = Alignment.CenterHorizontally, verticalArrangement = Arrangement.spacedBy(12.dp)) {
                    if (loading) CircularProgressIndicator(color = AppColors.appPrimary)
                    Text(
                        when {
                            loading -> "Loading the $league report"
                            failed -> "The $league report didn’t load."
                            else -> "🏈 The $league regression report opens with the first slate of the week."
                        },
                        color = AppColors.appTextMuted, fontSize = 15.sp, lineHeight = 20.sp, fontWeight = FontWeight.SemiBold,
                    )
                    if (failed) TextButton({ retry++ }) { Text("Try again", color = AppColors.appPrimary) }
                }
            }
            return@LazyColumn
        }
        val report = data.report
        item(key = "header") { ReportHeader(league, data) }
        if (data.incomplete || failed) {
            item(key = "incomplete") {
                Row(verticalAlignment = Alignment.CenterVertically) {
                    Text("Some sections didn’t load.", color = AppColors.appTextSecondary, fontSize = 13.sp, modifier = Modifier.weight(1f))
                    TextButton({ retry++ }, enabled = !loading) { Text("Try again", color = AppColors.appPrimary) }
                }
            }
        }

        item(key = "signals") {
            SectionTitle("Signal record")
            Note(if (data.signals.isEmpty()) "No graded signals yet." else "Graded picks this season. Tap a signal for what it means.")
        }
        items(data.signals, key = { "signal-${it.key}" }) { row -> SignalCard(row, data.definitions[row.key]?.name ?: row.key) { selected = row } }

        item(key = "record") {
            SectionTitle("Model record")
            if (report.modelRecord.isEmpty()) Note("The model record lands with the first graded week.")
            Pairs(report.modelRecord) { row ->
                Text(row.label, color = AppColors.appTextMuted, fontSize = 12.sp, fontWeight = FontWeight.SemiBold)
                Text("${row.wins}-${row.losses}-${row.pushes}", color = AppColors.appTextPrimary, fontSize = 18.sp, fontWeight = FontWeight.Bold)
                row.roiUnits?.let { Text(signed(it, " u"), color = signColor(it), fontSize = 12.sp, fontWeight = FontWeight.Bold) }
            }
        }

        val edges = data.splits.filter { it.scope == "edge" }
        val teams = data.splits.filter { it.scope == "team" }
        if (data.splits.isEmpty()) {
            item(key = "splits") {
                SectionTitle("Model splits")
                Note(
                    when {
                        !data.signedIn -> "Sign in to load the edge buckets and team splits."
                        data.incomplete -> "The edge buckets and team splits didn’t load."
                        else -> "No graded splits yet."
                    },
                )
            }
        }
        if (edges.isNotEmpty()) item(key = "edges") { EdgeBuckets(edges, edgeMarket) { edgeMarket = it } }
        if (teams.isNotEmpty()) {
            teamSplits(sport, teams, teamMarket, teamQuery, showAllTeams, { teamMarket = it; showAllTeams = false }, { teamQuery = it }) { showAllTeams = true }
        }

        if (report.comingSoon.isNotEmpty()) {
            item(key = "soon") {
                SectionTitle("Still coming")
                report.comingSoon.forEach { Body("${it.emoji} ${it.label} — ${it.note}", 13) }
            }
        }
        if (report.digest.isNotEmpty()) {
            item(key = "digest") {
                SectionTitle("Today’s update" + report.digestDate?.let { " · $it" }.orEmpty())
                report.digest.forEach { Body("${if (it.isNew) "New" else "Updated"} · ${it.title}", 13) }
            }
        }
        report.narrative?.takeIf { it.isNotBlank() }?.let {
            item(key = "read") {
                SectionTitle("The AI read")
                WagerBotMarkdownText(it)
            }
        }
        data.storyGroups.forEach { (family, rows) ->
            val meta = FootballRegressionCopy.family(family)
            item(key = "family-$family") {
                Text(
                    if (family == "matchups") "Featured matchups" else "${meta.emoji} ${meta.label}",
                    color = AppColors.appTextPrimary, fontSize = 18.sp, fontWeight = FontWeight.Bold,
                    modifier = Modifier.padding(top = 8.dp).semantics { heading() },
                )
            }
            items(rows, key = { "story-${it.id}-${it.title}" }) { StoryCard(sport, it) }
        }
    }

    selected?.let { row ->
        AppModalBottomSheet(onDismissRequest = { selected = null }) {
            SignalDetails(row, data?.definitions?.get(row.key), data?.upcoming?.get(row.key).orEmpty())
        }
    }
}

@Composable
private fun ReportHeader(league: String, data: FootballRegressionPayload) {
    Column(verticalArrangement = Arrangement.spacedBy(8.dp)) {
        Text(
            "$league · Week ${data.report.week} · ${data.report.season}", color = AppColors.appTextPrimary,
            fontSize = 22.sp, lineHeight = 28.sp, fontWeight = FontWeight.Black, modifier = Modifier.semantics { heading() },
        )
        Text("${data.report.games} games · ${data.storylines.size} live storylines", color = AppColors.appTextMuted, fontSize = 13.sp, fontWeight = FontWeight.SemiBold)
        Row(Modifier.horizontalScroll(rememberScrollState()), horizontalArrangement = Arrangement.spacedBy(6.dp)) {
            data.report.topFamilies.forEach { key ->
                val meta = FootballRegressionCopy.family(key)
                Text(
                    "${meta.emoji} ${meta.label}", color = Color(meta.color), fontSize = 11.sp, fontWeight = FontWeight.Bold,
                    modifier = Modifier.background(Color(meta.color).copy(alpha = 0.15f), CircleShape).padding(horizontal = 8.dp, vertical = 4.dp),
                )
            }
        }
        Text("Nothing here is a pick.", color = AppColors.appTextMuted, fontSize = 12.sp, fontWeight = FontWeight.SemiBold)
    }
}

@Composable
private fun SignalCard(row: FootballSignalRow, name: String, onTap: () -> Unit) {
    Column(
        Modifier.fillMaxWidth().clip(CardShape).background(AppColors.appSurfaceElevated).border(1.dp, AppColors.appBorder.copy(alpha = 0.55f), CardShape)
            .clickable(role = Role.Button, onClickLabel = "Explain this signal", onClick = onTap).padding(12.dp),
        verticalArrangement = Arrangement.spacedBy(10.dp),
    ) {
        Row(verticalAlignment = Alignment.CenterVertically) {
            Text(name, color = AppColors.appTextPrimary, fontSize = 15.sp, lineHeight = 20.sp, fontWeight = FontWeight.Bold, modifier = Modifier.weight(1f))
            Icon(AppIcon.CHEVRON_RIGHT.imageVector, contentDescription = null, tint = AppColors.appTextMuted, modifier = Modifier.size(16.dp))
        }
        SignalMeter(row)
        Row(Modifier.horizontalScroll(rememberScrollState()), horizontalArrangement = Arrangement.spacedBy(6.dp)) {
            MetricPill("Record", FootballRegressionCopy.record(row.wins, row.losses, row.pushes), recordColor(row.wins, row.losses))
            row.hitRate?.let { MetricPill("Hit", String.format(Locale.US, "%.1f%%", percent(it)), AppColors.appAccentBlue) }
            row.roi?.let { MetricPill("ROI", signed(it * 100, "%"), signColor(it)) }
            MetricPill("N", "${row.n}", AppColors.appTextMuted)
        }
    }
}

@Composable
private fun SignalMeter(row: FootballSignalRow) {
    Row(
        Modifier.fillMaxWidth().height(10.dp).clip(CircleShape)
            .semantics { contentDescription = "${row.wins} wins, ${row.pushes} pushes, ${row.losses} losses" },
        horizontalArrangement = Arrangement.spacedBy(2.dp),
    ) {
        listOf(row.wins to AppColors.appWin, row.pushes to AppColors.appTextMuted.copy(alpha = 0.45f), row.losses to AppColors.appLoss)
            .filter { it.first > 0 }
            .forEach { (count, color) -> Box(Modifier.weight(count.toFloat()).fillMaxHeight().background(color)) }
    }
}

@Composable
private fun SignalDetails(row: FootballSignalRow, def: FootballSignalDef?, live: List<FootballUpcomingFlag>) {
    Column(
        Modifier.fillMaxWidth().verticalScroll(rememberScrollState()).navigationBarsPadding().padding(horizontal = 20.dp).padding(bottom = 24.dp),
        verticalArrangement = Arrangement.spacedBy(12.dp),
    ) {
        Text(def?.name ?: row.key, color = AppColors.appTextPrimary, fontSize = 20.sp, lineHeight = 26.sp, fontWeight = FontWeight.Bold, modifier = Modifier.semantics { heading() })
        def?.oneLiner?.let { Body(it, 16) }
        def?.definition?.let { Text(it, color = AppColors.appTextMuted, fontSize = 15.sp, lineHeight = 21.sp) }
        row.hitRate?.let { Body(String.format(Locale.US, "Hit rate %.0f%%", percent(it)), 13, FontWeight.Bold) }
        SignalMeter(row)
        Text("${row.wins} W · ${row.pushes} P · ${row.losses} L", color = AppColors.appTextMuted, fontSize = 12.sp, fontWeight = FontWeight.SemiBold)
        if (live.isNotEmpty()) {
            Body("On the board now", 15, FontWeight.Bold)
            live.forEach { flag ->
                Row(verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.spacedBy(12.dp)) {
                    Body(flag.pick, 14, FontWeight.SemiBold, Modifier.weight(1f))
                    Text(if (flag.started) "Under way" else kickoffLabel(flag.kickoff), color = AppColors.appTextMuted, fontSize = 12.sp)
                }
            }
        }
    }
}

@Composable
private fun EdgeBuckets(rows: List<FootballRecordSplit>, selection: String, onMarket: (String) -> Unit) {
    val markets = rows.map { it.market }.distinct()
    val market = FootballRegressionCopy.resolvedMarket(selection, markets)
    val meta = FootballRegressionCopy.edge(market)
    val byBucket = rows.filter { it.market == market }.associateBy { it.scopeKey }
    Column {
        SectionTitle("By model edge")
        Note("How the model does when it disagrees with the close.")
        MarketPills(markets, market, "edge", onMarket)
        Note(meta.note)
        Pairs(meta.buckets) { bucket ->
            val row = byBucket[bucket]
            Body("$bucket ${meta.unit}", 13, FontWeight.Bold)
            if (row == null) {
                Text("Not graded", color = AppColors.appTextMuted, fontSize = 13.sp, fontWeight = FontWeight.SemiBold)
            } else {
                Text(FootballRegressionCopy.record(row.wins, row.losses, row.pushes), color = recordColor(row.wins, row.losses), fontSize = 18.sp, fontWeight = FontWeight.Bold)
                row.roiPercent?.let { MetricPill("ROI", signed(it, "%"), signColor(it)) }
            }
        }
    }
}

private fun LazyListScope.teamSplits(
    sport: String, rows: List<FootballRecordSplit>, selection: String, query: String, showAll: Boolean,
    onMarket: (String) -> Unit, onQuery: (String) -> Unit, onShowAll: () -> Unit,
) {
    val markets = rows.map { it.market }.distinct()
    val market = FootballRegressionCopy.resolvedMarket(selection, markets)
    val matched = FootballRegressionCopy.teamRows(rows, market, query)
    val shown = if (query.isBlank() && !showAll) matched.take(TEAM_PREVIEW) else matched
    item(key = "teams") {
        SectionTitle("By team")
        Note("Model record in that team’s games. Team totals are that team’s total only.")
        MarketPills(markets, market, "team", onMarket)
        Row(
            Modifier.fillMaxWidth().height(48.dp).liquidGlassCapsule().padding(horizontal = 14.dp),
            verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.spacedBy(8.dp),
        ) {
            Icon(AppIcon.MAGNIFYINGGLASS.imageVector, contentDescription = null, tint = AppColors.appTextMuted, modifier = Modifier.size(16.dp))
            BasicTextField(
                query, onQuery, Modifier.weight(1f).testTag("football.team.search").semantics { contentDescription = "Search teams" }, singleLine = true,
                textStyle = TextStyle(color = AppColors.appTextPrimary, fontSize = 14.sp, fontWeight = FontWeight.Medium),
                cursorBrush = SolidColor(AppColors.appPrimary),
                decorationBox = { field ->
                    Box {
                        if (query.isEmpty()) Text("Search teams", color = AppColors.appTextMuted, fontSize = 14.sp)
                        field()
                    }
                },
            )
        }
        if (shown.isEmpty()) Note(if (query.isBlank()) "No graded team splits yet." else "No teams match that search.")
    }
    items(shown, key = { "team-${it.scopeKey}" }) { row ->
        Row(
            Modifier.fillMaxWidth().background(AppColors.appSurfaceMuted, TileShape).padding(10.dp),
            verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.spacedBy(8.dp),
        ) {
            GameCardTeamAvatar(sport, row.scopeKey, 22.dp)
            Text(row.scopeKey, color = AppColors.appTextPrimary, fontSize = 14.sp, fontWeight = FontWeight.Bold, maxLines = 1, overflow = TextOverflow.Ellipsis, modifier = Modifier.weight(1f))
            Chip(FootballRegressionCopy.record(row.wins, row.losses, row.pushes), recordColor(row.wins, row.losses))
            row.roiPercent?.let { Chip(signed(it, "%"), signColor(it)) }
        }
    }
    if (query.isBlank() && matched.size > shown.size) {
        item(key = "all-teams") {
            Box(Modifier.fillMaxWidth().height(48.dp).liquidGlassCapsule().clickable(role = Role.Button, onClick = onShowAll), contentAlignment = Alignment.Center) {
                Text("Show all ${matched.size} teams", color = AppColors.appPrimary, fontSize = 13.sp, fontWeight = FontWeight.Bold)
            }
        }
    }
}

@Composable
private fun MarketPills(markets: List<String>, selection: String, tag: String, onPick: (String) -> Unit) {
    Row(Modifier.horizontalScroll(rememberScrollState()), horizontalArrangement = Arrangement.spacedBy(8.dp)) {
        FootballRegressionCopy.orderedMarkets(markets).forEach { market ->
            val on = market == selection
            Box(Modifier.heightIn(min = 48.dp).testTag("football.$tag.$market").selectable(on, role = Role.Button) { onPick(market) }, contentAlignment = Alignment.Center) {
                Box(
                    Modifier.height(36.dp).liquidGlassCapsule().then(if (on) Modifier.border(1.5.dp, AppColors.appPrimary, CircleShape) else Modifier).padding(horizontal = 14.dp),
                    contentAlignment = Alignment.Center,
                ) {
                    Text(FootballRegressionCopy.marketLabel(market), color = if (on) AppColors.appPrimary else AppColors.appTextPrimary, fontSize = 13.sp, fontWeight = FontWeight.Bold)
                }
            }
        }
    }
}

@Composable
private fun StoryCard(sport: String, row: FootballStoryline) {
    val meta = FootballRegressionCopy.family(row.family)
    var open by rememberSaveable(row.id) { mutableStateOf(false) }
    Row(Modifier.fillMaxWidth().height(IntrinsicSize.Min).clip(CardShape).background(AppColors.appSurfaceElevated)) {
        Box(Modifier.width(4.dp).fillMaxHeight().background(Color(meta.color)))
        Column(Modifier.weight(1f).padding(14.dp), verticalArrangement = Arrangement.spacedBy(8.dp)) {
            row.matchup?.takeIf { it.isNotEmpty() }?.let { Matchup(sport, it) }
            Text("${meta.emoji} ${meta.label}", color = Color(meta.color), fontSize = 11.sp, fontWeight = FontWeight.Bold)
            Body(row.title, 16, FontWeight.Bold)
            if (row.body.isNotBlank()) Body(row.body, 14)
            row.full?.takeIf { it.isNotEmpty() }?.let { full ->
                Row(
                    Modifier.fillMaxWidth().heightIn(min = 40.dp).clickable(role = Role.Button, onClickLabel = if (open) "Collapse" else "Expand") { open = !open },
                    verticalAlignment = Alignment.CenterVertically,
                ) {
                    Text("Full rundown", color = AppColors.appPrimary, fontSize = 13.sp, fontWeight = FontWeight.Bold, modifier = Modifier.weight(1f))
                    Icon((if (open) AppIcon.CHEVRON_DOWN else AppIcon.CHEVRON_RIGHT).imageVector, contentDescription = null, tint = AppColors.appPrimary, modifier = Modifier.size(16.dp))
                }
                if (open) WagerBotMarkdownText(full, baseFontSize = 14.sp)
            }
            row.source?.takeIf { it.isNotEmpty() }?.let { Text(it, color = AppColors.appTextMuted, fontSize = 11.sp) }
        }
    }
}

@Composable
private fun Matchup(sport: String, matchup: String) {
    val teams = matchup.split(" @ ")
    Row(verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.spacedBy(6.dp)) {
        if (teams.size != 2) return@Row Body(matchup, 12, FontWeight.SemiBold)
        teams.forEachIndexed { index, team ->
            if (index > 0) Text("@", color = AppColors.appTextMuted, fontSize = 13.sp)
            GameCardTeamAvatar(sport, team, 22.dp)
            Text(team, color = AppColors.appTextPrimary, fontSize = 12.sp, fontWeight = FontWeight.Bold, maxLines = 1, overflow = TextOverflow.Ellipsis, modifier = Modifier.weight(1f, fill = false))
        }
    }
}

/** Two tiles a row, equal heights. */
@Composable
private fun <T> Pairs(rows: List<T>, content: @Composable ColumnScope.(T) -> Unit) {
    Column(Modifier.padding(top = 8.dp), verticalArrangement = Arrangement.spacedBy(8.dp)) {
        rows.chunked(2).forEach { pair ->
            Row(Modifier.height(IntrinsicSize.Min), horizontalArrangement = Arrangement.spacedBy(8.dp)) {
                pair.forEach { row ->
                    Column(
                        Modifier.weight(1f).fillMaxHeight().background(AppColors.appSurfaceMuted, TileShape).padding(12.dp),
                        verticalArrangement = Arrangement.spacedBy(6.dp),
                    ) { content(row) }
                }
                if (pair.size == 1) Spacer(Modifier.weight(1f))
            }
        }
    }
}

@Composable
private fun SectionTitle(title: String) {
    Box(Modifier.padding(top = 8.dp, bottom = 8.dp).heightIn(min = 40.dp).liquidGlassCapsule().padding(horizontal = 12.dp), contentAlignment = Alignment.CenterStart) {
        Text(title, color = AppColors.appTextPrimary, fontSize = 15.sp, fontWeight = FontWeight.Bold, modifier = Modifier.semantics { heading() })
    }
}

@Composable
private fun Note(text: String) = Text(text, color = AppColors.appTextMuted, fontSize = 12.sp, lineHeight = 17.sp, modifier = Modifier.padding(vertical = 4.dp))

@Composable
private fun Body(text: String, size: Int, weight: FontWeight = FontWeight.Normal, modifier: Modifier = Modifier) =
    Text(text, modifier, color = AppColors.appTextPrimary, fontSize = size.sp, lineHeight = (size * 1.4f).sp, fontWeight = weight)

@Composable
private fun MetricPill(title: String, value: String, tint: Color) {
    Column(Modifier.background(tint.copy(alpha = 0.12f), RoundedCornerShape(10.dp)).padding(horizontal = 8.dp, vertical = 5.dp)) {
        Text(title, color = AppColors.appTextMuted, fontSize = 9.sp, lineHeight = 12.sp, fontWeight = FontWeight.Bold)
        Text(value, color = tint, fontSize = 12.sp, lineHeight = 16.sp, fontWeight = FontWeight.Bold, maxLines = 1)
    }
}

@Composable
private fun Chip(text: String, tint: Color) = Text(
    text, color = tint, fontSize = 13.sp, fontWeight = FontWeight.Bold, maxLines = 1,
    modifier = Modifier.background(tint.copy(alpha = 0.12f), CircleShape).padding(horizontal = 8.dp, vertical = 4.dp),
)

private fun recordColor(wins: Int, losses: Int): Color = if (wins > losses) AppColors.appWin else if (wins < losses) AppColors.appLoss else AppColors.appTextMuted
private fun signColor(value: Double): Color = if (value >= 0) AppColors.appWin else AppColors.appLoss
private fun signed(value: Double, suffix: String): String = String.format(Locale.US, "%+.1f", value) + suffix

/** The table holds rates as fractions, with some older rows already in percent. */
private fun percent(rate: Double): Double = if (rate <= 1) rate * 100 else rate

private val KickoffFormat = DateTimeFormatter.ofPattern("EEE, MMM d, h:mm a", Locale.US)
private fun kickoffLabel(raw: String?): String = raw?.let {
    runCatching { OffsetDateTime.parse(it.replace(' ', 'T')).atZoneSameInstant(ZoneId.of("America/New_York")).format(KickoffFormat) + " ET" }.getOrNull()
}.orEmpty()

private const val TEAM_PREVIEW = 12
