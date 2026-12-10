import Foundation

struct HomeActivityPoint: Identifiable, Equatable {
    let day: Date
    let kind: String
    let count: Int
    var id: String { String(day.timeIntervalSince1970) + kind }
}

struct HomeCategoryCount: Identifiable, Equatable {
    let name: String
    let count: Int
    var id: String { name }
}

struct HomeDailyActivity: Identifiable, Equatable {
    let day: Date
    let count: Int
    var id: Date { day }
}

enum HomeDashboardData {
    static func dailyActivity(_ events: [DeviceActivity], selection: HomeStatsSelection,
                              days: Int, now: Date = Date(), calendar: Calendar = .current) -> [HomeDailyActivity] {
        guard days > 0 else { return [] }
        let today = calendar.startOfDay(for: now)
        let selected = events.filter { event in
            switch selection {
            case .all: true
            case .device(let identifier): event.deviceID == identifier
            case .family(let family): event.deviceFamily?.normalOperationFamily == family
            }
        }
        let counts = Dictionary(grouping: selected, by: { calendar.startOfDay(for: $0.date) })
            .mapValues(\.count)
        return (0..<days).reversed().compactMap { offset in
            calendar.date(byAdding: .day, value: -offset, to: today).map {
                HomeDailyActivity(day: $0, count: counts[$0, default: 0])
            }
        }
    }

    static func activity(_ events: [DeviceActivity], selection: HomeStatsSelection,
                         now: Date = Date(), calendar: Calendar = .current) -> [HomeActivityPoint] {
        let today = calendar.startOfDay(for: now)
        let days = (0..<7).compactMap { calendar.date(byAdding: .day, value: -$0, to: today) }.reversed()
        let selected = events.filter { event in
            switch selection {
            case .all: true
            case .device(let identifier): event.deviceID == identifier
            case .family(let family): event.deviceFamily?.normalOperationFamily == family
            }
        }
        return days.flatMap { day in
            let daily = selected.filter { calendar.isDate($0.date, inSameDayAs: day) }
            return [("HF Scan", DeviceActivityKind.hfScan),
                    ("LF Scan", .lfScan), ("Read", .readCard)].map { title, kind in
                HomeActivityPoint(day: day, kind: title, count: daily.filter { $0.kind == kind }.count)
            }
        }
    }

    static func technologies(_ cards: [SavedCard]) -> [HomeCategoryCount] {
        counts(cards.map { $0.identity.technology.trimmingCharacters(in: .whitespacesAndNewlines) }
            .map { $0.isEmpty ? "Unknown" : $0 })
    }

    static func tagTypes(_ cards: [SavedCard]) -> [HomeCategoryCount] {
        counts(cards.map { $0.formFactor?.trimmingCharacters(in: .whitespacesAndNewlines) ?? "" }
            .map { $0.isEmpty ? "Unknown" : $0 })
    }

    static func frequencies(_ cards: [SavedCard]) -> [HomeCategoryCount] {
        counts(cards.map { $0.identity.frequency.rawValue })
    }

    private static func counts(_ values: [String]) -> [HomeCategoryCount] {
        Dictionary(grouping: values, by: { $0 }).map { HomeCategoryCount(name: $0.key, count: $0.value.count) }
            .sorted { $0.count == $1.count ? $0.name < $1.name : $0.count > $1.count }
    }
}
