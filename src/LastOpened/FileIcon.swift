import AppKit
import SwiftUI

/// File-type icon for a result row. Known kinds use the bundled felt artwork.
/// Applications and unknown types keep the Launch Services icon.
enum FileIconCache {
    // NSCache is thread-safe; the static references themselves are only read.
    nonisolated(unsafe) private static let cache: NSCache<NSString, NSImage> = {
        let cache = NSCache<NSString, NSImage>()
        cache.countLimit = 400
        return cache
    }()

    /// List rows draw at 28 points. The drag preview asks for the previous 32.
    static let listPoints: CGFloat = 28

    static func image(for path: String, points: CGFloat = 32) -> NSImage {
        let key = "\(path)|\(Int(points.rounded()))" as NSString
        if let cached = cache.object(forKey: key) { return cached }
        let icon = feltImage(for: path, points: points) ?? systemImage(for: path, points: points)
        cache.setObject(icon, forKey: key)
        return icon
    }

    /// Kind chosen for tests and for the small-size compact rule. Nil means the system icon.
    static func feltKind(for path: String) -> String? {
        if isApplication(path) { return nil }
        if isFolder(path) { return "folder" }
        let ext = (path as NSString).pathExtension.lowercased()
        return extensionKinds[ext]
    }

    static func usesCompact(kind: String, points: CGFloat) -> Bool {
        points >= 16 && points <= 24 && compactKinds.contains(kind)
    }

    private static let compactKinds: Set<String> = ["pdf", "zip", "text", "markdown"]

    private static let extensionKinds: [String: String] = {
        var map: [String: String] = [:]
        func add(_ kind: String, _ extensions: [String]) {
            for item in extensions { map[item] = kind }
        }
        add("pdf", ["pdf"])
        add("word", ["doc", "docx", "docm", "dot", "dotx"])
        add("excel", ["xls", "xlsx", "xlsm", "xlsb", "csv"])
        add("powerpoint", ["ppt", "pptx", "pptm", "pps", "ppsx", "pot", "potx"])
        add("zip", ["zip"])
        add("image", ["png", "jpg", "jpeg", "gif", "webp", "heic", "heif", "tif", "tiff", "bmp", "svg"])
        add("video", ["mp4", "mov", "m4v", "avi", "mkv", "webm"])
        add("audio", ["mp3", "m4a", "wav", "aac", "flac", "aiff", "aif", "ogg"])
        add("markdown", ["md", "markdown", "mdown", "mkd"])
        add("html", ["html", "htm"])
        add("text", ["txt", "text"])
        return map
    }()

    private static func isApplication(_ path: String) -> Bool {
        (path as NSString).pathExtension.lowercased() == "app"
    }

    private static func isFolder(_ path: String) -> Bool {
        var isDirectory: ObjCBool = false
        guard FileManager.default.fileExists(atPath: path, isDirectory: &isDirectory), isDirectory.boolValue else {
            return false
        }
        // A package that is not an application still keeps its own icon.
        if NSWorkspace.shared.isFilePackage(atPath: path) { return false }
        return true
    }

    private static func feltImage(for path: String, points: CGFloat) -> NSImage? {
        guard let kind = feltKind(for: path) else { return nil }
        let compact = usesCompact(kind: kind, points: points)
        let folder = compact ? "compact" : "standard"
        let assetPoints = assetSize(points: points, compact: compact)
        guard let url = resourceURL(folder: folder, name: "\(kind)-\(assetPoints).png"),
              let image = NSImage(contentsOf: url) else { return nil }
        image.size = NSSize(width: points, height: points)
        return image
    }

    /// Baked masters exist only at the sizes the panel and the small-size rule draw.
    private static func assetSize(points: CGFloat, compact: Bool) -> Int {
        if compact { return points <= 16 ? 16 : 24 }
        return points <= 28 ? 28 : 32
    }

    private static func resourceURL(folder: String, name: String) -> URL? {
        let roots = resourceRoots()
        for root in roots {
            let url = root.appendingPathComponent(folder).appendingPathComponent(name)
            if FileManager.default.fileExists(atPath: url.path) { return url }
        }
        return nil
    }

    private static func resourceRoots() -> [URL] {
        var roots: [URL] = []
        if let bundled = Bundle.main.resourceURL?.appendingPathComponent("FeltIcons") {
            roots.append(bundled)
        }
        let executable = (Bundle.main.executableURL ?? URL(fileURLWithPath: CommandLine.arguments[0]))
            .deletingLastPathComponent()
        roots.append(executable.appendingPathComponent("FeltIcons"))
        return roots
    }

    private static func systemImage(for path: String, points: CGFloat) -> NSImage {
        let icon = NSWorkspace.shared.icon(forFile: path)
        icon.size = NSSize(width: points, height: points)
        return icon
    }
}

struct FileIconView: View {
    let path: String

    var body: some View {
        Image(nsImage: FileIconCache.image(for: path, points: FileIconCache.listPoints))
            .resizable()
            .interpolation(.high)
            .scaledToFit()
            .frame(width: FileIconCache.listPoints, height: FileIconCache.listPoints)
    }
}
