import GitLiteCore
import SwiftUI

struct DiffViewerView: View {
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

    @State private var hunkPendingDiscard: DiffHunk?

    var body: some View {
        VStack(spacing: 0) {
            if let diff = fileDiff {
                diffHeaderBar(for: diff)
                Divider()

                if isLoading {
                    ProgressView("正在加载差异...")
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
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
                } else if diff.hunks.isEmpty {
                    ContentUnavailableView(
                        "无文本内容变化",
                        systemImage: "checkmark.circle",
                        description: Text("该文件可能仅包含空内容、权限变更或重命名。")
                    )
                } else {
                    ScrollView([.vertical]) {
                        LazyVStack(alignment: .leading, spacing: 12) {
                            ForEach(diff.hunks) { hunk in
                                DiffHunkCardView(
                                    hunk: hunk,
                                    viewMode: viewMode,
                                    isStaged: fileChange?.isStaged ?? false,
                                    allowHunkActions: allowHunkActions && !(fileChange?.isConflicted ?? false),
                                    onStageHunk: { onStageHunk?(hunk) },
                                    onUnstageHunk: { onUnstageHunk?(hunk) },
                                    onRequestDiscardHunk: { hunkPendingDiscard = hunk }
                                )
                            }
                        }
                        .padding(12)
                    }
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
                let dir = URL(fileURLWithPath: diff.filePath).deletingLastPathComponent().path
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

    var body: some View {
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
                            .tint(.green)
                            .controlSize(.small)
                        }
                    }
                }
            }
            .padding(.horizontal, 10)
            .padding(.vertical, 6)
            .background(Color.blue.opacity(0.06))

            Divider()

            // Diff Lines
            if viewMode == .unified {
                unifiedLinesView
            } else {
                splitLinesView
            }
        }
        .clipShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 8, style: .continuous)
                .strokeBorder(Color.primary.opacity(0.1), lineWidth: 1)
        )
    }

    private var unifiedLinesView: some View {
        ScrollView(.horizontal, showsIndicators: true) {
            VStack(alignment: .leading, spacing: 0) {
                ForEach(hunk.lines) { line in
                    UnifiedDiffLineRow(line: line)
                }
            }
            .frame(minWidth: 520, alignment: .leading)
            .textSelection(.enabled)
        }
    }

    private var splitLinesView: some View {
        let rows = hunk.splitRows
        return VStack(spacing: 0) {
            ForEach(rows) { row in
                SplitDiffLineRow(row: row)
            }
        }
        .textSelection(.enabled)
    }
}

private struct UnifiedDiffLineRow: View {
    let line: DiffLine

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
                .frame(width: 1)

            Text(prefixChar)
                .frame(width: 18, alignment: .center)
                .foregroundStyle(prefixColor)
                .fontWeight(.semibold)

            Text(line.content.isEmpty ? " " : line.content)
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

    var body: some View {
        HStack(alignment: .top, spacing: 0) {
            splitHalf(line: row.left, isRightSide: false)
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)

            Rectangle()
                .fill(Color.primary.opacity(0.12))
                .frame(width: 1)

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
                Text(lineNum.map(String.init) ?? "")
                    .frame(width: 38, alignment: .trailing)
                    .padding(.trailing, 6)
                    .foregroundStyle(.secondary)
                    .background(gutterBg)

                Text(marker)
                    .frame(width: 15, alignment: .center)
                    .foregroundStyle(markerColor)
                    .fontWeight(.semibold)

                Text(line.content.isEmpty ? " " : line.content)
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
