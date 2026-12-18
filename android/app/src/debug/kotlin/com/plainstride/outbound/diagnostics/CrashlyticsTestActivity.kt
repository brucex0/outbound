package com.plainstride.outbound.diagnostics

import android.app.Activity
import android.os.Bundle

class CrashlyticsTestActivity : Activity() {
    override fun onCreate(savedInstanceState: Bundle?) {
        super.onCreate(savedInstanceState)
        error("Plainstride Android Crashlytics test crash")
    }
}
