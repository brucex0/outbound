package com.plainstride.outbound.core.model

import com.plainstride.outbound.core.model.activity.GroupActivityAttribution
import com.plainstride.outbound.core.model.activity.GroupActivityCompanion
import com.plainstride.outbound.core.model.activity.GroupActivityPerson
import com.plainstride.outbound.core.model.activity.companionFirstNameSummary
import org.junit.Assert.assertEquals
import org.junit.Assert.assertNull
import org.junit.Test

class GroupActivityAttributionTest {
    @Test fun compactSummaryUsesTwoFirstNamesAndRemainingCount() {
        val names = listOf(" Rina Patel ", "Alex\tChen") + (1..17).map { "Runner $it" }
        assertEquals("Rina, Alex +17", attribution(names).companionFirstNameSummary())
    }

    @Test fun summaryPreservesMononymsAndUnicodeWhitespace() {
        assertEquals("小明, Rina", attribution(listOf("小明", "Rina\u2003Patel")).companionFirstNameSummary())
        assertEquals("Cher", attribution(listOf("Cher")).companionFirstNameSummary())
    }

    @Test fun absentNamesAllowGenericGroupFallback() {
        assertNull(attribution(emptyList()).companionFirstNameSummary())
        assertNull(attribution(listOf(" ", "\t")).companionFirstNameSummary())
    }

    @Test fun unlistedCompanionsStillCountWhenTheirNamesAreUnavailable() {
        assertEquals("Rina +2", attribution(listOf(" ", "Rina Patel", "\t")).companionFirstNameSummary())
    }

    private fun attribution(names: List<String>) = GroupActivityAttribution(
        participants = names.mapIndexed { index, name ->
            GroupActivityCompanion(GroupActivityPerson(index.toString(), name))
        },
    )
}
