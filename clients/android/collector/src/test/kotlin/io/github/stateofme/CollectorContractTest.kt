package io.github.stateofme

import org.json.JSONArray
import org.json.JSONObject
import org.junit.Assert.assertEquals
import org.junit.Assert.assertThrows
import org.junit.Assert.assertTrue
import org.junit.Test

class CollectorContractTest {
    @Test
    fun normalizesHttpsServerUrlsAndRejectsUnsafeInputs() {
        assertEquals("https://status.example.com/presence", NativeAccountApi.normalizeServer(" https://STATUS.Example.com/presence/ "))
        for (bad in listOf(
            "http://example.com",
            "https://user:pass@example.com",
            "https://example.com/?token=1",
            "https://example.com/#frag"
        )) {
            assertThrows(IllegalArgumentException::class.java) {
                NativeAccountApi.normalizeServer(bad)
            }
        }
    }

    @Test
    fun convertsNestedJsonObjectsAndMapsCleanlyForChannelCodec() {
        val original = mapOf(
            "name" to "alice",
            "scope_revision" to 4,
            "enabled" to true,
            "public_fields" to listOf("music.title", "device_state.battery_percent"),
            "group_scopes" to mapOf("123456" to listOf("app"))
        )
        val json: JSONObject = JsonCodec.toJsonObject(original)
        val roundTrip = JsonCodec.toMap(json)
        assertEquals("alice", roundTrip["name"])
        assertEquals(4, (roundTrip["scope_revision"] as Number).toInt())
        assertEquals(true, roundTrip["enabled"])
        assertEquals(listOf("music.title", "device_state.battery_percent"), roundTrip["public_fields"])
        @Suppress("UNCHECKED_CAST")
        val groups = roundTrip["group_scopes"] as Map<String, Any?>
        assertEquals(listOf("app"), groups["123456"])
        assertTrue(JsonCodec.toList(JSONArray(listOf("a", 2))) == listOf("a", 2))
    }

    @Test
    fun resolvesBlacklistCandidatesAndForceRefreshParams() {
        val explicit = CollectionFilterHelper.resolveBlacklistCandidates(
            mode = "blacklist",
            explicitCandidates = listOf("com.a", " com.b ", "com.a"),
            existingCandidates = listOf("com.old"),
            discoverCandidates = { listOf("com.discovered") }
        )
        assertEquals(listOf("com.a", "com.b"), explicit)

        val discovered = CollectionFilterHelper.resolveBlacklistCandidates(
            mode = "blacklist",
            explicitCandidates = null,
            existingCandidates = listOf("com.existing"),
            discoverCandidates = { listOf("com.new", "com.existing") }
        )
        assertEquals(listOf("com.existing", "com.new"), discovered)
        assertTrue(AppFilter.allows("blacklist", "", "com.existing", discovered!!.joinToString(","), "com.new"))

        assertEquals(
            null,
            CollectionFilterHelper.resolveBlacklistCandidates(
                mode = "whitelist",
                explicitCandidates = null,
                existingCandidates = emptyList(),
                discoverCandidates = { listOf("com.new") }
            )
        )

        assertEquals(true, CollectionFilterHelper.resolveForceRefresh(emptyMap()))
        assertEquals(false, CollectionFilterHelper.resolveForceRefresh(mapOf("force" to false)))
        assertEquals(false, CollectionFilterHelper.resolveForceRefresh(mapOf("force_refresh" to false)))
        assertEquals(false, CollectionFilterHelper.resolveForceRefresh(mapOf("force" to false, "force_refresh" to true)))
    }
}
