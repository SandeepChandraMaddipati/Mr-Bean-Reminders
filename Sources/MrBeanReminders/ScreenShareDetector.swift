import AppKit
import CoreGraphics

/// Best effort check for an active screen share or screen recording.
/// macOS has no public API that reports this, so we look at known meeting apps
/// and at window titles that meetings use.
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
        "Teams Meeting", "Webex Meeting", "is sharing",
        "is presenting", "Screen Recording", "Movie Recording", "Screen Sharing"
    ]

    static func isSharing() -> Bool {
        matchReason() != nil
    }

    /// Returns what looks like a screen share, or nil.
    static func matchReason() -> String? {
        let ownName = Bundle.main.object(forInfoDictionaryKey: "CFBundleName") as? String ?? "Mr Bean Reminders"

        for app in NSWorkspace.shared.runningApplications {
            guard let bundleID = app.bundleIdentifier, bundleID != Bundle.main.bundleIdentifier else { continue }
            if sharingBundleIDs.contains(bundleID) {
                return "app \(app.localizedName ?? bundleID)"
            }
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
}
