package com.plainstride.outbound

import android.content.Intent
import androidx.test.ext.junit.runners.AndroidJUnit4
import androidx.test.platform.app.InstrumentationRegistry
import org.junit.Assert.assertEquals
import org.junit.Assert.assertNotNull
import org.junit.Test
import org.junit.runner.RunWith

@RunWith(AndroidJUnit4::class)
class HealthConnectManifestTest {
    @Test fun healthConnectCanResolvePermissionRationale() {
        val context = InstrumentationRegistry.getInstrumentation().targetContext
        val usage = Intent("android.intent.action.VIEW_PERMISSION_USAGE")
            .addCategory("android.intent.category.HEALTH_PERMISSIONS")
            .setPackage(context.packageName)
        val handler = context.packageManager.resolveActivity(usage, 0)
        assertNotNull("Health Connect privacy-policy entry point must resolve", handler)
        assertEquals("android.permission.START_VIEW_PERMISSION_USAGE", handler?.activityInfo?.permission)

        val rationale = Intent("androidx.health.ACTION_SHOW_PERMISSIONS_RATIONALE")
            .setPackage(context.packageName)
        assertNotNull("Pre-Android 14 policy entry point must resolve", context.packageManager.resolveActivity(rationale, 0))
    }
}
