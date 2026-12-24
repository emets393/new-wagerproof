package com.wagerproof.app.features.agents.medals

import com.wagerproof.core.models.AgentMedalAward
import java.io.File
import kotlin.test.Test
import kotlin.test.assertEquals
import kotlin.test.assertFalse
import kotlin.test.assertTrue

class AgentMedalCatalogTest {
    // Gradle runs unit tests from the module folder.
    private val folder = File("src/main/assets/agent_medals")
    private val catalog = AgentMedalCatalog.parse(File(folder, "catalog.json").readText())

    @Test
    fun `there are 44 medals and each belongs to a family`() {
        assertEquals(44, catalog.medals.size)
        assertEquals(44, catalog.medals.map { it.id }.toSet().size)
        assertEquals(catalog.families.map { it.id }.toSet(), catalog.medals.map { it.family }.toSet())
        assertTrue("agent.foundation.cornerstone" in catalog)
        assertFalse("agent.unknown" in catalog)
    }

    @Test
    fun `every grade has artwork and no artwork is left over`() {
        val expected = catalog.medals.flatMap { medal -> (listOf(null) + (1..medal.grades)).map(medal::artFile) }.toSet()
        val shipped = folder.listFiles().orEmpty().filter { it.extension == "webp" }
        assertEquals(expected, shipped.map { it.name }.toSet())
        for (file in shipped) {
            val header = file.inputStream().use { it.readNBytes(12) }.toString(Charsets.ISO_8859_1)
            assertTrue(header.startsWith("RIFF") && header.endsWith("WEBP"), file.name)
        }
    }

    @Test
    fun `graded medals change artwork with the grade`() {
        val medal = catalog.medals.first { it.grades == 3 }
        val base = "medal-" + medal.id.removePrefix("agent.").replace('.', '-')
        assertEquals(listOf("$base-g1.webp", "$base-g1.webp", "$base-g2.webp", "$base.webp"), listOf(null, 1, 2, 3).map(medal::artFile))
    }

    @Test
    fun `the preview shows the newest medals and then the next in each family`() {
        assertEquals(catalog.families.size, catalog.preview(emptyMap()).size)
        val (first, second) = catalog.medals.filter { it.family == "foundation" }
        val preview = catalog.preview(mapOf(
            first.id to AgentMedalAward("2026-01-01", null), second.id to AgentMedalAward("2026-02-01", null),
        ))
        assertEquals(listOf(second.id, first.id), preview.take(2).map { it.id })
        assertEquals(preview.size, preview.map { it.id }.toSet().size)
    }

    @Test
    fun `the status names the grade`() {
        assertEquals("Locked", medalStatus(null))
        assertEquals("Earned · 2026-01-01", medalStatus(AgentMedalAward("2026-01-01", null)))
        assertEquals("Silver · 2026-01-01", medalStatus(AgentMedalAward("2026-01-01", 2)))
    }
}
