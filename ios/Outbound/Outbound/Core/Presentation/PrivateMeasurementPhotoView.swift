import SwiftUI

/// Shared owner-only photo presentation. Photos are fetched when opened and held in memory.
struct PrivateMeasurementPhotoView: View {
    let title: String
    let account: ActivityAccountContext
    let load: () async throws -> Data
    var missingMessage: String?
    var remove: (() async throws -> Void)?
    var didRemove: (() -> Void)?
    @Environment(\.dismiss) private var dismiss
    @EnvironmentObject private var auth: AuthStore
    @State private var image: UIImage?
    @State private var status: Status = .loading
    @State private var attempt = 0
    @State private var confirmsRemoval = false
    @State private var isRemoving = false
    @State private var removalFailed = false

    private enum Status { case loading, ready, missing, failed }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: OutboundSpacing.standard) {
                    switch status {
                    case .loading:
                        ProgressView(String(localized: "measurement.photo.loading", defaultValue: "Loading photo…"))
                    case .ready:
                        if let image {
                            Image(uiImage: image).resizable().scaledToFit().accessibilityLabel(title)
                        }
                        if remove != nil {
                            Button(role: .destructive) { confirmsRemoval = true } label: {
                                Text(String(localized: "measurement.photo.remove", defaultValue: "Remove photo")).outboundTapTarget()
                            }
                            .buttonStyle(OutboundButtonStyle(.secondary))
                            .disabled(isRemoving)
                        }
                    case .missing:
                        Text(missingMessage ?? String(localized: "measurement.photo.missing", defaultValue: "This photo is no longer available."))
                            .outboundTextStyle(.body)
                    case .failed:
                        Text(String(localized: "measurement.photo.load_failed", defaultValue: "Couldn’t load this photo."))
                            .outboundTextStyle(.body)
                        Button { attempt += 1 } label: {
                            Text(String(localized: "common.retry", defaultValue: "Retry")).outboundTapTarget()
                        }.buttonStyle(OutboundButtonStyle(.secondary))
                    }
                }
                .padding(OutboundSpacing.screen)
                .frame(maxWidth: .infinity, alignment: .leading)
            }
            .navigationTitle(title)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button(String(localized: "common.close", defaultValue: "Close")) { dismiss() }.disabled(isRemoving)
                }
            }
            .alert(String(localized: "measurement.photo.remove_confirm", defaultValue: "Remove this photo?"), isPresented: $confirmsRemoval) {
                Button(String(localized: "common.cancel", defaultValue: "Cancel"), role: .cancel) {}
                Button(String(localized: "measurement.photo.remove", defaultValue: "Remove photo"), role: .destructive) { isRemoving = true }
            }
            .overlay(alignment: .top) {
                if removalFailed {
                    PrivateMeasurementToast(text: String(localized: "measurement.photo.remove_failed", defaultValue: "Couldn’t remove the photo. Try again."))
                }
            }
        }
        .task(id: attempt) { await fetch() }
        .task(id: isRemoving) {
            guard isRemoving, let remove else { return }
            do {
                try await ActivityAccountBoundary.$operation.withValue(account, operation: remove)
                try ActivityAccountBoundary.validate(account)
                try Task.checkCancellation()
                didRemove?()
                dismiss()
            } catch {
                guard !PrivateMeasurementDiagnostics.didCancel(error) else { return }
                PrivateMeasurementDiagnostics.failure("equipment_photo_remove", error)
                isRemoving = false
                removalFailed = true
            }
        }
        .task(id: removalFailed) {
            guard removalFailed else { return }
            do { try await Task.sleep(for: .seconds(4)) } catch { return }
            removalFailed = false
        }
        .onChange(of: auth.user?.id) { _, _ in dismiss() }
        .interactiveDismissDisabled(isRemoving)
    }

    private func fetch() async {
        guard account == ActivityAccountBoundary.current else { return }
        status = .loading
        do {
            let data = try await ActivityAccountBoundary.$operation.withValue(account, operation: load)
            let decoded = try await Task.detached(priority: .userInitiated) {
                try EquipmentImageProcessor.load(data)
            }.value
            try ActivityAccountBoundary.validate(account)
            try Task.checkCancellation()
            image = decoded
            status = .ready
        } catch let APIError.http(code, _, _) where code == 404 {
            guard account == ActivityAccountBoundary.current, !Task.isCancelled else { return }
            status = .missing
        } catch {
            guard account == ActivityAccountBoundary.current, !PrivateMeasurementDiagnostics.didCancel(error) else { return }
            PrivateMeasurementDiagnostics.failure("measurement_photo_read", error)
            status = .failed
        }
    }
}

struct PrivateMeasurementToast: View {
    let text: String
    var body: some View {
        Text(text)
            .outboundTextStyle(.supporting)
            .padding(OutboundSpacing.standard)
            .background(.regularMaterial, in: RoundedRectangle(cornerRadius: OutboundRadius.control))
            .padding(OutboundSpacing.compact)
            .allowsHitTesting(false)
            .accessibilityAddTraits(.updatesFrequently)
    }
}
