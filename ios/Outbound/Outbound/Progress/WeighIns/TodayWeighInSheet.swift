import SwiftUI

struct TodayWeighInRequest: Identifiable {
    let id = UUID()
    let account: ActivityAccountContext
}

struct TodayWeighInSheet: View {
    @EnvironmentObject private var activities: ActivityStore
    @Environment(\.dismiss) private var dismiss
    @Environment(\.analyticsManager) private var analytics
    @State private var editor: WeighInEditorModel?
    @State private var calendarAttempt = 0
    @State private var didFinishCalendarAttempt = false
    @State private var didTrackOpen = false
    @State private var didTrackEditor = false

    private let store: WeighInStore
    private let preferredUnit: WeighInUnit
    private let onDone: (WeighInEditorModel.Action) -> Void

    init(
        account: ActivityAccountContext,
        timeZoneID: String?,
        preferredUnit: WeighInUnit,
        onDone: @escaping (WeighInEditorModel.Action) -> Void
    ) {
        let store = WeighInStore.shared(for: account)
        self.store = store
        self.preferredUnit = preferredUnit
        self.onDone = onDone
        _editor = State(initialValue: Self.makeEditor(store: store, timeZoneID: timeZoneID, unit: preferredUnit))
    }

    var body: some View {
        Group {
            if let editor, store.hasAccount {
                WeighInEditor(model: editor, onDone: onDone)
            } else {
                calendarPreparation
            }
        }
        .onAppear {
            guard !didTrackOpen, store.hasAccount else { return }
            didTrackOpen = true
            track("opened_from_today")
        }
        .onChange(of: editor != nil, initial: true) { _, hasEditor in
            guard hasEditor, !didTrackEditor, store.hasAccount else { return }
            didTrackEditor = true
            track("add_opened")
        }
        .onChange(of: timeZoneID) { _, _ in prepareEditor() }
        .task(id: calendarAttempt) {
            guard editor == nil, store.hasAccount, !Task.isCancelled else { return }
            prepareEditor()
            guard editor == nil else { return }
            await ActivityAccountBoundary.$operation.withValue(store.account) {
                guard !Task.isCancelled, store.hasAccount else { return }
                await activities.refreshAccountStatistics()
            }
            guard !Task.isCancelled, store.hasAccount else { return }
            prepareEditor()
            didFinishCalendarAttempt = true
        }
    }

    private var timeZoneID: String? { activities.currentAccountStatistics?.timeZone }

    private var calendarPreparation: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: OutboundSpacing.standard) {
                    if !didFinishCalendarAttempt || activities.statisticsIsLoading {
                        ProgressView()
                    } else {
                        Text(String(localized: "weight.calendar.failed", defaultValue: "Couldn’t load your account calendar."))
                            .outboundTextStyle(.body)
                        Button {
                            didFinishCalendarAttempt = false
                            calendarAttempt += 1
                        } label: {
                            Text(String(localized: "common.retry", defaultValue: "Retry")).outboundTapTarget()
                        }
                        .buttonStyle(OutboundButtonStyle(.secondary))
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(OutboundSpacing.screen)
            }
            .navigationTitle(String(localized: "weight.add", defaultValue: "Add weigh-in"))
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button(String(localized: "common.cancel", defaultValue: "Cancel")) { dismiss() }
                }
            }
        }
    }

    private func prepareEditor() {
        guard editor == nil else { return }
        editor = Self.makeEditor(store: store, timeZoneID: timeZoneID, unit: preferredUnit)
    }

    private static func makeEditor(store: WeighInStore, timeZoneID: String?, unit: WeighInUnit) -> WeighInEditorModel? {
        guard store.hasAccount, let timeZoneID, let timeZone = TimeZone(identifier: timeZoneID) else { return nil }
        return WeighInEditorModel(store: store, entry: nil, today: WeighInDay(Date(), in: timeZone), preferredUnit: unit)
    }

    private func track(_ result: String) {
        Task { await analytics?.track(.init(.featureExposed, properties: [
            .feature: .string("weigh_in"), .result: .string(result)
        ])) }
    }
}
