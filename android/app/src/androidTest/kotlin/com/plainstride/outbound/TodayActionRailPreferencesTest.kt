package com.plainstride.outbound

import androidx.test.ext.junit.runners.AndroidJUnit4
import androidx.test.platform.app.InstrumentationRegistry
import com.plainstride.outbound.core.data.TodayActionRailPreferences
import java.util.UUID
import org.junit.Assert.assertFalse
import org.junit.Assert.assertTrue
import org.junit.Test
import org.junit.runner.RunWith

@RunWith(AndroidJUnit4::class)
class TodayActionRailPreferencesTest {
    @Test
    fun explicitExpansionAndThreeDistinctStartsStayAccountLocal() {
        val context = InstrumentationRegistry.getInstrumentation().targetContext
        val account = UUID.randomUUID().toString()
        val otherAccount = UUID.randomUUID().toString()
        try {
            val preferences = TodayActionRailPreferences(context, account)
            assertTrue(preferences.isExpanded)
            assertTrue(preferences.showsDiscoveryHints)

            preferences.setExpanded(false)
            preferences.recordRunningStart("first")
            preferences.recordRunningStart("first")
            preferences.recordRunningStart("second")
            val reopened = TodayActionRailPreferences(context, account)
            assertFalse(reopened.isExpanded)
            assertTrue(reopened.showsDiscoveryHints)

            reopened.recordRunningStart("third")
            assertFalse(TodayActionRailPreferences(context, account).showsDiscoveryHints)
            assertFalse(reopened.isExpanded)
            reopened.setExpanded(true)
            assertTrue(TodayActionRailPreferences(context, account).isExpanded)
            assertFalse(reopened.showsDiscoveryHints)

            val separate = TodayActionRailPreferences(context, otherAccount)
            assertTrue(separate.isExpanded)
            assertTrue(separate.showsDiscoveryHints)
        } finally {
            context.deleteSharedPreferences("today_action_rail_v1_$account")
            context.deleteSharedPreferences("today_action_rail_v1_$otherAccount")
        }
    }
}
