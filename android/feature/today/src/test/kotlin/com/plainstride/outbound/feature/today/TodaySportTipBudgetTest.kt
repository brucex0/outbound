package com.plainstride.outbound.feature.today

import org.junit.Assert.*
import org.junit.Test

class TodaySportTipBudgetTest {
    @Test fun onlyMountedTipsConsumeThreeDistinctProcessSessions() {
        var count = 0
        var last: String? = null
        fun budget(session: String) = TodaySportTipBudget({ count }, { last }, { value, id -> count = value; last = id }, session)
        val first = budget("one")
        assertTrue(first.eligible())
        assertEquals(0, count)
        assertTrue(first.recordDisplayed())
        assertFalse(budget("one").eligible())
        assertFalse(first.recordDisplayed())
        assertTrue(budget("two").recordDisplayed())
        assertTrue(budget("three").recordDisplayed())
        assertFalse(budget("four").eligible())
        assertEquals(3, count)
    }

    @Test fun openingBeforeDisplaySuppressesOnlyThisVisitWithoutSpendingBudget() {
        var count = 0
        var last: String? = null
        val budget = TodaySportTipBudget({ count }, { last }, { n, id -> count = n; last = id }, "one")
        val state = TodaySportTipState(budget, {}, {})
        state.openSelector()
        state.show()
        assertFalse(state.visible)
        assertTrue(budget.eligible())
        val nextVisit = TodaySportTipState(budget, {}, {})
        nextVisit.show()
        assertTrue(nextVisit.visible)
        nextVisit.displayed()
        nextVisit.withdraw()
        nextVisit.show()
        assertFalse(nextVisit.visible)
        assertEquals(1, count)
    }
}
