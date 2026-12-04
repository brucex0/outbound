package com.plainstride.outbound.feature.today

import com.plainstride.outbound.core.model.Modality
import com.plainstride.outbound.core.model.activity.ActivityCompanionType

/** Rest/no-plan preselection does not make a planned workout launchable. */
internal fun TodayActivityChoice.isCompanionEligible(
    plannedModality: Modality?,
    plannedPreselectionAllowed: Boolean,
): Boolean = when (this) {
    TodayActivityChoice.PLANNED -> plannedPreselectionAllowed || plannedModality in setOf(Modality.run, Modality.walk, Modality.bike)
    else -> ActivityCompanionType.isEligibleFor(toActivityType())
}
