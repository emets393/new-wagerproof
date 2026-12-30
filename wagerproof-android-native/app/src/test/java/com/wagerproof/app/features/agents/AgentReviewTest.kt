package com.wagerproof.app.features.agents

import com.wagerproof.app.features.agents.components.ReviewStage
import com.wagerproof.app.features.agents.creation.nameIdeas
import com.wagerproof.core.models.AgentArchetype
import com.wagerproof.core.models.AgentSport
import com.wagerproof.core.services.TriggerV3RunMetadata
import com.wagerproof.core.services.TriggerV3RunStatus
import kotlin.test.*

class AgentReviewTest {
    @Test fun advancesOnWorkerMetadataAndOnlyResetsBetweenJobs() {
        fun run(phase: String, calls: Int, id: String = "first") =
            TriggerV3RunStatus(id, "EXECUTING", TriggerV3RunMetadata(phase = phase, toolCalls = calls))
        var stage = ReviewStage().update(run("queued", 0))
        assertFalse(stage.started)
        stage = stage.update(run("analyzing", 0))
        assertTrue(stage.started)
        assertEquals(0, stage.step)
        stage = stage.update(run("analyzing", 1))
        assertEquals(1, stage.step)
        stage = stage.update(run("submitting", 4)).update(run("analyzing", 2))
        assertEquals(2, stage.step)
        assertEquals(4, stage.checks)
        assertEquals(stage, stage.update(null))
        assertEquals(ReviewStage("other"), stage.update(run("queued", 0, "other")))
    }

    @Test fun suggestionsReflectStyleAndSkipExistingNames() {
        val options = nameIdeas(AgentSport.MLB, AgentArchetype.THE_ANALYST, 3, listOf("BULLPEN FOX ", " Atlas"))
        assertEquals("Dugout Cipher", options.first())
        assertFalse("Bullpen Fox" in options || "Atlas" in options)
        assertEquals("Blitz Rocket", nameIdeas(AgentSport.NFL, null, 5, emptyList()).first())
    }
}
