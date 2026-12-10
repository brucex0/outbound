package com.plainstride.outbound.feature.recording

import com.plainstride.outbound.core.model.activity.IndoorWorkoutLocation
import kotlinx.serialization.json.Json
import org.junit.Assert.*
import org.junit.Test

class IndoorRecordingRecoveryTest {
    @Test fun indoorEnvironmentAndStartSnapshotSurviveJournalRecovery() {
        for (kind in ActivityKind.entries) {
            val original = RecordingSnapshot(activityKind = kind, status = RecordingStatus.PAUSED,
                isIndoor = true, autoPauseEnabled = false, movingTimeTracker = MovingTimeTracker(enabled = false),
                indoorWorkoutLocation = IndoorWorkoutLocation(47.67, -122.12, 50.0, "2026-12-10T12:00:00Z"))
            val recovered = Json.decodeFromString(RecordingSnapshot.serializer(), Json.encodeToString(RecordingSnapshot.serializer(), original))
            assertTrue(recovered.isIndoor)
            assertFalse(recovered.effectiveAutoPauseEnabled)
            assertFalse(recovered.copy(autoPauseEnabled = true).effectiveAutoPauseEnabled)
            assertEquals(AutoPauseDefaults.enabled(kind), recovered.copy(isIndoor = false, autoPauseEnabled = null).effectiveAutoPauseEnabled)
            assertEquals(false, recovered.autoPauseEnabled)
            assertFalse(recovered.movingTimeTracker.enabled)
            assertEquals(original.indoorWorkoutLocation, recovered.indoorWorkoutLocation)
            assertTrue(recovered.track.isEmpty())
        }
    }
}
