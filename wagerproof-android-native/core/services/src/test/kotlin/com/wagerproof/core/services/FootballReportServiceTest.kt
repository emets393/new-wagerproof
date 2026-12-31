package com.wagerproof.core.services

import com.wagerproof.core.models.FootballRegressionCopy
import com.wagerproof.core.models.FootballRegressionPayload
import kotlinx.serialization.json.Json
import kotlinx.serialization.json.JsonArray
import kotlinx.serialization.json.JsonObject
import java.time.Instant
import kotlin.test.Test
import kotlin.test.assertEquals
import kotlin.test.assertNull

class FootballReportServiceTest {
    private fun row(json: String) = Json.parseToJsonElement(json) as JsonObject
    private fun rows(json: String) = (Json.parseToJsonElement(json) as JsonArray).map { it as JsonObject }

    @Test fun reportReadsRecordsDigestAndFamilies() {
        val report = FootballReportService.report(row("""{"sport":"nfl","season":2026,"week":16,"narrative":"Read",
            "summary":{"games":15,"families":{"luck":2,"injuries":5},"coming_soon":[{"label":"Refs","note":"Friday"},{"note":"no label"}],
              "model_record":[{"market":"fg_ml","wins":4,"losses":2,"pushes":0,"roi_units":"1.5"},{"market":"tt","wins":0,"losses":0,"pushes":0}]},
            "changelog":[{"date":"2026-12-29","entries":[{"type":"new","title":"A"},{"type":"resolved","title":"B"},{"type":"updated","title":""}]}]}"""))
        assertEquals(15, report.games)
        assertEquals(listOf("injuries", "luck"), report.topFamilies)
        assertEquals(listOf("📌" to "Refs"), report.comingSoon.map { it.emoji to it.label })
        assertEquals(listOf("ML"), report.modelRecord.map { it.label })
        assertEquals(1.5, report.modelRecord[0].roiUnits)
        assertEquals(listOf("A"), report.digest.map { it.title })
    }

    @Test fun missingSectionsStayEmpty() {
        val report = FootballReportService.report(row("""{"sport":"cfb","season":2026,"week":1,"narrative":null,"summary":null,"changelog":null}"""))
        assertNull(report.narrative)
        assertEquals(0, report.games)
        assertEquals(emptyList(), report.modelRecord)
        assertEquals(emptyList(), FootballReportService.splits(rows("""[{"scope":"team"},{"market":"tt"}]""")))
        assertNull(FootballReportService.splits(rows("""[{"market":"tt","scope":"team","scope_key":"BUF","wins":1,"roi_units":1,"roi_n":0}]"""))[0].roiPercent)
    }

    @Test fun storylinesHideResolvedAndKeepFamilyOrder() {
        val stories = FootballReportService.storylines(rows("""[{"id":1,"family":"luck","title":"L","status":"active"},
            {"id":2,"family":"matchups","title":"M","data":{"full":"More","source":"Src"}},{"id":3,"family":"new_kind","title":"N"},
            {"id":4,"family":"luck","title":"Gone","status":"resolved"}]"""))
        val payload = FootballRegressionPayload(
            FootballReportService.report(row("""{"season":2026,"week":1}""")), stories, emptyList(), emptyMap(), emptyMap(), emptyList(), true, false,
        )
        assertEquals(listOf("matchups", "luck", "new_kind"), payload.storyGroups.map { it.first })
        assertEquals("More", stories.first { it.id == 2 }.full)
    }

    @Test fun upcomingKeepsUnfinishedGamesSoonestFirst() {
        val games = rows("""[{"game_id":"a","kickoff":"2026-12-31T18:00:00+00:00","final_home":null,"home_team":"Bills","away_team":"Chiefs"},
            {"game_id":"b","kickoff":"2026-12-30T18:00:00+00:00","home_team":"Rams","away_team":"49ers"},{"game_id":"c","final_home":21}]""")
        val flags = rows("""[{"signal_key":"s","game_id":"a","market":"spread","side":"AWAY","line":-1.5},
            {"signal_key":"s","game_id":"b","market":"h1_total","side":"UNDER","line":23},{"signal_key":"s","game_id":"c","side":"HOME"},
            {"signal_key":"s","game_id":"missing","side":"HOME"}]""")
        val out = FootballReportService.upcoming(flags, games, Instant.parse("2026-12-30T20:00:00Z")).getValue("s")
        assertEquals(listOf("UNDER 1H 23" to true, "Chiefs +1.5" to false), out.map { it.pick to it.started })
    }

    @Test fun pickLabelsNameTheMarket() {
        fun label(json: String) = FootballReportService.pickLabel(row(json), "Bills", "Chiefs")
        assertEquals("Bills -3.0", label("""{"market":"spread","side":"HOME","line":-3}"""))
        assertEquals("Bills 1H ML", label("""{"market":"h1_ml","side":"HOME"}"""))
        assertEquals("OVER 47.5", label("""{"market":"total","side":"OVER","line":47.5}"""))
        assertEquals("Bills OVER 24.5", label("""{"market":"tt","side":"Bills OVER 24.5"}"""))
        assertEquals("—", label("""{"market":"spread"}"""))
    }

    @Test fun signalsAndTeamsSortByReturn() {
        val signals = FootballReportService.signals(rows("""[{"signal_key":"a","n":5,"roi":0.1},{"signal_key":"b","n":9},{"signal_key":"c","n":4,"roi":"0.3"},{"signal_key":"d","n":0,"roi":9}]"""))
        assertEquals(listOf("c", "a", "b"), signals.map { it.key })
        val splits = FootballReportService.splits(rows("""[{"market":"tt","scope":"team","scope_key":"Bills","roi_units":1,"roi_n":4},
            {"market":"tt","scope":"team","scope_key":"Rams","roi_units":3,"roi_n":4},{"market":"fg_ml","scope":"team","scope_key":"Bears"}]"""))
        assertEquals(listOf("Rams", "Bills"), FootballRegressionCopy.teamRows(splits, "tt", "").map { it.scopeKey })
        assertEquals(listOf("Bills"), FootballRegressionCopy.teamRows(splits, "tt", " bil ").map { it.scopeKey })
        assertEquals("fg_ml", FootballRegressionCopy.resolvedMarket("fg_spread", splits.map { it.market }))
    }
}
