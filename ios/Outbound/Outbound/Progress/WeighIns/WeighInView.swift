import Charts
import SwiftUI

/// Capture the epoch whenever the authenticated account changes, including relogin.
struct WeighInDestination: View {
    @EnvironmentObject private var auth: AuthStore
    var entry: Entry = .progress

    enum Entry { case progress, me, today }

    var body: some View {
        let account = ActivityAccountBoundary.current
        WeighInView(account: account, entry: entry)
            .toolbar(.visible, for: .navigationBar)
            .id(account.epoch)
            .accessibilityIdentifier(auth.user == nil ? "weightSignedOut" : "weight")
    }
}

struct WeighInHistoryLink: View {
    let entry: WeighInDestination.Entry
    let identifier: String

    var body: some View {
        NavigationLink {
            WeighInDestination(entry: entry)
        } label: {
            OutboundCard(contentPadding: OutboundSpacing.standard) {
                HStack(spacing: OutboundSpacing.standard) {
                    Label(String(localized: "weight.title", defaultValue: "Weight"), systemImage: "scalemass")
                        .outboundTextStyle(.sectionHeading)
                    Spacer()
                    Image(systemName: "chevron.forward").outboundTextStyle(.caption)
                        .foregroundStyle(.secondary).accessibilityHidden(true)
                }
            }
            .outboundTapTarget()
        }
        .buttonStyle(.plain)
        .accessibilityIdentifier(identifier)
    }
}

private struct WeighInView: View {
    @EnvironmentObject private var activityStore: ActivityStore
    @EnvironmentObject private var measurements: MeasurementPreferences
    @Environment(\.analyticsManager) private var analytics
    @Environment(\.dynamicTypeSize) private var textSize
    @State private var store: WeighInStore
    @State private var range: Range = .month
    @State private var now = Date()
    @State private var editor: EditorPresentation?
    @State private var toast: String?
    @State private var didTrackOpen = false
    @State private var didOpenTodayEditor = false
    let entry: WeighInDestination.Entry

    init(account: ActivityAccountContext, entry: WeighInDestination.Entry) {
        self.entry = entry
        _store = State(initialValue: WeighInStore(account: account))
    }

    private var unit: WeighInUnit { measurements.unitSystem == .metric ? .kilograms : .pounds }
    private var today: WeighInDay? {
        activityStore.currentAccountStatistics.flatMap { TimeZone(identifier: $0.timeZone) }
            .map { WeighInDay(now, in: $0) }
    }

    private enum Range: Int, CaseIterable {
        case month = 30, quarter = 90
        var label: String {
            switch self {
            case .month: String(localized: "weight.range.30", defaultValue: "30 days")
            case .quarter: String(localized: "weight.range.90", defaultValue: "90 days")
            }
        }
    }

    private struct EditorPresentation: Identifiable {
        let id = UUID()
        let model: WeighInEditorModel
    }

    var body: some View {
        ScrollView {
            LazyVStack(alignment: .leading, spacing: OutboundSpacing.section) {
                content
            }
            .padding(OutboundSpacing.screen)
        }
        .background(Color(.systemGroupedBackground))
        .navigationTitle(String(localized: "weight.title", defaultValue: "Weight"))
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            if store.hasAccount, store.history?.entries.isEmpty != true {
                ToolbarItem(placement: .primaryAction) {
                    Button { openEditor(nil) } label: {
                        Label(String(localized: "weight.add", defaultValue: "Add weigh-in"), systemImage: "plus")
                    }
                    .disabled(today == nil)
                    .accessibilityIdentifier("weighInAdd")
                }
            }
        }
        .sheet(item: $editor, onDismiss: {
            Task { await store.refresh() }
        }) { presentation in
            WeighInEditor(model: presentation.model) { action in
                toast = action == .delete
                    ? String(localized: "weight.deleted", defaultValue: "Weigh-in deleted")
                    : String(localized: "weight.saved", defaultValue: "Weigh-in saved")
            }
        }
        .overlay(alignment: .top) {
            if let toast { PrivateMeasurementToast(text: toast) }
        }
        .task(id: toast) {
            guard toast != nil else { return }
            do { try await Task.sleep(for: .seconds(4)) } catch { return }
            toast = nil
        }
        .task {
            if !didTrackOpen {
                didTrackOpen = true
                track(store.hasAccount ? "opened" : "signed_out")
                if entry == .me { track("opened_from_me") }
                if entry == .today { track("opened_from_today") }
            }
            await store.refresh()
        }
        .task {
            if store.hasAccount, today == nil { await activityStore.refreshAccountStatistics() }
        }
        .onChange(of: today, initial: true) { _, day in
            guard entry == .today, !didOpenTodayEditor, day != nil, store.hasAccount else { return }
            didOpenTodayEditor = true
            openEditor(nil)
        }
        .refreshable { await refresh() }
        .onReceive(NotificationCenter.default.publisher(for: UIApplication.significantTimeChangeNotification)) { _ in
            now = Date()
        }
        .onReceive(NotificationCenter.default.publisher(for: UIApplication.didBecomeActiveNotification)) { _ in
            now = Date()
        }
        .onDisappear { store.cancelRead() }
        .onChange(of: range) { _, value in track(value == .month ? "range_30_days" : "range_90_days") }
    }

    @ViewBuilder private var content: some View {
        if !store.hasAccount {
            Text(String(localized: "weight.signed_out", defaultValue: "Sign in to record and view your weigh-ins."))
                .outboundTextStyle(.body)
        } else {
            if store.readFailure == .history {
                recovery(store.history?.entries.isEmpty == false
                         ? String(localized: "weight.refresh.failed", defaultValue: "Couldn’t refresh your weigh-ins. Showing saved readings.")
                         : String(localized: "weight.load.failed", defaultValue: "Couldn’t load your weigh-ins."), action: refresh)
            } else if today == nil, !activityStore.statisticsIsLoading, store.history != nil {
                recovery(String(localized: "weight.calendar.failed", defaultValue: "Couldn’t load your account calendar."), action: refresh)
            }
            if let history = store.history {
                if let latest = history.entries.first {
                    summary(latest, entries: history.entries)
                    readings(history)
                } else if store.readFailure == nil {
                    Text(String(localized: "weight.empty", defaultValue: "No weigh-ins yet.")).outboundTextStyle(.body)
                    if today != nil {
                        Button { openEditor(nil) } label: {
                            Label(String(localized: "weight.add", defaultValue: "Add weigh-in"), systemImage: "plus").outboundTapTarget()
                        }.buttonStyle(OutboundButtonStyle(.primary))
                    }
                }
            } else if store.readFailure == nil {
                ProgressView(String(localized: "weight.load", defaultValue: "Loading weigh-ins…"))
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
        }
    }

    private func summary(_ latest: WeighIn, entries: [WeighIn]) -> some View {
        OutboundCard {
            VStack(alignment: .leading, spacing: OutboundSpacing.standard) {
                VStack(alignment: .leading, spacing: OutboundSpacing.compact / 2) {
                    Text(String(localized: "weight.latest", defaultValue: "Latest weigh-in"))
                        .outboundTextStyle(.supporting).foregroundStyle(.secondary)
                    Text(unit.formatted(grams: latest.weightGrams)).outboundTextStyle(.metric)
                    Text(latest.measuredOn.localized(template: "yMMMd"))
                        .outboundTextStyle(.caption).foregroundStyle(.secondary)
                }
                if let today {
                    Picker(String(localized: "weight.range", defaultValue: "Weight chart range"), selection: $range) {
                        ForEach(Range.allCases, id: \.self) { range in Text(range.label).tag(range) }
                    }.pickerStyle(.segmented)
                    let start = today.adding(days: 1 - range.rawValue)
                    let visible = entries.filter { (start...today).contains($0.measuredOn) }
                    if visible.isEmpty {
                        Text(String(localized: "weight.range.empty", defaultValue: "No weigh-ins in this range."))
                            .outboundTextStyle(.supporting).foregroundStyle(.secondary)
                    } else {
                        WeighInChart(entries: visible, start: start, end: today, unit: unit)
                    }
                }
            }
        }
    }

    private func readings(_ page: WeighInPage) -> some View {
        VStack(alignment: .leading, spacing: OutboundSpacing.compact) {
            Text(String(localized: "weight.history", defaultValue: "Weigh-ins"))
                .outboundTextStyle(.sectionHeading).accessibilityAddTraits(.isHeader)
            ForEach(page.entries) { entry in
                Button { openEditor(entry) } label: {
                    OutboundCard(contentPadding: OutboundSpacing.standard) {
                        row(entry)
                    }.outboundTapTarget()
                }
                .buttonStyle(.plain)
                .disabled(today == nil)
            }
            if store.readFailure == .older {
                recovery(String(localized: "weight.older.failed", defaultValue: "Couldn’t load older weigh-ins."), action: store.loadOlder)
            } else if page.nextBefore != nil {
                Button {
                    Task { await store.loadOlder() }
                } label: {
                    Text(String(localized: "weight.older", defaultValue: "Load older weigh-ins")).outboundTapTarget()
                }
                .buttonStyle(OutboundButtonStyle(.secondary))
                .disabled(store.isReading)
            }
        }
    }

    private func row(_ entry: WeighIn) -> some View {
        HStack(spacing: OutboundSpacing.standard) {
            let layout = textSize.isAccessibilitySize
                ? AnyLayout(VStackLayout(alignment: .leading, spacing: OutboundSpacing.compact / 2))
                : AnyLayout(HStackLayout(spacing: OutboundSpacing.compact))
            layout {
                Text(entry.measuredOn.localized(template: "yMMMd")).outboundTextStyle(.body)
                if !textSize.isAccessibilitySize { Spacer(minLength: OutboundSpacing.compact) }
                Text(unit.formatted(grams: entry.weightGrams)).outboundTextStyle(.body).monospacedDigit()
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            if entry.hasPhoto {
                Image(systemName: "photo").foregroundStyle(.secondary)
                    .accessibilityLabel(String(localized: "weight.photo.attached", defaultValue: "Scale photo attached"))
            }
            Image(systemName: "chevron.forward").outboundTextStyle(.caption).foregroundStyle(.secondary).accessibilityHidden(true)
        }
        .accessibilityElement(children: .combine)
    }

    private func recovery(_ text: String, action: @escaping () async -> Void) -> some View {
        VStack(alignment: .leading, spacing: OutboundSpacing.compact) {
            Text(text).outboundTextStyle(.supporting)
            Button { Task { await action() } } label: {
                Text(String(localized: "common.retry", defaultValue: "Retry")).outboundTapTarget()
            }.buttonStyle(OutboundButtonStyle(.secondary))
                .disabled(store.isReading || activityStore.statisticsIsLoading)
        }
    }

    private func refresh() async {
        await store.refresh(force: true)
        if today == nil { await activityStore.refreshAccountStatistics() }
    }

    private func openEditor(_ entry: WeighIn?) {
        guard let today, store.hasAccount else { return }
        if entry == nil { didOpenTodayEditor = true }
        editor = .init(model: WeighInEditorModel(store: store, entry: entry, today: today, preferredUnit: unit))
        track(entry == nil ? "add_opened" : "edit_opened")
    }

    private func track(_ result: String) {
        Task { await analytics?.track(.init(.featureExposed, properties: [
            .feature: .string("weigh_in"), .result: .string(result)
        ])) }
    }
}

private struct WeighInChart: View {
    let entries: [WeighIn]
    let start: WeighInDay
    let end: WeighInDay
    let unit: WeighInUnit
    @Environment(\.outboundTheme) private var theme
    @ScaledMetric(relativeTo: .body) private var height: CGFloat = 170

    private var dayLabel: String { String(localized: "weight.date", defaultValue: "Date") }
    private var readingLabel: String { String(localized: "weight.chart.reading", defaultValue: "Weigh-in") }
    private var averageLabel: String { String(localized: "weight.chart.average", defaultValue: "Weekly average") }

    private var averages: [WeighIn.WeeklyAverage] {
        WeighIn.weeklyAverages(entries).filter { $0.monday >= start.date }
    }

    private var yRange: ClosedRange<Double> {
        let values = entries.map { Double($0.weightGrams) / unit.gramsPerUnit }
        let low = values.min() ?? 1
        let high = values.max() ?? low
        let padding = max((high - low) * 0.15, 0.25)
        return max(0, low - padding)...(high + padding)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: OutboundSpacing.compact) {
            Chart {
                ForEach(entries) { entry in
                    PointMark(x: .value(dayLabel, entry.measuredOn.date),
                              y: .value(readingLabel, Double(entry.weightGrams) / unit.gramsPerUnit))
                    .symbol(.circle).foregroundStyle(theme.actionColor)
                    .accessibilityLabel(entry.measuredOn.localized(template: "yMMMd"))
                    .accessibilityValue(unit.formatted(grams: entry.weightGrams))
                }
                ForEach(averages) { average in
                    let date = WeighInDay(average.monday).localized(template: "yMMMd")
                    PointMark(x: .value(dayLabel, average.monday),
                              y: .value(averageLabel, average.grams / unit.gramsPerUnit))
                    .symbol(.diamond).foregroundStyle(OutboundPalette.primaryText)
                    .accessibilityLabel(String(localized: "weight.chart.average_week_accessibility", defaultValue: "Average for week of \(date)"))
                    .accessibilityValue(unit.formatted(grams: Int(average.grams.rounded())))
                }
            }
            .chartXScale(domain: start.date...end.date, range: .plotDimension(padding: 6))
            .chartYScale(domain: yRange)
            .chartXAxis {
                AxisMarks(values: .automatic(desiredCount: 4)) { value in
                    AxisGridLine()
                    if let date = value.as(Date.self) {
                        AxisValueLabel { Text(WeighInDay(date).localized(template: "MMMd")) }
                    }
                }
            }
            .frame(height: height)
            .environment(\.calendar, WeighInDay.calendar)
            .environment(\.timeZone, TimeZone.gmt)
            VStack(alignment: .leading, spacing: OutboundSpacing.compact / 2) {
                Label {
                    Text(readingLabel)
                } icon: {
                    Image(systemName: "circle.fill").foregroundStyle(theme.actionColor)
                }
                if !averages.isEmpty {
                    Label {
                        Text(averageLabel)
                    } icon: {
                        Image(systemName: "diamond.fill").foregroundStyle(OutboundPalette.primaryText)
                    }
                }
            }.outboundTextStyle(.caption)
        }
    }
}
