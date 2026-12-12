package com.plainstride.outbound

import android.app.Activity
import android.content.ActivityNotFoundException
import android.content.Intent
import android.net.Uri
import android.os.Bundle
import android.util.Log
import android.widget.Toast

/** Health Connect's policy link uses the same published policy as authentication. */
class HealthPermissionsRationaleActivity : Activity() {
    override fun onCreate(savedInstanceState: Bundle?) {
        super.onCreate(savedInstanceState)
        try {
            startActivity(Intent(Intent.ACTION_VIEW, Uri.parse("https://plainstride.ai/privacy")))
        } catch (error: ActivityNotFoundException) {
            policyUnavailable("activity_not_found")
        } catch (error: SecurityException) {
            policyUnavailable("security")
        }
        finish()
    }

    private fun policyUnavailable(category: String) {
        Log.w("HealthPermissions", "open_privacy_policy failed category=$category")
        Toast.makeText(this, R.string.health_policy_open_failed, Toast.LENGTH_LONG).show()
    }
}
