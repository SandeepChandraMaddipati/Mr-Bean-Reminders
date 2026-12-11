import AppKit
import SwiftUI

enum IntervalUnit: String, CaseIterable, Identifiable {
    case seconds = "sec"
    case minutes = "min"
    case hours = "hr"

    var id: String { rawValue }

    var multiplier: Int {
        switch self {
        case .seconds: return 1
        case .minutes: return 60
        case .hours: return 3600
        }
    }

    static func best(for seconds: Int) -> IntervalUnit {
        if seconds >= 3600 && seconds % 3600 == 0 { return .hours }
        if seconds >= 60 && seconds % 60 == 0 { return .minutes }
        return .seconds
    }
}

struct SettingsView: View {
    @ObservedObject var store: ReminderStore

    @State private var customValue: Int = 1
    @State private var customUnit: String = "days"
    @State private var launchAtLogin = LaunchAtLogin.isEnabled

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 18) {
                header

                GroupBox {
                    VStack(alignment: .leading, spacing: 10) {
                        HStack {
                            status
                            Spacer()
                            ForEach(pausePresets, id: \.0) { preset in
                                Button(preset.1) { store.pause(for: preset.0) }
                                    .buttonStyle(.bordered)
                            }
                        }

                        HStack(spacing: 8) {
                            Stepper(value: $customValue, in: 1...365) {
                                Text("Pause for \(customValue) \(customUnitLabel)")
                                    .frame(width: 170, alignment: .leading)
                            }
                            Picker("", selection: $customUnit) {
                                Text("hours").tag("hours")
                                Text("days").tag("days")
                            }
                            .labelsHidden()
                            .frame(width: 90)
                            Button("Pause") {
                                let seconds = Double(customValue) * (customUnit == "days" ? 86400 : 3600)
                                store.pause(for: seconds)
                            }
                            .buttonStyle(.borderedProminent)
                        }
                    }
                    .padding(6)
                } label: {
                    Label("Pause all reminders", systemImage: "pause.circle")
                        .font(.headline)
                }

                GroupBox {
                    VStack(spacing: 0) {
                        ForEach($store.reminders) { $reminder in
                            ReminderRow(reminder: $reminder, nextLabel: nextLabel(for: reminder)) {
                                store.remove(reminder.id)
                            } onSend: {
                                store.sendNow(reminder)
                            }
                            Divider()
                        }
                        HStack {
                            Button {
                                store.addReminder()
                            } label: {
                                Label("Add reminder", systemImage: "plus.circle.fill")
                            }
                            .buttonStyle(.plain)
                            Spacer()
                        }
                        .padding(.top, 8)
                    }
                    .padding(6)
                } label: {
                    Label("Reminders", systemImage: "bell.badge")
                        .font(.headline)
                }

                GroupBox {
                    VStack(alignment: .leading, spacing: 12) {
                        Toggle("Hide reminders while screen sharing", isOn: $store.hideDuringScreenShare)
                        Toggle("Start at login", isOn: $launchAtLogin)
                            .onChange(of: launchAtLogin) { newValue in
                                NotificationCenter.default.post(name: .startAtLoginChanged, object: newValue)
                            }
                        if launchAtLogin && !LaunchAtLogin.isEnabled {
                            Text("macOS did not turn on the login item. Open System Settings › General › Login Items and add the app.")
                                .font(.caption)
                                .foregroundStyle(.orange)
                        }
                        Text("Each reminder shows for 3 seconds. Click × to close one early. Drag the card to move it. The app keeps running in the menu bar.")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                        HStack(spacing: 8) {
                            Button("Reset card position") {
                                NotificationCenter.default.post(name: .resetCardPosition, object: nil)
                            }
                            .buttonStyle(.bordered)
                            .controlSize(.small)
                            Text("The card returns to the top center.")
                        }

                        HStack(spacing: 12) {
                            Text(lastCardText)
                                .font(.caption)
                                .foregroundStyle(.secondary)
                            Text(shareText)
                                .font(.caption)
                                .foregroundStyle(store.isScreenSharing ? Color.orange : Color.secondary)
                            Spacer()
                            Button("Show log file") {
                                NSWorkspace.shared.activateFileViewerSelecting([AppLog.url])
                            }
                            .buttonStyle(.bordered)
                            .controlSize(.small)
                            .help(AppLog.url.path)
                        }
                    }
                    .padding(6)
                } label: {
                    Label("Options", systemImage: "gearshape")
                        .font(.headline)
                }

                Text("Made with love, by Sandeep Maddipati ❤️")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .frame(maxWidth: .infinity, alignment: .center)
                    .padding(.top, 4)
            }
            .padding(20)
        }
        .frame(minWidth: 620, minHeight: 640)
        .onAppear { launchAtLogin = LaunchAtLogin.isEnabled }
    }

    private var header: some View {
        HStack(spacing: 12) {
            if let image = Assets.mascot {
                Image(nsImage: image)
                    .resizable()
                    .scaledToFit()
                    .frame(width: 56, height: 56)
                    .clipShape(RoundedRectangle(cornerRadius: 12))
            }
            VStack(alignment: .leading, spacing: 2) {
                Text("Mr Bean Reminders").font(.title2.bold())
                Text("Small nudges for your eyes, water, posture and breaks.")
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
            }
            Spacer()
        }
    }

    @ViewBuilder
    private var status: some View {
        if let until = store.pausedUntil, until > Date() {
            HStack(spacing: 8) {
                Image(systemName: "pause.circle.fill").foregroundStyle(.orange)
                Text("Paused until \(until.formatted(date: .abbreviated, time: .shortened))")
                    .font(.callout)
                Button("Resume") { store.resume() }
                    .buttonStyle(.borderedProminent)
                    .controlSize(.small)
            }
        } else {
            HStack(spacing: 8) {
                Image(systemName: "checkmark.circle.fill").foregroundStyle(.green)
                Text("Running").font(.callout)
                if store.isScreenSharing {
                    Text("· screen share detected").font(.caption).foregroundStyle(.secondary)
                }
            }
        }
    }

    /// Shows when the reminder comes next, so you can see the interval working.
    private func nextLabel(for reminder: Reminder) -> String {
        if store.isPaused { return "paused" }
        guard reminder.isEnabled else { return "off" }
        guard let date = store.nextFireDates[reminder.id] else { return "—" }
        let seconds = max(0, Int(date.timeIntervalSinceNow.rounded()))
        if seconds < 60 { return "in \(seconds)s" }
        let minutes = seconds / 60
        if minutes < 60 { return seconds % 60 > 0 ? "in \(minutes)m \(seconds % 60)s" : "in \(minutes)m" }
        return "in \(minutes / 60)h \(minutes % 60)m"
    }

    private var lastCardText: String {
        guard let date = store.lastFireAt else { return "Last card: not yet" }
        return "Last card: \(date.formatted(date: .omitted, time: .standard)) · \(store.lastFireTitle)"
    }

    private var shareText: String {
        guard store.isScreenSharing else { return "Screen share: none" }
        let reason = store.shareReason ?? "detected"
        return store.hideDuringScreenShare ? "Hidden while sharing: \(reason)" : "Sharing: \(reason)"
    }

    private var pausePresets: [(Double, String)] {
        [(3600, "1 hr"), (10800, "3 hrs"), (172800, "2 days"), (259200, "3 days")]
    }

    private var customUnitLabel: String {
        if customUnit == "days" { return customValue == 1 ? "day" : "days" }
        return customValue == 1 ? "hour" : "hours"
    }
}

private struct ReminderRow: View {
    @Binding var reminder: Reminder
    let nextLabel: String
    let onDelete: () -> Void
    let onSend: () -> Void

    @State private var unit: IntervalUnit
    @State private var valueText: String = ""
    @State private var commitTask: Task<Void, Never>?
    @FocusState private var intervalFocused: Bool

    init(reminder: Binding<Reminder>, nextLabel: String,
         onDelete: @escaping () -> Void, onSend: @escaping () -> Void) {
        _reminder = reminder
        self.nextLabel = nextLabel
        self.onDelete = onDelete
        self.onSend = onSend
        let interval = reminder.wrappedValue.intervalSeconds
        _unit = State(initialValue: IntervalUnit.best(for: interval))
        _valueText = State(initialValue: String(max(1, interval / IntervalUnit.best(for: interval).multiplier)))
    }

    var body: some View {
        HStack(spacing: 8) {
            Toggle("", isOn: $reminder.isEnabled)
                .labelsHidden()
                .toggleStyle(.switch)
                .controlSize(.mini)

            TextField("", text: $reminder.emoji)
                .frame(width: 34)
                .multilineTextAlignment(.center)
                .textFieldStyle(.roundedBorder)

            VStack(alignment: .leading, spacing: 2) {
                TextField("Title", text: $reminder.title)
                    .textFieldStyle(.roundedBorder)
                    .font(.system(size: 13, weight: .semibold))
                TextField("Message", text: $reminder.detail)
                    .textFieldStyle(.roundedBorder)
                    .font(.system(size: 11))
            }

            TextField("", text: $valueText)
                .frame(width: 54)
                .multilineTextAlignment(.trailing)
                .textFieldStyle(.roundedBorder)
                .focused($intervalFocused)
                .onSubmit {
                    commitTask?.cancel()
                    commitInterval()
                }
                .onChange(of: valueText) { _ in scheduleCommit() }
                .onChange(of: intervalFocused) { focused in
                    if !focused {
                        commitTask?.cancel()
                        commitInterval()
                    }
                }

            Picker("", selection: $unit) {
                ForEach(IntervalUnit.allCases) { unit in
                    Text(unit.rawValue).tag(unit)
                }
            }
            .labelsHidden()
            .frame(width: 66)
            .onChange(of: unit) { newUnit in
                valueText = String(max(1, reminder.intervalSeconds / newUnit.multiplier))
                commitInterval()
            }

            Text(nextLabel)
                .font(.caption2)
                .foregroundStyle(.secondary)
                .frame(width: 62, alignment: .leading)
                .help("Time to the next reminder")

            Button(action: onSend) {
                Image(systemName: "play.circle")
            }
            .buttonStyle(.plain)
            .help("Show this reminder now")

            Button(action: onDelete) {
                Image(systemName: "trash")
            }
            .buttonStyle(.plain)
            .help("Delete")
        }
        .padding(.vertical, 6)
    }

    /// Wait for a short pause in typing, so "15" is not applied as "1" on the way.
    private func scheduleCommit() {
        commitTask?.cancel()
        commitTask = Task {
            try? await Task.sleep(nanoseconds: 900_000_000)
            guard !Task.isCancelled else { return }
            commitInterval()
        }
    }

    private func commitInterval() {
        guard let value = Int(valueText.trimmingCharacters(in: .whitespaces)), value > 0 else { return }
        let seconds = value * unit.multiplier
        if seconds != reminder.intervalSeconds {
            reminder.intervalSeconds = seconds
        }
    }
}
