package com.wagerproof.app.features.agents

import com.wagerproof.core.models.Agent
import com.wagerproof.core.models.AgentBetItem
import com.wagerproof.core.models.AgentGenerationRunSummary
import com.wagerproof.core.models.AgentPick
import com.wagerproof.core.stores.AgentActivityRun
import java.time.Duration
import java.time.Instant

/** One timeline row. Built only from stored timestamps. Port of iOS `AgentActivityEvent`. */
internal data class AgentActivityEvent(
    val id: String,
    val date: Instant,
    val title: String,
    val detail: String? = null,
    val icon: Icon,
    val tone: Tone,
) {
    enum class Tone { Positive, Active, Neutral, Problem }
    enum class Icon { Check, Auto, Manual, Pass, Canceled, Problem, Created }

    /** A run from the ledger, or the snapshot's latest run when the ledger is not available. */
    private class Check(
        val id: String, val start: Instant, val end: Instant?, val status: String, val manual: Boolean?,
        val appOpen: Boolean = false, val weekly: Boolean, val picks: Int?, val note: String?,
    )

    private class Entry(val item: AgentBetItem, val date: Instant)

    companion object {
        /** The server drops a live run after this long. */
        private val liveWindow = Duration.ofMinutes(12)
        private val waitingStates = setOf("queued", "leased", "processing", "failed_retryable")

        /** Newest first. */
        fun build(
            items: List<AgentBetItem>,
            runs: List<AgentActivityRun>,
            latest: AgentGenerationRunSummary?,
            agent: Agent,
            owner: Boolean,
            now: Instant = Instant.now(),
            day: AgentDay = AgentDay.local,
        ): List<AgentActivityEvent> {
            val events = mutableListOf<AgentActivityEvent>()
            val claimed = HashSet<String>()
            val created = items.mapNotNull { item -> AgentDay.instant(item.createdAt)?.let { Entry(item, it) } }

            for (check in checks(runs, latest, owner).sortedBy { it.start }) {
                // Tickets are written during the run, so their timestamps name the run.
                val from = check.start.minusSeconds(5)
                val until = (check.end ?: check.start).plusSeconds(120)
                val published = if (check.status != "succeeded") emptyList() else created.filter { entry ->
                    val weekly = entry.item is AgentBetItem.Parlay && entry.item.parlay.isWeekly
                    weekly == check.weekly && entry.item.id !in claimed && entry.date >= from && entry.date <= until
                }.map { it.item }
                published.mapTo(claimed) { it.id }
                events += rows(check, published, owner, now)
            }

            // Tickets with no loaded run still happened. Show when they were posted.
            for (group in clusters(created.filter { it.item.id !in claimed }, Duration.ofMinutes(10), day)) {
                val batch = group.map { it.item }
                events += AgentActivityEvent(
                    "posted-${batch.first().id}", group.last().date, "${count(batch)} published",
                    AgentMarket.breakdown(batch), Icon.Check, Tone.Positive,
                )
            }

            // Grades arrive in batches, one timestamp per ticket.
            val graded = items.mapNotNull { item ->
                if (item.result == AgentPick.PickResultStatus.PENDING) return@mapNotNull null
                val raw = when (item) {
                    is AgentBetItem.Pick -> item.pick.gradedAt
                    is AgentBetItem.Parlay -> item.parlay.gradedAt
                }
                AgentDay.instant(raw)?.let { Entry(item, it) }
            }
            for (group in clusters(graded, Duration.ofHours(1), day)) {
                val batch = group.map { it.item }
                val tally = AgentTally(batch)
                val results = listOfNotNull(
                    plural(tally.wins, "win"), plural(tally.losses, "loss", "losses"), plural(tally.pushes, "push", "pushes"),
                ).joinToString(", ")
                events += AgentActivityEvent(
                    "graded-${batch.first().id}", group.last().date, "${count(batch)} graded",
                    "$results · ${AgentTally.units(tally.net)}", Icon.Check, Tone.Positive,
                )
            }

            AgentDay.instant(agent.createdAt)?.let { date ->
                events += AgentActivityEvent(
                    "created", date, "Agent created", agent.preferredSports.joinToString(", ") { it.label },
                    Icon.Created, Tone.Neutral,
                )
            }
            // Building order breaks ties: a run's result sits above its start.
            return events.withIndex()
                .sortedWith(compareByDescending<IndexedValue<AgentActivityEvent>> { it.value.date }.thenByDescending { it.index })
                .map { it.value }
        }

        private fun checks(runs: List<AgentActivityRun>, latest: AgentGenerationRunSummary?, owner: Boolean): List<Check> {
            val all = if (!owner) mutableListOf() else runs.mapNotNullTo(mutableListOf()) { run ->
                val start = AgentDay.instant(run.startedAt) ?: return@mapNotNullTo null
                Check(
                    run.id, start, AgentDay.instant(run.finishedAt), run.status.lowercase(),
                    manual = run.generationType.equals("manual", ignoreCase = true), appOpen = run.startedOnAppOpen,
                    weekly = run.isWeekly, picks = run.picksGenerated, note = run.note,
                )
            }
            if (latest != null && all.none { it.id == latest.id }) {
                AgentDay.instant(latest.createdAt ?: latest.completedAt)?.let { start ->
                    val note = when {
                        latest.noGames -> "No games to analyze."
                        latest.weakSlate -> "The slate was too weak to pick from."
                        else -> latest.slateNote
                    }
                    all += Check(
                        latest.id, start, AgentDay.instant(latest.completedAt), "succeeded",
                        manual = latest.generationType?.equals("manual", ignoreCase = true),
                        weekly = latest.runScope == "weekly", picks = latest.picksGenerated, note = note,
                    )
                }
            }
            return all
        }

        private fun rows(check: Check, published: List<AgentBetItem>, owner: Boolean, now: Instant): List<AgentActivityEvent> {
            val waiting = check.status in waitingStates
            // Older ones are not still going.
            val live = waiting && Duration.between(check.start, now) < liveWindow
            val rows = mutableListOf<AgentActivityEvent>()

            // Followers see outcomes. Who asked, and when, is for the owner.
            if (owner) {
                val kind = when {
                    check.appOpen -> "App-open check"
                    check.weekly -> "Weekly parlay check"
                    check.manual == null -> "Check"
                    check.manual -> "Manual check"
                    else -> "Automatic check"
                }
                val detail = when {
                    live -> when (check.status) {
                        "queued" -> "Waiting to start"
                        "failed_retryable" -> "Trying again"
                        else -> "In progress"
                    }
                    waiting && check.status != "failed_retryable" -> "No result was recorded."
                    else -> null
                }
                rows += AgentActivityEvent(
                    "run-${check.id}-start", check.start, "$kind started", detail,
                    if (check.manual == true) Icon.Manual else Icon.Auto, Tone.Active,
                )
            }

            val end = check.end ?: check.start
            val id = "run-${check.id}-end"
            when (check.status) {
                "succeeded" -> {
                    val parlays = published.count { it is AgentBetItem.Parlay }
                    val straight = published.size - parlays
                    // The ledger's count survives a later delete. It may already include
                    // the parlays, so do not add those twice.
                    val recorded = check.picks ?: straight
                    val picks = if (recorded == straight + parlays) straight else recorded
                    rows += when {
                        check.weekly && maxOf(recorded, parlays) > 0 ->
                            AgentActivityEvent(id, end, "Weekly parlay published", null, Icon.Check, Tone.Positive)
                        picks > 0 || parlays > 0 -> AgentActivityEvent(
                            id, end, listOfNotNull(plural(picks, "pick"), plural(parlays, "parlay")).joinToString(", ") + " published",
                            // A removed ticket can leave a partial breakdown. Keep the
                            // run's total without implying every market is known.
                            if (picks == straight) AgentMarket.breakdown(published) else null, Icon.Check, Tone.Positive,
                        )
                        else -> AgentActivityEvent(
                            id, end, if (check.weekly) "No weekly parlay" else "No new picks",
                            check.note ?: "The agent passed on these games.", Icon.Pass, Tone.Neutral,
                        )
                    }
                }
                "canceled" -> rows += AgentActivityEvent(id, end, "Check canceled", null, Icon.Canceled, Tone.Neutral)
                "failed_terminal", "failed_retryable" -> if (!live) rows += AgentActivityEvent(
                    id, end, "Check didn’t finish", "The run stopped before it completed.", Icon.Problem, Tone.Problem,
                )
            }
            return rows
        }

        /** Consecutive entries on one day, split where the gap is longer than [gap]. */
        private fun clusters(entries: List<Entry>, gap: Duration, day: AgentDay): List<List<Entry>> {
            val groups = mutableListOf<MutableList<Entry>>()
            for (entry in entries.sortedWith(compareBy({ it.date }, { it.item.id }))) {
                val last = groups.lastOrNull()?.last()
                if (last != null && Duration.between(last.date, entry.date) <= gap && day.key(last.date) == day.key(entry.date)) {
                    groups.last() += entry
                } else {
                    groups += mutableListOf(entry)
                }
            }
            return groups
        }

        /** "2 picks", "1 parlay", or both. */
        private fun count(items: List<AgentBetItem>): String {
            val parlays = items.count { it is AgentBetItem.Parlay }
            return listOfNotNull(plural(items.size - parlays, "pick"), plural(parlays, "parlay")).joinToString(", ")
        }
    }
}

/** The days a timeline can show honestly, given how much of the run ledger has loaded. */
internal data class AgentTimelineDays(val keys: List<String>, val hasOlder: Boolean) {
    companion object {
        /**
         * Days on or before [partialFrom], the oldest day the ledger has reached so
         * far, stay hidden because they would wrongly look quiet. Null means every
         * run for the visible days is loaded.
         */
        fun of(count: Int, firstEvent: String?, createdAt: String?, partialFrom: String?, day: AgentDay = AgentDay.local): AgentTimelineDays {
            val today = day.today
            val created = AgentDay.instant(createdAt)?.let(day::key)
            // Nothing happened before the agent existed.
            val first = minOf(firstEvent ?: today, created ?: today)
            val keys = (0 until count).map { day.key(daysAgo = it) }.filter { it >= first && (partialFrom == null || it > partialFrom) }
            return AgentTimelineDays(keys, partialFrom != null || day.key(daysAgo = count - 1) > first)
        }
    }
}
