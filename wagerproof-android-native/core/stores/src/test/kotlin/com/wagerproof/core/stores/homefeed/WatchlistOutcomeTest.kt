package com.wagerproof.core.stores.homefeed

import com.wagerproof.core.services.GameFinal
import com.wagerproof.core.services.FinalStat
import com.wagerproof.core.models.*
import kotlin.test.*

class WatchlistOutcomeTest {
    private val game = GameFinal(105, 101, 48, 50)
    private val saved = SavedPick("nba|1", "NBA", "Boston -3.5", "BOS @ MIA", "spread", "away",
        -3.5, null, "2026-12-30", null, -110)
    private val stat = FinalStat("1","Jane Doe","player_points",20.0,false)
    private val prop = saved.copy(market="prop",side="over",line=19.5,playerMarket="jane doe|player_points")

    @Test fun onlyGradeFinals() {
        assertEquals(Outcome.Pending,saved.outcome(null))
        assertEquals(Outcome.Lost,saved.outcome(game))
        assertEquals(Outcome.Push,saved.copy(line=4.0).outcome(game))
        assertEquals(Outcome.Won,saved.copy(line=4.5).outcome(game))
        assertEquals(Outcome.Won,saved.copy(market="moneyline",side="home",line=null).outcome(game))
        assertEquals(Outcome.Push,saved.copy(market="total",side="over",line=206.0).outcome(game))
        assertEquals(Outcome.Ungraded,saved.copy(side="undecided").outcome(game))
    }

    @Test fun partialRequiresPartialScores() {
        val first = saved.copy(market="custom",periodMarket="moneyline",line=null)
        assertEquals(Outcome.Won,first.outcome(game))
        assertEquals(Outcome.Ungraded,first.outcome(GameFinal(105,101)))
        assertEquals(Outcome.Lost,saved.copy(market="custom",title="MIA Team Total Under 104",line=104.0,side="under").outcome(game))
    }

    @Test fun statsMustBeUnambiguousAndGradeTheSavedLine() {
        fun grade(vararg stats: FinalStat) = prop.outcome(game.copy(stats=stats.toList()))
        assertEquals(Outcome.Ungraded,grade())
        assertEquals(Outcome.Won,grade(stat,stat))
        assertEquals(Outcome.Push,grade(stat.copy(value=19.5)))
        assertEquals(Outcome.Void,grade(stat.copy(value=null,void=true)))
        assertEquals(Outcome.Ungraded,grade(stat,stat.copy(id="2")))
        assertEquals(Outcome.Ungraded,grade(stat,stat.copy(value=15.0)))
    }

    @Test fun ticketDoesNotInventMissingLegs() {
        val leg = SameGameLeg("1","spread","away","Boston",-110,4.5)
        val player = SameGameLeg("1","player_points","over","Points",-110,19.5,"1")
        val ticket = saved.copy(sameGame=SameGameTicket(listOf(leg,player)))
        assertEquals(Outcome.Ungraded,ticket.outcome(game))
        assertEquals(Outcome.Won,ticket.outcome(game.copy(stats=listOf(stat))))
        assertEquals(Outcome.Lost,ticket.outcome(game.copy(home=111)))
    }

    @Test fun comparisonsAreReservedOncePerTopic() {
        val factor = PickFactor(1, PickFactor.Kind.PROJECTION, PickFactor.Role.SUPPORTS,
            "Projection",null,null,"Supports","Projection above line",null,null,null,
            PickFactor.Visual.Comparison(19.5,21.0),"21")
        val facts = PickReasoning("",null,listOf(factor))
        val used = mutableSetOf<String>()
        assertEquals("Model 21 vs line 19.5",facts.commentary(used))
        assertNull(facts.commentary(used))
    }
}
