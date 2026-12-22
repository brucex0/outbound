import SwiftUI

struct EquipmentDisplayPhotoSection: View {
    let activity: SavedActivity
    let account: ActivityAccountContext
    @Environment(\.analyticsManager) private var analytics
    @State private var confirmsRemoval = false
    @State private var removing = false
    @State private var showsPhoto = false
    @State private var toast: String?
    private let store = EquipmentDisplayPhotoStore.shared

    var body: some View {
        VStack(alignment: .leading, spacing: OutboundSpacing.compact) {
            switch store.status(for: activity) {
            case .none, .linked:
                if activity.sync?.serverActivityId != nil {
                    Button {
                        showsPhoto = true
                        Task { await EquipmentDisplayPhotoStore.track("opened", analytics: analytics) }
                    } label: {
                        Label(String(localized: "equipment.photo.title", defaultValue: "Equipment photo"), systemImage: "photo")
                            .outboundTapTarget()
                    }.buttonStyle(OutboundButtonStyle(.secondary))
                }
            case .sending:
                ProgressView(String(localized: "equipment.photo.saving", defaultValue: "Saving equipment photo…"))
            case .pending, .failed:
                Text(String(localized: "equipment.photo.unsaved", defaultValue: "Equipment photo hasn’t been confirmed."))
                    .outboundTextStyle(.supporting)
                if activity.sync?.isSynced == true, activity.sync?.serverActivityId != nil {
                    Button { store.retry(activity, analytics: analytics) } label: {
                        Text(String(localized: "equipment.photo.retry", defaultValue: "Retry photo save")).outboundTapTarget()
                    }.buttonStyle(OutboundButtonStyle(.secondary))
                } else {
                    Text(String(localized: "equipment.photo.awaiting_sync", defaultValue: "Retry becomes available after the workout syncs."))
                        .outboundTextStyle(.caption).foregroundStyle(.secondary)
                }
                Button(role: .destructive) { confirmsRemoval = true } label: {
                    Text(String(localized: "measurement.photo.remove", defaultValue: "Remove photo")).outboundTapTarget()
                }.buttonStyle(OutboundButtonStyle(.quiet))
            }
        }
        .disabled(removing || account != ActivityAccountBoundary.current)
        .task { await store.restore(for: activity) }
        .task(id: removing) {
            guard removing else { return }
            await removePending()
        }
        .task(id: toast) {
            guard toast != nil else { return }
            do { try await Task.sleep(for: .seconds(4)) } catch { return }
            toast = nil
        }
        .overlay(alignment: .top) {
            if let toast { PrivateMeasurementToast(text: toast) }
        }
        .alert(String(localized: "measurement.photo.remove_confirm", defaultValue: "Remove this photo?"), isPresented: $confirmsRemoval) {
            Button(String(localized: "common.cancel", defaultValue: "Cancel"), role: .cancel) {}
            Button(String(localized: "measurement.photo.remove", defaultValue: "Remove photo"), role: .destructive) { removing = true }
        }
        .sheet(isPresented: $showsPhoto) {
            if let remoteID = activity.sync?.serverActivityId {
                PrivateMeasurementPhotoView(
                    title: String(localized: "equipment.photo.title", defaultValue: "Equipment photo"),
                    account: account,
                    load: { try await APIClient.shared.fetchEquipmentDisplayPhoto(activityID: remoteID) },
                    missingMessage: String(localized: "equipment.photo.none", defaultValue: "No equipment photo attached."),
                    remove: { try await store.remove(for: activity, analytics: analytics) },
                    didRemove: { toast = String(localized: "measurement.photo.removed", defaultValue: "Photo removed") }
                )
            }
        }
    }

    private func removePending() async {
        defer { removing = false }
        do {
            try await ActivityAccountBoundary.$operation.withValue(account) {
                try await store.remove(for: activity, analytics: analytics)
            }
            guard !Task.isCancelled, account == ActivityAccountBoundary.current else { return }
            toast = String(localized: "measurement.photo.removed", defaultValue: "Photo removed")
        } catch {
            guard !PrivateMeasurementDiagnostics.didCancel(error) else { return }
            PrivateMeasurementDiagnostics.failure("equipment_photo_pending_remove", error)
            toast = String(localized: "measurement.photo.remove_failed", defaultValue: "Couldn’t remove the photo. Try again.")
        }
    }
}
