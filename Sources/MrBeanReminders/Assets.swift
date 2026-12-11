import AppKit

enum Assets {
    /// Mr Bean picture. Looks only inside the app, so it works on every Mac.
    static let mascot: NSImage? = loadMascot()

    private static func loadMascot() -> NSImage? {
        var urls: [URL] = []

        if let resources = Bundle.main.resourceURL {
            urls.append(resources.appendingPathComponent("mrbean.jpg"))
            urls.append(resources.appendingPathComponent("mrbean.png"))
            urls.append(resources
                .appendingPathComponent("MrBeanReminders_MrBeanReminders.bundle")
                .appendingPathComponent("mrbean.jpg"))
            urls.append(resources
                .appendingPathComponent("MrBeanReminders_MrBeanReminders.bundle")
                .appendingPathComponent("mrbean.png"))
        }

        urls.append(Bundle.main.bundleURL.appendingPathComponent("mrbean.jpg"))
        urls.append(Bundle.main.bundleURL.appendingPathComponent("mrbean.png"))

        for url in urls where FileManager.default.fileExists(atPath: url.path) {
            if let image = NSImage(contentsOf: url) { return image }
        }

        // Last try: the build folder next to the binary (running from .build).
        let beside = Bundle.main.bundleURL.appendingPathComponent("MrBeanReminders_MrBeanReminders.bundle/mrbean.jpg")
        if FileManager.default.fileExists(atPath: beside.path) {
            return NSImage(contentsOf: beside)
        }
        return nil
    }
}
