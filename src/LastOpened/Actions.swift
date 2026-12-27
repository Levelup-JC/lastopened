import AppKit

@MainActor
struct SystemActions {
    let open: (URL) -> Bool
    let reveal: (URL) -> Bool
    let copy: (String) -> Bool
    var openApplication: ((URL, @escaping @MainActor (Bool) -> Void) -> Void)?

    static let live = SystemActions(
        open: { NSWorkspace.shared.open($0) },
        reveal: { url in
            NSWorkspace.shared.selectFile(url.path, inFileViewerRootedAtPath: "")
        },
        copy: { path in
            let board = NSPasteboard.general
            board.clearContents()
            return board.setString(path, forType: .string)
        },
        openApplication: { url, done in launch(url, completion: done) }
    )

    /// Launch Services' ordinary open can silently activate a different installation.
    static func launch(_ url: URL, activates: Bool = true, completion: @escaping @MainActor (Bool) -> Void) {
        let config = NSWorkspace.OpenConfiguration()
        config.activates = activates
        config.allowsRunningApplicationSubstitution = false
        config.addsToRecentItems = activates
        config.promptsUserIfNeeded = false
        NSWorkspace.shared.openApplication(at: url, configuration: config) { app, error in
            let ok = error == nil && app?.bundleURL?.path == url.path
            DispatchQueue.main.async { completion(ok) }
        }
    }

    func dispatch(_ intent: Intent, model: AppModel) {
        guard let id = model.state.selected,
              let hit = model.hits.first(where: { $0.id == id }) else { return }
        switch intent {
        case .open(id), .reveal(id), .copy(hit.path): break
        default: return
        }
        let fs = FileManager.default
        guard SearchRoot.localPath(hit.path), fs.fileExists(atPath: hit.path),
              fs.isReadableFile(atPath: hit.path),
              hit.application?.stillMatches(hit.path) != false else {
            model.actionFailed("目标已移动、已删除或无权读取，请重新搜索")
            return
        }
        switch intent {
        case .copy:
            if copy(hit.path) { model.statusText = "已复制完整路径" }
            else { model.actionFailed("未能复制，请重试") }
        case .open where hit.path.lowercased().hasSuffix(".app"):
            guard hit.application != nil, let openApplication else {
                model.actionFailed("无法确认应用身份，请重新搜索")
                return
            }
            let generation = model.state.generation
            openApplication(hit.url) { [weak model] success in
                guard let model, model.state.generation == generation else { return }
                if success { model.dismiss() }
                else { model.actionFailed("系统未能打开所选副本，请核对路径后重试") }
            }
        case .open, .reveal:
            if intent == .open(id) ? open(hit.url) : reveal(hit.url) { model.dismiss() }
            else { model.actionFailed("系统无法打开或定位此目标，请检查文件后重试") }
        default: break
        }
    }
}
