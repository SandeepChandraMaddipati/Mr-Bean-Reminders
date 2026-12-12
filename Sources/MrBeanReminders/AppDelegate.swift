import AppKit
import ServiceManagement
import SwiftUI
import os

@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate, NSMenuDelegate {
    private let store = ReminderStore()
    private var panel: PanelController!
    private var statusItem: NSStatusItem!
    private var settingsWindow: NSWindow?
    private var powerActivity: NSObjectProtocol?
    private var heartbeat: Timer?

    func applicationDidFinishLaunching(_ notification: Notification) {
        stopSecondInstance()

        AppLog.trimIfNeeded()
        checkLastRun()
        AppLog.write("launch \(Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "?") on macOS \(ProcessInfo.processInfo.operatingSystemVersionString), reminders=\(store.reminders.count), paused=\(store.isPaused), hideDuringShare=\(store.hideDuringScreenShare)")

        // Keep timers on time in the background; without this macOS can slow them down.
        powerActivity = ProcessInfo.processInfo.beginActivity(
            options: [.userInitiated, .suddenTerminationDisabled],
            reason: "Reminders must fire on time"
        )

        panel = PanelController()
        store.onFire = { [weak self] reminder in
            Logger(subsystem: "com.sandeep.mrbeanreminders", category: "fire")
                .info("fire \(reminder.title, privacy: .public) every \(reminder.intervalSeconds, privacy: .public)s")
            self?.panel.show(reminder,
                             duration: self?.store.cardDuration(for: reminder) ?? 3.0,
                             sticky: reminder.needsConfirmation)
        }
        store.start()
        startHeartbeat()

        setupStatusItem()
        setupMainMenu()
        setupLaunchAtLogin()

        NotificationCenter.default.addObserver(
            forName: .resetCardPosition, object: nil, queue: .main
        ) { [weak self] _ in
            Task { @MainActor in self?.panel.resetPosition() }
        }

        // Sleep stops the timers. Start them again on wake.
        NSWorkspace.shared.notificationCenter.addObserver(
            forName: NSWorkspace.didWakeNotification, object: nil, queue: .main
        ) { [weak self] _ in
            Task { @MainActor in
                AppLog.write("system woke up")
                self?.store.handleWake()
            }
        }

        NotificationCenter.default.addObserver(
            forName: .startAtLoginChanged, object: nil, queue: .main
        ) { [weak self] note in
            let on = (note.object as? Bool) ?? true
            Task { @MainActor in self?.applyLoginPreference(on) }
        }

        if ProcessInfo.processInfo.environment["MB_SELFTEST"] != nil {
            runSelfTest()
        }
    }

    // MARK: - Proof that the app is alive

    /// A marker file that lives while the app runs. If it is still there at the
    /// next launch, the last run was killed or crashed, not quit.
    private var runMarker: URL? {
        guard let base = FileManager.default.urls(
            for: .applicationSupportDirectory, in: .userDomainMask
        ).first else { return nil }
        return base.appendingPathComponent("MrBeanReminders/running.marker")
    }

    /// Test runs must not touch the marker of the real app.
    private var isSelfTest: Bool {
        ProcessInfo.processInfo.environment["MB_SELFTEST"] != nil
    }

    private func checkLastRun() {
        guard !isSelfTest, let url = runMarker else { return }
        if FileManager.default.fileExists(atPath: url.path) {
            AppLog.write("last run did not quit cleanly (killed or crashed)")
        }
        try? FileManager.default.createDirectory(
            at: url.deletingLastPathComponent(), withIntermediateDirectories: true
        )
        FileManager.default.createFile(atPath: url.path, contents: Data())
    }

    private func clearRunMarker() {
        guard !isSelfTest, let url = runMarker else { return }
        try? FileManager.default.removeItem(at: url)
    }

    /// One line a minute, so the log shows if the app stopped working during a call.
    private func startHeartbeat() {
        let timer = Timer(timeInterval: 60, repeats: true) { [weak self] _ in
            Task { @MainActor in
                guard let self else { return }
                AppLog.write("alive: pid=\(getpid()) paused=\(self.store.isPaused) card=\(self.panel.isCardVisible) share=\(self.store.isScreenSharing)")
            }
        }
        timer.tolerance = 5
        RunLoop.main.add(timer, forMode: .common)
        heartbeat = timer
    }

    func applicationWillTerminate(_ notification: Notification) {
        AppLog.write("quit: paused=\(store.isPaused) hideDuringShare=\(store.hideDuringScreenShare)")
        clearRunMarker()
    }

    /// Only one copy may run, or you get two cards on screen.
    private func stopSecondInstance() {
        guard let id = Bundle.main.bundleIdentifier else { return }
        let others = NSRunningApplication.runningApplications(withBundleIdentifier: id)
            .filter { $0.processIdentifier != getpid() }
        if !others.isEmpty {
            NSLog("Mr Bean Reminders: another copy is running, this copy will quit")
            NSApp.terminate(nil)
        }
    }

    /// Keep "start at login" on by default, and re-apply it on each launch
    /// so the login item points at the current app location.
    private func setupLaunchAtLogin() {
        if UserDefaults.standard.object(forKey: "mb.startAtLogin") == nil {
            UserDefaults.standard.set(true, forKey: "mb.startAtLogin")
        }
        guard UserDefaults.standard.bool(forKey: "mb.startAtLogin") else { return }
        do {
            try LaunchAtLogin.set(true)
        } catch {
            NSLog("Mr Bean Reminders: could not add login item: %@", error.localizedDescription)
        }
    }

    /// Changes the first reminder to 5 sec and prints each fire time.
    private func runTimerTest() {
        guard !store.reminders.isEmpty else { return }
        store.reminders[0].intervalSeconds = 5
        var times: [Date] = []
        let started = Date()
        store.onFire = { reminder in
            times.append(Date())
            print(String(format: "selftest: fire %.1fs %@", Date().timeIntervalSince(started), reminder.title))
        }
        DispatchQueue.main.asyncAfter(deadline: .now() + 18) {
            let gaps = zip(times.dropFirst(), times).map { $0.timeIntervalSince($1) }
            print("selftest: fires=\(times.count) gaps=\(gaps.map { String(format: "%.2f", $0) })")
            print("selftest: interval now=\(self.store.reminders[0].intervalSeconds)")
            NSApp.terminate(nil)
        }
    }

    private func scrollToBottom(_ view: NSView) {
        if let scrollView = view as? NSScrollView {
            let maxY = max(0, (scrollView.documentView?.bounds.height ?? 0) - scrollView.contentView.bounds.height)
            scrollView.contentView.scroll(to: NSPoint(x: 0, y: maxY))
            scrollView.reflectScrolledClipView(scrollView.contentView)
            return
        }
        for sub in view.subviews { scrollToBottom(sub) }
    }

    // MARK: - End to end test

    private var e2ePass = 0
    private var e2eFail = 0

    private func e2eCheck(_ name: String, _ ok: Bool, _ detail: String = "") {
        if ok {
            e2ePass += 1
            print("E2E PASS \(name)")
        } else {
            e2eFail += 1
            print("E2E FAIL \(name) \(detail)")
        }
    }

    private func e2eSummary() {
        print("E2E SUMMARY passed=\(e2ePass) failed=\(e2eFail)")
        NSApp.terminate(nil)
    }

    private func runE2E() {
        let cal = Calendar.current
        let now = Date()

        // 1. Defaults
        let list = store.reminders
        e2eCheck("default count is 6", list.count == 6, "got \(list.count)")
        gotoCheck("water asks for Done", list.first { $0.title == "Drink water" }?.needsConfirmation)
        gotoCheck("break asks for Done", list.first { $0.title == "Take a break" }?.needsConfirmation)
        gotoCheck("posture asks for Done", list.first { $0.title == "Fix your posture" }?.needsConfirmation)
        e2eCheck("relax is merged into break", !list.contains { $0.title == "Relax" })
        let vit = list.first { $0.title == "Vitamin D tablet" }
        e2eCheck("vitamin D is weekly", vit?.scheduleKind == .weekly)
        e2eCheck("vitamin D is Wednesday", vit?.weekdays == [4], "\(String(describing: vit?.weekdays))")
        e2eCheck("vitamin D is 11:00", vit?.timeHour == 11 && vit?.timeMinute == 0)
        e2eCheck("vitamin D asks for Done", vit?.needsConfirmation == true)

        // 2. Schedule math
        let weekly = Reminder(emoji: "", title: "W", detail: "", intervalSeconds: 0,
                              scheduleKind: .weekly, weekdays: [4], timeHour: 11, timeMinute: 0)
        let wn = store.debugNextFire(weekly)
        e2eCheck("weekly next is Wednesday", cal.component(.weekday, from: wn) == 4, "\(wn)")
        e2eCheck("weekly next is 11:00", cal.component(.hour, from: wn) == 11 && cal.component(.minute, from: wn) == 0)
        e2eCheck("weekly next is future", wn > now)

        let month1 = Reminder(emoji: "", title: "M1", detail: "", intervalSeconds: 0,
                              scheduleKind: .monthly, monthDays: [1], timeHour: 9, timeMinute: 30)
        let m1n = store.debugNextFire(month1)
        e2eCheck("monthly once is day 1", cal.component(.day, from: m1n) == 1, "\(m1n)")
        e2eCheck("monthly once is 09:30", cal.component(.hour, from: m1n) == 9 && cal.component(.minute, from: m1n) == 30)

        let month2 = Reminder(emoji: "", title: "M2", detail: "", intervalSeconds: 0,
                              scheduleKind: .monthly, monthDays: [1, 15], timeHour: 9, timeMinute: 30)
        let m2day = cal.component(.day, from: store.debugNextFire(month2))
        e2eCheck("monthly twice is day 1 or 15", m2day == 1 || m2day == 15, "day \(m2day)")

        let month31 = Reminder(emoji: "", title: "M31", detail: "", intervalSeconds: 0,
                               scheduleKind: .monthly, monthDays: [31], timeHour: 8, timeMinute: 0)
        e2eCheck("monthly 31 uses a real 31st", cal.component(.day, from: store.debugNextFire(month31)) == 31)

        let interval = Reminder(emoji: "", title: "I", detail: "", intervalSeconds: 7)
        e2eCheck("interval is 7 sec ahead",
                 abs(store.debugNextFire(interval, after: now).timeIntervalSince(now) - 7) < 0.5)
        e2eCheck("all next times are in future",
                 store.reminders.allSatisfy { store.debugNextFire($0) > now })

        // 3. Add and delete
        let countBefore = store.reminders.count
        store.addReminder()
        e2eCheck("add gives a new off reminder",
                 store.reminders.count == countBefore + 1 && store.reminders.last?.isEnabled == false)
        if let id = store.reminders.last?.id { store.remove(id) }
        e2eCheck("delete removes it", store.reminders.count == countBefore)

        // 4. Save and reload
        store.reminders[0].title = "Persist check"
        let reloaded = ReminderStore()
        e2eCheck("reminder stays after reload", reloaded.reminders.first?.title == "Persist check")
        store.reminders[0].title = list[0].title

        // 5. The card stays out of every capture
        e2eCheck("card is left out of captures", panel.debugSharingType == NSWindow.SharingType.none,
                 "\(panel.debugSharingType.rawValue)")

        // 6. Drag saves the place, reset clears it
        panel.show(store.reminders[0], duration: 0.5)
        e2eCheck("card starts at default place", panel.debugSavedPosition == "default top center", panel.debugSavedPosition)
        panel.testDrag(by: CGSize(width: -140, height: -50))
        e2eCheck("drag saves the place", panel.debugSavedPosition != "default top center", panel.debugSavedPosition)
        panel.resetPosition()
        e2eCheck("reset clears the place", panel.debugSavedPosition == "default top center", panel.debugSavedPosition)
        panel.dismiss()

        // 7. Pause and resume, and settings that must stay after a restart
        store.pause(for: 100)
        e2eCheck("pause works", store.isPaused)
        e2eCheck("pause stays after reload", ReminderStore().isPaused)
        store.resume()
        e2eCheck("resume works", !store.isPaused)
        store.hideDuringScreenShare = true
        e2eCheck("hide option stays after reload", ReminderStore().hideDuringScreenShare)
        store.hideDuringScreenShare = false

        // 8. The log keeps one day only
        let testLog = URL(fileURLWithPath: NSTemporaryDirectory())
            .appendingPathComponent("mb_log_test.log")
        let formatter = ISO8601DateFormatter()
        let oldStamp = formatter.string(from: now.addingTimeInterval(-90000))
        let freshStamp = formatter.string(from: now.addingTimeInterval(-60))
        let text = "[\(oldStamp)] old line\n[\(freshStamp)] new line\n"
        try? text.write(to: testLog, atomically: true, encoding: .utf8)
        let keptLines = AppLog.trimFile(testLog, now: now)
        let left = (try? String(contentsOf: testLog, encoding: .utf8)) ?? ""
        e2eCheck("log keeps only the last day",
                 keptLines == 1 && left.contains("new line") && !left.contains("old line"), left)
        try? FileManager.default.removeItem(at: testLog)

        // 9. Longer checks, then the async part
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.6) { self.e2eAsync() }
    }

    private func gotoCheck(_ name: String, _ value: Bool?) {
        e2eCheck(name, value == true)
    }

    private func e2eAsync() {
        // Interval edit restarts the countdown.
        store.reminders[0].intervalSeconds = 25
        DispatchQueue.main.asyncAfter(deadline: .now() + 1.2) {
            let next = self.store.nextFireDates[self.store.reminders[0].id]
            let delta = next.map { $0.timeIntervalSinceNow } ?? -1
            self.e2eCheck("interval edit restarts countdown", delta > 20 && delta < 30, "delta=\(delta)")
            self.e2eScreenShare()
        }
    }

    /// The share check must return at once and answer on the main thread.
    /// On the main thread it froze the whole app during a Teams share.
    private func e2eScreenShare() {
        let started = Date()
        ScreenShareDetector.matchReasonAsync { [weak self] _ in
            let onMain = Thread.isMainThread
            Task { @MainActor in
                guard let self else { return }
                self.e2eCheck("share check answers on the main thread", onMain)
                self.e2eShareHold()
            }
        }
        let took = Date().timeIntervalSince(started)
        e2eCheck("share check returns at once", took < 0.05, "took \(took)s")
    }

    private func e2eShareHold() {
        store.hideDuringScreenShare = true
        store.debugSetSharing(true)
        var fires = 0
        store.onFire = { _ in fires += 1 }
        store.debugForceDue(store.reminders[0].id)
        DispatchQueue.main.asyncAfter(deadline: .now() + 1.4) {
            self.e2eCheck("card is held during a share", fires == 0, "fires=\(fires)")
            self.store.debugSetSharing(false)
            DispatchQueue.main.asyncAfter(deadline: .now() + 1.4) {
                self.e2eCheck("held card comes after the share", fires >= 1, "fires=\(fires)")
                self.store.hideDuringScreenShare = false
                self.store.debugSetSharing(nil)
                self.e2eCards()
            }
        }
    }

    private func e2eCards() {
        store.pause(for: 3600)
        guard let sticky = store.reminders.first(where: { $0.needsConfirmation }),
              let quick = store.reminders.first(where: { !$0.needsConfirmation }) else {
            e2eCheck("card test has both kinds", false)
            e2eSummary()
            return
        }
        panel.show(sticky, duration: 0.5, sticky: true)
        DispatchQueue.main.asyncAfter(deadline: .now() + 3.6) {
            self.e2eCheck("Done card stays past 3 sec", self.panel.isCardVisible)
            self.panel.dismiss()
            DispatchQueue.main.asyncAfter(deadline: .now() + 1.0) {
                self.e2eCheck("Done card hides on click", !self.panel.isCardVisible)
                self.panel.show(quick, duration: 1.0, sticky: false)
                DispatchQueue.main.asyncAfter(deadline: .now() + 2.2) {
                    self.e2eCheck("normal card hides by itself", !self.panel.isCardVisible)
                    self.e2eQueue()
                }
            }
        }
    }

    private func e2eQueue() {
        var presented = 0
        panel.onPresent = { _ in presented += 1 }
        let cards = Array(store.reminders.prefix(3))
        for (index, reminder) in cards.enumerated() {
            DispatchQueue.main.asyncAfter(deadline: .now() + Double(index) * 0.1) {
                self.panel.show(reminder, duration: 0.8)
            }
        }
        DispatchQueue.main.asyncAfter(deadline: .now() + 5) {
            self.e2eCheck("cards that come together all show", presented == 3, "presented=\(presented)")
            self.e2eSummary()
        }
    }

    /// Test: a card that waits for Done stays until Done, even when it comes
    /// right after a normal card that was fading away.
    private func runStickyTest() {
        store.pause(for: 3600)
        guard let sticky = store.reminders.first(where: { $0.needsConfirmation }),
              let quick = store.reminders.first(where: { !$0.needsConfirmation }) else {
            print("selftest: sticky test needs two reminders")
            NSApp.terminate(nil)
            return
        }
        panel.show(quick, duration: 0.4, sticky: false)
        // Show the Done card while the first one is still fading out.
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.5) {
            self.panel.show(sticky, duration: 0, sticky: true)
        }
        for seconds in [1.0, 3.5, 6.0, 10.0] {
            DispatchQueue.main.asyncAfter(deadline: .now() + seconds) {
                print("selftest: done card after \(seconds)s visible=\(self.panel.isCardVisible) \(self.panel.diagnostics)")
            }
        }
        DispatchQueue.main.asyncAfter(deadline: .now() + 11) {
            self.panel.dismiss()
            DispatchQueue.main.asyncAfter(deadline: .now() + 1) {
                print("selftest: done card after Done visible=\(self.panel.isCardVisible)")
                NSApp.terminate(nil)
            }
        }
    }

    /// Test: a card that waits for Done stays up; a normal card goes by itself.
    private func runConfirmTest() {
        guard let stickyReminder = store.reminders.first(where: { $0.needsConfirmation }),
              let quickReminder = store.reminders.first(where: { !$0.needsConfirmation }) else {
            print("selftest: confirm test needs a yes and a no reminder")
            NSApp.terminate(nil)
            return
        }
        // Keep scheduled reminders out of this test, so only our cards show.
        store.pause(for: 3600)
        panel.show(stickyReminder, duration: 0.5, sticky: true)
        DispatchQueue.main.asyncAfter(deadline: .now() + 4) {
            print("selftest: sticky visible after 4s=\(self.panel.isCardVisible) \(self.panel.diagnostics)")
            self.panel.dismiss()
            DispatchQueue.main.asyncAfter(deadline: .now() + 1) {
                print("selftest: sticky visible after Done=\(self.panel.isCardVisible) \(self.panel.diagnostics)")
                self.panel.show(quickReminder, duration: 1.0, sticky: false)
                DispatchQueue.main.asyncAfter(deadline: .now() + 2.5) {
                    print("selftest: quick visible after 2.5s=\(self.panel.isCardVisible) \(self.panel.diagnostics)")
                    NSApp.terminate(nil)
                }
            }
        }
    }

    /// Test: weekly and monthly next times.
    private func runScheduleTest() {
        let weekly = Reminder(emoji: "💊", title: "Weekly Wed 11:00", detail: "",
                              intervalSeconds: 0, scheduleKind: .weekly, weekdays: [4],
                              timeHour: 11, timeMinute: 0)
        let monthlyOnce = Reminder(emoji: "🔔", title: "Monthly 1st 09:30", detail: "",
                                   intervalSeconds: 0, scheduleKind: .monthly, monthDays: [1],
                                   timeHour: 9, timeMinute: 30)
        let monthlyTwice = Reminder(emoji: "🔔", title: "Monthly 1st+15th 09:30", detail: "",
                                    intervalSeconds: 0, scheduleKind: .monthly, monthDays: [1, 15],
                                    timeHour: 9, timeMinute: 30)
        let monthly31 = Reminder(emoji: "🔔", title: "Monthly 31st 08:00", detail: "",
                                 intervalSeconds: 0, scheduleKind: .monthly, monthDays: [31],
                                 timeHour: 8, timeMinute: 0)
        for reminder in [weekly, monthlyOnce, monthlyTwice, monthly31] {
            let next = store.debugNextFire(reminder)
            let stamp = next.formatted(date: .complete, time: .shortened)
            print("selftest: schedule \(reminder.title) -> \(stamp)")
        }
        NSApp.terminate(nil)
    }

    /// Test: three cards that come together must all show, one after another.
    private func runQueueTest() {
        guard store.reminders.count >= 3 else { return }
        var times: [Date] = []
        let started = Date()
        panel.onPresent = { title in
            times.append(Date())
            print(String(format: "selftest: card %.1fs %@", Date().timeIntervalSince(started), title))
        }
        let list = Array(store.reminders.prefix(3))
        for (index, reminder) in list.enumerated() {
            DispatchQueue.main.asyncAfter(deadline: .now() + Double(index) * 0.1) {
                self.panel.show(reminder, duration: 1.0)
            }
        }
        DispatchQueue.main.asyncAfter(deadline: .now() + 6) {
            let gaps = zip(times.dropFirst(), times).map { $0.timeIntervalSince($1) }
            print("selftest: cards=\(times.count) gaps=\(gaps.map { String(format: "%.2f", $0) })")
            NSApp.terminate(nil)
        }
    }

    private func applyLoginPreference(_ on: Bool) {
        UserDefaults.standard.set(on, forKey: "mb.startAtLogin")
        do {
            try LaunchAtLogin.set(on)
        } catch {
            NSLog("Mr Bean Reminders: login item change failed: %@", error.localizedDescription)
        }
    }

    private func runSelfTest() {
        for reminder in store.reminders {
            let next = store.debugNextFire(reminder)
            let stamp = next.formatted(date: .abbreviated, time: .shortened)
            print("selftest: \(reminder.title) kind=\(reminder.scheduleKind.rawValue) confirm=\(reminder.needsConfirmation) next=\(stamp)")
        }
        print("selftest: mascot loaded=\(Assets.mascot != nil), reminders=\(store.reminders.count), sharing=\(ScreenShareDetector.isSharing()), hideDuringShare=\(store.hideDuringScreenShare)")
        print("selftest: message=\(store.reminders.first?.detail ?? "-")")
        if ProcessInfo.processInfo.environment["MB_E2E"] != nil {
            runE2E()
            return
        }
        if ProcessInfo.processInfo.environment["MB_LOGIN_TEST"] != nil {
            print("selftest: login status before=\(SMAppService.mainApp.status.rawValue) enabled=\(LaunchAtLogin.isEnabled)")
            do {
                try LaunchAtLogin.set(true)
                print("selftest: login status after=\(SMAppService.mainApp.status.rawValue)")
            } catch {
                print("selftest: login error \(error.localizedDescription)")
            }
        }
        if ProcessInfo.processInfo.environment["MB_TIMER_TEST"] != nil {
            runTimerTest()
            return
        }
        if ProcessInfo.processInfo.environment["MB_QUEUE_TEST"] != nil {
            runQueueTest()
            return
        }
        if ProcessInfo.processInfo.environment["MB_CONFIRM_TEST"] != nil {
            runConfirmTest()
            return
        }
        if ProcessInfo.processInfo.environment["MB_STICKY_TEST"] != nil {
            runStickyTest()
            return
        }
        if ProcessInfo.processInfo.environment["MB_SCHEDULE_TEST"] != nil {
            runScheduleTest()
            return
        }
        if ProcessInfo.processInfo.environment["MB_RENDER_STICKY"] != nil,
           let sticky = store.reminders.first(where: { $0.needsConfirmation }) {
            panel.show(sticky, duration: 0.5, sticky: true)
        } else {
            store.sendTest()
        }
        if ProcessInfo.processInfo.environment["MB_RENDER_SETTINGS"] != nil { openSettings() }
        DispatchQueue.main.asyncAfter(deadline: .now() + 1.0) {
            print("selftest: \(self.panel.diagnostics)")
            if ProcessInfo.processInfo.environment["MB_DRAG_TEST"] != nil {
                self.panel.testDrag(by: CGSize(width: -100, height: -50))
                print("selftest: after drag \(self.panel.diagnostics)")
            }
            if let path = ProcessInfo.processInfo.environment["MB_RENDER"] {
                self.panel.capture(to: path)
                print("selftest: rendered \(path)")
            }
            self.settingsWindow?.setContentSize(NSSize(width: 660, height: 980))
            if ProcessInfo.processInfo.environment["MB_RENDER_SETTINGS_END"] != nil,
               let content = self.settingsWindow?.contentView {
                self.scrollToBottom(content)
            }
            if let path = ProcessInfo.processInfo.environment["MB_RENDER_SETTINGS"],
               let view = self.settingsWindow?.contentView, view.bounds.width > 0,
               let rep = view.bitmapImageRepForCachingDisplay(in: view.bounds) {
                view.cacheDisplay(in: view.bounds, to: rep)
                try? rep.representation(using: .png, properties: [:])?.write(to: URL(fileURLWithPath: path))
                print("selftest: settings rendered \(view.bounds)")
            }
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.2) {
                self.panel.dismiss()
                NSApp.terminate(nil)
            }
        }
    }

    // MARK: - Status item

    private func setupStatusItem() {
        statusItem = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
        statusItem.button?.image = NSImage(systemSymbolName: "bell.badge.fill", accessibilityDescription: "Mr Bean Reminders")
        statusItem.button?.image?.isTemplate = true

        let menu = NSMenu()
        menu.delegate = self
        statusItem.menu = menu
    }

    func menuNeedsUpdate(_ menu: NSMenu) {
        menu.removeAllItems()

        let status = NSMenuItem(title: statusText(), action: nil, keyEquivalent: "")
        status.isEnabled = false
        menu.addItem(status)
        menu.addItem(.separator())

        let pauseItem = NSMenuItem(title: "Pause all", action: nil, keyEquivalent: "")
        let pauseMenu = NSMenu()
        for (title, seconds) in [("For 1 hour", 3600.0), ("For 3 hours", 10800.0),
                                 ("For 2 days", 172800.0), ("For 3 days", 259200.0)] {
            let item = NSMenuItem(title: title, action: #selector(pausePreset(_:)), keyEquivalent: "")
            item.target = self
            item.representedObject = seconds
            pauseMenu.addItem(item)
        }
        pauseMenu.addItem(.separator())
        let customItem = NSMenuItem(title: "Custom…", action: #selector(openSettings), keyEquivalent: "")
        customItem.target = self
        pauseMenu.addItem(customItem)
        pauseItem.submenu = pauseMenu
        menu.addItem(pauseItem)

        let resume = NSMenuItem(title: "Resume now", action: #selector(resumeNow), keyEquivalent: "")
        resume.target = self
        resume.isEnabled = store.isPaused
        menu.addItem(resume)

        menu.addItem(.separator())

        let test = NSMenuItem(title: "Show a reminder now", action: #selector(showTest), keyEquivalent: "")
        test.target = self
        menu.addItem(test)


        let settings = NSMenuItem(title: "Settings…", action: #selector(openSettings), keyEquivalent: ",")
        settings.target = self
        menu.addItem(settings)

        menu.addItem(.separator())

        let quit = NSMenuItem(title: "Quit Mr Bean Reminders", action: #selector(NSApplication.terminate(_:)), keyEquivalent: "q")
        quit.target = NSApp
        menu.addItem(quit)

        statusItem.button?.image = NSImage(
            systemSymbolName: store.isPaused ? "bell.slash.fill" : "bell.badge.fill",
            accessibilityDescription: "Mr Bean Reminders"
        )
        statusItem.button?.image?.isTemplate = true
    }

    private func statusText() -> String {
        if let until = store.pausedUntil, until > Date() {
            return "Paused until \(until.formatted(date: .abbreviated, time: .shortened))"
        }
        if store.isScreenSharing && store.hideDuringScreenShare {
            return "Running · hidden during screen share"
        }
        return "Running"
    }

    @objc private func pausePreset(_ sender: NSMenuItem) {
        guard let seconds = sender.representedObject as? Double else { return }
        store.pause(for: seconds)
    }

    @objc private func resumeNow() {
        store.resume()
    }

    @objc private func showTest() {
        store.sendTest()
    }

    // MARK: - Settings window

    @objc func openSettings() {
        if let window = settingsWindow {
            NSApp.activate(ignoringOtherApps: true)
            window.makeKeyAndOrderFront(nil)
            return
        }

        let hosting = NSHostingView(rootView: SettingsView(store: store))
        let window = NSWindow(
            contentRect: NSRect(x: 0, y: 0, width: 660, height: 680),
            styleMask: [.titled, .closable, .miniaturizable, .resizable],
            backing: .buffered,
            defer: false
        )
        window.title = "Mr Bean Reminders"
        window.contentView = hosting
        window.isReleasedWhenClosed = false
        window.center()
        window.delegate = self
        settingsWindow = window

        NSApp.setActivationPolicy(.regular)
        NSApp.activate(ignoringOtherApps: true)
        window.makeKeyAndOrderFront(nil)
    }

    private func setupMainMenu() {
        let mainMenu = NSMenu()

        let appItem = NSMenuItem()
        let appMenu = NSMenu()
        let settingsItem = NSMenuItem(title: "Settings…", action: #selector(openSettings), keyEquivalent: ",")
        settingsItem.target = self
        appMenu.addItem(settingsItem)
        appMenu.addItem(.separator())
        appMenu.addItem(withTitle: "Quit Mr Bean Reminders", action: #selector(NSApplication.terminate(_:)), keyEquivalent: "q")
        appItem.submenu = appMenu
        mainMenu.addItem(appItem)

        let editItem = NSMenuItem()
        let editMenu = NSMenu(title: "Edit")
        editMenu.addItem(withTitle: "Undo", action: Selector(("undo:")), keyEquivalent: "z")
        editMenu.addItem(withTitle: "Redo", action: Selector(("redo:")), keyEquivalent: "Z")
        editMenu.addItem(.separator())
        editMenu.addItem(withTitle: "Cut", action: #selector(NSText.cut(_:)), keyEquivalent: "x")
        editMenu.addItem(withTitle: "Copy", action: #selector(NSText.copy(_:)), keyEquivalent: "c")
        editMenu.addItem(withTitle: "Paste", action: #selector(NSText.paste(_:)), keyEquivalent: "v")
        editMenu.addItem(withTitle: "Select All", action: #selector(NSText.selectAll(_:)), keyEquivalent: "a")
        editItem.submenu = editMenu
        mainMenu.addItem(editItem)

        NSApp.mainMenu = mainMenu
    }
}

extension Notification.Name {
    static let resetCardPosition = Notification.Name("mb.resetCardPosition")
    static let startAtLoginChanged = Notification.Name("mb.startAtLoginChanged")
}

extension AppDelegate: NSWindowDelegate {
    func windowWillClose(_ notification: Notification) {
        if (notification.object as? NSWindow) === settingsWindow {
            settingsWindow = nil
            NSApp.setActivationPolicy(.accessory)
        }
    }
}
