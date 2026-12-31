package com.wagerproof.core.stores.homefeed

import java.util.Locale

/**
 * One fact an agent can say about its own ticket. The numbers come only from the
 * ticket's recorded factors and its posted line, never from free prose.
 *
 * Port of iOS `AgentInsight`. iOS may let Apple's on-device model pick which line
 * to show first; without it iOS shows `lines.first`, and so does Android.
 */
data class AgentInsight(val topic: String, val lines: List<String>) {
    companion object {
        /**
         * An analyst alone on a pick keeps every distinct fact. On shared picks each
         * topic is reserved for one speaker, so two agents never say the same thing.
         */
        fun choose(options: List<AgentInsight>, sharing: Boolean, used: MutableSet<String>): AgentInsight? {
            val first = options.firstOrNull { it.topic !in used } ?: return null
            used += first.topic
            if (sharing || first.topic in setOf("model", "form", "price")) return first
            val distinct = options.distinctBy { it.topic }.take(3)
            if (distinct.size < 2) return first
            return AgentInsight(first.topic, distinct.map { it.lines[0] } + distinct.flatMap { it.lines.drop(1) })
        }

        private val NUMBERS = Regex("""\d+(?:\.\d+)?""")

        /** Different numbers alone don't make the next bubble sound different. */
        fun cadence(line: String): String = NUMBERS.replace(line, "#")

        fun options(title: String, factors: List<String>, reason: String): List<AgentInsight> {
            val notes = factors.take(8).joinToString("\n") { it.take(180) }
            val text = notes + "\n" + reason.take(600)
            fun String.has(other: String) = contains(other, ignoreCase = true)
            val combined = title.has("pts + reb") && title.has("ast") || title.has("points + rebounds + assists") || title.has(" PRA")
            val stat = if (combined) " PRA" else if (title.has("assists") && "+" !in title) " assists" else ""
            val half = title.has("1H")
            val result = mutableListOf<AgentInsight>()
            fun addAll(topic: String, lines: List<String>) {
                lines.filter { it.length <= 60 }.takeIf { it.isNotEmpty() }?.let { result += AgentInsight(topic, it) }
            }
            fun add(topic: String, vararg lines: String) = addAll(topic, lines.toList())
            fun find(pattern: String, source: String): String? =
                Regex(pattern, setOf(RegexOption.IGNORE_CASE, RegexOption.MULTILINE)).find(source)?.groups?.get(1)?.value
            fun number(raw: String): String =
                raw.toDoubleOrNull()?.takeIf { it.isFinite() }?.let { String.format(Locale.US, "%.1f", it).removeSuffix(".0") } ?: raw

            find(""" (?:Over|Under) (\d+(?:\.\d+)?) """, title)?.let { line ->
                for (games in listOf(5, 10)) {
                    val avg = find("""^L$games average:? +([0-9]+(?:[.][0-9]+)?)""", notes) ?: continue
                    add("form", "He’s averaged $avg$stat over the last $games. Line: $line.", "Last $games games: $avg$stat per game. Line: $line.")
                    break
                }
                find("""^Season average:?\s+(\d+(?:\.\d+)?)\b""", notes)?.let { add("season", "Season average: $it$stat. Line: $line.") }
            }
            val teamProjection = find("""^[\w .’'-]+ projected for (\d+(?:\.\d+)?) points versus""", notes)
            val teamLine = find(""" (?:Over|Under) (\d+(?:\.\d+)?)$""", title)
            if (teamProjection != null && teamLine != null && notes.has("team-total line")) {
                add("model", "Projected team total: ${number(teamProjection)} vs. $teamLine.",
                    "I project ${number(teamProjection)} points against a line of $teamLine.")
            }
            val total = find("""^(?:1H )?model (?:projected )?total:?\s+(\d+(?:\.\d+)?)\b""", notes)
            val totalLine = find("""^(?:Over|Under) (\d+(?:\.\d+)?)""", title)
            // A full-game projection must never explain a first-half ticket, or the reverse.
            if (total != null && totalLine != null && half == notes.has("1H model")) {
                val period = if (half) " by halftime" else ""
                add("model", "I project ${number(total)} points$period. Line: $totalLine.", "The line is $totalLine. I project ${number(total)}$period.")
            }
            val cushion = find(""" \+(\d+(?:\.\d+)?)$""", title)
            val close = find("""\bprojected margin(?: of)?(?: only)?[: ]+[^\n\d]{0,16}(\d+(?:\.\d+)?)\b""", notes)?.toDoubleOrNull()
            if (cushion != null && close != null && close > 0 && close < 1 && !half) {
                add("model", "Projected margin under 1 point. Spread: +$cushion.", "The model has it within 1 point. The line is +$cushion.")
            }
            find(""" ([+−-]\d+(?:\.\d+)?)$""", title)?.let { addSpread(it, title, notes, reason, half, ::find, ::number, ::addAll) }

            val win = if (title.endsWith(" ML")) find("""\bwin probability:?\s+(\d+(?:\.\d+)?)%""", notes) else null
            if (win != null) {
                val price = find("""^.+(?:ML price|Market price).+?(?:about |\()(\d+(?:\.\d+)?%) implied""", notes)
                if (price != null) {
                    add("price", "Win probability: ${number(win)}% vs. $price implied by odds.", "Odds imply $price. My model gives them ${number(win)}%.")
                } else {
                    add("model", "Projected win probability: ${number(win)}%.", "The model gives them a ${number(win)}% chance to win.")
                }
            }
            val under = find(""" Under (\d+(?:\.\d+)?)$""", title)
            val homeProjection = find("""^Model home projection: (\d+(?:\.\d+)?) points""", notes)
            if (under != null && homeProjection != null && reason.has("conflicts with the signal") && notes.has("TT Under") &&
                homeProjection.toDouble() > under.toDouble()
            ) add("model", "The signal favors under $under. The model projects $homeProjection.")

            val gap = find("""^(?:(?:1H|First-half) )?(?:model (?:spread )?|spread )edge(?: to [\w ]+)?:?\s+[+-]?(\d+(?:\.\d+)?) points?""", notes)
            if (gap != null && Regex(""" [−+-]\d""").containsMatchIn(title) &&
                half == (notes.has("1H model") || notes.has("First-half model") || notes.has("1H spread edge"))
            ) add("model", "${if (half) "First-half spread" else "Spread"}: model and market differ by ${number(gap)} points.")

            if (Regex("""\b(Over|Under)\b""").containsMatchIn(title)) {
                find("""^(?:Game )?total (?:moved|fell) (?:from )?(\d+(?:\.\d+)?(?: open)? to \d+(?:\.\d+)?)""", notes)
                    ?.let { add("market", "The game total moved from ${it.replace(" open", "")}.") }
            }
            if (text.has("signal")) {
                find("""^(?:[^\n]{0,60}?\bsignal\b[^\n]{0,25}?|[^\n]{0,25}?season record:?\s+)\b(\d+-\d+(?:-\d+)?)\b""", notes)
                    ?.takeIf { "$it this season" in text || "$it season" in text || "season record: $it" in text || "season record $it" in text }
                    ?.let { add("signal", "This signal is $it this season.", "Season record for this signal: $it.") }
            }
            find("""^(?:Validated )?back-?test:?\s+(\d+(?:\.\d+)?%)""", notes)
                ?.takeIf { "$it hit rate" in text || "$it validated hit rate" in text || "$it back-test hit rate" in text }
                ?.let { add("history", "Backtest hit rate: $it.") }
            find("""(\d+(?:\.\d+)?) mph wind""", notes)?.takeIf { it.toDouble() >= 15 }?.let { add("weather", "Forecast wind: $it mph.") }

            val money = find("""^Public spread money [^\n%]*?(\d+(?:\.\d+)?%) vs """, notes)
            val tickets = find("""^Public spread money [^\n]*?vs (\d+(?:\.\d+)?%) of tickets""", notes)
            val side = find("""^Public spread money (?:also )?leans ([A-Za-z ]+) \d""", notes)
            if (money != null && tickets != null && side != null) {
                add("money", "$side has $money of the money on $tickets of tickets.", "$side: $tickets of tickets, $money of the money.")
            }
            find("""^.+ season ATS: (\d+-\d+(?:-\d+)?)$""", notes)?.let { add("ats", "They’re $it against the spread this season.") }
            return result
        }

        private fun addSpread(
            line: String, title: String, notes: String, reason: String, half: Boolean,
            find: (String, String) -> String?, number: (String) -> String, add: (String, List<String>) -> Unit,
        ) {
            val team = title.dropLast(line.length + 1).replace(" 1H", "")
            val name = Regex.escape(team)
            val period = if (half) "First-half spread" else "Spread"
            val prefix = if (half) "(?:1H|first-half) " else "^(?:The |Full-game )?"
            // A first-half ticket may also cite a full-game projection. Only use the
            // named team's number from a matching period and market.
            val fair = find("^" + (if (half) prefix else "") + """model(?: (?:predicted margin|projected margin|fair spread|margin))?: """ + name + """ ([+-]\d+(?:\.\d+)?)""", notes)
            val fromReason = find(prefix + "model (?:makes|projects) " + name + """ (-\d+(?:\.\d+)?) (?:versus|against|vs)""", reason)
            val stated = if (half) null else find("^" + name + """ is projected (?:to win by |-)(\d+(?:\.\d+)?) (?:points )?(?:against|versus)""", reason)
            // Feed titles can use a nickname while the notes use the city. Accept a
            // shorter label only when it is part of the ticket name.
            val label = find("""^(?:1H )?model (?:predicted )?margin: ([A-Za-z .'-]+?) -\d""", notes)
                ?: find("""(?:1H|first-half) model (?:makes|projects) ([A-Za-z .'-]+?) -\d""", reason)
                ?: find("""^([A-Za-z .'-]+?)['’]s (?:1H|first-half) model""", reason)
            val alias = label?.takeIf { team.startsWith("$it ") }?.let(Regex::escape) ?: name
            val shortSpread = if (half) find(prefix + "model (?:makes|projects) " + alias + """ (-\d+(?:\.\d+)?) (?:versus|against|vs)""", reason) else null
            val listed = if (half) find("^1H model (?:predicted )?margin: " + alias + """ (-\d+(?:\.\d+)?) vs market """, notes)
                else find("^Model fair margin " + name + """ (-\d+(?:\.\d+)?) versus""", notes)
            val margin = if (half) find("^" + alias + """(?:’s|'s) (?:1H|first-half) model projects (?:an? )?(\d+(?:\.\d+)?)-point margin""", reason)
                else find("""^Model margin (\d+(?:\.\d+)?) vs market """ + Regex.escape(line) + """(?![\d.])""", notes)
            val spread = fair ?: listed ?: fromReason ?: shortSpread ?: stated?.let { "-$it" }
            if (spread != null) {
                val projected = number(spread)
                add("model", listOf("$period: model $projected, market $line.", "$period is $line. I project $projected."))
            } else if (margin != null) {
                add("model", listOf("Projected ${if (half) "halftime " else ""}margin: ${number(margin)} points. Line: $line."))
            }
            if (!half) find("""^Model (?:home[ -]|away[ -])?cover probability:?\s+(\d+(?:\.\d+)?)%""", notes)?.let {
                add("model", listOf("The model gives $line a ${number(it)}% chance to cover.", "Projected cover probability at $line: ${number(it)}%."))
            }
        }
    }
}

/** What an agent's bubble is allowed to talk about on this pick. */
sealed interface TalkingPoint {
    data class Peer(val peer: HomePick.Peer, val opposed: Boolean) : TalkingPoint
    data class Streak(val wins: Int) : TalkingPoint
    data class Insight(val insight: AgentInsight) : TalkingPoint

    val lines: List<String>
        get() = when (this) {
            is Peer -> listOf(if (opposed) "took the other side." else "also picked this side.")
            is Streak -> listOf("I’ve won $wins straight.")
            is Insight -> insight.lines
        }
}

/**
 * Allocated once per lineup, independently of the order in which rows compose.
 * An agent with nothing to add gets no entry and stays quiet.
 */
val HomePick.talkingPoints: Map<String, TalkingPoint>
    get() {
        val result = LinkedHashMap<String, TalkingPoint>()
        val seed = id.hashCode() and Int.MAX_VALUE
        val counts = agents.flatMap { agent -> agent.insights.map { it.topic }.distinct() }.groupingBy { it }.eachCount()
        val eligible = agents.filter { (it.opponents.isNotEmpty() || agents.size > 1) && it.streak < 3 }
        // Save unique facts for the agent who can tell them. A peer mention should
        // never displace the only report of, say, a ticket and money split.
        val spare = eligible.filter { agent -> agent.insights.all { (counts[it.topic] ?: 0) > 1 } }
        val fewest = spare.minOfOrNull { it.insights.size }
        val pool = if (agents.size == 1) eligible else spare.filter { it.insights.size == fewest }
        if (pool.isNotEmpty() && (agents.size > 1 || seed % 3 == 0)) {
            val speaker = pool[seed % pool.size]
            val opposed = speaker.opponents.isNotEmpty()
            val peers = if (opposed) speaker.opponents else agents.filter { it.id != speaker.id }.map { it.peer }
            if (peers.isNotEmpty()) result[speaker.id] = TalkingPoint.Peer(peers[seed % peers.size], opposed)
        }
        val used = mutableSetOf<String>()
        var mentionedStreak = false
        for (agent in agents) {
            if (agent.id in result) continue
            val options = if (agents.size > 1) agent.insights.sortedBy { counts[it.topic] ?: 0 } else agent.insights
            val angle = AgentInsight.choose(options, sharing = agents.size > 1, used = used)
            if (angle != null) result[agent.id] = TalkingPoint.Insight(angle)
            else if (agent.streak >= 3 && !mentionedStreak) {
                result[agent.id] = TalkingPoint.Streak(agent.streak)
                mentionedStreak = true
            }
        }
        return result
    }
