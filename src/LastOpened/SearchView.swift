import SwiftUI

struct SearchView: View {
    @ObservedObject var model: AppModel
    @FocusState private var fieldFocused: Bool

    var body: some View {
        VStack(spacing: 0) {
            searchField
            Divider().background(Color.white.opacity(0.08))
            results
            footer
        }
        .frame(width: 680)
        .background(panelBackground)
        .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 14, style: .continuous)
                .strokeBorder(Color.white.opacity(0.10), lineWidth: 1)
        )
        .onAppear { fieldFocused = true }
    }

    private var panelBackground: some View {
        Color(red: 0.11, green: 0.11, blue: 0.12)
    }

    private var searchField: some View {
        HStack(spacing: 10) {
            Image(systemName: "magnifyingglass")
                .font(.system(size: 16, weight: .medium))
                .foregroundStyle(Color.white.opacity(0.55))
            TextField("搜索文件名或路径", text: $model.query)
            .textFieldStyle(.plain)
            .font(.system(size: 16))
            .foregroundStyle(Color.white.opacity(0.92))
            .focused($fieldFocused)
            .onSubmit { model.openSelected() }
            .onChange(of: model.query) { _, newValue in
                model.queryChanged(newValue)
            }
            if !model.query.isEmpty {
                Button(action: { model.query = "" }) {
                    Image(systemName: "xmark.circle.fill")
                        .font(.system(size: 14))
                        .foregroundStyle(Color.white.opacity(0.40))
                }
                .buttonStyle(.plain)
                .help("清除")
            }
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
                        ForEach(Array(model.hits.enumerated()), id: \.element.id) { index, hit in
                            ResultRow(hit: hit, selected: index == model.selection, query: model.query)
                                .id(index)
                                .contentShape(Rectangle())
                                .onTapGesture {
                                    model.selection = index
                                    model.openSelected()
                                }
                        }
                    }
                    .padding(.vertical, 6)
                }
                .frame(maxHeight: 420)
                .onChange(of: model.selection) { _, newValue in
                    withAnimation(.easeOut(duration: 0.12)) {
                        proxy.scrollTo(newValue, anchor: .center)
                    }
                }
            }
        }
    }

    private var emptyMessage: String {
        switch model.phase {
        case .idle: return "输入文件名，在主目录里按文件名搜索"
        case .searching: return "正在搜索…"
        case .done: return "没有匹配的文件"
        case .failed(let message): return message
        }
    }

    private var footer: some View {
        HStack {
            Text("↑↓ 选择  ·  ↵ 打开  ·  ⌘↵ 在 Finder 中定位  ·  ⌘C 复制路径")
                .font(.system(size: 11))
                .foregroundStyle(Color.white.opacity(0.38))
            Spacer(minLength: 12)
            Text(model.statusText)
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
