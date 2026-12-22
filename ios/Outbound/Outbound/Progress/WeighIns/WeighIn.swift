import Foundation

/// A Gregorian account day. UTC is used only as a carrier for date pickers, charts and labels.
nonisolated struct WeighInDay: Comparable, Codable, Hashable, Sendable {
    let label: String

    static var calendar: Calendar {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = .gmt
        calendar.firstWeekday = 2
        calendar.minimumDaysInFirstWeek = 4
        return calendar
    }

    init(_ date: Date, in zone: TimeZone = .gmt) {
        var calendar = Self.calendar
        calendar.timeZone = zone
        let parts = calendar.dateComponents([.year, .month, .day], from: date)
        label = String(format: "%04d-%02d-%02d", parts.year!, parts.month!, parts.day!)
    }

    init?(label: String) {
        let parts = label.split(separator: "-").compactMap { Int($0) }
        guard label.utf8.count == 10, parts.count == 3,
              let date = Self.calendar.date(from: .init(year: parts[0], month: parts[1], day: parts[2])),
              Self(date).label == label else { return nil }
        self.label = label
    }

    init(from decoder: Decoder) throws {
        let container = try decoder.singleValueContainer()
        let label = try container.decode(String.self)
        guard let day = Self(label: label) else {
            throw DecodingError.dataCorruptedError(in: container, debugDescription: "Invalid weigh-in day label")
        }
        self = day
    }

    func encode(to encoder: Encoder) throws {
        var container = encoder.singleValueContainer()
        try container.encode(label)
    }

    var date: Date {
        let parts = label.split(separator: "-").map { Int($0)! }
        return Self.calendar.date(from: .init(year: parts[0], month: parts[1], day: parts[2]))!
    }

    func adding(days: Int) -> Self {
        Self(Self.calendar.date(byAdding: .day, value: days, to: date)!)
    }

    var monday: Date {
        Self.calendar.dateInterval(of: .weekOfYear, for: date)?.start ?? date
    }

    func localized(template: String) -> String {
        let formatter = DateFormatter()
        formatter.calendar = Self.calendar
        formatter.timeZone = .gmt
        formatter.locale = .autoupdatingCurrent
        formatter.setLocalizedDateFormatFromTemplate(template)
        return formatter.string(from: date)
    }

    static func < (lhs: Self, rhs: Self) -> Bool { lhs.label < rhs.label }
}

nonisolated struct WeighIn: Codable, Identifiable, Equatable, Sendable {
    let id: UUID
    let measuredOn: WeighInDay
    let weightGrams: Int
    let revision: Int
    let hasPhoto: Bool

    struct WeeklyAverage: Identifiable {
        var id: Date { monday }
        let monday: Date
        let grams: Double
    }

    static func weeklyAverages(_ entries: [Self]) -> [WeeklyAverage] {
        Dictionary(grouping: entries) { $0.measuredOn.monday }.compactMap { monday, readings in
            guard readings.count >= 2 else { return nil }
            let total = readings.reduce(0) { $0 + $1.weightGrams }
            return WeeklyAverage(monday: monday, grams: Double(total) / Double(readings.count))
        }.sorted { $0.monday < $1.monday }
    }
}

nonisolated enum WeighInUnit: String, CaseIterable, Sendable {
    case kilograms = "kg"
    case pounds = "lb"

    var gramsPerUnit: Double { self == .kilograms ? 1000 : 453.59237 }

    func grams(_ value: Double) -> Int? {
        let grams = (value * gramsPerUnit).rounded()
        guard grams.isFinite, (1...1_000_000).contains(grams) else { return nil }
        return Int(grams)
    }

    func parse(_ text: String, locale: Locale = .autoupdatingCurrent) -> Int? {
        let separator = locale.decimalSeparator ?? "."
        let parts = text.trimmingCharacters(in: .whitespacesAndNewlines).components(separatedBy: separator)
        guard (1...2).contains(parts.count), parts.contains(where: { !$0.isEmpty }) else { return nil }
        guard parts.joined().unicodeScalars.allSatisfy(CharacterSet.decimalDigits.contains) else { return nil }
        let digits = parts.map { $0.compactMap(\.wholeNumberValue) }
        guard zip(parts, digits).allSatisfy({ $0.count == $1.count }),
              digits.joined().allSatisfy({ (0...9).contains($0) }),
              let value = Double(digits.map { $0.map { String($0) }.joined() }.joined(separator: ".")) else { return nil }
        return grams(value)
    }

    func number(grams: Int, locale: Locale = .autoupdatingCurrent) -> String {
        let value = Double(grams) / gramsPerUnit
        let style = FloatingPointFormatStyle<Double>.number.locale(locale).grouping(.never)
        let twoPlaces = value.formatted(style.precision(.fractionLength(0...2)))
        if parse(twoPlaces, locale: locale) == grams { return twoPlaces }
        return value.formatted(style.precision(.fractionLength(0...3)))
    }

    var label: String {
        switch self {
        case .kilograms: String(localized: "weight.unit.kg", defaultValue: "kg")
        case .pounds: String(localized: "weight.unit.lb", defaultValue: "lb")
        }
    }

    func formatted(grams: Int) -> String {
        let reading = Double(grams) / gramsPerUnit
        let decimals = reading < 0.005 ? 3 : 2
        let value = reading.formatted(.number.grouping(.never).precision(.fractionLength(0...decimals)))
        let unit = label
        return String(localized: "weight.value_with_unit", defaultValue: "\(value) \(unit)")
    }
}

nonisolated struct ScaleReading: Equatable, Hashable, Sendable {
    let grams: Int
    let unit: WeighInUnit

    static func parse(_ text: String) -> Self? {
        let match = text.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
            .wholeMatch(of: /([0-9]{1,4})(?:([.,])([0-9]{1,3}))?[ \t]*(kg|lb|lbs)/)
        guard let (_, integer, separator, fraction, suffix) = match?.output else { return nil }
        // A three-digit group can be either a decimal or a thousands separator.
        if separator != nil, fraction?.count == 3, integer.first != "0" { return nil }
        let unit: WeighInUnit = suffix == "kg" ? .kilograms : .pounds
        let decimal = fraction.map { "." + $0 } ?? ""
        guard let value = Double(integer + decimal), let grams = unit.grams(value) else { return nil }
        return .init(grams: grams, unit: unit)
    }

    /// Each group is one possible display reading, with Vision's preferred
    /// transcription first. Competing transcriptions may differ in decimal or unit.
    static func unambiguous(_ groups: [[String]]) -> Self? {
        var reading: Self?
        for group in groups where group.contains(where: looksPaired) {
            guard let preferred = group.first.flatMap(parse),
                  group.allSatisfy({ parse($0) == preferred }),
                  reading == nil || reading == preferred else { return nil }
            reading = preferred
        }
        return reading
    }

    static func looksPaired(_ text: String) -> Bool {
        text.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
            .wholeMatch(of: /[+−0-9., -]+(?:kg|lbs?)/) != nil
    }
}

nonisolated struct WeighInPage: Codable, Sendable {
    let entries: [WeighIn]
    let nextBefore: WeighInDay?
}

nonisolated enum WeighInPhotoChange: Sendable {
    case unchanged, remove, attach(String)
}

nonisolated struct WeighInWrite: Encodable {
    var id: UUID?
    let measuredOn: WeighInDay
    let weightGrams: Int
    let photo: WeighInPhotoChange

    private enum CodingKeys: String, CodingKey { case id, measuredOn, weightGrams, photoUploadId }

    func encode(to encoder: Encoder) throws {
        var container = encoder.container(keyedBy: CodingKeys.self)
        try container.encodeIfPresent(id?.uuidString.lowercased(), forKey: .id)
        try container.encode(measuredOn, forKey: .measuredOn)
        try container.encode(weightGrams, forKey: .weightGrams)
        switch photo {
        case .unchanged: break
        case .remove: try container.encodeNil(forKey: .photoUploadId)
        case .attach(let id): try container.encode(id, forKey: .photoUploadId)
        }
    }
}
