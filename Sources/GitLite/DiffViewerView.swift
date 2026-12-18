import GitLiteCore
import SwiftUI

struct DiffViewerView: View {
    @Bindable var appState: AppState
    @ViewState private var expanded = false
    @ViewState private var search = ""
    @ViewState private var index = 0
    @ViewState private var match = -1
    @ViewState private var showSVGAsCode = false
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

    private var wrapBinding: Binding<Bool> {
        Binding(
            get: { appState.preferences.wrapDiffLines },
            set: {
                appState.preferences.wrapDiffLines = $0
                appState.persistState()
            }
        )
    }

    private func shouldShowImageComparison(for diff: FileDiff) -> Bool {
        guard repoPath != nil, ImageComparison.supports(diff.filePath) else { return false }
        if ImageComparison.isSVG(diff.filePath) && showSVGAsCode { return false }
        return true
    }

    var body: some View {
        VStack(spacing: 0) {
            if let diff = fileDiff {
                if let file = fileChange, file.isConflicted {
                    conflictResolutionBar(for: file)
                    Divider()
                }
                diffHeaderBar(for: diff)
                Divider()

                if isLoading {
                    ProgressView("正在加载差异...")
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                } else if let repoPath, shouldShowImageComparison(for: diff) {
                    let stableIdentity = "\(repoPath)|\(diff.filePath)|\(fileChange?.id ?? appState.selectedCommit?.hash ?? "")"
                    let reloadToken = "\(stableIdentity)|\(Int(appState.activeSummary?.lastUpdated.timeIntervalSince1970 ?? 0))"
                    ImageComparison(
                        service: appState.gitService,
                        path: repoPath,
                        diff: diff,
                        change: fileChange,
                        revision: fileChange == nil ? appState.selectedCommit?.hash : nil,
                        reloadToken: reloadToken
                    )
                    .id(stableIdentity)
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
                    VStack(spacing: 12) {
                        Image(systemName: "doc.plaintext")
                            .font(.system(size: 30, weight: .light))
                            .foregroundStyle(.secondary)
                        Text("文件差异较大（共 \(diff.hunks.reduce(0) { $0 + $1.lines.count }) 行）")
                            .font(.system(size: 13.5, weight: .semibold))
                        Text("为避免卡顿已默认折叠，可按需手动展开查看。")
                            .font(.system(size: 12))
                            .foregroundStyle(.secondary)
                        Button("展开完整差异") { expanded = true }
                            .buttonStyle(.borderedProminent)
                            .controlSize(.regular)
                    }
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                    .background(Color(nsColor: .textBackgroundColor))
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
        .onChange(of: fileDiff?.id) {
            expanded = false
            index = 0
            match = -1
            search = ""
            showSVGAsCode = false
        }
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

    private func conflictResolutionBar(for file: FileChange) -> some View {
        HStack(spacing: 10) {
            Image(systemName: "exclamationmark.triangle.fill")
                .foregroundStyle(.pink)
                .font(.system(size: 12))
            Text("合并冲突")
                .font(.system(size: 12, weight: .semibold))
            Text("选择保留一侧版本或在编辑器中手动解决后标记完成")
                .font(.system(size: 11))
                .foregroundStyle(.secondary)
                .lineLimit(1)
            Spacer()
            Button("采用当前 (Ours)") { Task { await appState.resolve(file, ours: true) } }
                .buttonStyle(.bordered)
                .controlSize(.small)
            Button("采用传入 (Theirs)") { Task { await appState.resolve(file, ours: false) } }
                .buttonStyle(.bordered)
                .controlSize(.small)
            Button("编辑器解决") {
                if let repoPath {
                    let full = URL(fileURLWithPath: repoPath).appendingPathComponent(file.path).path
                    appState.openInEditor(path: full)
                }
            }
            .buttonStyle(.bordered)
            .controlSize(.small)
            Button("标记已解决") { Task { await appState.stageFile(file) } }
                .buttonStyle(.borderedProminent)
                .controlSize(.small)
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 7)
        .background(Color.pink.opacity(0.08))
    }

    private func content(_ diff: FileDiff) -> some View {
        let wrap = appState.preferences.wrapDiffLines
        let fontName = appState.preferences.diffFontName
        let fontSize = appState.preferences.diffFontSize
        let showWhitespace = appState.preferences.showWhitespace
        let fileExt = (diff.filePath as NSString).pathExtension
        let matches = search.isEmpty ? [] : DiffAnchor.matches(diff.hunks, mode: viewMode, query: search)

        return ScrollViewReader { proxy in
            VStack(spacing: 0) {
                HStack(spacing: 8) {
                    Toggle("自动换行", isOn: wrapBinding)
                        .toggleStyle(.checkbox)
                        .font(.system(size: 11.5))

                    Spacer()

                    HStack(spacing: 5) {
                        Button {
                            finding = true
                        } label: {
                            Image(systemName: "magnifyingglass")
                                .font(.system(size: 11))
                                .foregroundStyle(.secondary)
                        }
                        .buttonStyle(.plain)
                        .keyboardShortcut("f")
                        .help("文件内查找 (⌘F)")

                        TextField("在差异中查找...", text: $search)
                            .textFieldStyle(.plain)
                            .font(.system(size: 11.5))
                            .focused($finding)
                            .frame(width: 170)
                            .onChange(of: search) { match = -1 }
                            .onSubmit { jump(1, diff, proxy) }
                            .onKeyPress(.escape) {
                                if !search.isEmpty {
                                    search = ""
                                    match = -1
                                    return .handled
                                }
                                return .ignored
                            }

                        if !search.isEmpty {
                            Text(matches.isEmpty ? "无结果" : "\(match >= 0 ? match + 1 : 0)/\(matches.count)")
                                .font(.system(size: 10.5, design: .monospaced))
                                .foregroundStyle(matches.isEmpty ? .red : .secondary)
                                .monospacedDigit()

                            Button {
                                search = ""
                                match = -1
                            } label: {
                                Image(systemName: "xmark.circle.fill")
                                    .font(.system(size: 11))
                                    .foregroundStyle(.secondary)
                            }
                            .buttonStyle(.plain)
                        }
                    }
                    .padding(.horizontal, 8)
                    .padding(.vertical, 4)
                    .background(Color(nsColor: .textBackgroundColor), in: RoundedRectangle(cornerRadius: 6, style: .continuous))
                    .overlay(
                        RoundedRectangle(cornerRadius: 6, style: .continuous)
                            .strokeBorder(Color.primary.opacity(0.12), lineWidth: 0.75)
                    )

                    HStack(spacing: 2) {
                        Button {
                            jump(-1, diff, proxy)
                        } label: {
                            Image(systemName: "chevron.up")
                                .font(.system(size: 10.5, weight: .semibold))
                        }
                        .buttonStyle(.bordered)
                        .controlSize(.small)
                        .keyboardShortcut(.upArrow, modifiers: .option)
                        .help(search.isEmpty ? "上一个代码块 (⌥↑)" : "上一个匹配项 (⌥↑)")

                        Button {
                            jump(1, diff, proxy)
                        } label: {
                            Image(systemName: "chevron.down")
                                .font(.system(size: 10.5, weight: .semibold))
                        }
                        .buttonStyle(.bordered)
                        .controlSize(.small)
                        .keyboardShortcut(.downArrow, modifiers: .option)
                        .help(search.isEmpty ? "下一个代码块 (⌥↓)" : "下一个匹配项 (⌥↓)")
                    }
                }
                .padding(.horizontal, 12)
                .padding(.vertical, 6)
                .background(Color(nsColor: .controlBackgroundColor))

                Divider()

                GeometryReader { geometry in
                    let charWidth = CGFloat(fontSize) * 0.65
                    let columns = diff.hunks.lazy.flatMap(\.lines).map { min(10000, $0.content.count) }.max() ?? 0
                    let horizontalPad: CGFloat = 24
                    let contentWidth = max(
                        geometry.size.width,
                        (CGFloat(columns) * charWidth + 160) * (viewMode == .unified ? 1 : 2) + horizontalPad
                    )
                    ScrollView(wrap ? .vertical : [.horizontal, .vertical]) {
                        LazyVStack(alignment: .leading, spacing: 0) {
                            ForEach(Array(diff.hunks.enumerated()), id: \.element.id) { idx, hunk in
                                if idx > 0 {
                                    Color.clear.frame(height: 12)
                                }
                                DiffHunkCardView(
                                    hunk: hunk,
                                    viewMode: viewMode,
                                    isStaged: fileChange?.isStaged ?? false,
                                    allowHunkActions: allowHunkActions && !appState.ignoreSpace && !(fileChange?.isConflicted ?? false),
                                    wrapLines: wrap,
                                    fileExtension: fileExt,
                                    showWhitespace: showWhitespace,
                                    fontName: fontName,
                                    fontSize: fontSize,
                                    onStageHunk: { onStageHunk?(hunk) },
                                    onUnstageHunk: { onUnstageHunk?(hunk) },
                                    onRequestDiscardHunk: { hunkPendingDiscard = hunk },
                                    search: search,
                                    apply: { ids, action in Task { await appState.applyLines(diff, hunk, ids, action) } }
                                )
                            }
                        }
                        .padding(12)
                        .frame(width: wrap ? geometry.size.width : contentWidth, alignment: .leading)
                    }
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
                .monospacedDigit()
                .padding(.horizontal, 6)
                .padding(.vertical, 2)
                .background(Color.primary.opacity(0.05), in: Capsule())
            }

            Spacer()

            if ImageComparison.isSVG(diff.filePath) {
                Button {
                    showSVGAsCode.toggle()
                } label: {
                    Label(showSVGAsCode ? "图片预览" : "查看源码", systemImage: showSVGAsCode ? "photo" : "chevron.left.forwardslash.chevron.right")
                        .font(.system(size: 11))
                }
                .buttonStyle(.bordered)
                .controlSize(.small)
                .help("在 SVG 渲染对比与文本代码差异之间切换")
            }

            if !shouldShowImageComparison(for: diff) {
                Menu {
                    Toggle("忽略空白差异（只读代码块）", isOn: $appState.ignoreSpace)
                    Divider()
                    Button("展开上下 20 行（当前 \(appState.contextLines) 行）") {
                        appState.contextLines += 20
                    }
                    Button("恢复默认 3 行上下文") {
                        appState.contextLines = 3
                    }
                    .disabled(appState.contextLines == 3)
                } label: {
                    Image(systemName: (appState.ignoreSpace || appState.contextLines != 3)
                          ? "line.3.horizontal.decrease.circle.fill"
                          : "slider.horizontal.3")
                        .foregroundStyle((appState.ignoreSpace || appState.contextLines != 3) ? Color.accentColor : .secondary)
                }
                .menuStyle(.borderlessButton)
                .fixedSize()
                .help("差异选项：忽略空白 / 调整上下文行数")
                .onChange(of: appState.ignoreSpace) { Task { await appState.reloadPreview() } }
                .onChange(of: appState.contextLines) { Task { await appState.reloadPreview() } }

                Picker("", selection: $viewMode) {
                    ForEach(DiffViewMode.allCases, id: \.self) { mode in
                        Text(mode.title).tag(mode)
                    }
                }
                .pickerStyle(.segmented)
                .labelsHidden()
                .frame(width: 152)
            }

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
    var wrapLines: Bool = true
    var fileExtension: String = ""
    var showWhitespace: Bool = false
    var fontName: String = "系统等宽"
    var fontSize: Int = 12
    let onStageHunk: () -> Void
    let onUnstageHunk: () -> Void
    let onRequestDiscardHunk: () -> Void
    var search = ""
    var apply: ((Set<Int>, GitService.LineAction) -> Void)?

    @ViewState private var checked = Set<Int>()
    @ViewState private var hovering = false

    private var lineBinding: Binding<Set<Int>>? { allowHunkActions ? $checked : nil }
    private static let cardBorder = Color.primary.opacity(0.11)

    var body: some View {
        // Flattened inside parent LazyVStack for smooth 60fps 10k-line diffs and exact line scrollTo,
        // while preserving continuous card borders across header and rows.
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
        let hasRows = viewMode == .unified ? !hunk.lines.isEmpty : !hunk.splitRows.isEmpty
        let shape = UnevenRoundedRectangle(
            topLeadingRadius: 8,
            bottomLeadingRadius: hasRows ? 0 : 8,
            bottomTrailingRadius: hasRows ? 0 : 8,
            topTrailingRadius: 8,
            style: .continuous
        )

        return VStack(spacing: 0) {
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
                            .buttonStyle(.bordered)
                            .controlSize(.small)
                        }
                    }
                    .opacity(hovering ? 1.0 : 0.72)
                }
            }
            .padding(.horizontal, 10)
            .padding(.vertical, 6)
            .background(Color.blue.opacity(0.06))
            .onHover { hovering = $0 }

            if allowHunkActions && !checked.isEmpty {
                Divider()
                HStack(spacing: 8) {
                    Text("已选择 \(checked.count) 行")
                        .font(.system(size: 11, weight: .medium))
                        .foregroundStyle(.secondary)
                    Spacer()
                    Button("清空选择") { checked = [] }
                        .buttonStyle(.borderless)
                        .font(.system(size: 11))
                        .foregroundStyle(.secondary)
                    if !isStaged {
                        Button("丢弃所选行…") {
                            let ids = checked
                            checked = []
                            apply?(ids, .discard)
                        }
                        .buttonStyle(.bordered)
                        .tint(.red)
                        .controlSize(.small)
                    }
                    Button(isStaged ? "取消暂存所选行" : "暂存所选行") {
                        let ids = checked
                        checked = []
                        apply?(ids, isStaged ? .unstage : .stage)
                    }
                    .buttonStyle(.borderedProminent)
                    .controlSize(.small)
                }
                .padding(.horizontal, 10)
                .padding(.vertical, 5)
                .background(Color.accentColor.opacity(0.06))
            }

            if hasRows {
                Rectangle()
                    .fill(Self.cardBorder)
                    .frame(height: 1)
            }
        }
        .clipShape(shape)
        .overlay(
            shape.strokeBorder(Self.cardBorder, lineWidth: 1)
        )
        .onChange(of: hunk) { checked = [] }
    }

    private var unifiedLinesView: some View {
        let pairs = hunk.pairedLines
        let lastIndex = hunk.lines.count - 1
        return ForEach(Array(hunk.lines.enumerated()), id: \.element.id) { idx, line in
            let isLast = idx == lastIndex
            UnifiedDiffLineRow(
                line: line,
                other: pairs[line.id],
                search: search,
                checked: lineBinding,
                wrapLines: wrapLines,
                fileExtension: fileExtension,
                showWhitespace: showWhitespace,
                fontName: fontName,
                fontSize: fontSize
            )
            .modifier(CardRowBorderModifier(isLast: isLast, borderColor: Self.cardBorder))
            .id(DiffAnchor(hunk: hunk.id, row: line.id))
            .textSelection(.enabled)
        }
    }

    private var splitLinesView: some View {
        let rows = hunk.splitRows
        let lastIndex = rows.count - 1
        return ForEach(Array(rows.enumerated()), id: \.element.id) { idx, row in
            let isLast = idx == lastIndex
            SplitDiffLineRow(
                row: row,
                search: search,
                checked: lineBinding,
                wrapLines: wrapLines,
                fileExtension: fileExtension,
                showWhitespace: showWhitespace,
                fontName: fontName,
                fontSize: fontSize
            )
            .modifier(CardRowBorderModifier(isLast: isLast, borderColor: Self.cardBorder))
            .id(DiffAnchor(hunk: hunk.id, row: row.id))
            .textSelection(.enabled)
        }
    }
}

private struct CardRowBorderModifier: ViewModifier {
    let isLast: Bool
    let borderColor: Color

    func body(content: Content) -> some View {
        if isLast {
            let bottomShape = UnevenRoundedRectangle(
                topLeadingRadius: 0,
                bottomLeadingRadius: 8,
                bottomTrailingRadius: 8,
                topTrailingRadius: 0,
                style: .continuous
            )
            content
                .clipShape(bottomShape)
                .overlay(alignment: .leading) { borderColor.frame(width: 1) }
                .overlay(alignment: .trailing) { borderColor.frame(width: 1) }
                .overlay(alignment: .bottom) { borderColor.frame(height: 1) }
        } else {
            content
                .overlay(alignment: .leading) { borderColor.frame(width: 1) }
                .overlay(alignment: .trailing) { borderColor.frame(width: 1) }
        }
    }
}

private struct UnifiedDiffLineRow: View {
    let line: DiffLine
    let other: DiffLine?
    let search: String
    let checked: Binding<Set<Int>>?
    let wrapLines: Bool
    let fileExtension: String
    let showWhitespace: Bool
    let fontName: String
    let fontSize: Int

    private var rowBackground: Color {
        switch line.kind {
        case .addition: return GitLiteTheme.diffAdditionBackground
        case .deletion: return GitLiteTheme.diffDeletionBackground
        case .context: return Color(nsColor: .textBackgroundColor)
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

    private var gutterFontSize: CGFloat {
        CGFloat(max(10, fontSize - 1))
    }

    var body: some View {
        HStack(alignment: .top, spacing: 0) {
            HStack(alignment: .top, spacing: 0) {
                LineCheck(line: line, checked: checked)
                    .padding(.top, 2)

                Text(line.oldLineNumber.map(String.init) ?? "")
                    .font(.system(size: gutterFontSize, design: .monospaced))
                    .monospacedDigit()
                    .frame(width: 42, alignment: .trailing)
                    .padding(.trailing, 6)
                    .foregroundStyle(.secondary)

                Text(line.newLineNumber.map(String.init) ?? "")
                    .font(.system(size: gutterFontSize, design: .monospaced))
                    .monospacedDigit()
                    .frame(width: 42, alignment: .trailing)
                    .padding(.trailing, 6)
                    .foregroundStyle(.secondary)
            }
            .padding(.vertical, 2)
            .frame(maxHeight: .infinity, alignment: .top)
            .background(gutterBackground)

            Rectangle()
                .fill(Color.primary.opacity(0.09))
                .frame(width: 0.5)

            Text(prefixChar)
                .font(.system(size: CGFloat(fontSize), weight: .semibold, design: .monospaced))
                .frame(width: 18, alignment: .center)
                .padding(.vertical, 2)
                .foregroundStyle(prefixColor)

            CodeText(
                line: line,
                other: other,
                search: search,
                fileExtension: fileExtension,
                showWhitespace: showWhitespace,
                fontName: fontName,
                fontSize: fontSize
            )
            .foregroundStyle(line.kind == .noNewline ? .secondary : .primary)
            .lineLimit(wrapLines ? nil : 1)
            .fixedSize(horizontal: !wrapLines, vertical: wrapLines)
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.vertical, 2)
            .padding(.trailing, 12)
        }
        .fixedSize(horizontal: false, vertical: true)
        .background(rowBackground)
    }
}

private struct SplitDiffLineRow: View {
    let row: SplitDiffRow
    let search: String
    let checked: Binding<Set<Int>>?
    let wrapLines: Bool
    let fileExtension: String
    let showWhitespace: Bool
    let fontName: String
    let fontSize: Int

    private var gutterFontSize: CGFloat {
        CGFloat(max(10, fontSize - 1))
    }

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
    }

    @ViewBuilder
    private func splitHalf(line: DiffLine?, isRightSide: Bool) -> some View {
        if let line {
            let bg: Color = {
                switch line.kind {
                case .addition: return GitLiteTheme.diffAdditionBackground
                case .deletion: return GitLiteTheme.diffDeletionBackground
                case .context: return Color(nsColor: .textBackgroundColor)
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
                HStack(alignment: .top, spacing: 0) {
                    LineCheck(line: line, checked: checked)
                        .padding(.top, 2)
                    Text(lineNum.map(String.init) ?? "")
                        .font(.system(size: gutterFontSize, design: .monospaced))
                        .monospacedDigit()
                        .frame(width: 38, alignment: .trailing)
                        .padding(.trailing, 6)
                        .foregroundStyle(.secondary)
                }
                .padding(.vertical, 2)
                .frame(maxHeight: .infinity, alignment: .top)
                .background(gutterBg)

                Rectangle()
                    .fill(Color.primary.opacity(0.08))
                    .frame(width: 0.5)

                Text(marker)
                    .font(.system(size: CGFloat(fontSize), weight: .semibold, design: .monospaced))
                    .frame(width: 16, alignment: .center)
                    .padding(.vertical, 2)
                    .foregroundStyle(markerColor)

                CodeText(
                    line: line,
                    other: isRightSide ? row.left : row.right,
                    search: search,
                    fileExtension: fileExtension,
                    showWhitespace: showWhitespace,
                    fontName: fontName,
                    fontSize: fontSize
                )
                .foregroundStyle(line.kind == .noNewline ? .secondary : .primary)
                .lineLimit(wrapLines ? nil : 1)
                .fixedSize(horizontal: !wrapLines, vertical: wrapLines)
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(.vertical, 2)
                .padding(.trailing, 8)
            }
            .background(bg)
        } else {
            HStack(alignment: .top, spacing: 0) {
                HStack(spacing: 0) {
                    if checked != nil {
                        Color.clear.frame(width: 18, height: 14)
                    }
                    Text("")
                        .frame(width: 38)
                        .padding(.trailing, 6)
                }
                .padding(.vertical, 2)
                .frame(maxHeight: .infinity, alignment: .top)
                .background(Color.primary.opacity(0.02))

                Rectangle()
                    .fill(Color.primary.opacity(0.08))
                    .frame(width: 0.5)

                Text(" ")
                    .font(.system(size: CGFloat(fontSize), design: .monospaced))
                    .padding(.vertical, 2)
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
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
                    ))
                    .labelsHidden()
                    .toggleStyle(.checkbox)
                    .controlSize(.mini)
                } else {
                    Color.clear
                }
            }
            .frame(width: 18, height: 14)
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
