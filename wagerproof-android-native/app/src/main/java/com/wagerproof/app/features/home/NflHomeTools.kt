package com.wagerproof.app.features.home

import androidx.compose.foundation.background
import androidx.compose.foundation.clickable
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.heightIn
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.lazy.LazyColumn
import androidx.compose.foundation.lazy.LazyRow
import androidx.compose.foundation.lazy.items
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.material3.ExperimentalMaterial3Api
import androidx.compose.material3.FilterChip
import androidx.compose.material3.HorizontalDivider
import androidx.compose.material3.ModalBottomSheet
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.setValue
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import com.wagerproof.core.design.tokens.AppColors
import com.wagerproof.core.models.NflCheatEntry
import com.wagerproof.core.models.NflSpotlight
import com.wagerproof.core.stores.homefeed.HomeFeedFormat
import java.util.Locale

private enum class Report(val label: String) {
    Matchups("NFL cheat sheet"), Record("Spotlight record"),
}

private fun String.readable() = removePrefix("player_").replace('_', ' ').replaceFirstChar { it.uppercaseChar() }

private fun List<NflSpotlight>.summary(): String {
    val wins = count { it.result.equals("win", true) }
    val losses = count { it.result.equals("loss", true) }
    val pushes = size - wins - losses
    val units = if (all { it.units != null }) String.format(Locale.US, " · %+.2fu", sumOf { it.units ?: 0.0 }) else ""
    return "$wins–$losses" + (if (pushes > 0) "–$pushes" else "") + units
}

/** Share the same report snapshots between the banner and the drill-down. */
@OptIn(ExperimentalMaterial3Api::class)
@Composable
internal fun NflHomeTools(cheat: List<NflCheatEntry>, record: List<NflSpotlight>) {
    var report by remember { mutableStateOf<Report?>(null) }
    val tables = remember(cheat) { cheat.filter { !it.tableKey.isNullOrBlank() }.groupBy { it.tableKey.orEmpty() }.toSortedMap() }
    if (tables.isEmpty() && record.isEmpty()) return
    Row(Modifier.fillMaxWidth().padding(horizontal = 16.dp, vertical = 8.dp), horizontalArrangement = Arrangement.spacedBy(8.dp)) {
        for (item in Report.entries) {
            if (item == Report.Record && record.isEmpty() || item == Report.Matchups && tables.isEmpty()) continue
            Column(Modifier.weight(1f).clip(RoundedCornerShape(15.dp)).background(AppColors.appSurfaceElevated)
                .clickable { report = item }.padding(14.dp)) {
                Text(item.label, color = AppColors.appTextPrimary, fontSize = 14.sp, fontWeight = FontWeight.SemiBold)
                Text(if (item == Report.Record) record.summary() else "${tables.size} matchup tables",
                    color = AppColors.appTextSecondary, fontSize = 12.sp)
            }
        }
    }
    val selected = report ?: return
    ModalBottomSheet(onDismissRequest = { report = null }, containerColor = AppColors.appSurface) {
        Column(Modifier.fillMaxWidth().padding(horizontal = 18.dp)) {
            Text(selected.label, color = AppColors.appTextPrimary, fontSize = 21.sp, fontWeight = FontWeight.Bold)
            if (selected == Report.Record) {
                val markets = remember(record) { record.groupBy { it.label ?: it.market.readable() }.toSortedMap() }
                var market by remember(record) { mutableStateOf<String?>(null) }
                val entries = markets[market] ?: record
                LazyRow(horizontalArrangement = Arrangement.spacedBy(8.dp)) {
                    item { FilterChip(market == null, { market = null }, { Text("All") }) }
                    items(markets.keys.toList()) { key -> FilterChip(market == key, { market = key }, { Text(key) }) }
                }
                Text("${entries.summary()} · ${entries.size} graded", color = AppColors.appTextSecondary)
                LazyColumn(Modifier.heightIn(max = 520.dp)) {
                    items(entries) { pick ->
                        val line = listOfNotNull(pick.side?.readable(), pick.line?.let(HomeFeedFormat::number), pick.label ?: pick.market.readable()).joinToString(" ")
                        Entry(pick.playerName ?: pick.playerId, "${pick.season} W${pick.week} · $line") {
                            Text(listOfNotNull(pick.result?.readable(), pick.actual?.let { "Actual ${HomeFeedFormat.number(it)}" }).joinToString(" · "),
                                color = AppColors.appTextPrimary, fontSize = 14.sp)
                        }
                    }
                }
            } else if (tables.isNotEmpty()) {
                var table by remember(tables) { mutableStateOf(tables.firstKey()) }
                LazyRow(horizontalArrangement = Arrangement.spacedBy(8.dp)) {
                    items(tables.keys.toList()) { key -> FilterChip(table == key, { table = key }, { Text(key.readable()) }) }
                }
                LazyColumn(Modifier.heightIn(max = 520.dp)) {
                    items(tables[table].orEmpty()) { row ->
                        Entry(listOfNotNull(row.playerName, row.team, row.opponent?.let { "vs $it" }).joinToString(" "), row.headline ?: row.side.orEmpty().readable()) {
                            for ((key, value, league) in row.comparisons()) {
                                Text(String.format(Locale.US, "%s  %.3f · League %.3f", key.readable(), value, league),
                                    color = AppColors.appTextSecondary, fontSize = 13.sp)
                            }
                        }
                    }
                }
            }
        }
    }
}

@Composable
private fun Entry(title: String, subtitle: String, content: @Composable () -> Unit) {
    Column(Modifier.padding(vertical = 14.dp), verticalArrangement = Arrangement.spacedBy(4.dp)) {
        Text(title, color = AppColors.appTextPrimary, fontWeight = FontWeight.SemiBold)
        Text(subtitle, color = AppColors.appTextSecondary, fontSize = 13.sp)
        content()
    }
    HorizontalDivider(color = AppColors.appBorder)
}
