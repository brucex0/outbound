package com.plainstride.outbound

import android.util.Log
import androidx.compose.runtime.*
import androidx.lifecycle.Lifecycle
import androidx.lifecycle.compose.LocalLifecycleOwner
import androidx.lifecycle.compose.currentStateAsState
import com.google.android.play.core.review.ReviewException
import com.google.android.play.core.review.ReviewManagerFactory
import com.plainstride.outbound.core.analytics.AnalyticsEvent
import com.plainstride.outbound.core.analytics.ProductAnalytics
import com.plainstride.outbound.core.data.AppReviewRequestPolicy
import dagger.hilt.android.lifecycle.HiltViewModel
import androidx.lifecycle.ViewModel
import javax.inject.Inject
import kotlinx.coroutines.CancellationException
import kotlinx.coroutines.tasks.await

@HiltViewModel
class AppReviewViewModel @Inject constructor(
    internal val policy: AppReviewRequestPolicy,
    internal val analytics: ProductAnalytics,
) : ViewModel()

@Composable
internal fun AppReviewRequestHost(opportunity: Long?, safe: (Long) -> Boolean, onFinished: (Long) -> Unit) {
    val context = androidx.compose.ui.platform.LocalContext.current
    val activity = remember(context) {
        var owner = context
        while (owner is android.content.ContextWrapper && owner !is android.app.Activity) owner = owner.baseContext
        owner as? android.app.Activity
    }
    val lifecycle = LocalLifecycleOwner.current.lifecycle
    val lifecycleState by lifecycle.currentStateAsState()
    val model: AppReviewViewModel = androidx.hilt.navigation.compose.hiltViewModel()
    val currentSafe by rememberUpdatedState(safe)
    val isResumed = lifecycleState == Lifecycle.State.RESUMED
    LaunchedEffect(opportunity, isResumed) {
        val token = opportunity ?: return@LaunchedEffect
        try {
            if (!isResumed || activity == null) return@LaunchedEffect
            val manager = ReviewManagerFactory.create(context)
            AppReviewOpportunity(
                isSafe = {
                    currentSafe(token) && lifecycle.currentState == Lifecycle.State.RESUMED &&
                        !activity.isFinishing && !activity.isDestroyed && activity.hasWindowFocus() &&
                        androidx.core.view.ViewCompat.getRootWindowInsets(activity.window.decorView)
                            ?.isVisible(androidx.core.view.WindowInsetsCompat.Type.ime()) != true
                },
                isEligible = model.policy::isEligible,
                prepare = {
                    try {
                        val info = manager.requestReviewFlow().await()
                        val launch: () -> Unit = {
                            manager.launchReviewFlow(activity, info).addOnFailureListener { error ->
                                logReviewFailure("launch", error)
                            }
                        }
                        launch
                    } catch (cancelled: CancellationException) { throw cancelled }
                    catch (error: Exception) { logReviewFailure("prepare", error); null }
                },
                consume = { kotlinx.coroutines.withContext(kotlinx.coroutines.Dispatchers.IO) { model.policy.consumeEligibleRequest() } },
                restore = { kotlinx.coroutines.withContext(kotlinx.coroutines.Dispatchers.IO) { model.policy.restoreEligibility() } },
                requested = { model.analytics.record(AnalyticsEvent("app_review_requested")) },
            ).request()
        } catch (cancelled: CancellationException) { throw cancelled }
        catch (error: Exception) { logReviewFailure("request", error) }
        finally { onFinished(token) }
    }
}

private fun logReviewFailure(operation: String, error: Exception) {
    Log.w("AppReview", "$operation failed type=${error.javaClass.simpleName} code=${(error as? ReviewException)?.errorCode}")
}
