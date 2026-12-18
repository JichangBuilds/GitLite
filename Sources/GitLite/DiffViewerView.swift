import GitLiteCore
import SwiftUI

struct DiffViewerView: View {
    @Bindable var appState: AppState
    @AppStorage("wrapLines") private var wrap = true
    @ViewState private var expanded = false
    @ViewState private var search = ""
    @ViewState private var index = 0
    @ViewState private var match = -1
    @FocusState private var finding: Bool
    let fileDiff: FileDiff?
    let fileChange: FileChange?
    let repoPath: String?
    @Binding var viewMode: DiffViewMode
    var isLoading: Bool = false
    var allowHunkActions: Bool = false
    var onStageFile: (() -> Void)? = nil
    var onUnstageFile: (() -> Void)? = nil
    var onStageHunk: ((DiffHunk) -> Void)? = nil
    var onUnstageHunk: ((DiffHunk) -> Void)? = nil
    var onDiscardHunk: ((DiffHunk) -> Void)? = nil

    @ViewState private var hunkPendingDiscard: DiffHunk?

    var body: some View {
        VStack(spacing: 0) {
            if let diff = fileDiff {
                if let file = fileChange, file.isConflicted {
                    HStack {
                        Button("采用当前") { Task { await appState.resolve(file, ours: true) } }
                        Button("采用传入") { Task { await appState.resolve(file, ours: false) } }
                        Button("编辑器解决") { appState.openInEditor(path: (repoPath ?? "") + "/" + file.path) }
                        Button("标记为已解决") { Task { await appState.stageFile(file) } }
                    }.controlSize(.small).padding(6)
                }
                diffHeaderBar(for: diff)
                Divider()

                if isLoading {
                    ProgressView("正在加载差异...")
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                } else if let repoPath, ImageComparison.supports(diff.filePath) {
                    ImageComparison(service: appState.gitService, path: repoPath, diff: diff, change: fileChange,
                                    revision: fileChange == nil ? appState.selectedCommit?.hash : nil)
                        .id([repoPath, diff.filePath, fileChange?.id ?? appState.selectedCommit?.hash ?? "",
                             String(appState.activeSummary?.lastUpdated.timeIntervalSince1970 ?? 0)])
                } else if diff.isBinary {
                    ContentUnavailableView(
                        "二进制文件",
                        systemImage: "doc.zipper",
                        description: Text("无法以文本方式对比此二进制文件的差异。")
                    )
                } else if diff.isTruncated {
                    ContentUnavailableView(
                        "文件体积过大",
                        systemImage: "doc.text.magnifyingglass",
                        description: Text("为保持界面流畅，已跳过超过 1.5 MB 未跟踪文件的文本预览。")
                    )
                } else if !expanded && diff.exceedsPreviewLimit {
                    Button("差异较大，点击展开") { expanded = true }.frame(maxWidth: .infinity, maxHeight: .infinity)
                } else if diff.hunks.isEmpty {
                    ContentUnavailableView(
                        "无文本内容变化",
                        systemImage: "checkmark.circle",
                        description: Text("该文件可能仅包含空内容、权限变更或重命名。")
                    )
                } else {
                    content(diff)
                    .background(Color(nsColor: .textBackgroundColor))
                }
            } else if isLoading {
                ProgressView("正在加载差异...")
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                ContentUnavailableView(
                    "未选择文件",
                    systemImage: "doc.text.magnifyingglass",
                    description: Text("在左侧选择一个变更文件以查看详细代码差异。")
                )
            }
        }
        .onChange(of: fileDiff?.id) { expanded = false; index = 0; search = "" }
        .alert(
            "确认丢弃此代码块？",
            isPresented: Binding(
                get: { hunkPendingDiscard != nil },
                set: { if !$0 { hunkPendingDiscard = nil } }
            ),
            presenting: hunkPendingDiscard
        ) { hunk in
            Button("取消", role: .cancel) {}
            Button("丢弃此块", role: .destructive) {
                onDiscardHunk?(hunk)
                hunkPendingDiscard = nil
            }
        } message: { hunk in
            Text("将撤销 \(hunk.header) 中的未暂存改动，此操作无法撤销。")
        }
    }

    private func content(_ diff: FileDiff) -> some View {
        ScrollViewReader { proxy in
            HStack(spacing: 8) {
                Toggle("换行", isOn: $wrap)
                Button("查找", systemImage: "magnifyingglass") { finding = true }
                    .labelStyle(.iconOnly).keyboardShortcut("f")
                TextField("查找", text: $search).focused($finding)
                    .onChange(of: search) { match = -1 }
                    .onSubmit { jump(1, diff, proxy) }
                ForEach([-1, 1], id: \.self) { step in
                    Button(step < 0 ? "上一个" : "下一个", systemImage: step < 0 ? "arrow.up" : "arrow.down") {
                        jump(step, diff, proxy)
                    }.labelStyle(.iconOnly).keyboardShortcut(step < 0 ? .upArrow : .downArrow, modifiers: .option)
                }
            }.controlSize(.small).padding(6)
            GeometryReader { geometry in
                let columns = diff.hunks.lazy.flatMap(\.lines).map { min(10000, $0.content.utf8.count) }.max() ?? 0
                let width = max(geometry.size.width, CGFloat(columns * 9 + 150) * (viewMode == .unified ? 1 : 2))
                ScrollView(wrap ? .vertical : [.horizontal, .vertical]) {
                    LazyVStack(alignment: .leading, spacing: 0) {
                        ForEach(diff.hunks) { hunk in
                            DiffHunkCardView(
                                hunk: hunk, viewMode: viewMode, isStaged: fileChange?.isStaged ?? false,
                                allowHunkActions: allowHunkActions && !appState.ignoreSpace && !(fileChange?.isConflicted ?? false),
                                onStageHunk: { onStageHunk?(hunk) },
                                onUnstageHunk: { onUnstageHunk?(hunk) },
                                onRequestDiscardHunk: { hunkPendingDiscard = hunk }, search: search,
                                apply: { ids, action in Task { await appState.applyLines(diff, hunk, ids, action) } }
                            )
                        }
                    }.frame(width: wrap ? geometry.size.width : width, alignment: .leading)
                }
            }
        }
    }

    private func jump(_ step: Int, _ diff: FileDiff, _ proxy: ScrollViewProxy) {
        let hunks = diff.hunks
        guard !hunks.isEmpty else { return }
        if !search.isEmpty {
            let matches = DiffAnchor.matches(hunks, mode: viewMode, query: search)
            guard !matches.isEmpty else { return }
            match = match < 0 ? (step == 1 ? 0 : matches.count - 1) : (match + step + matches.count) % matches.count
            proxy.scrollTo(matches[match], anchor: .center)
            return
        }
        index = (index + step + hunks.count) % hunks.count
        proxy.scrollTo(hunks[index].id, anchor: .top)
    }

    @ViewBuilder
    private func diffHeaderBar(for diff: FileDiff) -> some View {
        HStack(spacing: 10) {
            if let change = fileChange {
                FileStatusBadge(status: change.status)
            }

            VStack(alignment: .leading, spacing: 1) {
                HStack(spacing: 6) {
                    Text(URL(fileURLWithPath: diff.filePath).lastPathComponent)
                        .font(.system(size: 13, weight: .semibold))
                        .lineLimit(1)
                    if let oldPath = diff.oldPath, oldPath != diff.filePath {
                        Text("← \(oldPath)")
                            .font(.system(size: 11))
                            .foregroundStyle(.secondary)
                            .lineLimit(1)
                    }
                }
                let dir = (diff.filePath as NSString).deletingLastPathComponent
                if dir != "/" && dir != "." && !dir.isEmpty {
                    Text(dir.trimmingCharacters(in: CharacterSet(charactersIn: "/")))
                        .font(.system(size: 11))
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                }
            }

            if !diff.isBinary && !diff.hunks.isEmpty {
                HStack(spacing: 4) {
                    if diff.totalAdditions > 0 {
                        Text("+\(diff.totalAdditions)")
                            .foregroundStyle(.green)
                    }
                    if diff.totalDeletions > 0 {
                        Text("-\(diff.totalDeletions)")
                            .foregroundStyle(.red)
                    }
                }
                .font(.system(size: 11, weight: .semibold, design: .monospaced))
                .padding(.horizontal, 6)
                .padding(.vertical, 2)
                .background(Color.primary.opacity(0.05), in: Capsule())
            }

            Spacer()

            Menu {
                Toggle("忽略空白（只读代码块）", isOn: $appState.ignoreSpace)
                Button("展开上下 20 行") { appState.contextLines += 20 }
                Button("恢复 3 行上下文") { appState.contextLines = 3 }
            } label: {
                Image(systemName: appState.ignoreSpace ? "line.3.horizontal.decrease.circle.fill" : "slider.horizontal.3")
            }.fixedSize()
                .onChange(of: appState.ignoreSpace) { Task { await appState.reloadPreview() } }
                .onChange(of: appState.contextLines) { Task { await appState.reloadPreview() } }

            Picker("", selection: $viewMode) {
                ForEach(DiffViewMode.allCases, id: \.self) { mode in
                    Text(mode.title).tag(mode)
                }
            }
            .pickerStyle(.segmented)
            .labelsHidden()
            .frame(width: 156)

            if allowHunkActions, let change = fileChange, !change.isConflicted {
                if change.isStaged, let onUnstageFile {
                    Button("取消暂存", action: onUnstageFile)
                        .controlSize(.small)
                } else if !change.isStaged, let onStageFile {
                    Button("暂存文件", action: onStageFile)
                        .buttonStyle(.borderedProminent)
                        .controlSize(.small)
                }
            }

            if let repoPath {
                Button {
                    let full = URL(fileURLWithPath: repoPath).appendingPathComponent(diff.filePath).path
                    ExternalToolsService.openInFinder(path: full, selectFile: true)
                } label: {
                    Image(systemName: "folder")
                }
                .buttonStyle(.borderless)
                .help("在 Finder 中显示文件")
            }
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 8)
        .background(Color(nsColor: .windowBackgroundColor))
    }
}

struct DiffHunkCardView: View {
    let hunk: DiffHunk
    let viewMode: DiffViewMode
    let isStaged: Bool
    let allowHunkActions: Bool
    let onStageHunk: () -> Void
    let onUnstageHunk: () -> Void
    let onRequestDiscardHunk: () -> Void
    var search = ""
    var apply: ((Set<Int>, GitService.LineAction) -> Void)?
    @ViewState private var checked = Set<Int>()
    private var lineBinding: Binding<Set<Int>>? { allowHunkActions ? $checked : nil }
    @ViewState private var hovering = false

    var body: some View {
        // Keep rows in the parent lazy stack so the reader can address individual lines.
        Group {
            header.id(hunk.id)
            if viewMode == .unified {
                unifiedLinesView
            } else {
                splitLinesView
            }
        }
    }

    private var header: some View {
        VStack(spacing: 0) {
            // Hunk Header Bar
            HStack(spacing: 8) {
                Text("@@ -\(hunk.oldStart),\(hunk.oldCount) +\(hunk.newStart),\(hunk.newCount) @@")
                    .font(.system(size: 11, weight: .semibold, design: .monospaced))
                    .foregroundStyle(.blue)

                if !hunk.sectionHeader.isEmpty {
                    Text(hunk.sectionHeader)
                        .font(.system(size: 11, design: .monospaced))
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                        .truncationMode(.tail)
                }

                Spacer()

                if allowHunkActions {
                    HStack(spacing: 6) {
                        if isStaged {
                            Button(action: onUnstageHunk) {
                                Label("取消暂存此块", systemImage: "minus.circle")
                                    .font(.system(size: 11, weight: .medium))
                            }
                            .buttonStyle(.bordered)
                            .controlSize(.small)
                        } else {
                            Button(action: onRequestDiscardHunk) {
                                Label("丢弃此块", systemImage: "arrow.uturn.backward")
                                    .font(.system(size: 11, weight: .medium))
                            }
                            .buttonStyle(.bordered)
                            .tint(.red)
                            .controlSize(.small)

                            Button(action: onStageHunk) {
                                Label("暂存此块", systemImage: "plus.circle")
                                    .font(.system(size: 11, weight: .medium))
                            }
                            .buttonStyle(.borderedProminent)
                            .tint(.secondary)
                            .controlSize(.small)
                        }
                    }
                }
            }
            .padding(.horizontal, 10)
            .padding(.vertical, 6)
            .background(Color.blue.opacity(0.06))
            .opacity(hovering ? 1 : 0.78)
            .onHover { hovering = $0 }

            Divider()

            if allowHunkActions && !checked.isEmpty {
                HStack {
                    Button(isStaged ? "取消暂存所选 \(checked.count) 行" : "暂存所选 \(checked.count) 行") {
                        apply?(checked, isStaged ? .unstage : .stage)
                        checked = []
                    }
                    if !isStaged {
                        Button("丢弃所选行…") { apply?(checked, .discard); checked = [] }
                    }
                    Button("清空选择") { checked = [] }
                }.controlSize(.small).padding(4)
            }
        }
        .onChange(of: hunk) { checked = [] }
        .clipShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 8, style: .continuous)
                .strokeBorder(Color.primary.opacity(0.1), lineWidth: 1)
        )
    }

    private var unifiedLinesView: some View {
        let pairs = hunk.pairedLines
        return ForEach(hunk.lines) { line in
            UnifiedDiffLineRow(line: line, other: pairs[line.id], search: search, checked: lineBinding)
                .id(DiffAnchor(hunk: hunk.id, row: line.id))
                .textSelection(.enabled)
        }
    }

    private var splitLinesView: some View {
        ForEach(hunk.splitRows) { row in
            SplitDiffLineRow(row: row, search: search, checked: lineBinding)
                .id(DiffAnchor(hunk: hunk.id, row: row.id))
                .textSelection(.enabled)
        }
    }
}

private struct UnifiedDiffLineRow: View {
    let line: DiffLine
    let other: DiffLine?
    let search: String
    let checked: Binding<Set<Int>>?

    private var rowBackground: Color {
        switch line.kind {
        case .addition: return GitLiteTheme.diffAdditionBackground
        case .deletion: return GitLiteTheme.diffDeletionBackground
        case .context: return .clear
        case .noNewline: return Color.primary.opacity(0.03)
        }
    }

    private var gutterBackground: Color {
        switch line.kind {
        case .addition: return GitLiteTheme.diffAdditionGutter
        case .deletion: return GitLiteTheme.diffDeletionGutter
        case .context, .noNewline: return Color.primary.opacity(0.025)
        }
    }

    private var prefixChar: String {
        switch line.kind {
        case .addition: return "+"
        case .deletion: return "-"
        case .context: return " "
        case .noNewline: return "\\"
        }
    }

    private var prefixColor: Color {
        switch line.kind {
        case .addition: return .green
        case .deletion: return .red
        case .context, .noNewline: return .secondary
        }
    }

    var body: some View {
        HStack(spacing: 0) {
            LineCheck(line: line, checked: checked)
            Text(line.oldLineNumber.map(String.init) ?? "")
                .frame(width: 42, alignment: .trailing)
                .padding(.trailing, 6)
                .foregroundStyle(.secondary)
                .background(gutterBackground)

            Text(line.newLineNumber.map(String.init) ?? "")
                .frame(width: 42, alignment: .trailing)
                .padding(.trailing, 6)
                .foregroundStyle(.secondary)
                .background(gutterBackground)

            Rectangle()
                .fill(Color.primary.opacity(0.08))
                .frame(width: 0.5)

            Text(prefixChar)
                .frame(width: 18, alignment: .center)
                .foregroundStyle(prefixColor)
                .fontWeight(.semibold)

            CodeText(line: line, other: other, search: search)
                .foregroundStyle(line.kind == .noNewline ? .secondary : .primary)
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(.trailing, 12)
        }
        .font(.system(size: 12, design: .monospaced))
        .padding(.vertical, 1.5)
        .background(rowBackground)
    }
}

private struct SplitDiffLineRow: View {
    let row: SplitDiffRow
    let search: String
    let checked: Binding<Set<Int>>?

    var body: some View {
        HStack(alignment: .top, spacing: 0) {
            splitHalf(line: row.left, isRightSide: false)
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)

            Rectangle()
                .fill(Color.primary.opacity(0.12))
                .frame(width: 0.5)

            splitHalf(line: row.right, isRightSide: true)
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        }
        .fixedSize(horizontal: false, vertical: true)
        .font(.system(size: 11.5, design: .monospaced))
    }

    @ViewBuilder
    private func splitHalf(line: DiffLine?, isRightSide: Bool) -> some View {
        if let line {
            let bg: Color = {
                switch line.kind {
                case .addition: return GitLiteTheme.diffAdditionBackground
                case .deletion: return GitLiteTheme.diffDeletionBackground
                case .context: return .clear
                case .noNewline: return Color.primary.opacity(0.03)
                }
            }()
            let gutterBg: Color = {
                switch line.kind {
                case .addition: return GitLiteTheme.diffAdditionGutter
                case .deletion: return GitLiteTheme.diffDeletionGutter
                case .context, .noNewline: return Color.primary.opacity(0.025)
                }
            }()
            let lineNum = isRightSide ? line.newLineNumber : line.oldLineNumber
            let marker: String = {
                switch line.kind {
                case .addition: return "+"
                case .deletion: return "-"
                case .context: return " "
                case .noNewline: return "\\"
                }
            }()
            let markerColor: Color = {
                switch line.kind {
                case .addition: return .green
                case .deletion: return .red
                default: return .secondary
                }
            }()

            HStack(alignment: .top, spacing: 0) {
                LineCheck(line: line, checked: checked)
                Text(lineNum.map(String.init) ?? "")
                    .frame(width: 38, alignment: .trailing)
                    .padding(.trailing, 6)
                    .foregroundStyle(.secondary)
                    .background(gutterBg)

                Text(marker)
                    .frame(width: 15, alignment: .center)
                    .foregroundStyle(markerColor)
                    .fontWeight(.semibold)

                CodeText(line: line, other: isRightSide ? row.left : row.right, search: search)
                    .foregroundStyle(line.kind == .noNewline ? .secondary : .primary)
                    .fixedSize(horizontal: false, vertical: true)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(.trailing, 8)
            }
            .padding(.vertical, 1.5)
            .background(bg)
        } else {
            HStack(spacing: 0) {
                Text("")
                    .frame(width: 38)
                    .padding(.trailing, 6)
                    .background(Color.primary.opacity(0.02))
                Text(" ")
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
            .padding(.vertical, 1.5)
            .background(GitLiteTheme.diffEmptyFiller)
        }
    }
}

private struct LineCheck: View {
    let line: DiffLine
    let checked: Binding<Set<Int>>?
    var body: some View {
        if let checked {
            Group {
                if line.kind == .deletion || line.kind == .addition {
                    Toggle("选择此行", isOn: Binding(
                        get: { checked.wrappedValue.contains(line.id) },
                        set: { if $0 { checked.wrappedValue.insert(line.id) } else { checked.wrappedValue.remove(line.id) } }
                    )).labelsHidden().toggleStyle(.checkbox).controlSize(.mini)
                } else { Color.clear }
            }.frame(width: 18, height: 14)
        }
    }
}

struct DiffAnchor: Hashable {
    let hunk: String
    let row: Int

    static func matches(_ hunks: [DiffHunk], mode: DiffViewMode, query: String) -> [Self] {
        hunks.flatMap { hunk -> [Self] in
            if mode == .unified {
                return hunk.lines.filter { $0.content.localizedCaseInsensitiveContains(query) }
                    .map { Self(hunk: hunk.id, row: $0.id) }
            }
            return hunk.splitRows.filter {
                $0.left?.content.localizedCaseInsensitiveContains(query) == true ||
                $0.right?.content.localizedCaseInsensitiveContains(query) == true
            }.map { Self(hunk: hunk.id, row: $0.id) }
        }
    }
}
