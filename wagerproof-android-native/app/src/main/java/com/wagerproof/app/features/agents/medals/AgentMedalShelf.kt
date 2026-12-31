package com.wagerproof.app.features.agents.medals

import androidx.compose.foundation.background
import androidx.compose.foundation.clickable
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.PaddingValues
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.heightIn
import androidx.compose.foundation.layout.navigationBarsPadding
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.layout.width
import androidx.compose.foundation.lazy.LazyRow
import androidx.compose.foundation.lazy.rememberLazyListState
import androidx.compose.foundation.lazy.grid.GridCells
import androidx.compose.foundation.lazy.grid.GridItemSpan
import androidx.compose.foundation.lazy.grid.LazyVerticalGrid
import androidx.compose.foundation.lazy.grid.items
import androidx.compose.foundation.lazy.items
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.foundation.verticalScroll
import androidx.compose.material3.HorizontalDivider
import androidx.compose.material3.Icon
import androidx.compose.material3.Text
import androidx.compose.material3.TextButton
import androidx.compose.runtime.Composable
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.saveable.rememberSaveable
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.alpha
import androidx.compose.ui.draw.clip
import androidx.compose.ui.graphics.ColorFilter
import androidx.compose.ui.graphics.ColorMatrix
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.semantics.Role
import androidx.compose.ui.semantics.heading
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.semantics.stateDescription
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.style.TextAlign
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.Dp
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import coil3.compose.AsyncImage
import com.wagerproof.core.design.components.AppModalBottomSheet
import com.wagerproof.core.design.icons.AppIcon
import com.wagerproof.core.design.tokens.AppColors
import com.wagerproof.core.design.tokens.AppTypography
import com.wagerproof.core.models.AgentBetItem
import com.wagerproof.core.models.AgentMedalAward
import com.wagerproof.core.stores.AgentMedalStore

private val lockedFilter = ColorFilter.colorMatrix(ColorMatrix().apply { setToSaturation(.22f) })

@Composable
private fun rememberMedalCatalog(): AgentMedalCatalog {
    val context = LocalContext.current.applicationContext
    return remember(context) { AgentMedalCatalog.get(context) }
}

/**
 * One agent's medals: what it has earned, then the next one to earn in each
 * family. [items] is the history already on screen, used only while the
 * server's medals can't be read.
 */
@Composable
internal fun AgentMedalShelf(agentID: String, items: List<AgentBetItem>, modifier: Modifier = Modifier) {
    val store = AgentMedalStore.shared
    val catalog = rememberMedalCatalog()
    val shelf = store.shelf(agentID)
    // Skips any medal this version of the app can't draw.
    val awards = remember(shelf, catalog) { shelf?.awards.orEmpty().filterKeys { it in catalog } }
    var showsCollection by rememberSaveable(agentID) { mutableStateOf(false) }
    var selected by rememberSaveable(agentID) { mutableStateOf<String?>(null) }

    LaunchedEffect(agentID, items) { store.load(agentID, items) }

    Column(modifier.fillMaxWidth().padding(top = 12.dp), verticalArrangement = Arrangement.spacedBy(10.dp)) {
        Row(
            Modifier.fillMaxWidth().heightIn(min = 48.dp)
                .clickable(role = Role.Button, onClickLabel = "Show every medal") { showsCollection = true },
            verticalAlignment = Alignment.CenterVertically,
            horizontalArrangement = Arrangement.spacedBy(6.dp),
        ) {
            Text("Achievements", Modifier.weight(1f), color = AppColors.appTextPrimary, fontSize = 18.sp, fontWeight = FontWeight.SemiBold)
            if (shelf != null) Text("${awards.size} earned", color = AppColors.appTextSecondary, fontSize = 15.sp)
            Icon(AppIcon.CHEVRON_RIGHT.imageVector, null, Modifier.size(18.dp), tint = AppColors.appTextMuted)
        }
        // Earned medals load in ahead of the locked ones. A keyed row holds its
        // first item in place, which would leave them scrolled off to the left.
        val row = rememberLazyListState()
        LaunchedEffect(awards) { row.scrollToItem(0) }
        LazyRow(state = row, horizontalArrangement = Arrangement.spacedBy(8.dp)) {
            items(catalog.preview(awards), key = { it.id }) { medal ->
                MedalButton(medal, awards[medal.id], Modifier.width(82.dp)) { selected = medal.id }
            }
        }
    }

    if (showsCollection) {
        MedalCollection(catalog, awards, shelf?.isComplete ?: true) { showsCollection = false }
    }
    MedalDetailSheet(catalog, selected, awards) { selected = null }
}

/** New medals for one agent in the return recap. */
@Composable
internal fun AgentUnlockedMedals(awards: Map<String, AgentMedalAward>, modifier: Modifier = Modifier) {
    val catalog = rememberMedalCatalog()
    var selected by rememberSaveable { mutableStateOf<String?>(null) }
    Column(modifier.fillMaxWidth(), verticalArrangement = Arrangement.spacedBy(8.dp)) {
        for (medal in catalog.medals.filter { it.id in awards }) {
            Row(
                Modifier.fillMaxWidth().clip(RoundedCornerShape(16.dp)).background(AppColors.appWin.copy(alpha = .08f))
                    .clickable(role = Role.Button) { selected = medal.id }.padding(8.dp),
                verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.spacedBy(10.dp),
            ) {
                MedalIcon(medal, awards[medal.id], 52.dp)
                Column(verticalArrangement = Arrangement.spacedBy(3.dp)) {
                    Text("Unlocked ${medal.name}", color = AppColors.appTextPrimary, fontSize = 15.sp, fontWeight = FontWeight.Bold)
                    Text(medal.short, color = AppColors.appTextSecondary, fontSize = 13.sp)
                }
            }
        }
    }
    MedalDetailSheet(catalog, selected, awards) { selected = null }
}

@Composable
private fun MedalIcon(medal: AgentMedalCatalog.Medal, award: AgentMedalAward?, size: Dp) {
    AsyncImage(
        model = medal.artUri(award), contentDescription = null,
        modifier = Modifier.size(size).alpha(if (award != null) 1f else .48f),
        colorFilter = if (award != null) null else lockedFilter,
    )
}

@Composable
private fun MedalButton(medal: AgentMedalCatalog.Medal, award: AgentMedalAward?, modifier: Modifier = Modifier, onClick: () -> Unit) {
    val earned = award != null
    Column(
        modifier.clip(RoundedCornerShape(12.dp)).clickable(role = Role.Button, onClick = onClick)
            .semantics { stateDescription = if (earned) "Earned" else "Locked" }.padding(bottom = 4.dp),
        horizontalAlignment = Alignment.CenterHorizontally, verticalArrangement = Arrangement.spacedBy(5.dp),
    ) {
        MedalIcon(medal, award, 68.dp)
        Text(
            medal.name, color = if (earned) AppColors.appTextPrimary else AppColors.appTextSecondary,
            fontSize = 12.sp, lineHeight = 16.sp, fontWeight = FontWeight.Medium, textAlign = TextAlign.Center,
            maxLines = 2, overflow = TextOverflow.Ellipsis,
        )
    }
}

@Composable
private fun MedalCollection(
    catalog: AgentMedalCatalog,
    awards: Map<String, AgentMedalAward>,
    isComplete: Boolean,
    onDismiss: () -> Unit,
) {
    var selected by rememberSaveable { mutableStateOf<String?>(null) }
    AppModalBottomSheet(onDismissRequest = onDismiss) {
        Row(Modifier.fillMaxWidth().padding(start = 20.dp, end = 8.dp), verticalAlignment = Alignment.CenterVertically) {
            Text("Achievements", Modifier.weight(1f).semantics { heading() }, color = AppColors.appTextPrimary, style = AppTypography.title)
            TextButton(onClick = onDismiss) { Text("Done", color = AppColors.appPrimary, fontWeight = FontWeight.SemiBold) }
        }
        LazyVerticalGrid(
            GridCells.Adaptive(88.dp),
            contentPadding = PaddingValues(start = 20.dp, end = 20.dp, top = 8.dp, bottom = 32.dp),
            horizontalArrangement = Arrangement.spacedBy(8.dp), verticalArrangement = Arrangement.spacedBy(15.dp),
        ) {
            if (!isComplete) item("incomplete", span = { GridItemSpan(maxLineSpan) }) {
                Text("Couldn’t update from the server. Patience and Standing medals may be missing.",
                    color = AppColors.appTextSecondary, fontSize = 13.sp, lineHeight = 18.sp)
            }
            catalog.families.forEachIndexed { index, family ->
                item(family.id, span = { GridItemSpan(maxLineSpan) }) {
                    Column(verticalArrangement = Arrangement.spacedBy(15.dp)) {
                        if (index > 0) HorizontalDivider(color = AppColors.appBorder)
                        Text(family.name, Modifier.semantics { heading() }, color = AppColors.appTextPrimary, style = AppTypography.headline)
                    }
                }
                items(catalog.medals.filter { it.family == family.id }, key = { it.id }) { medal ->
                    MedalButton(medal, awards[medal.id]) { selected = medal.id }
                }
            }
        }
        MedalDetailSheet(catalog, selected, awards) { selected = null }
    }
}

@Composable
private fun MedalDetailSheet(
    catalog: AgentMedalCatalog,
    medalID: String?,
    awards: Map<String, AgentMedalAward>,
    onDismiss: () -> Unit,
) {
    val medal = catalog.medals.firstOrNull { it.id == medalID } ?: return
    val award = awards[medal.id]
    AppModalBottomSheet(onDismissRequest = onDismiss) {
        Column(
            Modifier.fillMaxWidth().verticalScroll(rememberScrollState()).navigationBarsPadding()
                .padding(horizontal = 24.dp).padding(bottom = 28.dp),
            horizontalAlignment = Alignment.CenterHorizontally, verticalArrangement = Arrangement.spacedBy(12.dp),
        ) {
            AsyncImage(medal.artUri(award), contentDescription = null, modifier = Modifier.size(124.dp))
            Text(medal.name, Modifier.semantics { heading() }, color = AppColors.appTextPrimary,
                style = AppTypography.display, textAlign = TextAlign.Center)
            Text(medalStatus(award), color = if (award == null) AppColors.appTextSecondary else AppColors.appWin,
                fontSize = 15.sp, fontWeight = FontWeight.Medium)
            Text(medal.rule, color = AppColors.appTextPrimary, fontSize = 17.sp, lineHeight = 23.sp, textAlign = TextAlign.Center)
            catalog.families.firstOrNull { it.id == medal.family }?.let {
                Text(it.note, color = AppColors.appTextSecondary, fontSize = 13.sp, lineHeight = 18.sp, textAlign = TextAlign.Center)
            }
        }
    }
}
