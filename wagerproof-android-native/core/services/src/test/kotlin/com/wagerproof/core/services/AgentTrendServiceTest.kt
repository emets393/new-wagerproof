package com.wagerproof.core.services

import com.wagerproof.core.services.AgentTrendService.Decision
import java.time.LocalDate
import kotlin.test.Test
import kotlin.test.assertEquals
import kotlin.test.assertNull
import kotlinx.coroutines.flow.toList
import kotlinx.coroutines.runBlocking

class AgentTrendServiceTest {
    private val today = LocalDate.of(2026, 1, 2)

    @Test
    fun orderedSevenDayWindowMergesTicketsWithoutInventingDays() {
        val result = AgentTrendService.group(
            listOf(
                Decision("a", "2026-01-02", "lost"),
                Decision("a", "2025-12-27", "won"),
                Decision("a", "2025-12-27", "lost"),
                Decision("a", "2025-12-27", "won"),
                Decision("a", "2025-12-26", "lost"),
                Decision("a", "2026-01-03", "won"),
                Decision("b", "2025-12-29", "lost"),
                Decision("c", "2025-12-29", "push"),
                Decision("c", "2026-01-02", "pending"),
            ),
            today,
        )
        assertEquals(
            listOf(AgentDay(2, 1), AgentDay(), AgentDay(), AgentDay(), AgentDay(), AgentDay(), AgentDay(0, 1)),
            result["a"],
        )
        assertEquals(AgentDay(0, 1), result.getValue("b")[2])
        assertNull(result["c"])
    }

    @Test
    fun noAgentsMeansNoRequests() = runBlocking {
        assertEquals(emptyList(), AgentTrendService.batches(emptySet(), today).toList())
    }
}
