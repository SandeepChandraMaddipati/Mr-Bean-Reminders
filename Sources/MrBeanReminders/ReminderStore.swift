import AppKit
import Combine
import Foundation
import os

/// How a reminder comes back again.
enum ScheduleKind: String, Codable, CaseIterable, Identifiable {
    /// Every N seconds, minutes or hours.
    case interval
    /// Once a week, on the days you pick, at a set time.
    case weekly
    /// Once or more times a month, on the days you pick, at a set time.
    case monthly

    var id: String { rawValue }

    var label: String {
        switch self {
        case .interval: return "Every"
        case .weekly: return "Weekly"
        case .monthly: return "Monthly"
        }
    }
}

struct Reminder: Identifiable, Equatable {
    var id: UUID = UUID()
    var emoji: String
    var title: String
    var detail: String
    var intervalSeconds: Int
    var isEnabled: Bool = true
    /// Yes: the card stays until you click Done. No: the card goes after a few seconds.
    var needsConfirmation: Bool = false
    var scheduleKind: ScheduleKind = .interval
    /// Weekly days. 1 = Sunday … 7 = Saturday.
    var weekdays: [Int] = [2]
    /// Monthly days. 1 … 31. One day is "once", two days is "twice", and so on.
    var monthDays: [Int] = [1]
    var timeHour: Int = 9
    var timeMinute: Int = 0
}

/// Decode old saved reminders that have no new fields, and encode all fields.
extension Reminder: Codable {
    private enum CodingKeys: String, CodingKey {
        case id, emoji, title, detail, intervalSeconds, isEnabled
        case needsConfirmation, scheduleKind, weekdays, monthDays, timeHour, timeMinute
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = try c.decodeIfPresent(UUID.self, forKey: .id) ?? UUID()
        emoji = try c.decodeIfPresent(String.self, forKey: .emoji) ?? "🔔"
        title = try c.decodeIfPresent(String.self, forKey: .title) ?? "Reminder"
        detail = try c.decodeIfPresent(String.self, forKey: .detail) ?? ""
        intervalSeconds = try c.decodeIfPresent(Int.self, forKey: .intervalSeconds) ?? 1800
        isEnabled = try c.decodeIfPresent(Bool.self, forKey: .isEnabled) ?? true
        needsConfirmation = try c.decodeIfPresent(Bool.self, forKey: .needsConfirmation) ?? false
        let kind = try c.decodeIfPresent(String.self, forKey: .scheduleKind) ?? ScheduleKind.interval.rawValue
        scheduleKind = ScheduleKind(rawValue: kind) ?? .interval
        weekdays = try c.decodeIfPresent([Int].self, forKey: .weekdays) ?? [2]
        monthDays = try c.decodeIfPresent([Int].self, forKey: .monthDays) ?? [1]
        timeHour = try c.decodeIfPresent(Int.self, forKey: .timeHour) ?? 9
        timeMinute = try c.decodeIfPresent(Int.self, forKey: .timeMinute) ?? 0
    }

    func encode(to encoder: Encoder) throws {
        var c = encoder.container(keyedBy: CodingKeys.self)
        try c.encode(id, forKey: .id)
        try c.encode(emoji, forKey: .emoji)
        try c.encode(title, forKey: .title)
        try c.encode(detail, forKey: .detail)
        try c.encode(intervalSeconds, forKey: .intervalSeconds)
        try c.encode(isEnabled, forKey: .isEnabled)
        try c.encode(needsConfirmation, forKey: .needsConfirmation)
        try c.encode(scheduleKind.rawValue, forKey: .scheduleKind)
        try c.encode(weekdays, forKey: .weekdays)
        try c.encode(monthDays, forKey: .monthDays)
        try c.encode(timeHour, forKey: .timeHour)
        try c.encode(timeMinute, forKey: .timeMinute)
    }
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
    /// Off by default: the card is kept out of every screen share, recording
    /// and screenshot by macOS, so you still get reminders during a call
    /// without other people seeing them. On hides the card on your screen too.
    @Published var hideDuringScreenShare: Bool = false {
        didSet {
            save()
            if !hideDuringScreenShare { clearSharing() }
        }
    }
    @Published private(set) var isScreenSharing: Bool = false
    /// Next fire time for each reminder. Used by the settings window to show a countdown.
    @Published private(set) var nextFireDates: [UUID: Date] = [:]
    /// Last card that came, plus the screen share reason. Shown in Settings.
    @Published private(set) var lastFireAt: Date?
    @Published private(set) var lastFireTitle: String = ""
    @Published private(set) var shareReason: String?

    /// Called when a reminder must be shown. Set by the app delegate.
    var onFire: ((Reminder) -> Void)?

    private var nextFire: [UUID: Date] = [:]
    /// The schedule each reminder had when its next time was set. A change restarts it.
    private var knownSignatures: [UUID: String] = [:]
    /// Reminders held back because a screen share is running. They come after it.
    private var waitingForShare: Set<UUID> = []
    private var publishedSeconds: [UUID: Int] = [:]
    private var timer: Timer?
    /// While loading, do not save: saving writes the defaults before they are
    /// read, which used to reset the hide option and the pause on every launch.
    private var isLoading = true
    private var lastShareCheck = Date.distantPast
    /// A share check is running on a background queue now.
    private var shareCheckInFlight = false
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
        applyShareDefault()
        // Look for a share on the first tick, away from the main thread.
        lastShareCheck = .distantPast
        applyShortMessages()
        applyNewDefaults()
        applyConfirmationDefaults()
        applyMergedDefaults()
    }

    /// One time fix: older builds hid the card on your own screen during a
    /// share by default. That stopped reminders during calls. The card is
    /// already left out of every capture, so turn the hide option off.
    private func applyShareDefault() {
        guard !defaults.bool(forKey: "mb.shareDefaultV3") else { return }
        defaults.set(true, forKey: "mb.shareDefaultV3")
        hideDuringScreenShare = false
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

    /// One time: add the relax and vitamin D reminders, and ask for a Done click
    /// on water. Runs on copies that already saved their own reminders.
    private func applyConfirmationDefaults() {
        guard !defaults.bool(forKey: "mb.defaultsV5") else { return }
        defaults.set(true, forKey: "mb.defaultsV5")

        if let index = reminders.firstIndex(where: { $0.title == "Drink water" }) {
            reminders[index].needsConfirmation = true
        }
        if !reminders.contains(where: { $0.title == "Relax" }) {
            reminders.append(ReminderStore.relaxReminder)
        }
        if !reminders.contains(where: { $0.title == "Vitamin D tablet" }) {
            reminders.append(ReminderStore.vitaminDReminder)
        }
    }

    /// One time: "Relax" is part of "Take a break" now, and both the break and
    /// the posture reminder wait for Done.
    private func applyMergedDefaults() {
        guard !defaults.bool(forKey: "mb.defaultsV6") else { return }
        defaults.set(true, forKey: "mb.defaultsV6")

        let hadRelax = reminders.contains { $0.title == "Relax" }
        reminders.removeAll { $0.title == "Relax" }

        if let index = reminders.firstIndex(where: { $0.title == "Take a break" }) {
            reminders[index].needsConfirmation = true
            if hadRelax { reminders[index].detail = ReminderStore.breakReminder.detail }
        } else if hadRelax {
            reminders.append(ReminderStore.breakReminder)
        }

        if let index = reminders.firstIndex(where: { $0.title == "Fix your posture" }) {
            reminders[index].needsConfirmation = true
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

    private static let relaxReminder = Reminder(
        emoji: "🧘", title: "Relax", detail: "Take a slow, deep breath.",
        intervalSeconds: 3600, needsConfirmation: true
    )

    /// "Take a break" and "Relax" are one reminder now.
    private static let breakReminder = Reminder(
        emoji: "🧘", title: "Take a break",
        detail: "Breathe slowly, then stand and walk a little.",
        intervalSeconds: 7200, needsConfirmation: true
    )

    private static let vitaminDReminder = Reminder(
        emoji: "💊", title: "Vitamin D tablet", detail: "Take your vitamin D tablet.",
        intervalSeconds: 604800, needsConfirmation: true,
        scheduleKind: .weekly, weekdays: [4], timeHour: 11, timeMinute: 0
    )

    static let defaultReminders: [Reminder] = [
        Reminder(emoji: "😉", title: "Blink your eyes",
                 detail: "Blink slowly three times.", intervalSeconds: 10),
        Reminder(emoji: "💧", title: "Drink water",
                 detail: "Take a sip of water.", intervalSeconds: 3600,
                 needsConfirmation: true),
        Reminder(emoji: "🔭", title: "Look far away",
                 detail: "Look 20 feet away for 20 seconds.", intervalSeconds: 1800),
        breakReminder,
        Reminder(emoji: "🪑", title: "Fix your posture",
                 detail: "Sit back and roll your shoulders.", intervalSeconds: 2700,
                 needsConfirmation: true),
        vitaminDReminder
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

    /// After the Mac wakes up, start the timers again from now.
    /// Without this, all reminders that fell on the sleep time come at once.
    func handleWake() {
        waitingForShare.removeAll()
        lastShareCheck = .distantPast
        shareCheckInFlight = false
        rescheduleAll()
        publishNextFireDates()
        AppLog.write("wake: timers started again for \(reminders.filter(\.isEnabled).count) reminders")
    }

    // MARK: - Actions

    func sendNow(_ reminder: Reminder) {
        onFire?(reminder)
    }

    func sendTest() {
        let reminder = reminders.first ?? ReminderStore.defaultReminders[0]
        onFire?(reminder)
    }

    /// Test helpers. Used only by the self test.
    func debugNextFire(_ reminder: Reminder, after date: Date = Date()) -> Date {
        nextFireDate(for: reminder, after: date)
    }

    /// Test override for the screen share check. nil means use the real check.
    var debugSharingOverride: Bool?

    func debugSetSharing(_ value: Bool?) {
        debugSharingOverride = value
        lastShareCheck = .distantPast
        shareCheckInFlight = false
    }

    func debugForceDue(_ id: UUID) { nextFire[id] = Date.distantPast }

    func addReminder() {
        var reminder = Reminder(emoji: "🔔", title: "New reminder",
                                detail: "What should Mr Bean tell you?", intervalSeconds: 1800)
        reminder.isEnabled = false
        reminders.append(reminder)
    }

    func remove(_ id: UUID) {
        reminders.removeAll { $0.id == id }
        nextFire[id] = nil
        knownSignatures[id] = nil
        waitingForShare.remove(id)
    }

    // MARK: - Scheduling

    private func scheduleSignature(_ r: Reminder) -> String {
        switch r.scheduleKind {
        case .interval:
            return "i|\(r.intervalSeconds)"
        case .weekly:
            return "w|\(r.weekdays.sorted())|\(r.timeHour):\(r.timeMinute)"
        case .monthly:
            return "m|\(r.monthDays.sorted())|\(r.timeHour):\(r.timeMinute)"
        }
    }

    /// The next time this reminder must come, at or after `now`.
    private func nextFireDate(for reminder: Reminder, after now: Date) -> Date {
        switch reminder.scheduleKind {
        case .interval:
            return now.addingTimeInterval(Double(max(1, reminder.intervalSeconds)))
        case .weekly:
            return Self.calendarDate(after: now, weekdays: Set(reminder.weekdays),
                                     monthDays: [], hour: reminder.timeHour,
                                     minute: reminder.timeMinute)
                ?? now.addingTimeInterval(7 * 86400)
        case .monthly:
            return Self.calendarDate(after: now, weekdays: [],
                                     monthDays: Set(reminder.monthDays),
                                     hour: reminder.timeHour, minute: reminder.timeMinute)
                ?? now.addingTimeInterval(31 * 86400)
        }
    }

    /// Finds the next day that matches (weekday or day of month) at hour:minute.
    private static func calendarDate(after now: Date, weekdays: Set<Int>,
                                     monthDays: Set<Int>, hour: Int,
                                     minute: Int) -> Date? {
        let cal = Calendar.current
        let today = cal.startOfDay(for: now)
        for offset in 0...400 {
            guard let day = cal.date(byAdding: .day, value: offset, to: today) else { continue }
            if !weekdays.isEmpty {
                let weekday = cal.component(.weekday, from: day)
                if !weekdays.contains(weekday) { continue }
            }
            if !monthDays.isEmpty {
                let dayOfMonth = cal.component(.day, from: day)
                if !monthDays.contains(dayOfMonth) { continue }
            }
            var parts = cal.dateComponents([.year, .month, .day], from: day)
            parts.hour = hour
            parts.minute = minute
            parts.second = 0
            guard let candidate = cal.date(from: parts) else { continue }
            if candidate > now { return candidate }
        }
        return nil
    }

    private func rescheduleAll() {
        let now = Date()
        for reminder in reminders where reminder.isEnabled {
            nextFire[reminder.id] = nextFireDate(for: reminder, after: now)
            knownSignatures[reminder.id] = scheduleSignature(reminder)
        }
    }

    private func tick() {
        let now = Date()

        if now.timeIntervalSince(lastShareCheck) > 3 {
            lastShareCheck = now
            checkSharing()
        }

        if let until = pausedUntil, now >= until {
            pausedUntil = nil
            return
        }
        guard !isPaused else { return }

        for reminder in reminders {
            guard reminder.isEnabled else {
                nextFire[reminder.id] = nil
                waitingForShare.remove(reminder.id)
                continue
            }

            let signature = scheduleSignature(reminder)
            if knownSignatures[reminder.id] != signature {
                nextFire[reminder.id] = nextFireDate(for: reminder, after: now)
                knownSignatures[reminder.id] = signature
                continue
            }

            guard let next = nextFire[reminder.id] else {
                nextFire[reminder.id] = nextFireDate(for: reminder, after: now)
                continue
            }

            if now >= next {
                // Never lose a reminder during a screen share: keep it due and
                // look again in a few seconds, so it comes right after the share ends.
                if hideDuringScreenShare && isScreenSharing {
                    nextFire[reminder.id] = now.addingTimeInterval(5)
                    if waitingForShare.insert(reminder.id).inserted {
                        log.info("hold \(reminder.title, privacy: .public): screen share")
                        AppLog.write("hold \(reminder.title): screen share (will come after it ends)")
                    }
                    continue
                }
                waitingForShare.remove(reminder.id)
                nextFire[reminder.id] = nextFireDate(for: reminder, after: now)
                lastFireAt = now
                lastFireTitle = reminder.title
                AppLog.write("fire \(reminder.title) \(describe(reminder))")
                onFire?(reminder)
            }
        }

        let validIDs = Set(reminders.map(\.id))
        nextFire = nextFire.filter { validIDs.contains($0.key) }
        knownSignatures = knownSignatures.filter { validIDs.contains($0.key) }
        waitingForShare = waitingForShare.filter { validIDs.contains($0) }
        publishNextFireDates()
    }

    // MARK: - Screen share

    /// Looks for a share without ever blocking the main thread. The check runs
    /// on a background queue, because LaunchServices can stall during a share.
    private func checkSharing() {
        if let forced = debugSharingOverride {
            setSharing(forced, reason: forced ? "test share" : nil)
            return
        }
        guard hideDuringScreenShare else {
            if isScreenSharing { clearSharing() }
            return
        }
        // One check at a time. A slow check must not pile up.
        guard !shareCheckInFlight else { return }
        shareCheckInFlight = true
        let started = Date()
        ScreenShareDetector.matchReasonAsync { [weak self] reason in
            Task { @MainActor in
                guard let self else { return }
                self.shareCheckInFlight = false
                let took = Date().timeIntervalSince(started)
                if took > 1.5 {
                    AppLog.write("share check was slow: \(String(format: "%.1f", took))s")
                }
                guard self.hideDuringScreenShare else { return }
                self.setSharing(reason != nil, reason: reason)
            }
        }
    }

    private func setSharing(_ sharing: Bool, reason: String?) {
        if sharing == isScreenSharing {
            if sharing { shareReason = reason }
            return
        }
        isScreenSharing = sharing
        shareReason = reason
        log.info("screen share changed: \(reason ?? "none", privacy: .public)")
        AppLog.write("screen share: \(reason ?? "none") -> hide=\(sharing && hideDuringScreenShare)")
        // A share just ended: bring the held cards now, not after the retry gap.
        if !sharing { releaseHeld() }
    }

    /// The hide option is off: forget any share and show held cards.
    private func clearSharing() {
        isScreenSharing = false
        shareReason = nil
        releaseHeld()
    }

    private func releaseHeld() {
        guard !waitingForShare.isEmpty else { return }
        let now = Date()
        for id in waitingForShare { nextFire[id] = now }
        waitingForShare.removeAll()
    }

    private func describe(_ reminder: Reminder) -> String {
        switch reminder.scheduleKind {
        case .interval:
            return "every \(reminder.intervalSeconds)s"
        case .weekly:
            let days = reminder.weekdays.map(Self.weekdayName).joined(separator: ",")
            return "weekly on \(days) at \(String(format: "%02d:%02d", reminder.timeHour, reminder.timeMinute))"
        case .monthly:
            let days = reminder.monthDays.map(String.init).joined(separator: ",")
            return "monthly on \(days) at \(String(format: "%02d:%02d", reminder.timeHour, reminder.timeMinute))"
        }
    }

    static func weekdayName(_ value: Int) -> String {
        let names = ["", "Sun", "Mon", "Tue", "Wed", "Thu", "Fri", "Sat"]
        return (value >= 1 && value <= 7) ? names[value] : "?"
    }

    static func shortWeekdayName(_ value: Int) -> String { weekdayName(value) }

    static func shortMonthDayName(_ value: Int) -> String { "\(value)" }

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
    /// Confirmation reminders stay until Done, so this is not used for them.
    func cardDuration(for reminder: Reminder) -> TimeInterval {
        if reminder.needsConfirmation { return .greatestFiniteMagnitude }
        if reminder.scheduleKind != .interval { return 3.0 }
        return min(3.0, max(1.0, Double(reminder.intervalSeconds) * 0.6))
    }

    // MARK: - Storage

    private func save() {
        guard !isLoading else { return }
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
        isLoading = false
    }
}
