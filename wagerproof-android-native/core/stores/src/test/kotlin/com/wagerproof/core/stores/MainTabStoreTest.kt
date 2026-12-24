package com.wagerproof.core.stores

import com.wagerproof.core.stores.homefeed.HomePropsLink
import kotlin.test.Test
import kotlin.test.assertEquals
import kotlin.test.assertFalse

class MainTabStoreTest {
    @Test fun propsRouteSelectsHomeAndCarriesItsContext() {
        val link = HomePropsLink.of(sport = "NFL ", player = " Josh Allen", market = "")
        assertEquals(HomePropsLink(sport = "nfl", player = "Josh Allen"), link)
        val tabs = MainTabStore()
        tabs.select(MainTabStore.Tab.Agents)
        assertEquals(MainTabStore.Tab.Games, tabs.apply(DeepLinkRoute.Props(link)))
        assertEquals(MainTabStore.Tab.Games, tabs.selected)
        assertEquals(link, tabs.pendingPropsLink)
    }

    @Test fun thePropsTabIsGone() = assertFalse(MainTabStore.Tab.entries.any { it.raw == "props" })
}
