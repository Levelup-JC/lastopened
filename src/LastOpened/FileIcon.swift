import AppKit
import SwiftUI

/// File-type icon from Launch Services, cached so scrolling does not re-fetch.
enum FileIconCache {
    // NSCache is thread-safe; the static reference itself is only read.
    nonisolated(unsafe) private static let cache: NSCache<NSString, NSImage> = {
        let cache = NSCache<NSString, NSImage>()
        cache.countLimit = 400
        return cache
    }()

    static func image(for path: String) -> NSImage {
        let key = path as NSString
        if let cached = cache.object(forKey: key) { return cached }
        let icon = NSWorkspace.shared.icon(forFile: path)
        icon.size = NSSize(width: 32, height: 32)
        cache.setObject(icon, forKey: key)
        return icon
    }
}

struct FileIconView: View {
    let path: String

    var body: some View {
        Image(nsImage: FileIconCache.image(for: path))
            .resizable()
            .interpolation(.high)
            .frame(width: 28, height: 28)
    }
}
