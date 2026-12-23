import SwiftUI

/// Private course context. Availability and course difficulty never establish training readiness.
struct EnduranceContext: Codable, Equatable, Sendable {
    var mode = "road"
    var terrain: String? = "unknown"
    var totalAscentMeters: Double?
    var longestAscentMeters: Double?
    var highAltitude: Bool?
    var extremeHeat: Bool?
    var cutoffSeconds: Int?
    var longestRecentOutingMinutes: Int?
    var similarExperience: String? = "unknown"
}

struct EnduranceContextDraft: Codable, Equatable {
    var mode = "road"
    var terrain = "unknown"
    var totalAscent = ""
    var longestAscent = ""
    var altitude = false
    var heat = false
    var cutoff = ""
    var longestOuting = ""
    var experience = "unknown"
    init() {}
    init(_ value: EnduranceContext?) {
        guard let value else { return }
        mode = value.mode; terrain = value.terrain ?? "unknown"
        totalAscent = value.totalAscentMeters.map { String($0) } ?? ""
        longestAscent = value.longestAscentMeters.map { String($0) } ?? ""
        altitude = value.highAltitude ?? false; heat = value.extremeHeat ?? false
        cutoff = value.cutoffSeconds.map(eventClock) ?? ""
        longestOuting = value.longestRecentOutingMinutes.map { eventClock($0 * 60) } ?? ""
        experience = value.similarExperience ?? "unknown"
    }
    var isValid: Bool {
        optionalNumber(totalAscent, maximum: 100_000) && optionalNumber(longestAscent, maximum: 10_000)
        && (cutoff.isEmpty || eventSeconds(cutoff) != nil)
        && (longestOuting.isEmpty || eventSeconds(longestOuting, maximum: 604800) != nil)
    }
    var value: EnduranceContext {
        .init(mode: mode, terrain: terrain, totalAscentMeters: eventNumber(totalAscent), longestAscentMeters: eventNumber(longestAscent), highAltitude: altitude ? true : nil, extremeHeat: heat ? true : nil, cutoffSeconds: eventSeconds(cutoff), longestRecentOutingMinutes: eventSeconds(longestOuting).map { max(1, $0 / 60) }, similarExperience: experience)
    }
}
func eventNumber(_ text: String) -> Double? {
    guard let value = Double(text.replacingOccurrences(of: ",", with: ".")), value.isFinite else { return nil }; return value
}
private func optionalNumber(_ text: String, maximum: Double) -> Bool { text.isEmpty || eventNumber(text).map { (0...maximum).contains($0) } == true }
func eventText(_ key: String) -> String { String(localized: String.LocalizationValue("event_flex." + key), table: "FlexibleEventGoals") }
func eventClock(_ seconds: Int) -> String { String(format: "%d:%02d:%02d", seconds / 3600, seconds / 60 % 60, seconds % 60) }
func eventSeconds(_ text: String, maximum: Int = 2592000) -> Int? {
    let raw = text.split(separator: ":", omittingEmptySubsequences: false)
    guard (2...3).contains(raw.count), raw.allSatisfy({ !$0.isEmpty && $0.allSatisfy(\.isNumber) }),
          let hours = Int(raw[0]), hours <= maximum / 3600,
          let minutes = Int(raw[1]), (0...59).contains(minutes) else { return nil }
    let seconds = raw.count == 3 ? Int(raw[2]) : 0
    guard let seconds, (0...59).contains(seconds) else { return nil }
    let total = hours * 3600 + minutes * 60 + seconds
    return (1...maximum).contains(total) ? total : nil
}

struct EventDistanceInput: View {
    @EnvironmentObject private var measurementPreferences: MeasurementPreferences
    @Environment(\.analyticsManager) private var analytics
    @AppStorage("race_distance_unit_v1") private var rememberedUnit: MeasurementUnitSystem?
    @Binding var meters: Double?
    var onConfirm: (() -> Void)?
    @State private var text = ""
    private var unit: MeasurementUnitSystem { rememberedUnit ?? measurementPreferences.unitSystem }

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            TextField(eventText("custom_distance"), text: Binding(get: { text }, set: editDistance))
                .outboundInputFocus().keyboardType(.decimalPad).textFieldStyle(.roundedBorder)
            Picker(eventText("distance_unit"), selection: Binding(get: { unit }, set: selectUnit)) {
                ForEach(MeasurementUnitSystem.allCases) { Text($0.distanceUnit).tag($0) }
            }.pickerStyle(.segmented)
            Text(eventText("distance_help")).font(.caption).foregroundStyle(.secondary)
            if let onConfirm { Button(eventText("use_distance"), action: onConfirm).buttonStyle(OutboundButtonStyle(.primary)).disabled(meters == nil) }
        }
        .onAppear { displayCanonicalDistance() }
        .onChange(of: unit) { _, _ in displayCanonicalDistance() }
    }
    private func editDistance(_ value: String) {
        guard text != value else { return }
        text = value
        meters = eventNumber(value).map(unit.distanceMeters(from:)).flatMap { $0 > 0 && $0 <= 2_000_000 ? $0 : nil }
    }
    private func selectUnit(_ value: MeasurementUnitSystem) {
        guard rememberedUnit != value else { return }
        rememberedUnit = value
        Task { await analytics?.track(.init(.preferenceChanged, properties: [.changeType: .string("event_distance_unit")])) }
    }
    private func displayCanonicalDistance() {
        guard let meters else { return }
        text = String(format: "%.12g", unit.distanceValue(meters: meters))
    }
}

/// Alternate entry derives the single canonical finish time. Invalid input clears it immediately.
struct EventTargetInput: View {
    @EnvironmentObject private var measurementPreferences: MeasurementPreferences
    @Environment(\.analyticsManager) private var analytics
    @AppStorage("race_pace_unit_v1") private var rememberedUnit: MeasurementUnitSystem?
    @Binding var seconds: Int?
    let meters: Double
    @State private var pace = false
    @State private var input = ""
    private var unit: MeasurementUnitSystem { rememberedUnit ?? measurementPreferences.unitSystem }

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Picker(eventText("goal_input"), selection: $pace) { Text(eventText("finish_time")).tag(false); Text(eventText("pace")).tag(true) }.pickerStyle(.segmented)
            TextField(eventText(pace ? "pace_input" : "time_input"), text: Binding(get: { input }, set: editTarget))
                .outboundInputFocus().keyboardType(.numbersAndPunctuation).textFieldStyle(.roundedBorder)
            if pace {
                Picker(eventText("pace_unit"), selection: Binding(get: { unit }, set: selectUnit)) {
                    ForEach(MeasurementUnitSystem.allCases) { Text($0.paceUnitSuffix).tag($0) }
                }.pickerStyle(.segmented)
            }
            Text(eventText("time_help")).font(.caption).foregroundStyle(.secondary)
        }
        .onAppear { displayCanonical() }
        .onChange(of: unit) { _, _ in if pace { displayCanonical() } }
        .onChange(of: pace) { _, _ in displayCanonical() }
        .onChange(of: meters) { _, _ in update() }
    }
    private func editTarget(_ value: String) {
        guard input != value else { return }
        input = value
        update()
    }
    private func selectUnit(_ value: MeasurementUnitSystem) {
        guard rememberedUnit != value else { return }
        rememberedUnit = value
        Task { await analytics?.track(.init(.preferenceChanged, properties: [.changeType: .string("event_pace_unit")])) }
    }
    private func displayCanonical() {
        if pace {
            let perUnit = seconds.map { Double($0) / unit.distanceValue(meters: meters) }
            input = perUnit.flatMap { Int(exactly: $0.rounded(.towardZero)) }
                .map { String(format: "%ld:%02ld", $0 / 60, $0 % 60) } ?? ""
        } else {
            input = seconds.map(eventClock) ?? ""
        }
    }
    private func update() {
        if !pace { seconds = eventSeconds(input); return }
        let parts = input.split(separator: ":", omittingEmptySubsequences: false)
        guard parts.count == 2, let minutes = Int(parts[0]), (0...119).contains(minutes), let remaining = Int(parts[1]), (0...59).contains(remaining), minutes * 60 + remaining > 0 else { seconds = nil; return }
        let total = Double(minutes * 60 + remaining) * unit.distanceValue(meters: meters)
        seconds = total.isFinite && total >= 1 && total <= 2592000 ? Int(total.rounded()) : nil
    }
}

struct SessionLimitInput: View {
    let title: String
    @Binding var minutes: Int
    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(title).font(.subheadline.weight(.semibold))
            HStack {
                Stepper(value: Binding(get: { minutes / 60 }, set: { minutes = $0 * 60 + minutes % 60 }), in: 0...(minutes % 60 == 0 ? 24 : 23)) { Text("\(minutes / 60) \(eventText("hours"))") }
                Stepper(value: Binding(get: { minutes % 60 }, set: { minutes = minutes / 60 * 60 + $0 }), in: 0...(minutes / 60 == 24 ? 0 : 59)) { Text("\(minutes % 60) \(eventText("minutes"))") }
            }
        }
    }
}

struct WeekdayLimitsInput: View {
    let days: [String]
    let usualMinutes: Int
    @Binding var limits: [String: Int]
    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
        ForEach(days.filter { limits[$0] != nil }, id: \.self) { day in
            let index = ["sun", "mon", "tue", "wed", "thu", "fri", "sat"].firstIndex(of: day) ?? 0
            Text("\(Calendar.current.weekdaySymbols[index]): \(eventClock((limits[day] ?? 0) * 60))").font(.caption)
        }
        DisclosureGroup(eventText("weekday_limits")) {
            Text(eventText("availability_help")).font(.caption).foregroundStyle(.secondary)
            ForEach(days, id: \.self) { day in
                let index = ["sun", "mon", "tue", "wed", "thu", "fri", "sat"].firstIndex(of: day) ?? 0
                Toggle(Calendar.current.weekdaySymbols[index], isOn: Binding(get: { limits[day] != nil }, set: { if $0 { limits[day] = usualMinutes } else { limits.removeValue(forKey: day) } }))
                if limits[day] != nil { SessionLimitInput(title: Calendar.current.weekdaySymbols[index], minutes: Binding(get: { limits[day] ?? usualMinutes }, set: { limits[day] = $0 })) }
            }
        }
        }
    }
}

struct EnduranceContextInput: View {
    @Binding var draft: EnduranceContextDraft
    let distanceMeters: Double
    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            Picker(eventText("event_mode"), selection: $draft.mode) { ForEach(["road", "trail", "hike", "runHike"], id: \.self) { Text(eventText($0)).tag($0) } }
            if !draft.isValid { Text(eventText("invalid_context")).font(.caption).foregroundStyle(.red) }
            if distanceMeters > 42195 || draft.mode != "road" || !draft.isValid {
                EnduranceContextSummary(draft: draft)
                DisclosureGroup(eventText("course_details")) {
                    VStack(alignment: .leading, spacing: 10) {
                        Picker(eventText("terrain"), selection: $draft.terrain) { ForEach(["unknown", "smooth", "mixed", "technical"], id: \.self) { Text(eventText($0)).tag($0) } }
                        VStack(alignment: .leading, spacing: 4) { Text(eventText("total_ascent")).font(.caption); TextField(eventText("total_ascent"), text: $draft.totalAscent).outboundInputFocus().textFieldStyle(.roundedBorder).accessibilityLabel(eventText("total_ascent")) }.keyboardType(.decimalPad)
                        VStack(alignment: .leading, spacing: 4) { Text(eventText("longest_ascent")).font(.caption); TextField(eventText("longest_ascent"), text: $draft.longestAscent).outboundInputFocus().textFieldStyle(.roundedBorder).accessibilityLabel(eventText("longest_ascent")) }.keyboardType(.decimalPad)
                        Toggle(eventText("altitude"), isOn: $draft.altitude)
                        Toggle(eventText("heat"), isOn: $draft.heat)
                        VStack(alignment: .leading, spacing: 4) { Text(eventText("cutoff")).font(.caption); TextField(eventText("cutoff"), text: $draft.cutoff).outboundInputFocus().textFieldStyle(.roundedBorder).accessibilityLabel(eventText("cutoff")) }.keyboardType(.numbersAndPunctuation)
                        VStack(alignment: .leading, spacing: 4) { Text(eventText("longest_outing")).font(.caption); TextField(eventText("longest_outing"), text: $draft.longestOuting).outboundInputFocus().textFieldStyle(.roundedBorder).accessibilityLabel(eventText("longest_outing")) }.keyboardType(.numbersAndPunctuation)
                        Picker(eventText("experience"), selection: $draft.experience) { ForEach(["unknown", "first", "some", "experienced"], id: \.self) { Text(eventText($0)).tag($0) } }
                        Text(eventText("context_help")).font(.caption).foregroundStyle(.secondary)
                    }
                }
            }
        }
    }
}

struct EventWeekdaysInput: View {
    let maximum: Int
    @Binding var days: [String]
    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(eventText("preferred_days")).font(.subheadline.weight(.semibold))
            LazyVGrid(columns: [GridItem(.adaptive(minimum: 68))], spacing: 8) {
                ForEach(["mon", "tue", "wed", "thu", "fri", "sat", "sun"], id: \.self) { day in
                    let index = ["sun", "mon", "tue", "wed", "thu", "fri", "sat"].firstIndex(of: day) ?? 0
                    Button { if days.contains(day) { days.removeAll { $0 == day } } else if days.count < maximum { days.append(day) } } label: { Text(Calendar.current.shortWeekdaySymbols[index]).outboundTapTarget() }
                        .buttonStyle(OutboundButtonStyle(.choice(isSelected: days.contains(day))))
                        .accessibilityLabel(Calendar.current.weekdaySymbols[index])
                        .accessibilityAddTraits(days.contains(day) ? .isSelected : [])
                }
            }
        }
    }
}

private struct EnduranceContextSummary: View {
    let draft: EnduranceContextDraft
    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            if draft.terrain != "unknown" { Text("\(eventText("terrain")): \(eventText(draft.terrain))") }
            if !draft.totalAscent.isEmpty { Text("\(eventText("total_ascent")): \(draft.totalAscent)") }
            if !draft.longestAscent.isEmpty { Text("\(eventText("longest_ascent")): \(draft.longestAscent)") }
            if draft.altitude { Text(eventText("altitude")) }
            if draft.heat { Text(eventText("heat")) }
            if !draft.cutoff.isEmpty { Text("\(eventText("cutoff")): \(draft.cutoff)") }
            if !draft.longestOuting.isEmpty { Text("\(eventText("longest_outing")): \(draft.longestOuting)") }
            if draft.experience != "unknown" { Text("\(eventText("experience")): \(eventText(draft.experience))") }
        }.font(.caption).foregroundStyle(.secondary)
    }
}
