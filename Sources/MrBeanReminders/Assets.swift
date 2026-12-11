import AppKit

enum Assets {
    static let mascot: NSImage? = {
        let name = "mrbean"
        for bundle in [Bundle.main, Bundle.module] {
            if let url = bundle.url(forResource: name, withExtension: "jpg"),
               let image = NSImage(contentsOf: url) {
                return image
            }
            if let url = bundle.url(forResource: name, withExtension: "png"),
               let image = NSImage(contentsOf: url) {
                return image
            }
        }
        return nil
    }()
}
