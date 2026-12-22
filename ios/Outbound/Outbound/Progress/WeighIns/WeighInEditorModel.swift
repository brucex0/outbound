import Observation
import UIKit

@Observable @MainActor final class WeighInEditorModel {
    enum Action: Equatable { case save, saveWithoutPhoto, delete, reload }
    enum Photo {
        case unchanged, remove, captured(MeasurementPhoto, UIImage)
    }
    enum Confirmation: Identifiable {
        case duplicate(WeighIn, withoutPhoto: Bool), delete, stale
        var id: Int {
            switch self {
            case .duplicate: 0
            case .delete: 1
            case .stale: 2
            }
        }
    }

    let store: WeighInStore
    let today: WeighInDay
    private let newID = UUID()
    private var photoTask: Task<Void, Never>?
    private var photoGeneration = UUID()
    private var stagedUpload: (clientID: UUID, serverID: String)?
    private var hasManualInput = false
    private var textHasKnownUnit = true
    private(set) var entry: WeighIn?
    private(set) var unit: WeighInUnit
    private(set) var text: String
    var day: WeighInDay
    private(set) var photo: Photo = .unchanged
    var keepsCapturedPhoto = false
    private(set) var reading: ScalePhotoSuggestion?
    private(set) var requiresScaleUnit = false
    private(set) var isReadingPhoto = false
    private(set) var needsManualReading = false
    private(set) var photoUploadFailed = false
    private(set) var needsReload = false
    var confirmation: Confirmation?
    var toast: String?
    var grams: Int? { requiresScaleUnit ? nil : unit.parse(text) }

    init(store: WeighInStore, entry: WeighIn?, today: WeighInDay, preferredUnit: WeighInUnit) {
        self.store = store
        self.entry = entry
        self.today = today
        unit = preferredUnit
        day = entry?.measuredOn ?? today
        text = entry.map { preferredUnit.number(grams: $0.weightGrams) } ?? ""
    }

    func editText(_ newValue: String) {
        text = newValue
        hasManualInput = true
        textHasKnownUnit = false
    }

    func selectUnit(_ value: WeighInUnit?) {
        guard let value else { return }
        if requiresScaleUnit {
            unit = value
            requiresScaleUnit = false
            hasManualInput = true
            return
        }
        guard value != unit else { return }
        if textHasKnownUnit, let grams { text = value.number(grams: grams) }
        unit = value
        hasManualInput = true
    }

    func acceptReading(_ suggestion: ScalePhotoSuggestion) {
        switch suggestion {
        case .reading(let reading):
            unit = reading.unit
            text = reading.unit.number(grams: reading.grams)
            requiresScaleUnit = false
            textHasKnownUnit = false
        case .needsUnit(let amount):
            text = amount.formatted(.number.grouping(.never).precision(.fractionLength(0...3)))
            requiresScaleUnit = true
            textHasKnownUnit = false
        }
        self.reading = nil
    }

    func capture(_ image: UIImage, track: @escaping (String) -> Void) {
        cancelReading()
        let generation = photoGeneration
        isReadingPhoto = true
        reading = nil
        needsManualReading = false
        photoTask = Task {
            do {
                let data = try await Task.detached(priority: .userInitiated) {
                    try EquipmentImageProcessor.measurementJPEG(image)
                }.value
                guard captureIsCurrent(generation) else { return }
                guard let preview = UIImage(data: data) else { throw URLError(.cannotDecodeContentData) }
                photo = .captured(MeasurementPhoto(jpeg: data), preview)
                keepsCapturedPhoto = false
                stagedUpload = nil
                photoUploadFailed = false
                let detected: ScalePhotoSuggestion?
                do {
                    let recognition = Task.detached(priority: .userInitiated) { try ScalePhotoReader.read(jpeg: data) }
                    detected = try await withTaskCancellationHandler {
                        try await recognition.value
                    } onCancel: {
                        recognition.cancel()
                    }
                } catch {
                    guard captureIsCurrent(generation) else { return }
                    PrivateMeasurementDiagnostics.failure("scale_photo_read", error)
                    detected = nil
                }
                guard captureIsCurrent(generation) else { return }
                isReadingPhoto = false
                if let detected {
                    if hasManualInput || entry != nil { reading = detected }
                    else { acceptReading(detected) }
                    track("read")
                } else {
                    needsManualReading = true
                    track("manual_fallback")
                }
            } catch {
                guard captureIsCurrent(generation) else { return }
                isReadingPhoto = false
                PrivateMeasurementDiagnostics.failure("scale_photo_prepare", error)
                toast = String(localized: "weight.photo.prepare_failed", defaultValue: "Couldn’t prepare the photo. Take another photo or enter the weight.")
                track("prepare_failed")
            }
        }
    }

    func removePhoto() {
        cancelReading()
        photo = entry?.hasPhoto == true ? .remove : .unchanged
        stagedUpload = nil
        photoUploadFailed = false
        needsManualReading = false
        reading = nil
    }

    func cancelReading() {
        photoGeneration = UUID()
        photoTask?.cancel()
        photoTask = nil
        isReadingPhoto = false
    }

    func confirmDuplicate(_ duplicate: WeighIn, withoutPhoto: Bool) {
        if duplicate.id == newID, duplicate.hasPhoto {
            switch photo {
            case .unchanged: photo = .remove
            case .captured where withoutPhoto || !keepsCapturedPhoto: photo = .remove
            default: break
            }
        }
        entry = duplicate
    }

    func perform(_ action: Action, track: (String) -> Void) async -> Bool {
        guard store.hasAccount else { return false }
        toast = nil
        switch action {
        case .reload:
            await loadCurrent()
            return false
        case .delete:
            guard let entry else { return false }
            do {
                try await store.delete(entry)
                track("deleted")
                return true
            } catch {
                handleMutationFailure(error, action: .delete, track: track)
                return false
            }
        case .save, .saveWithoutPhoto:
            guard !needsReload, let grams, day <= today else { return false }
            let withoutPhoto = action == .saveWithoutPhoto
            let change: WeighInPhotoChange
            do {
                change = try await resolvePhoto(withoutNewPhoto: withoutPhoto)
            } catch {
                guard !PrivateMeasurementDiagnostics.didCancel(error) else { return false }
                PrivateMeasurementDiagnostics.failure("scale_photo_upload", error)
                photoUploadFailed = true
                track("photo_upload_failed")
                return false
            }
            do {
                let editing = entry != nil
                _ = try await store.save(id: newID, current: entry, day: day, grams: grams, photo: change)
                track(editing ? "updated" : "added")
                return true
            } catch let APIError.http(status, _, code) where status == 409 && code == "weigh_in_create_conflict" {
                await offerDuplicate(withoutPhoto: withoutPhoto, savedCreate: true)
                track("create_conflict")
                return false
            } catch let APIError.http(status, _, code) where status == 409 && code == "day_conflict" {
                if entry == nil {
                    await offerDuplicate(withoutPhoto: withoutPhoto)
                } else {
                    toast = String(localized: "weight.day.unavailable", defaultValue: "That date already has a weigh-in. Choose a different date.")
                }
                track("day_conflict")
                return false
            } catch let APIError.http(status, message, code) where status == 404 && code == "measurement_photo_not_found" {
                PrivateMeasurementDiagnostics.failure("scale_photo_attach", APIError.http(statusCode: status, message: message, code: code))
                stagedUpload = nil
                photoUploadFailed = true
                track("photo_upload_expired")
                return false
            } catch {
                stagedUpload = nil
                handleMutationFailure(error, action: .save, track: track)
                return false
            }
        }
    }

    private func resolvePhoto(withoutNewPhoto: Bool) async throws -> WeighInPhotoChange {
        switch photo {
        case .unchanged: return .unchanged
        case .remove: return entry?.hasPhoto == true ? .remove : .unchanged
        case .captured(let photo, _):
            guard keepsCapturedPhoto, !withoutNewPhoto else { return .unchanged }
            if let stagedUpload, stagedUpload.clientID == photo.clientID { return .attach(stagedUpload.serverID) }
            let upload = try await store.inAccount {
                try await APIClient.shared.uploadMeasurementPhoto(photo, purpose: .scaleReading)
            }
            stagedUpload = (photo.clientID, upload)
            photoUploadFailed = false
            return .attach(upload)
        }
    }

    private func offerDuplicate(withoutPhoto: Bool, savedCreate: Bool = false) async {
        do {
            let current: WeighIn?
            if savedCreate {
                current = try await store.entry(id: newID)
            } else {
                current = try await store.entry(on: day)
            }
            guard let existing = current else {
                toast = String(localized: "weight.day.changed", defaultValue: "The weigh-in for this date changed. Try saving again.")
                return
            }
            confirmation = .duplicate(existing, withoutPhoto: withoutPhoto)
        } catch {
            guard !PrivateMeasurementDiagnostics.didCancel(error) else { return }
            PrivateMeasurementDiagnostics.failure("weigh_in_duplicate_read", error)
            toast = String(localized: "weight.day.lookup_failed", defaultValue: "Couldn’t load the weigh-in for this date. Try saving again.")
        }
    }

    private func handleMutationFailure(_ error: Error, action: Action, track: (String) -> Void) {
        guard !PrivateMeasurementDiagnostics.didCancel(error) else { return }
        if case let APIError.http(status, _, _) = error, entry != nil, [404, 412].contains(status) {
            needsReload = true
            confirmation = .stale
            track("revision_conflict")
            return
        }
        PrivateMeasurementDiagnostics.failure(action == .delete ? "weigh_in_delete" : "weigh_in_save", error)
        track(action == .delete ? "delete_failed" : "save_failed")
        toast = action == .delete
            ? String(localized: "weight.delete.failed", defaultValue: "Couldn’t delete the weigh-in. Try again.")
            : String(localized: "weight.save.failed", defaultValue: "Couldn’t save the weigh-in. Try again.")
    }

    private func loadCurrent() async {
        guard let entry else { return }
        do {
            let latest = try await store.entry(id: entry.id)
            try ActivityAccountBoundary.validate(store.account)
            try Task.checkCancellation()
            guard latest.revision > entry.revision else {
                toast = String(localized: "weight.load_latest.unavailable", defaultValue: "The latest weigh-in isn’t available. Close this editor and refresh Weight.")
                return
            }
            if day == entry.measuredOn { day = latest.measuredOn }
            if textHasKnownUnit, grams == entry.weightGrams {
                text = unit.number(grams: latest.weightGrams)
                textHasKnownUnit = true
            }
            self.entry = latest
            needsReload = false
        } catch {
            guard !PrivateMeasurementDiagnostics.didCancel(error) else { return }
            PrivateMeasurementDiagnostics.failure("weigh_in_revision_read", error)
            toast = String(localized: "weight.load_latest.failed", defaultValue: "Couldn’t load the latest weigh-in. Try again.")
        }
    }

    private func captureIsCurrent(_ generation: UUID) -> Bool {
        generation == photoGeneration && store.hasAccount && !Task.isCancelled
    }
}
