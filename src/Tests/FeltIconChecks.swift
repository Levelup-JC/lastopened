import AppKit
import Foundation

@main
enum FeltIconChecks {
    static func main() {
        let root = URL(fileURLWithPath: NSTemporaryDirectory())
            .appendingPathComponent("felt-icon-checks-\(UUID().uuidString)", isDirectory: true)
        try! FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }

        func touch(_ name: String) -> String {
            let url = root.appendingPathComponent(name)
            FileManager.default.createFile(atPath: url.path, contents: Data("sample".utf8))
            return url.path
        }
        func folder(_ name: String) -> String {
            let url = root.appendingPathComponent(name, isDirectory: true)
            try! FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
            return url.path
        }

        let cases: [(String, String)] = [
            (touch("手册.PDF"), "pdf"),
            (touch("说明.DOCX"), "word"),
            (touch("预算.XLSX"), "excel"),
            (touch("发布.PPTX"), "powerpoint"),
            (touch("封面.PNG"), "image"),
            (touch("演示.MOV"), "video"),
            (touch("旁白.M4A"), "audio"),
            (touch("日志.MD"), "markdown"),
            (touch("首页.HTML"), "html"),
            (touch("清单.TXT"), "text"),
            (touch("归档.ZIP"), "zip"),
            (folder("设计.素材"), "folder"),
            (folder("notes.pdf"), "folder"),
        ]
        for (path, kind) in cases {
            precondition(FileIconCache.feltKind(for: path) == kind, "\(path) -> \(kind)")
            let image = FileIconCache.image(for: path, points: 28)
            precondition(image.size == NSSize(width: 28, height: 28), "list size \(path)")
        }

        let unknown = touch("数据.xyz")
        precondition(FileIconCache.feltKind(for: unknown) == nil, "unknown falls back")
        let app = "/System/Applications/Calculator.app"
        if FileManager.default.fileExists(atPath: app) {
            precondition(FileIconCache.feltKind(for: app) == nil, "application keeps system icon")
        }
        let selfApp = Bundle.main.bundlePath
        if selfApp.hasSuffix(".app") {
            precondition(FileIconCache.feltKind(for: selfApp) == nil, "this app keeps system icon")
        }

        precondition(FileIconCache.usesCompact(kind: "pdf", points: 16))
        precondition(FileIconCache.usesCompact(kind: "zip", points: 24))
        precondition(FileIconCache.usesCompact(kind: "text", points: 16))
        precondition(FileIconCache.usesCompact(kind: "markdown", points: 24))
        precondition(!FileIconCache.usesCompact(kind: "folder", points: 16))
        precondition(!FileIconCache.usesCompact(kind: "pdf", points: 28))
        precondition(!FileIconCache.usesCompact(kind: "word", points: 16))

        let pdf = cases[0].0
        let small = FileIconCache.image(for: pdf, points: 16)
        let large = FileIconCache.image(for: pdf, points: 28)
        precondition(small.size.width == 16 && large.size.width == 28)
        precondition(small !== large)
        let again = FileIconCache.image(for: pdf, points: 28)
        precondition(again === large, "same path and size reuse the cached image")
        print("FeltIconChecks passed")
    }
}
