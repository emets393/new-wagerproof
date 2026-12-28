package com.wagerproof.app.features.gamecards

/**
 * What the info button on each matchup section explains. Keyed by title so shared
 * widgets (consensus, trends, parlays) get help without knowing which page hosts
 * them. Paragraphs are "Heading\nBody".
 */
internal object MatchupHelp {
    private const val RAIL = "The rail\nThe white dot is the Vegas number. The green dot is WagerProof's. The colored stretch between them is the gap."
    private const val LEAN = "Lean\nSlim, Light, Medium and Strong describe how far the model sits from the market. A bigger gap is not a guarantee."
    private const val SAVE = "Saving\nDouble-tap a pick to add it to your Watchlist."

    fun forTitle(title: String): List<String>? {
        val key = title.trim().lowercase()
        return when {
            key == "recommended plays" -> listOf(
                "What this shows\nThe model's side in each main market. Tap one to jump to the numbers behind it.", LEAN, SAVE,
            )
            key == "projected score" || key == "1st 5 projected score" ->
                listOf("What this shows\nThe average result the model expects. Real scores vary widely around it.")
            key == "agent consensus" ->
                listOf("What this shows\nHow many public AI agents took each side of the same bet, and how much they agree.")
            key == "agent picks" ->
                listOf("What this shows\nOpen picks on this game from the ten top-ranked public agents, with each agent's record.", SAVE)
            key == "public betting" -> listOf(
                "Tickets and money\nTickets count bets. Money counts dollars. A gap between them means bigger bets are on one side.",
                "Line\nThe line shows where the market opened and where it is now.",
            )
            key == "line movement" ->
                listOf("What this shows\nHow the spread and total changed from the opening number to the latest one we captured.")
            key == "sportsbook lines" ->
                listOf("What this shows\nEach book's line and price for the model's side. Prices can change before you bet.")
            key == "matchup parlays" -> listOf(
                "What this shows\nSame-game tickets built only from legs on a perfect recent streak.",
                "Prices\nA saved ticket keeps each leg's own price. Your sportsbook sets the combined price.", SAVE,
            )
            key == "same game parlay" -> listOf(
                "What this shows\nThe model's official spread and total picks at one sportsbook. Both must win.",
                "Estimated odds\nThe two prices multiplied together. The book may offer less, because results in one game are related.", SAVE,
            )
            key == "recent results" -> listOf("What this shows\nEach team's last five games, newest first, with its own score listed first.")
            key == "display notes" -> listOf("What counts as a play\nEvery market shows a projection. Only those that meet the model's conviction bar are official plays.")
            key == "matchup history" -> listOf("What this shows\nRecent meetings, with who won, who covered and how the total landed.")
            key == "team stats" -> listOf("What this shows\nSeason numbers adjusted for the strength of each team's opponents.")
            key == "injury report" -> listOf("What this shows\nReported injuries and the estimated effect on each team.")
            key == "model accuracy" -> listOf("What this shows\nHow past predictions of this size have done. Past results do not predict this game.")
            key == "thrill score" -> listOf("What this shows\nHow watchable the game projects to be. It is not a betting signal.")
            key == "player props" -> listOf("What this shows\nPosted player lines for this game. Tap a player for the full history.")
            key.startsWith("regression report") -> listOf("What this shows\nTeams or pitchers whose recent results look luckier or unluckier than their underlying play.")
            key == "first-5 innings" -> listOf("What this shows\nHow each team and starter has done over the first five innings.")
            key.contains("trends") -> listOf("What this shows\nHow each team has done in spots like this one. Small samples can swing quickly.")
            key.contains("spread") || key.contains("run line") -> listOf("What this shows\nWho the model expects to win by, and how that compares with the spread.", RAIL, LEAN, SAVE)
            key.contains("moneyline") -> listOf(
                "What this shows\nThe model's chance of winning against the chance built into the price.",
                "Win pick\nThe model expects this team to win, but the price already costs more than that chance.", RAIL, LEAN, SAVE,
            )
            key.contains("total") -> listOf("What this shows\nHow many points or runs the model expects against the posted number.", RAIL, LEAN, SAVE)
            key == "first half" -> listOf("What this shows\nThe same comparison for the first half only.", RAIL, LEAN, SAVE)
            else -> null
        }
    }
}
