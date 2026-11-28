import Foundation

/// Which reminders to fire, persisted in UserDefaults.
@MainActor
final class ReminderSettings: ObservableObject {
    static let shared = ReminderSettings()

    static let allLeads = [15, 10, 5, 2]

    private enum Keys {
        static let enabled = "islet.reminders.enabled"
        static let leads = "islet.reminders.leads"
    }

    private let defaults = UserDefaults.standard

    @Published var enabled: Bool {
        didSet { defaults.set(enabled, forKey: Keys.enabled) }
    }

    @Published var leads: Set<Int> {
        didSet { defaults.set(Array(leads).sorted(), forKey: Keys.leads) }
    }

    private init() {
        // Первый запуск: включено, за 10 и за 5 минут.
        let storedEnabled = defaults.object(forKey: Keys.enabled) as? Bool
        enabled = storedEnabled ?? true

        // defaults(1) пишет числа строками, поэтому принимаем и Int, и String, и NSNumber.
        let storedValues: [Int] = (defaults.array(forKey: Keys.leads) ?? []).compactMap { item in
            if let value = item as? Int { return value }
            if let value = item as? NSNumber { return value.intValue }
            if let value = item as? String { return Int(value) }
            return nil
        }
        leads = storedValues.isEmpty ? [10, 5] : Set(storedValues)
        log("reminder settings: enabled=\(enabled) leads=\(leads.sorted(by: >)) bundle=\(Bundle.main.bundleIdentifier ?? "?")")
    }
}

// MARK: - What is currently being announced

struct MeetingReminder: Identifiable, Equatable {
    let id: String
    let event: AgendaEvent
    let lead: Int

    static func == (lhs: MeetingReminder, rhs: MeetingReminder) -> Bool {
        lhs.id == rhs.id
    }
}

@MainActor
final class ReminderCenter: ObservableObject {
    static let shared = ReminderCenter()

    @Published var pending: MeetingReminder?

    func dismiss() { pending = nil }
}
