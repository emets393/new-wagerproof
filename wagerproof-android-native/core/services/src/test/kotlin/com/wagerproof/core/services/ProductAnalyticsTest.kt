package com.wagerproof.core.services

import kotlin.test.Test
import kotlin.test.assertEquals

class ProductAnalyticsTest {
    @Test
    fun selectionIdMatchesIosWithoutSendingSelectionDetails() {
        assertEquals("e0899688cc724b05b7014fe3865b8545", AnalyticsService.selectionKey("sample|MLB|over"))
    }
}
