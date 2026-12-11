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

    func applicationDidFinishLaunching(_ notification: Notification) {
        stopSecondInstance()

        AppLog.trimIfNeeded()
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
            self?.panel.show(reminder, duration: self?.store.cardDuration(for: reminder) ?? 3.0)
        }
        store.start()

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
        print("selftest: mascot loaded=\(Assets.mascot != nil), reminders=\(store.reminders.count), sharing=\(ScreenShareDetector.isSharing()), hideDuringShare=\(store.hideDuringScreenShare)")
        print("selftest: message=\(store.reminders.first?.detail ?? "-")")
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
        store.sendTest()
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
