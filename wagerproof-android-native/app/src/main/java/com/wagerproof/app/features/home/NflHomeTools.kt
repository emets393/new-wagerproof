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
import androidx.compose.material3.FilterChip
import androidx.compose.material3.HorizontalDivider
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
import androidx.compose.material3.OutlinedTextField
import androidx.compose.runtime.key
import androidx.compose.ui.Alignment
import androidx.compose.ui.text.style.TextAlign
import com.wagerproof.core.design.components.AppModalBottomSheet
import java.util.Locale

private fun String.readable() = removePrefix("player_").replace('_', ' ').replaceFirstChar { it.uppercaseChar() }

private fun formatMetric(metric: String?, value: Double?): String {
    if (value == null || !value.isFinite()) return "—"
    return when (metric) {
        "cpoe", "pressure_oe" -> String.format(Locale.US, "%+.1f pp", value * 100)
        "mtf_per_att", "yac_per_att", "yoe_per_target", "targets_per_route" -> String.format(Locale.US, "%.2f", value)
        else -> String.format(Locale.US, "%.1f%%", value * 100)
    }
}

@Composable
internal fun NflHomeTools(cheat: List<NflCheatEntry>) {
    val tables = remember(cheat) { cheat.filter { !it.tableKey.isNullOrBlank() }.groupBy { it.tableKey.orEmpty() }.toSortedMap() }
    if (tables.isEmpty()) return
    var open by remember { mutableStateOf(false) }
    Column(Modifier.fillMaxWidth().padding(horizontal = 16.dp, vertical = 8.dp)
        .clip(RoundedCornerShape(15.dp)).background(AppColors.appSurfaceElevated)
        .clickable { open = true }.padding(14.dp)) {
        Text("NFL cheat sheet", color = AppColors.appTextPrimary, fontSize = 14.sp, fontWeight = FontWeight.SemiBold)
        Text("${tables.size} matchup tables", color = AppColors.appTextSecondary, fontSize = 12.sp)
    }
    if (!open) return
    AppModalBottomSheet(onDismissRequest = { open = false }) {
        Column(Modifier.fillMaxWidth().padding(horizontal = 16.dp)) {
            Text("NFL cheat sheet", fontSize = 21.sp, fontWeight = FontWeight.Bold)
            var table by remember(tables) { mutableStateOf(tables.firstKey()) }
            var query by remember { mutableStateOf("") }
            OutlinedTextField(query, { query = it }, Modifier.fillMaxWidth(), singleLine = true,
                placeholder = { Text("Find a player, team or opponent") })
            LazyRow(horizontalArrangement = Arrangement.spacedBy(8.dp)) {
                items(tables.keys.toList()) { name -> FilterChip(table == name, { table = name }, { Text(name.readable()) }) }
            }
            key(table) { MatchupTable(tables.getValue(table), query.trim()) }
        }
    }
}

private data class Matchup(val name: String, val detail: String, val stats: Map<String, Triple<String, Double, Double>>)

@Composable
private fun MatchupTable(entries: List<NflCheatEntry>, query: String) {
    val rows = remember(entries) {
        entries.map { entry ->
            val teams = listOfNotNull(entry.team, entry.opponent?.let { "vs $it" }).joinToString(" ")
            val name = entry.playerName ?: teams
            val detail = listOfNotNull(teams.takeIf { it != name }, entry.side?.readable(), entry.headline).joinToString(" · ")
            Matchup(name, detail, entry.comparisons().associateBy { it.first })
        }
    }
    val metrics = remember(rows) { rows.flatMap { it.stats.keys }.distinct() }
    var metric by remember(metrics) { mutableStateOf(metrics.firstOrNull()) }
    var column by remember { mutableStateOf(1) }
    var descending by remember { mutableStateOf(true) }
    LazyRow(horizontalArrangement = Arrangement.spacedBy(8.dp)) {
        items(metrics) { name -> FilterChip(metric == name, { metric = name }, { Text(name.readable()) }) }
    }
    val visible = remember(rows, query, metric, column, descending) {
        val filtered = rows.filter { it.name.contains(query, true) || it.detail.contains(query, true) }
        if (column == 0) filtered.sortedBy { it.name.lowercase() }.let { if (descending) it.reversed() else it }
        else filtered.sortedBy {
            val stat = it.stats[metric]
            val value = if (column == 1) stat?.second else stat?.third
            if (value == null) Double.POSITIVE_INFINITY else if (descending) -value else value
        }
    }
    Row(Modifier.fillMaxWidth().background(AppColors.appSurfaceMuted), verticalAlignment = Alignment.CenterVertically) {
        listOf("Matchup", "Actual", "League").forEachIndexed { index, label ->
            val arrow = if (index != column) "" else if (descending) " ↓" else " ↑"
            Text(label + arrow, Modifier.weight(if (index == 0) 1.7f else 1f)
                .clickable { descending = if (column == index) !descending else index != 0; column = index }
                .padding(vertical = 12.dp, horizontal = 4.dp),
                textAlign = if (index == 0) TextAlign.Start else TextAlign.End, fontSize = 13.sp, fontWeight = FontWeight.Bold)
        }
    }
    if (visible.isEmpty()) Text("No matching rows", Modifier.padding(vertical = 16.dp))
    key(query, metric, column, descending) {
        LazyColumn(Modifier.heightIn(max = 520.dp)) {
            items(visible) { row ->
                val stat = row.stats[metric]
                Row(Modifier.fillMaxWidth().padding(vertical = 10.dp), verticalAlignment = Alignment.CenterVertically) {
                    Column(Modifier.weight(1.7f).padding(horizontal = 4.dp)) {
                        Text(row.name, fontSize = 14.sp, fontWeight = FontWeight.SemiBold)
                        if (row.detail.isNotEmpty()) Text(row.detail, fontSize = 12.sp, lineHeight = 16.sp, color = AppColors.appTextSecondary)
                    }
                    Text(formatMetric(metric, stat?.second), Modifier.weight(1f).padding(horizontal = 4.dp),
                        textAlign = TextAlign.End, fontSize = 14.sp, fontWeight = FontWeight.SemiBold)
                    Text(formatMetric(metric, stat?.third), Modifier.weight(1f).padding(horizontal = 4.dp),
                        textAlign = TextAlign.End, fontSize = 14.sp, color = AppColors.appTextSecondary)
                }
                HorizontalDivider(color = AppColors.appBorder)
            }
        }
    }
}
