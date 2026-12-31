package com.wagerproof.app.visual

import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.safeDrawingPadding
import androidx.compose.runtime.Composable
import androidx.compose.ui.Modifier
import com.wagerproof.app.di.appGraph
import com.wagerproof.app.features.stories.StoryFlowScreen
import com.wagerproof.app.features.stories.StoryIntroPreview
import com.wagerproof.app.features.stories.StoryListItem
import com.wagerproof.app.features.stories.StoryListScreen
import com.wagerproof.app.features.stories.StoryPage
import com.wagerproof.app.features.stories.StoryPick
import java.time.Instant

/** The rows of iOS `StoryListView.sample`, the Big Play intro, and the reader's action bar. */
@Composable
internal fun StoryFixture(kind: String) {
    when (kind) {
        "list" -> Box(Modifier.safeDrawingPadding()) { StoryListScreen(onOpen = {}, preview = rows()) }
        "list-empty" -> Box(Modifier.safeDrawingPadding()) { StoryListScreen(onOpen = {}, preview = emptyList()) }
        "reader", "reader-locked", "reader-several" -> StoryFlowScreen(page(locked = kind == "reader-locked", several = kind == "reader-several"), appGraph(), "visual-story")
        else -> StoryIntroPreview(kind, null)
    }
}

private fun rows(): List<StoryListItem> {
    fun at(minutes: Long) = Instant.now().minusSeconds(minutes * 60).toString()
    return listOf(
        StoryListItem("1", "agent_consensus", "Every agent betting this spread is on the Bucks",
            "28 of our AI agents bet the Bucks-Thunder spread tonight. All 28 landed on the same side, and the model agrees.", at(24), true, true),
        StoryListItem("2", "weather", "22 mph winds are coming for Bills-Jets",
            "The forecast in Orchard Park turned overnight. Here is what wind like this has done to scoring.", at(5 * 60), false, true),
        StoryListItem("3", "birthday", "It's Anthony Edwards' birthday, and he plays tonight",
            "A look at how he has played on his birthday, and what the books are asking of him tonight.", at(26 * 60), false, false),
        StoryListItem("4", "sharp_split", "The big money is on Duke, and the public isn't",
            "Most of the bets are on one side. Most of the dollars are on the other.", at(50 * 60), false, true),
    )
}

private fun page(locked: Boolean, several: Boolean): StoryPage {
    val pick = StoryPick(
        sport = "nba", gameId = "1", startsAt = Instant.now().plusSeconds(14_400).toString(), matchup = "Boston Celtics @ Miami Heat",
        away = StoryPick.Team("Boston Celtics", "BOS"), home = StoryPick.Team("Miami Heat", "MIA"),
        market = "spread", side = "away", line = -3.5, price = -110.0, title = "Celtics -3.5",
    )
    // No published story has this id, so the web area shows the site's own not-found page.
    val total = pick.copy(gameId = "2", matchup = "Bucks @ Thunder", market = "total", side = "over", line = 228.5, title = "Over 228.5")
    return StoryPage("00000000-0000-0000-0000-000000000000", title = "Sample story", hasPicks = true, picksLocked = locked,
        picks = if (locked) emptyList() else listOf(pick) + listOfNotNull(total.takeIf { several }))
}
