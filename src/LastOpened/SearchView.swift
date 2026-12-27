import SwiftUI

struct SearchView: View {
    @ObservedObject var model: AppModel
    let panel: SearchPanel

    var body: some View {
        VStack(spacing: 0) {
            searchField
            Divider().background(Color.white.opacity(0.08))
            if let notice = model.shortcutNotice {
                Text(notice)
                    .font(.system(size: 12)).foregroundStyle(.orange)
                    .frame(maxWidth: .infinity, alignment: .leading).padding(12)
            }
            results
            if let id = model.state.selected, let hit = model.hits.first(where: { $0.id == id }) {
                Text(verbatim: hit.path)
                    .font(.system(size: 11, design: .monospaced))
                    .foregroundStyle(Color.white.opacity(0.78))
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .lineLimit(3).truncationMode(.middle).help(hit.path)
                    .padding(.horizontal, 14).padding(.vertical, 6)
            }
            if !model.issue.isEmpty {
                HStack {
                    Text(model.issue + " · 检查路径或访问权限后重试")
                        .foregroundStyle(.orange).lineLimit(2).fixedSize(horizontal: false, vertical: true)
                    Spacer()
                    Button("重试") { model.retry() }.focusable(false)
                }
                .font(.system(size: 12)).padding(.horizontal, 14).padding(.vertical, 6)
            }
            footer
        }
        .frame(width: 680)
        .background(panelBackground)
        .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 14, style: .continuous)
                .strokeBorder(Color.white.opacity(0.10), lineWidth: 1)
        )
    }

    private var panelBackground: some View {
        Color(red: 0.11, green: 0.11, blue: 0.12)
    }

    private var searchField: some View {
        HStack(spacing: 10) {
            Image(systemName: "magnifyingglass")
                .font(.system(size: 16, weight: .medium))
                .foregroundStyle(Color.white.opacity(0.55))
            QueryField(panel: panel, text: model.query).frame(height: 24)
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 13)
    }

    @ViewBuilder
    private var results: some View {
        if model.hits.isEmpty {
            Text(emptyMessage)
                .font(.system(size: 13))
                .foregroundStyle(Color.white.opacity(0.40))
                .frame(maxWidth: .infinity, minHeight: 72)
        } else {
            ScrollViewReader { proxy in
                ScrollView {
                    LazyVStack(spacing: 1) {
                        ForEach(model.hits) { hit in
                            let token = model.state.token(hit.id)
                            HStack(spacing: 0) {
                                ResultRow(hit: hit, selected: hit.id == model.state.selected, query: model.query)
                                    .padding(.leading, hit.copies.isEmpty && model.isExpanded(hit) ? 22 : 0)
                                    .overlay(RowWitness(token: token, receivesFilePress: hit.dragIdentity != nil,
                                                        receivesApplicationPress: hit.application != nil))
                                    .contentShape(Rectangle())
                                    .onTapGesture {
                                        if hit.dragIdentity == nil && hit.application == nil { panel.choose(token) }
                                    }
                                if !hit.copies.isEmpty {
                                    let open = model.isExpanded(hit)
                                    Button {
                                        panel.disclose(token, open: !open)
                                    } label: {
                                        Label("另 \(hit.copies.count) 份", systemImage: open ? "chevron.down" : "chevron.right")
                                    }
                                    .font(.system(size: 12)).focusable(false).padding(.trailing, 14)
                                    .help("⌘⌥→ 展开，⌘⌥← 收起。输入应用名和 @版本号 可筛选副本")
                                }
                            }
                            .id(hit.id)
                        }
                    }
                    .padding(.vertical, 6)
                }
                .frame(height: min(420, 12 + 72 * CGFloat(model.hits.count)))
                .onChange(of: model.state.selected) { _, id in
                    if let id { proxy.scrollTo(id, anchor: .center) }
                }
            }
        }
    }

    private var emptyMessage: String {
        switch model.phase {
        case .idle: return "搜索主目录和本机应用，也可输入完整路径"
        case .searching: return "正在搜索…"
        case .done: return "没有匹配项，请换个关键词或检查路径"
        case .failed: return "未能取得结果"
        }
    }

    private var footer: some View {
        HStack {
            Text("↑↓ 选择  ·  Return 打开  ·  ⌘Return 定位  ·  ⌘C 复制路径  ·  Esc 收起")
                .font(.system(size: 11))
                .foregroundStyle(Color.white.opacity(0.38))
            Spacer(minLength: 12)
            Text(model.issue.isEmpty ? model.statusText : "\(model.hits.count) 项")
                .font(.system(size: 11))
                .foregroundStyle(Color.white.opacity(0.38))
                .lineLimit(1)
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 8)
        .background(Color.black.opacity(0.22))
    }
}

private struct ResultRow: View {
    let hit: FileHit
    let selected: Bool
    let query: String

    var body: some View {
        HStack(alignment: .center, spacing: 10) {
            FileIconView(path: hit.path)
            VStack(alignment: .leading, spacing: 2) {
                HStack(spacing: 6) {
                    Text(hit.name)
                        .font(.system(size: 13, weight: .medium))
                        .foregroundStyle(Color.white.opacity(0.94))
                        .lineLimit(1)
                        .truncationMode(.middle)
                    if let app = hit.application {
                        let version = app.version.isEmpty ? "版本未知" : app.version
                        let build = app.build.isEmpty || app.build == app.version ? "" : " (\(app.build))"
                        Text(version + build).font(.system(size: 11)).foregroundStyle(.secondary)
                            .lineLimit(1).help(version + build)
                    }
                    if hit.isMostRecentlyOpened {
                        Tag(text: "最近打开", tint: Color(red: 0.35, green: 0.62, blue: 0.98))
                    }
                    if hit.isMostRecentlyModified {
                        Tag(text: "最新修改", tint: Color(red: 0.36, green: 0.74, blue: 0.49))
                    }
                }
                highlightedPath
                    .font(.system(size: 11))
                    .lineLimit(1)
                    .truncationMode(.middle)
                    .help(hit.path)
                Text("\(TimeLabel.opened(hit.lastUsed))  ·  \(TimeLabel.modified(hit.modified))")
                    .font(.system(size: 11))
                    .foregroundStyle(Color.white.opacity(0.62))
                    .lineLimit(1)
            }
            Spacer(minLength: 0)
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 7)
        .background(
            RoundedRectangle(cornerRadius: 8, style: .continuous)
                .fill(selected ? Color.white.opacity(0.12) : Color.clear)
        )
        .padding(.horizontal, 6)
    }

    /// The full path, with every fragment the query matched drawn brighter.
    private var highlightedPath: Text {
        let parsed = PathQuery.parse(query)
        let ranges = parsed.matchRanges(in: hit.path).sorted { $0.lowerBound < $1.lowerBound }
        var text = Text("")
        var cursor = hit.path.startIndex
        let dim = Color.white.opacity(0.42)
        let bright = Color(red: 0.98, green: 0.78, blue: 0.34)
        for range in ranges where range.lowerBound >= cursor {
            if cursor < range.lowerBound {
                text = text + Text(String(hit.path[cursor..<range.lowerBound])).foregroundColor(dim)
            }
            text = text + Text(String(hit.path[range])).foregroundColor(bright)
            cursor = range.upperBound
        }
        if cursor < hit.path.endIndex {
            text = text + Text(String(hit.path[cursor...])).foregroundColor(dim)
        }
        return text
    }
}

private struct Tag: View {
    let text: String
    let tint: Color

    var body: some View {
        Text(text)
            .font(.system(size: 10, weight: .semibold))
            .foregroundStyle(tint)
            .padding(.horizontal, 5)
            .padding(.vertical, 1)
            .background(
                RoundedRectangle(cornerRadius: 4, style: .continuous)
                    .fill(tint.opacity(0.16))
            )
            .fixedSize()
    }
}
