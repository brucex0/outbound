import SwiftUI

struct WeighInEditor: View {
    @State var model: WeighInEditorModel
    let onDone: (WeighInEditorModel.Action) -> Void
    @Environment(\.dismiss) private var dismiss
    @Environment(\.analyticsManager) private var analytics
    @EnvironmentObject private var auth: AuthStore
    @EnvironmentObject private var connectivity: ConnectivityStore
    @FocusState private var weightFocused: Bool
    @State private var action: WeighInEditorModel.Action?
    @State private var showsCamera = false
    @State private var capturedPhoto: (UIImage, Data)?
    @State private var showsStoredPhoto = false

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    TextField(String(localized: "weight.title", defaultValue: "Weight"),
                              text: Binding(get: { model.text }, set: model.editText))
                        .keyboardType(.decimalPad)
                        .outboundInputFocus($weightFocused)
                        .accessibilityIdentifier("weighInValue")
                    Picker(String(localized: "weight.unit", defaultValue: "Unit"),
                           selection: Binding(get: { model.requiresScaleUnit ? nil : model.unit }, set: model.selectUnit)) {
                        if model.requiresScaleUnit {
                            Text(String(localized: "weight.unit.choose", defaultValue: "Choose unit"))
                                .tag(nil as WeighInUnit?)
                        }
                        ForEach(WeighInUnit.allCases, id: \.self) { Text($0.label).tag(Optional($0)) }
                    }
                    if model.requiresScaleUnit {
                        Text(String(localized: "weight.unit.from_scale", defaultValue: "Choose the unit shown on the scale."))
                            .outboundTextStyle(.supporting)
                    }
                    DatePicker(String(localized: "weight.date", defaultValue: "Date"),
                               selection: Binding(get: { model.day.date }, set: { model.day = WeighInDay($0) }),
                               in: ...model.today.date, displayedComponents: .date)
                    .environment(\.calendar, WeighInDay.calendar)
                    .environment(\.timeZone, TimeZone.gmt)
                }
                if let preview = model.pendingPhoto?.preview {
                    readingChoice(preview)
                } else {
                    photoSection
                }
                if model.needsReload {
                    Section {
                        Button { start(.reload) } label: {
                            Text(String(localized: "weight.load_latest", defaultValue: "Load latest version")).outboundTapTarget()
                        }
                    }
                }
                if model.entry != nil {
                    Section {
                        Button(role: .destructive) { model.confirmation = .delete } label: {
                            Text(String(localized: "weight.delete", defaultValue: "Delete weigh-in")).outboundTapTarget()
                        }
                        .disabled(model.needsReload)
                    }
                }
            }
            .disabled(action != nil)
            .scrollDismissesKeyboard(.interactively)
            .outboundDismissKeyboardOnOutsideTap { weightFocused = false }
            .outboundInputBoundary(isActive: !showsCamera && !showsStoredPhoto)
            .navigationTitle(model.entry == nil
                             ? String(localized: "weight.add", defaultValue: "Add weigh-in")
                             : String(localized: "weight.edit", defaultValue: "Edit weigh-in"))
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button(String(localized: "common.cancel", defaultValue: "Cancel")) { dismiss() }
                        .disabled(action != nil)
                }
                ToolbarItem(placement: .confirmationAction) {
                    if action != nil {
                        ProgressView()
                    } else {
                        Button(String(localized: "common.save", defaultValue: "Save")) { start(.save) }
                            .disabled(model.grams == nil || model.needsReload || model.isReadingPhoto || model.pendingPhoto != nil)
                            .accessibilityIdentifier("weighInSave")
                    }
                }
            }
            .alert(confirmationTitle, isPresented: Binding(
                get: { model.confirmation != nil },
                set: { if !$0 { model.confirmation = nil } }
            ), presenting: model.confirmation) { confirmation in
                Button(String(localized: "common.cancel", defaultValue: "Cancel"), role: .cancel) {}
                switch confirmation {
                case .duplicate(let entry, let withoutPhoto):
                    Button(String(localized: "weight.duplicate.update", defaultValue: "Update weigh-in")) {
                        model.confirmDuplicate(entry, withoutPhoto: withoutPhoto)
                        start(withoutPhoto ? .saveWithoutPhoto : .save)
                    }
                case .delete:
                    Button(String(localized: "weight.delete", defaultValue: "Delete weigh-in"), role: .destructive) {
                        start(.delete)
                    }
                case .stale:
                    Button(String(localized: "weight.load_latest", defaultValue: "Load latest version")) { start(.reload) }
                }
            } message: { confirmation in
                switch confirmation {
                case .duplicate(let entry, _):
                    let date = entry.measuredOn.localized(template: "yMMMd")
                    Text(String(localized: "weight.duplicate.message", defaultValue: "There’s already a weigh-in for \(date). Update it with the details you entered?"))
                case .delete:
                    Text(String(localized: "weight.delete.message", defaultValue: "The reading and any attached photo will be deleted."))
                case .stale:
                    Text(String(localized: "weight.stale.message", defaultValue: "Load the latest version before saving your changes."))
                }
            }
            .overlay(alignment: .top) {
                if let toast = model.toast { PrivateMeasurementToast(text: toast) }
            }
        }
        .fullScreenCover(isPresented: $showsCamera, onDismiss: {
            if let (image, jpeg) = capturedPhoto { model.capture(image, jpeg: jpeg) }
            capturedPhoto = nil
        }) {
            NavigationStack {
                MeasurementCameraView(isScale: true, onCapture: { image, jpeg in
                    guard showsCamera else { return }
                    if model.store.hasAccount { capturedPhoto = (image, jpeg) }
                    showsCamera = false
                }, onCancel: {
                    capturedPhoto = nil
                    showsCamera = false
                })
            }
        }
        .sheet(isPresented: $showsStoredPhoto) {
            if let entry = model.entry {
                PrivateMeasurementPhotoView(
                    title: String(localized: "weight.photo.title", defaultValue: "Scale photo"),
                    account: model.store.account,
                    load: { try await APIClient.shared.fetchWeighInPhoto(entry.id) }
                )
            }
        }
        .interactiveDismissDisabled(action != nil)
        .task(id: action) {
            guard let action else { return }
            if await model.perform(action, track: track), model.store.hasAccount, !Task.isCancelled {
                onDone(action)
                dismiss()
            }
            self.action = nil
        }
        .task(id: model.toast) {
            guard model.toast != nil else { return }
            do { try await Task.sleep(for: .seconds(4)) } catch { return }
            model.toast = nil
        }
        .onChange(of: auth.user?.id) { _, _ in
            model.cancelReading()
            action = nil
            dismiss()
        }
        .onDisappear {
            if !showsCamera && !showsStoredPhoto { model.cancelReading() }
        }
    }

    private func readingChoice(_ preview: UIImage) -> some View {
        Section {
            Text(String(localized: "weight.photo.reading_consent", defaultValue: "Read online sends this photo to Google Gemini through Plainstride to read the scale. You can also read it on your iPhone."))
                .outboundTextStyle(.supporting)
            Button {
                model.readPhoto(.online, connectivity: connectivity, track: track)
            } label: {
                Text(String(localized: "weight.photo.read_online", defaultValue: "Read online")).outboundTapTarget()
            }
            Button {
                model.readPhoto(.onDevice, connectivity: connectivity, track: track)
            } label: {
                Text(String(localized: "weight.photo.read_on_iphone", defaultValue: "Read on iPhone")).outboundTapTarget()
            }
            Button(role: .cancel) {
                model.cancelPhotoChoice()
                track("reading_choice_cancelled")
            } label: {
                Text(String(localized: "common.cancel", defaultValue: "Cancel")).outboundTapTarget()
            }
            photoPreview(preview)
        } header: {
            Text(String(localized: "weight.photo.reading_choice", defaultValue: "Read scale photo"))
                .accessibilityAddTraits(.isHeader)
        }
    }

    private func photoPreview(_ image: UIImage) -> some View {
        Image(uiImage: image)
            .resizable()
            .scaledToFit()
            .frame(maxWidth: .infinity, maxHeight: 220)
            .accessibilityLabel(String(localized: "weight.photo.title", defaultValue: "Scale photo"))
    }

    private var photoSection: some View {
        Section {
            switch model.photo {
            case .captured(_, let image):
                photoPreview(image)
                Toggle(String(localized: "weight.photo.keep", defaultValue: "Keep scale photo"), isOn: $model.keepsCapturedPhoto)
                photoAction(replace: true)
                removePhotoButton
            case .unchanged:
                if model.entry?.hasPhoto == true {
                    Button {
                        weightFocused = false
                        showsStoredPhoto = true
                    } label: {
                        Label(String(localized: "weight.photo.view", defaultValue: "View scale photo"), systemImage: "photo")
                            .outboundTapTarget()
                    }
                    photoAction(replace: true)
                    removePhotoButton
                } else {
                    photoAction(replace: false)
                }
            case .remove:
                photoAction(replace: false)
            }
            if model.isReadingPhoto {
                ProgressView(String(localized: "weight.photo.reading", defaultValue: "Reading scale photo…"))
                    .accessibilityAddTraits(.updatesFrequently)
            } else if model.needsManualReading {
                Text(String(localized: "weight.photo.manual", defaultValue: "Couldn’t read a clear weight and unit. Enter the weight manually or retake the photo."))
                    .outboundTextStyle(.supporting)
            } else if let reading = model.reading {
                let value = suggestionLabel(reading)
                Text(String(localized: "weight.photo.review_reading", defaultValue: "Check the reading against your scale."))
                    .outboundTextStyle(.supporting)
                Button {
                    model.acceptReading(reading)
                    track("suggestion_accepted")
                } label: {
                    Text(String(localized: "weight.photo.reading_use", defaultValue: "Use \(value)")).outboundTapTarget()
                }
            }
            if model.photoUploadFailed, model.keepsCapturedPhoto {
                Text(String(localized: "weight.photo.upload_failed", defaultValue: "Couldn’t upload the scale photo. Use Save to retry, or continue without the new photo."))
                    .outboundTextStyle(.supporting)
                Button { start(.saveWithoutPhoto) } label: {
                    Text(model.entry?.hasPhoto == true
                         ? String(localized: "weight.photo.skip_replacement", defaultValue: "Save without new photo")
                         : String(localized: "weight.photo.skip", defaultValue: "Save without photo"))
                        .outboundTapTarget()
                }
                .disabled(model.grams == nil || model.needsReload || model.isReadingPhoto)
            }
        }
    }

    private func suggestionLabel(_ suggestion: ScalePhotoSuggestion) -> String {
        switch suggestion {
        case .reading(let reading): reading.unit.formatted(grams: reading.grams)
        case .needsUnit(let amount): amount.formatted(.number.grouping(.never).precision(.fractionLength(0...3)))
        }
    }

    private func photoAction(replace: Bool) -> some View {
        Button {
            weightFocused = false
            model.cancelReading()
            showsCamera = true
            track("camera_opened")
        } label: {
            Label(replace ? String(localized: "weight.photo.replace", defaultValue: "Replace photo")
                  : String(localized: "weight.photo.take", defaultValue: "Take scale photo"), systemImage: "camera")
            .outboundTapTarget()
        }
    }

    private var removePhotoButton: some View {
        Button(role: .destructive) { model.removePhoto() } label: {
            Text(String(localized: "measurement.photo.remove", defaultValue: "Remove photo")).outboundTapTarget()
        }
    }

    private var confirmationTitle: String {
        switch model.confirmation {
        case .duplicate: String(localized: "weight.duplicate.title", defaultValue: "Weigh-in already exists")
        case .delete: String(localized: "weight.delete.title", defaultValue: "Delete this weigh-in?")
        case .stale: String(localized: "weight.stale.title", defaultValue: "This weigh-in changed")
        case nil: ""
        }
    }

    private func start(_ action: WeighInEditorModel.Action) {
        weightFocused = false
        self.action = action
    }

    private func track(_ result: String) {
        Task { await analytics?.track(.init(.featureExposed, properties: [
            .feature: .string("weigh_in"), .result: .string(result)
        ])) }
    }
}
