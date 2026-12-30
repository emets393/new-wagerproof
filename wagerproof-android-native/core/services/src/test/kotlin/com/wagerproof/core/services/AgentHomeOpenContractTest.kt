package com.wagerproof.core.services

import kotlin.test.Test
import kotlin.test.assertEquals
import kotlin.test.assertFails

class AgentHomeOpenContractTest {
    @Test fun readsActiveIdsAndIgnoresNewFields() {
        assertEquals(listOf("a", "b"), AgentHomeOpenService.decode("""{"active_avatar_ids":["a","b"],"queued":2}"""))
        assertEquals(emptyList(), AgentHomeOpenService.decode("""{"active_avatar_ids":[]}"""))
    }

    /** A changed contract must fail the call, not read as "nothing is running". */
    @Test fun missingIdsAreAnError() {
        assertFails { AgentHomeOpenService.decode("""{"ok":true}""") }
    }
}
