import AppKit
import CoreAudio
import CoreGraphics

/// Best effort check for an active screen share, screen recording or call.
/// macOS has no public API that reports "you are sharing your screen", so we look at:
/// 1. remote control and screen sharing apps,
/// 2. window titles (only readable with the Screen Recording permission),
/// 3. which apps hold the microphone (works with no permission).
enum ScreenShareDetector {
    private static let sharingBundleIDs: Set<String> = [
        "com.apple.ScreenSharing",
        "com.apple.ScreenSharingClient",
        "com.apple.remotemanagement",
        "com.teamviewer.TeamViewer",
        "com.anydesk.AnyDesk",
        "com.rustdesk.RustDesk",
        "com.obsproject.obs-studio"
    ]

    private static let ownerKeywords = [
        "screen sharing", "screencast", "VNC"
    ]

    private static let titleKeywords = [
        "Meet -", "Meet –", "Google Meet", "Zoom Meeting", "Zoom Webinar",
        "Teams Meeting", "Webex Meeting", "is sharing", "is presenting",
        "Screen Recording", "Movie Recording", "Screen Sharing",
        // The small floating bars that meeting apps show only while you present.
        "sharing toolbar", "zoom share", "is sharing your screen",
        "is sharing a tab", "is sharing a window", "presenting your screen",
        "screen is being shared", "you're sharing"
    ]

    /// Apps that hold the microphone while you are in a call, and so while you share.
    /// Matched by bundle ID prefix, because apps capture through helper processes.
    private static let callApps: [(prefix: String, name: String)] = [
        ("com.microsoft.teams", "Microsoft Teams"),
        ("com.microsoft.teams2", "Microsoft Teams"),
        ("us.zoom.xos", "Zoom"),
        ("cisco-systems.spark", "Webex"),
        ("com.cisco.webexmeetingsapp", "Webex"),
        ("com.webex.meetingmanager", "Webex"),
        ("com.apple.facetime", "FaceTime"),
        ("com.logmein.gotomeeting", "GoTo Meeting"),
        ("com.logmein.goto", "GoTo Meeting"),
        ("com.hnc.discord", "Discord"),
        ("com.tinyspeck.slackmacgap", "Slack"),
        // Browser meetings: Google Meet, Teams on the web, and so on.
        ("com.google.chrome", "a browser meeting"),
        ("company.thebrowser", "a browser meeting"),
        ("com.apple.safari", "a browser meeting"),
        ("com.microsoft.edgemac", "a browser meeting"),
        ("org.mozilla.firefox", "a browser meeting"),
        ("com.brave.browser", "a browser meeting")
    ]

    /// One check at a time, always away from the main thread.
    private static let work = DispatchQueue(
        label: "com.sandeep.mrbeanreminders.screenshare", qos: .utility
    )

    /// Bundle IDs we already looked up, so we do not ask LaunchServices again.
    private static var bundleIDCache: [pid_t: (id: String?, at: Date)] = [:]
    private static let cacheLock = NSLock()

    static func isSharing() -> Bool {
        matchReason() != nil
    }

    /// Looks for a share on a background queue and calls back on the main thread.
    ///
    /// This must never run on the main thread. `NSRunningApplication.bundleIdentifier`
    /// waits on a blocking LaunchServices call, and while another app captures the
    /// screen that call can stall for a long time. On the main thread that freezes
    /// the whole app: no reminders, no menu bar. So the check runs here instead.
    static func matchReasonAsync(_ completion: @escaping @Sendable (String?) -> Void) {
        work.async {
            let reason = matchReason()
            DispatchQueue.main.async { completion(reason) }
        }
    }

    /// Bundle ID of a running app, cached for a minute.
    /// The lookup is the slow call, so we keep the answer.
    private static func bundleID(of app: NSRunningApplication) -> String? {
        let pid = app.processIdentifier
        cacheLock.lock()
        if let hit = bundleIDCache[pid], Date().timeIntervalSince(hit.at) < 60 {
            cacheLock.unlock()
            return hit.id
        }
        cacheLock.unlock()

        // Ask outside the lock: this call can block.
        let id = app.bundleIdentifier
        cacheLock.lock()
        if bundleIDCache.count > 128 { bundleIDCache.removeAll() }
        bundleIDCache[pid] = (id, Date())
        cacheLock.unlock()
        return id
    }

    /// Returns what looks like a screen share or call, or nil.
    static func matchReason() -> String? {
        let ownName = Bundle.main.object(forInfoDictionaryKey: "CFBundleName") as? String ?? "Mr Bean Reminders"

        for app in NSWorkspace.shared.runningApplications {
            guard !app.isTerminated, let bundleID = bundleID(of: app),
                  bundleID != Bundle.main.bundleIdentifier else { continue }
            if sharingBundleIDs.contains(bundleID) {
                return "app \(app.localizedName ?? bundleID)"
            }
        }

        // A meeting app that is using the microphone is in a call, so a share can be live.
        // This needs no permission, which matters because window titles do.
        if let caller = appUsingMicrophone() {
            return "call \(caller)"
        }

        guard let windows = CGWindowListCopyWindowInfo(
            [.optionOnScreenOnly, .excludeDesktopElements], kCGNullWindowID
        ) as? [[String: Any]] else { return nil }

        for window in windows {
            let owner = window[kCGWindowOwnerName as String] as? String ?? ""
            let title = window[kCGWindowName as String] as? String ?? ""
            if owner == ownName { continue }

            for keyword in ownerKeywords where owner.localizedCaseInsensitiveContains(keyword) {
                return "owner \(owner)"
            }
            for keyword in titleKeywords where title.localizedCaseInsensitiveContains(keyword) {
                return "title \(title)"
            }
        }
        return nil
    }

    // MARK: - Microphone check

    /// Name of a call app that is using the microphone now, or nil.
    /// CoreAudio reports microphone use for other apps without a permission prompt.
    private static func appUsingMicrophone() -> String? {
        guard #available(macOS 14.4, *) else { return nil }
        for object in audioProcesses() where isRunningInput(object) {
            guard let id = audioBundleID(object),
                  let name = callAppName(for: id) else { continue }
            return name
        }
        return nil
    }

    private static func callAppName(for bundleID: String) -> String? {
        let lower = bundleID.lowercased()
        for app in callApps {
            if lower == app.prefix || lower.hasPrefix(app.prefix + ".") {
                return app.name
            }
        }
        return nil
    }

    @available(macOS 14.4, *)
    private static func audioProcesses() -> [AudioObjectID] {
        var address = AudioObjectPropertyAddress(
            mSelector: kAudioHardwarePropertyProcessObjectList,
            mScope: kAudioObjectPropertyScopeGlobal,
            mElement: kAudioObjectPropertyElementMain
        )
        var size: UInt32 = 0
        guard AudioObjectGetPropertyDataSize(
            AudioObjectID(kAudioObjectSystemObject), &address, 0, nil, &size
        ) == noErr, size > 0 else { return [] }

        let count = Int(size) / MemoryLayout<AudioObjectID>.size
        var objects = [AudioObjectID](repeating: 0, count: count)
        guard AudioObjectGetPropertyData(
            AudioObjectID(kAudioObjectSystemObject), &address, 0, nil, &size, &objects
        ) == noErr else { return [] }
        return objects
    }

    @available(macOS 14.4, *)
    private static func isRunningInput(_ object: AudioObjectID) -> Bool {
        var address = AudioObjectPropertyAddress(
            mSelector: kAudioProcessPropertyIsRunningInput,
            mScope: kAudioObjectPropertyScopeGlobal,
            mElement: kAudioObjectPropertyElementMain
        )
        var value: UInt32 = 0
        var size = UInt32(MemoryLayout<UInt32>.size)
        guard AudioObjectGetPropertyData(object, &address, 0, nil, &size, &value) == noErr else {
            return false
        }
        return value != 0
    }

    @available(macOS 14.4, *)
    private static func audioBundleID(_ object: AudioObjectID) -> String? {
        var address = AudioObjectPropertyAddress(
            mSelector: kAudioProcessPropertyBundleID,
            mScope: kAudioObjectPropertyScopeGlobal,
            mElement: kAudioObjectPropertyElementMain
        )
        var unmanaged: Unmanaged<CFString>?
        var size = UInt32(MemoryLayout<Unmanaged<CFString>?>.size)
        let status = withUnsafeMutablePointer(to: &unmanaged) {
            AudioObjectGetPropertyData(object, &address, 0, nil, &size, $0)
        }
        guard status == noErr, let bundleID = unmanaged?.takeRetainedValue() as String?,
              !bundleID.isEmpty else { return nil }
        return bundleID
    }
}
