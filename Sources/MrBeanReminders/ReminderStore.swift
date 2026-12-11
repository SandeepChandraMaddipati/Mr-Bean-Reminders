import AppKit
import Combine
import Foundation
import os

struct Reminder: Identifiable, Codable, Equatable {
    var id: UUID = UUID()
    var emoji: String
    var title: String
    var detail: String
    var intervalSeconds: Int
    var isEnabled: Bool = true
}

@MainActor
final class ReminderStore: ObservableObject {
    @Published var reminders: [Reminder] = [] {
        didSet { save() }
    }
    @Published var pausedUntil: Date? {
        didSet {
            save()
            if oldValue != pausedUntil { rescheduleAll() }
        }
    }
    @Published var hideDuringScreenShare: Bool = true {
        didSet { save() }
    }
    @Published private(set) var isScreenSharing: Bool = false
    /// Next fire time for each reminder. Used by the settings window to show a countdown.
    @Published private(set) var nextFireDates: [UUID: Date] = [:]

    /// Called when a reminder must be shown. Set by the app delegate.
    var onFire: ((Reminder) -> Void)?

    private var nextFire: [UUID: Date] = [:]
    private var knownIntervals: [UUID: Int] = [:]
    private var publishedSeconds: [UUID: Int] = [:]
    private var timer: Timer?
    private var lastShareCheck = Date.distantPast
    private let log = Logger(subsystem: "com.sandeep.mrbeanreminders", category: "store")

    private let defaults = UserDefaults.standard
    private enum Key {
        static let reminders = "mb.reminders"
        static let pausedUntil = "mb.pausedUntil"
        static let hideDuringShare = "mb.hideDuringShare"
    }

    init() {
        load()
        if reminders.isEmpty {
            reminders = ReminderStore.defaultReminders
        }
        if hideDuringScreenShare {
            isScreenSharing = ScreenShareDetector.isSharing()
        }
        applyShortMessages()
        applyNewDefaults()
    }

    /// One time update for the default set: blink at 10 sec, neck stretch merged
    /// into the posture reminder.
    private func applyNewDefaults() {
        guard !defaults.bool(forKey: "mb.defaultsV2") else { return }
        defaults.set(true, forKey: "mb.defaultsV2")

        let neckTexts = ["Roll your shoulders slowly.",
                         "Roll your shoulders and turn your head slowly."]
        if let index = reminders.firstIndex(where: {
            $0.title == "Stretch your neck" && neckTexts.contains($0.detail)
        }) {
            reminders.remove(at: index)
        }

        if let index = reminders.firstIndex(where: { $0.title == "Fix your posture" }) {
            reminders[index].detail = "Sit back and roll your shoulders."
        }

        if let index = reminders.firstIndex(where: { $0.title == "Blink your eyes" }) {
            reminders[index].intervalSeconds = 10
        }
    }

    private func applyShortMessages() {
        var changed = false
        for index in reminders.indices {
            if let short = ReminderStore.shortText[reminders[index].detail] {
                reminders[index].detail = short
                changed = true
            }
        }
        if changed { save() }
    }

    static let defaultReminders: [Reminder] = [
        Reminder(emoji: "😉", title: "Blink your eyes",
                 detail: "Blink slowly three times.", intervalSeconds: 10),
        Reminder(emoji: "💧", title: "Drink water",
                 detail: "Take a sip of water.", intervalSeconds: 3600),
        Reminder(emoji: "🔭", title: "Look far away",
                 detail: "Look 20 feet away for 20 seconds.", intervalSeconds: 1800),
        Reminder(emoji: "🧘", title: "Take a break",
                 detail: "Stand up and walk a little.", intervalSeconds: 7200),
        Reminder(emoji: "🪑", title: "Fix your posture",
                 detail: "Sit back and roll your shoulders.", intervalSeconds: 2700)
    ]

    /// Long messages from the first version, replaced by short ones.
    private static let shortText: [String: String] = [
        "Blink slowly three times. Your eyes need the moisture.": "Blink slowly three times.",
        "Take a sip of water. Keep the glass near you.": "Take a sip of water.",
        "Look at something 20 feet away for 20 seconds.": "Look 20 feet away for 20 seconds.",
        "Stand up and walk for a few minutes.": "Stand up and walk a little.",
        "Sit back, relax your shoulders, and keep your feet flat.": "Sit back and relax your shoulders.",
        "Roll your shoulders and turn your head slowly.": "Roll your shoulders slowly."
    ]

    // MARK: - Lifecycle

    func start() {
        rescheduleAll()
        timer?.invalidate()
        let timer = Timer(timeInterval: 0.5, repeats: true) { [weak self] _ in
            Task { @MainActor in self?.tick() }
        }
        timer.tolerance = 0.1
        RunLoop.main.add(timer, forMode: .common)
        self.timer = timer
    }

    // MARK: - Pause

    var isPaused: Bool {
        guard let until = pausedUntil else { return false }
        return until > Date()
    }

    func pause(for seconds: TimeInterval) {
        pausedUntil = Date().addingTimeInterval(seconds)
    }

    func resume() {
        pausedUntil = nil
    }

    // MARK: - Actions

    func sendNow(_ reminder: Reminder) {
        onFire?(reminder)
    }

    func sendTest() {
        let reminder = reminders.first ?? ReminderStore.defaultReminders[0]
        onFire?(reminder)
    }

    func addReminder() {
        var reminder = Reminder(emoji: "🔔", title: "New reminder",
                                detail: "What should Mr Bean tell you?", intervalSeconds: 1800)
        reminder.isEnabled = false
        reminders.append(reminder)
    }

    func remove(_ id: UUID) {
        reminders.removeAll { $0.id == id }
        nextFire[id] = nil
        knownIntervals[id] = nil
    }

    // MARK: - Scheduling

    private func rescheduleAll() {
        let now = Date()
        for reminder in reminders where reminder.isEnabled {
            nextFire[reminder.id] = now.addingTimeInterval(Double(reminder.intervalSeconds))
            knownIntervals[reminder.id] = reminder.intervalSeconds
        }
    }

    private func tick() {
        let now = Date()

        if now.timeIntervalSince(lastShareCheck) > 3 {            lastShareCheck = now
            let reason = hideDuringScreenShare ? ScreenShareDetector.matchReason() : nil
            let sharing = reason != nil
            if sharing != isScreenSharing {
                isScreenSharing = sharing
                log.info("screen share changed: \(reason ?? "none", privacy: .public)")
            }
            if let reason { log.debug("sharing: \(reason, privacy: .public)") }
        }

        if let until = pausedUntil, now >= until {
            pausedUntil = nil
            return
        }
        guard !isPaused else { return }

        for reminder in reminders {
            guard reminder.isEnabled else {
                nextFire[reminder.id] = nil
                continue
            }

            if let known = knownIntervals[reminder.id], known != reminder.intervalSeconds {
                nextFire[reminder.id] = now.addingTimeInterval(Double(reminder.intervalSeconds))
                knownIntervals[reminder.id] = reminder.intervalSeconds
                continue
            }
            knownIntervals[reminder.id] = reminder.intervalSeconds

            guard let next = nextFire[reminder.id] else {
                nextFire[reminder.id] = now.addingTimeInterval(Double(reminder.intervalSeconds))
                continue
            }

            if now >= next {
                nextFire[reminder.id] = now.addingTimeInterval(Double(reminder.intervalSeconds))
                if hideDuringScreenShare && isScreenSharing {
                    log.info("skip \(reminder.title, privacy: .public): screen share")
                    continue
                }
                onFire?(reminder)
            }
        }

        let validIDs = Set(reminders.map(\.id))
        nextFire = nextFire.filter { validIDs.contains($0.key) }
        knownIntervals = knownIntervals.filter { validIDs.contains($0.key) }
        publishNextFireDates()
    }

    /// Publish the next fire times when the visible second changes.
    private func publishNextFireDates() {
        var snapshot: [UUID: Date] = [:]
        for reminder in reminders where reminder.isEnabled {
            if let date = nextFire[reminder.id] { snapshot[reminder.id] = date }
        }

        var seconds: [UUID: Int] = [:]
        for (id, date) in snapshot { seconds[id] = Int(date.timeIntervalSince1970) }
        guard seconds != publishedSeconds else { return }
        publishedSeconds = seconds
        nextFireDates = snapshot
    }

    /// How long the card should stay on screen for this reminder.
    /// A short interval gets a short card, so the gap stays visible.
    func cardDuration(for reminder: Reminder) -> TimeInterval {
        min(3.0, max(1.0, Double(reminder.intervalSeconds) * 0.6))
    }

    // MARK: - Storage

    private func save() {
        if let data = try? JSONEncoder().encode(reminders) {
            defaults.set(data, forKey: Key.reminders)
        }
        defaults.set(pausedUntil?.timeIntervalSince1970 ?? 0, forKey: Key.pausedUntil)
        defaults.set(hideDuringScreenShare, forKey: Key.hideDuringShare)
    }

    private func load() {
        if let data = defaults.data(forKey: Key.reminders),
           let list = try? JSONDecoder().decode([Reminder].self, from: data) {
            reminders = list
        }
        if defaults.object(forKey: Key.hideDuringShare) != nil {
            hideDuringScreenShare = defaults.bool(forKey: Key.hideDuringShare)
        }
        let stamp = defaults.double(forKey: Key.pausedUntil)
        if stamp > 0 {
            let date = Date(timeIntervalSince1970: stamp)
            if date > Date() { pausedUntil = date }
        }
    }
}
