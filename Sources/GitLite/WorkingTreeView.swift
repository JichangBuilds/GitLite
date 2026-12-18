import GitLiteCore
import SwiftUI

struct FileTreeRow: Identifiable, Equatable {
    enum Kind: Equatable {
        case folder(path: String, name: String, files: [FileChange], isFolded: Bool)
        case file(FileChange)
    }

    let id: String
    let depth: Int
    let kind: Kind
}

enum FileTreeBuilder {
    private final class DirNode {
        let name: String
        let path: String
        var children: [String: DirNode] = [:]
        var files: [FileChange] = []

        init(name: String, path: String) {
            self.name = name
            self.path = path
        }

        func allFiles() -> [FileChange] {
            var result = files
            for key in children.keys.sorted(by: { $0.localizedStandardCompare($1) == .orderedAscending }) {
                result.append(contentsOf: children[key]!.allFiles())
            }
            return result
        }
    }

    static func build(files: [FileChange], isStaged: Bool, folded: Set<String>) -> [FileTreeRow] {
        let root = DirNode(name: "", path: "")
        for file in files {
            let parts = file.path.split(separator: "/").map(String.init)
            var current = root
            if parts.count > 1 {
                for segment in parts.dropLast() {
                    let nextPath = current.path.isEmpty ? segment : "\(current.path)/\(segment)"
                    if let existing = current.children[segment] {
                        current = existing
                    } else {
                        let node = DirNode(name: segment, path: nextPath)
                        current.children[segment] = node
                        current = node
                    }
                }
            }
            current.files.append(file)
        }

        var rows: [FileTreeRow] = []

        func emit(_ node: DirNode, depth: Int) {
            let sortedDirKeys = node.children.keys.sorted { $0.localizedStandardCompare($1) == .orderedAscending }
            for key in sortedDirKeys {
                let child = node.children[key]!
                let foldKey = "\(isStaged):\(child.path)"
                let isFolded = folded.contains(foldKey)
                rows.append(FileTreeRow(
                    id: "folder:\(foldKey)",
                    depth: depth,
                    kind: .folder(path: child.path, name: child.name, files: child.allFiles(), isFolded: isFolded)
                ))
                if !isFolded {
                    emit(child, depth: depth + 1)
                }
            }

            let sortedFiles = node.files.sorted { $0.fileName.localizedStandardCompare($1.fileName) == .orderedAscending }
            for file in sortedFiles {
                rows.append(FileTreeRow(id: file.id, depth: depth, kind: .file(file)))
            }
        }

        emit(root, depth: 0)
        return rows
    }

    static func visibleFiles(from rows: [FileTreeRow]) -> [FileChange] {
        rows.compactMap { row in
            if case .file(let file) = row.kind { return file }
            return nil
        }
    }
}

struct WorkingTreeView: View {
    @Bindable var appState: AppState
    @ViewState private var folded: Set<String> = []
    @ViewState private var selected: Set<String> = []
    @ViewState private var anchor: String?
    @ViewState private var filePendingDiscard: FileChange?
    @ViewState private var showStagedSection = true
    @ViewState private var showUnstagedSection = true
    @ViewState private var showReusePopover = false
    @ViewState private var recentCommitsForReuse: [CommitInfo] = []
    @ViewState private var isLoadingReuseCommits = false

    private var treeMode: Bool {
        appState.preferences.treeViewMode
    }

    private var treeModeBinding: Binding<Bool> {
        Binding(
            get: { appState.preferences.treeViewMode },
            set: {
                appState.preferences.treeViewMode = $0
                appState.persistState()
            }
        )
    }

    private var staged: [FileChange] {
        appState.workingStatus?.staged ?? []
    }

    private var unstaged: [FileChange] {
        appState.workingStatus?.unstaged ?? []
    }

    private var conflicted: [FileChange] {
        appState.workingStatus?.conflicted ?? []
    }

    private var stagedTreeRows: [FileTreeRow] {
        treeMode ? FileTreeBuilder.build(files: staged, isStaged: true, folded: folded) : staged.map { FileTreeRow(id: $0.id, depth: 0, kind: .file($0)) }
    }

    private var unstagedTreeRows: [FileTreeRow] {
        treeMode ? FileTreeBuilder.build(files: unstaged, isStaged: false, folded: folded) : unstaged.map { FileTreeRow(id: $0.id, depth: 0, kind: .file($0)) }
    }

    private var canCommitDirectly: Bool {
        let hasMessage = !appState.commitSummaryText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        return hasMessage && (!staged.isEmpty || appState.commitAmend)
    }

    private var canStageAllAndCommit: Bool {
        let hasMessage = !appState.commitSummaryText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        return hasMessage && staged.isEmpty && !unstaged.isEmpty && !appState.commitAmend
    }

    var body: some View {
        HSplitView {
            leftColumn
                .frame(minWidth: 280, idealWidth: 320, maxWidth: 450)

            DiffViewerView(
                appState: appState,
                fileDiff: appState.selectedFileDiff,
                fileChange: appState.selectedFile,
                repoPath: appState.activeRepositoryPath,
                viewMode: Binding(
                    get: { appState.preferences.diffViewMode },
                    set: {
                        appState.preferences.diffViewMode = $0
                        appState.persistState()
                    }
                ),
                isLoading: appState.isLoadingDiff,
                allowHunkActions: true,
                onStageFile: {
                    if let file = appState.selectedFile {
                        Task { await appState.stageFile(file) }
                    }
                },
                onUnstageFile: {
                    if let file = appState.selectedFile {
                        Task { await appState.unstageFile(file) }
                    }
                },
                onStageHunk: { hunk in
                    Task { await appState.stageHunk(hunk) }
                },
                onUnstageHunk: { hunk in
                    Task { await appState.unstageHunk(hunk) }
                },
                onDiscardHunk: { hunk in
                    Task { await appState.discardHunk(hunk) }
                }
            )
            .frame(minWidth: 420)
        }
        .alert(
            "确认丢弃文件修改？",
            isPresented: Binding(
                get: { filePendingDiscard != nil },
                set: { if !$0 { filePendingDiscard = nil } }
            ),
            presenting: filePendingDiscard
        ) { file in
            Button("取消", role: .cancel) {}
            Button(file.isUntracked ? "移到废纸篓" : "丢弃更改", role: .destructive) {
                Task { await appState.discardFile(file) }
                filePendingDiscard = nil
            }
        } message: { file in
            if file.isUntracked {
                Text("未跟踪文件 “\(file.path)” 将被移入废纸篓。")
            } else {
                Text("将还原 “\(file.path)” 工作区中的所有未暂存修改，此操作无法撤销。")
            }
        }
    }

    private var leftColumn: some View {
        let visibleStaged = FileTreeBuilder.visibleFiles(from: stagedTreeRows)
        let visibleUnstaged = FileTreeBuilder.visibleFiles(from: unstagedTreeRows)
        let batch = (staged + unstaged).filter { selected.contains($0.id) }

        return VStack(spacing: 0) {
            if let summary = appState.activeSummary, summary.hasSpecialOperation {
                specialOperationBanner(summary: summary)
                Divider()
            }

            // View Mode & Multi-select Toolbar
            HStack(spacing: 8) {
                Picker("展示方式", selection: treeModeBinding) {
                    Image(systemName: "list.bullet").tag(false).help("平铺列表")
                    Image(systemName: "list.bullet.indent").tag(true).help("目录树视图")
                }
                .pickerStyle(.segmented)
                .labelsHidden()
                .frame(width: 66)

                Spacer()

                if batch.count >= 2, let first = batch.first {
                    HStack(spacing: 5) {
                        Button(first.isStaged ? "取消暂存 (\(batch.count))" : "暂存 (\(batch.count))") {
                            Task {
                                await appState.applyFiles(batch)
                                selected = []
                            }
                        }
                        .buttonStyle(.borderedProminent)
                        .controlSize(.small)

                        if !first.isStaged {
                            Button("丢弃…") {
                                Task {
                                    await appState.applyFiles(batch, discard: true)
                                    selected = []
                                }
                            }
                            .buttonStyle(.bordered)
                            .tint(.red)
                            .controlSize(.small)
                        }

                        Button {
                            selected = []
                        } label: {
                            Image(systemName: "xmark")
                                .font(.system(size: 10, weight: .semibold))
                        }
                        .buttonStyle(.borderless)
                        .help("取消多选")
                    }
                } else {
                    Text("⌘/⇧ 多选 · 空格快暂存")
                        .font(.system(size: 10.5))
                        .foregroundStyle(.tertiary)
                        .lineLimit(1)
                }
            }
            .padding(.horizontal, 10)
            .padding(.vertical, 6)
            .background(Color(nsColor: .windowBackgroundColor))
            .onChange(of: (staged + unstaged).map(\.id)) {
                selected.formIntersection((staged + unstaged).map(\.id))
            }
            .onChange(of: appState.activeRepositoryPath) {
                selected = []
                folded = []
                anchor = nil
            }

            Divider()

            // File Lists
            if staged.isEmpty && unstaged.isEmpty && conflicted.isEmpty {
                VStack(spacing: 10) {
                    Image(systemName: "checkmark.seal.fill")
                        .font(.system(size: 32))
                        .foregroundStyle(.green.opacity(0.85))
                    Text("工作区非常干净")
                        .font(.system(size: 14, weight: .semibold))
                    Text("当前分支没有未提交的本地更改。")
                        .font(.system(size: 12))
                        .foregroundStyle(.secondary)
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .padding()
            } else {
                KeyboardList(
                    items: conflicted + (showStagedSection ? visibleStaged : []) + (showUnstagedSection ? visibleUnstaged : []),
                    selected: appState.selectedFile,
                    select: { item in
                        selected = []
                        anchor = item.id
                        Task { await appState.loadDiff(for: item) }
                    },
                    space: { file in
                        Task {
                            if file.isStaged { await appState.unstageFile(file) }
                            else if !file.isConflicted { await appState.stageFile(file) }
                        }
                    }
                ) {
                    LazyVStack(alignment: .leading, spacing: 0) {
                        if !conflicted.isEmpty {
                            sectionHeader(
                                title: "合并冲突",
                                count: conflicted.count,
                                tint: .pink,
                                isExpanded: .constant(true)
                            ) {
                                EmptyView()
                            }
                            ForEach(conflicted) { file in
                                FileChangeRowView(
                                    appState: appState,
                                    file: file,
                                    showDirectory: true,
                                    isSelected: appState.selectedFile?.id == file.id,
                                    onSelect: {
                                        selected = []
                                        Task { await appState.loadDiff(for: file) }
                                    },
                                    onPrimaryAction: { Task { await appState.stageFile(file) } },
                                    onDiscard: nil,
                                    onRevealInFinder: { reveal(file) },
                                    onOpenInEditor: { openInEditor(file) }
                                )
                                .id(file.id)
                            }
                        }

                        // Staged Section
                        sectionHeader(
                            title: "已暂存更改",
                            count: staged.count,
                            tint: .green,
                            isExpanded: $showStagedSection
                        ) {
                            if !staged.isEmpty {
                                Button("全部取消") {
                                    Task { await appState.unstageAll() }
                                }
                                .buttonStyle(.borderless)
                                .font(.system(size: 11))
                                .foregroundStyle(.secondary)
                            }
                        }

                        if showStagedSection {
                            if staged.isEmpty {
                                Text("暂无已暂存文件")
                                    .font(.system(size: 11.5))
                                    .foregroundStyle(.tertiary)
                                    .padding(.horizontal, 14)
                                    .padding(.vertical, 8)
                            } else {
                                treeOrFlatRows(stagedTreeRows, orderedVisible: visibleStaged, isStaged: true)
                            }
                        }

                        Divider().padding(.vertical, 4)

                        // Unstaged Section
                        sectionHeader(
                            title: "未暂存更改",
                            count: unstaged.count,
                            tint: .orange,
                            isExpanded: $showUnstagedSection
                        ) {
                            if !unstaged.isEmpty {
                                HStack(spacing: 8) {
                                    Button("全部丢弃…") {
                                        Task { await appState.applyFiles(unstaged, discard: true) }
                                    }
                                    .buttonStyle(.borderless)
                                    .foregroundStyle(.red.opacity(0.85))
                                    .font(.system(size: 11))

                                    Button("全部暂存") {
                                        Task { await appState.stageAll() }
                                    }
                                    .buttonStyle(.borderless)
                                    .font(.system(size: 11, weight: .medium))
                                    .foregroundStyle(.blue)
                                }
                            }
                        }

                        if showUnstagedSection {
                            if unstaged.isEmpty {
                                Text("暂无未暂存文件")
                                    .font(.system(size: 11.5))
                                    .foregroundStyle(.tertiary)
                                    .padding(.horizontal, 14)
                                    .padding(.vertical, 8)
                            } else {
                                treeOrFlatRows(unstagedTreeRows, orderedVisible: visibleUnstaged, isStaged: false)
                            }
                        }
                    }
                    .padding(.vertical, 6)
                }
            }

            Divider()

            // Commit Composer
            commitComposer
        }
        .background(Color(nsColor: .controlBackgroundColor))
    }

    @ViewBuilder
    private func treeOrFlatRows(_ rows: [FileTreeRow], orderedVisible: [FileChange], isStaged: Bool) -> some View {
        ForEach(rows) { row in
            switch row.kind {
            case let .folder(folderPath, folderName, folderFiles, isFolded):
                let foldKey = "\(isStaged):\(folderPath)"
                FolderTreeRowView(
                    name: folderName,
                    fileCount: folderFiles.count,
                    depth: row.depth,
                    isFolded: isFolded,
                    isStaged: isStaged,
                    onToggle: {
                        withAnimation(.easeInOut(duration: 0.12)) {
                            if !folded.insert(foldKey).inserted {
                                folded.remove(foldKey)
                            }
                        }
                    },
                    onPrimaryAction: {
                        Task { await appState.applyFiles(folderFiles) }
                    },
                    onDiscard: isStaged ? nil : {
                        Task { await appState.applyFiles(folderFiles, discard: true) }
                    }
                )

            case let .file(file):
                let isRowSelected = selected.count >= 2
                    ? selected.contains(file.id)
                    : (selected.isEmpty ? (appState.selectedFile?.id == file.id) : selected.contains(file.id))
                FileChangeRowView(
                    appState: appState,
                    file: file,
                    showDirectory: !treeMode,
                    isSelected: isRowSelected,
                    onSelect: {
                        handleFileClick(file, in: orderedVisible)
                    },
                    onPrimaryAction: {
                        Task {
                            await appState.applyFiles([file])
                            selected = []
                        }
                    },
                    onDiscard: file.isStaged ? nil : { filePendingDiscard = file },
                    onRevealInFinder: { reveal(file) },
                    onOpenInEditor: { openInEditor(file) }
                )
                .padding(.leading, treeMode ? CGFloat(min(6, row.depth) * 12) : 0)
                .id(file.id)
            }
        }
    }

    private func handleFileClick(_ file: FileChange, in ordered: [FileChange]) {
        let flags = NSEvent.modifierFlags
        let validIds = Set(ordered.map(\.id))

        if flags.contains(.shift),
           let anchorId = anchor,
           let start = ordered.firstIndex(where: { $0.id == anchorId }),
           let end = ordered.firstIndex(of: file) {
            selected = Set(ordered[min(start, end)...max(start, end)].map(\.id))
            Task { await appState.loadDiff(for: file) }
        } else if flags.contains(.command) {
            selected.formIntersection(validIds)
            // Seed with current single-selected file when first entering Cmd multi-select
            if selected.isEmpty, let current = appState.selectedFile, validIds.contains(current.id), current.id != file.id {
                selected.insert(current.id)
            }
            if selected.contains(file.id) {
                selected.remove(file.id)
            } else {
                selected.insert(file.id)
                anchor = file.id
                Task { await appState.loadDiff(for: file) }
            }
        } else {
            selected = []
            anchor = file.id
            Task { await appState.loadDiff(for: file) }
        }
    }

    @ViewBuilder
    private func specialOperationBanner(summary: RepositorySummary) -> some View {
        HStack(spacing: 8) {
            Image(systemName: "exclamationmark.triangle.fill")
                .foregroundStyle(.orange)
            Text(summary.specialOperationLabel ?? "进行中操作")
                .font(.system(size: 12, weight: .semibold))
            Spacer()
            if summary.conflictedCount == 0 && (summary.isMerging || summary.isCherryPicking) {
                Button(summary.isMerging ? "完成合并提交" : "继续拣选") {
                    Task { await appState.finishConflict(merge: summary.isMerging) }
                }
                .controlSize(.small)
                .buttonStyle(.borderedProminent)
            }
            if summary.isMerging {
                Button("中止合并") {
                    Task { await appState.abortMerge() }
                }
                .controlSize(.small)
                .tint(.red)
            } else if summary.isRebasing {
                Button("继续") {
                    Task { await appState.continueRebase() }
                }
                .controlSize(.small)
                Button("中止") {
                    Task { await appState.abortRebase() }
                }
                .controlSize(.small)
                .tint(.red)
            } else if summary.isCherryPicking {
                Button("中止") {
                    Task { await appState.abortCherryPick() }
                }
                .controlSize(.small)
                .tint(.red)
            }
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 8)
        .background(Color.orange.opacity(0.12))
    }

    private func sectionHeader<Trailing: View>(
        title: String,
        count: Int,
        tint: Color,
        isExpanded: Binding<Bool>,
        @ViewBuilder trailing: () -> Trailing
    ) -> some View {
        HStack(spacing: 6) {
            Button {
                withAnimation(.easeInOut(duration: 0.15)) {
                    isExpanded.wrappedValue.toggle()
                }
            } label: {
                HStack(spacing: 5) {
                    Image(systemName: isExpanded.wrappedValue ? "chevron.down" : "chevron.right")
                        .font(.system(size: 9, weight: .bold))
                        .foregroundStyle(.secondary)
                        .frame(width: 10)
                    Text(title)
                        .font(.system(size: 11.5, weight: .semibold))
                        .foregroundStyle(.secondary)
                    Text("\(count)")
                        .font(.system(size: 10, weight: .bold, design: .monospaced))
                        .monospacedDigit()
                        .foregroundStyle(count > 0 ? tint : .secondary)
                        .padding(.horizontal, 5)
                        .padding(.vertical, 1)
                        .background((count > 0 ? tint : Color.secondary).opacity(0.14), in: Capsule())
                }
            }
            .buttonStyle(.plain)

            Spacer()
            trailing()
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 6)
    }

    private func applyConventionalPrefix(_ prefix: String) {
        let known = ["feat", "fix", "refactor", "docs", "chore", "perf", "test", "style", "build"]
        var text = appState.commitSummaryText.trimmingCharacters(in: .whitespaces)
        for existing in known {
            if text.hasPrefix(existing + ": ") {
                text = String(text.dropFirst(existing.count + 2))
                break
            } else if text.hasPrefix(existing + ":") {
                text = String(text.dropFirst(existing.count + 1)).trimmingCharacters(in: .whitespaces)
                break
            }
        }
        appState.commitSummaryText = "\(prefix): \(text)"
    }

    private var commitComposer: some View {
        VStack(alignment: .leading, spacing: 7) {
            HStack(spacing: 6) {
                Text("提交变更")
                    .font(.system(size: 11.5, weight: .semibold))
                    .foregroundStyle(.secondary)

                Spacer()

                let len = appState.commitSummaryText.count
                if len > 0 {
                    Text("\(len) 字")
                        .font(.system(size: 10, design: .monospaced))
                        .monospacedDigit()
                        .foregroundStyle(len > 72 ? .orange : .secondary)
                }

                Button {
                    showReusePopover.toggle()
                    if showReusePopover {
                        loadRecentCommitsForReuse()
                    }
                } label: {
                    Image(systemName: "clock.arrow.circlepath")
                        .font(.system(size: 11))
                        .foregroundStyle(.secondary)
                }
                .buttonStyle(.borderless)
                .help("复用最近提交说明")
                .popover(isPresented: $showReusePopover, arrowEdge: .top) {
                    reuseCommitPopover
                }

                Button {
                    Task { await appState.undoCommit() }
                } label: {
                    Image(systemName: "arrow.uturn.backward.circle")
                        .font(.system(size: 11.5))
                        .foregroundStyle(.secondary)
                }
                .buttonStyle(.borderless)
                .disabled(appState.activeSummary?.lastCommitHash == nil)
                .help("撤回上次提交 (Soft Reset HEAD~1)")
            }

            // Compact Conventional Commits chips
            HStack(spacing: 4) {
                ForEach(["feat", "fix", "refactor", "docs", "chore"], id: \.self) { prefix in
                    Button(prefix) {
                        applyConventionalPrefix(prefix)
                    }
                    .buttonStyle(.plain)
                    .font(.system(size: 10, weight: .medium, design: .monospaced))
                    .foregroundStyle(.secondary)
                    .padding(.horizontal, 6)
                    .padding(.vertical, 2)
                    .background(Color.primary.opacity(0.06), in: Capsule())
                }
                Spacer()
            }

            TextField("提交摘要（必填，例如：feat: 新增登录校验）", text: $appState.commitSummaryText)
                .textFieldStyle(.roundedBorder)
                .font(.system(size: 12.5))
                .onSubmit {
                    if canCommitDirectly {
                        Task { await appState.performCommit() }
                    }
                }

            ZStack(alignment: .topLeading) {
                TextEditor(text: $appState.commitBodyText)
                    .font(.system(size: 12))
                    .frame(height: 54)
                    .scrollContentBackground(.hidden)
                    .padding(4)
                    .background(Color(nsColor: .textBackgroundColor), in: RoundedRectangle(cornerRadius: 6))
                    .overlay(
                        RoundedRectangle(cornerRadius: 6)
                            .strokeBorder(Color.primary.opacity(0.14), lineWidth: 0.75)
                    )

                if appState.commitBodyText.isEmpty {
                    Text("详细说明（可选）...")
                        .font(.system(size: 12))
                        .foregroundStyle(.tertiary)
                        .padding(.horizontal, 9)
                        .padding(.vertical, 7)
                        .allowsHitTesting(false)
                }
            }

            HStack(spacing: 8) {
                Toggle("修正上次 (Amend)", isOn: $appState.commitAmend)
                    .toggleStyle(.checkbox)
                    .font(.system(size: 11.5))

                Spacer()

                if !staged.isEmpty || !unstaged.isEmpty {
                    Button {
                        appState.showNewStashSheet = true
                    } label: {
                        Image(systemName: "tray.and.arrow.down")
                    }
                    .buttonStyle(.bordered)
                    .controlSize(.small)
                    .help("将当前改动存入储藏 (Stash)")
                }
            }

            HStack(spacing: 6) {
                if canStageAllAndCommit {
                    Button {
                        Task { await appState.performCommit(stageAllFirst: true) }
                    } label: {
                        Text("暂存全部并提交 (\(unstaged.count))")
                            .frame(maxWidth: .infinity)
                    }
                    .buttonStyle(.borderedProminent)
                    .controlSize(.regular)
                    .keyboardShortcut(.return, modifiers: .command)
                } else {
                    Button {
                        Task { await appState.performCommit(stageAllFirst: false) }
                    } label: {
                        let label = appState.commitAmend
                            ? "修正上次提交"
                            : (staged.isEmpty ? "提交（请先暂存文件）" : "提交 \(staged.count) 个已暂存文件")
                        Text(label)
                            .frame(maxWidth: .infinity)
                    }
                    .buttonStyle(.borderedProminent)
                    .controlSize(.regular)
                    .disabled(!canCommitDirectly)
                    .keyboardShortcut(.return, modifiers: .command)
                }

                Button {
                    Task { await appState.performCommit(stageAllFirst: canStageAllAndCommit, push: true) }
                } label: {
                    Image(systemName: "arrow.up.circle.fill")
                }
                .buttonStyle(.bordered)
                .controlSize(.regular)
                .help("提交并立即推送 (⇧⌘↩)")
                .keyboardShortcut(.return, modifiers: [.command, .shift])
                .disabled(!canStageAllAndCommit && !canCommitDirectly)
            }
        }
        .padding(10)
        .background(Color(nsColor: .windowBackgroundColor))
    }

    private func loadRecentCommitsForReuse() {
        guard let path = appState.activeRepositoryPath else { return }
        isLoadingReuseCommits = true
        Task {
            defer { isLoadingReuseCommits = false }
            do {
                let list = try await appState.gitService.fetchCommits(at: path, limit: 8, allBranches: false)
                if appState.activeRepositoryPath == path {
                    recentCommitsForReuse = list
                }
            } catch {
                appState.handleError(error)
            }
        }
    }

    private var reuseCommitPopover: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("复用最近提交说明")
                .font(.system(size: 12.5, weight: .semibold))
            Divider()
            if isLoadingReuseCommits {
                ProgressView()
                    .controlSize(.small)
                    .frame(maxWidth: .infinity, minHeight: 80)
            } else if recentCommitsForReuse.isEmpty {
                Text("当前分支暂无提交历史")
                    .font(.system(size: 11.5))
                    .foregroundStyle(.secondary)
                    .frame(maxWidth: .infinity, minHeight: 60)
            } else {
                ScrollView {
                    VStack(alignment: .leading, spacing: 3) {
                        ForEach(recentCommitsForReuse) { commit in
                            Button {
                                appState.commitSummaryText = commit.subject
                                appState.commitBodyText = commit.body
                                showReusePopover = false
                            } label: {
                                VStack(alignment: .leading, spacing: 2) {
                                    HStack(spacing: 6) {
                                        Text(commit.shortHash)
                                            .font(.system(size: 10.5, design: .monospaced))
                                            .foregroundStyle(.blue)
                                        Text(commit.subject)
                                            .font(.system(size: 12))
                                            .foregroundStyle(.primary)
                                            .lineLimit(1)
                                        Spacer()
                                        GitTime(commit.relativeDate)
                                            .font(.system(size: 10))
                                            .foregroundStyle(.tertiary)
                                    }
                                }
                                .padding(.horizontal, 8)
                                .padding(.vertical, 5)
                                .frame(maxWidth: .infinity, alignment: .leading)
                                .contentShape(Rectangle())
                            }
                            .buttonStyle(.plain)
                        }
                    }
                }
                .frame(maxHeight: 220)
            }
        }
        .padding(12)
        .frame(width: 340)
    }

    private func reveal(_ file: FileChange) {
        guard let repoPath = appState.activeRepositoryPath else { return }
        let full = URL(fileURLWithPath: repoPath).appendingPathComponent(file.path).path
        ExternalToolsService.openInFinder(path: full, selectFile: true)
    }

    private func openInEditor(_ file: FileChange) {
        guard let repoPath = appState.activeRepositoryPath else { return }
        let full = URL(fileURLWithPath: repoPath).appendingPathComponent(file.path).path
        appState.openInEditor(path: full)
    }
}

private struct FolderTreeRowView: View {
    let name: String
    let fileCount: Int
    let depth: Int
    let isFolded: Bool
    let isStaged: Bool
    let onToggle: () -> Void
    let onPrimaryAction: () -> Void
    let onDiscard: (() -> Void)?

    @ViewState private var isHovering = false

    var body: some View {
        HStack(spacing: 5) {
            Image(systemName: isFolded ? "chevron.right" : "chevron.down")
                .font(.system(size: 9, weight: .bold))
                .foregroundStyle(.secondary)
                .frame(width: 10)

            Image(systemName: isFolded ? "folder" : "folder.fill")
                .font(.system(size: 11.5))
                .foregroundStyle(.blue.opacity(0.8))

            Text(name)
                .font(.system(size: 12, weight: .medium))
                .foregroundStyle(.primary)
                .lineLimit(1)

            Text("\(fileCount)")
                .font(.system(size: 10, design: .monospaced))
                .monospacedDigit()
                .foregroundStyle(.tertiary)

            Spacer(minLength: 4)

            if isHovering {
                HStack(spacing: 4) {
                    if let onDiscard {
                        Button(action: onDiscard) {
                            Image(systemName: "arrow.uturn.backward")
                                .font(.system(size: 10, weight: .semibold))
                                .foregroundStyle(.red)
                        }
                        .buttonStyle(.plain)
                        .help("丢弃此目录下所有改动")
                    }

                    Button(action: onPrimaryAction) {
                        Image(systemName: isStaged ? "minus.circle.fill" : "plus.circle.fill")
                            .font(.system(size: 12))
                            .foregroundStyle(isStaged ? .orange : .green)
                    }
                    .buttonStyle(.plain)
                    .help(isStaged ? "取消暂存整个目录" : "暂存整个目录")
                }
            }
        }
        .padding(.leading, CGFloat(min(6, depth) * 12) + 10)
        .padding(.trailing, 10)
        .padding(.vertical, 4)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(
            RoundedRectangle(cornerRadius: 6, style: .continuous)
                .fill(isHovering ? Color.primary.opacity(0.05) : .clear)
                .padding(.horizontal, 4)
        )
        .contentShape(Rectangle())
        .onTapGesture(perform: onToggle)
        .onHover { isHovering = $0 }
        .contextMenu {
            Button(isStaged ? "取消暂存此目录" : "暂存此目录", action: onPrimaryAction)
            if let onDiscard {
                Button("丢弃此目录改动…", role: .destructive, action: onDiscard)
            }
        }
    }
}

private struct FileChangeRowView: View {
    let appState: AppState
    let file: FileChange
    let showDirectory: Bool
    let isSelected: Bool
    let onSelect: () -> Void
    let onPrimaryAction: () -> Void
    let onDiscard: (() -> Void)?
    let onRevealInFinder: () -> Void
    let onOpenInEditor: () -> Void

    @ViewState private var isHovering = false

    var body: some View {
        HStack(spacing: 7) {
            FileStatusBadge(status: file.status)

            VStack(alignment: .leading, spacing: 1) {
                Text(file.originalPath.map { "\(($0 as NSString).lastPathComponent) → \(file.fileName)" } ?? file.fileName)
                    .font(.system(size: 12.5, weight: isSelected ? .semibold : .medium))
                    .foregroundStyle(.primary)
                    .lineLimit(1)

                if showDirectory && !file.directoryPath.isEmpty {
                    Text(file.directoryPath)
                        .font(.system(size: 10.5))
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                        .truncationMode(.head)
                }
            }

            Spacer(minLength: 4)

            if isHovering || isSelected {
                HStack(spacing: 4) {
                    if let onDiscard {
                        Button(action: onDiscard) {
                            Image(systemName: "arrow.uturn.backward")
                                .font(.system(size: 10.5, weight: .semibold))
                                .foregroundStyle(.red)
                        }
                        .buttonStyle(.plain)
                        .help(file.isUntracked ? "移到废纸篓" : "丢弃更改")
                    }

                    Button(action: onPrimaryAction) {
                        Image(systemName: file.isStaged ? "minus.circle.fill" : "plus.circle.fill")
                            .font(.system(size: 12.5))
                            .foregroundStyle(file.isStaged ? .orange : .green)
                    }
                    .buttonStyle(.plain)
                    .help(file.isStaged ? "取消暂存" : "暂存文件")
                }
            }
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 5)
        .background(
            RoundedRectangle(cornerRadius: 6, style: .continuous)
                .fill(isSelected ? GitLiteTheme.selection : (isHovering ? Color.primary.opacity(0.05) : .clear))
                .padding(.horizontal, 4)
        )
        .overlay(alignment: .leading) {
            if isSelected {
                RoundedRectangle(cornerRadius: 1.5)
                    .fill(Color.accentColor)
                    .frame(width: 2.5, height: 18)
                    .padding(.leading, 5)
            }
        }
        .contentShape(Rectangle())
        .onTapGesture(perform: onSelect)
        .onHover { isHovering = $0 }
        .contextMenu {
            Button(file.isStaged ? "取消暂存" : "暂存文件", action: onPrimaryAction)
            if let onDiscard {
                Button(file.isUntracked ? "移到废纸篓..." : "丢弃更改...", role: .destructive, action: onDiscard)
            }
            Divider()
            Button("查看文件历史") { Task { await appState.inspectHistory(file: file.originalPath ?? file.path) } }
            Menu("添加到 .gitignore") {
                let escaped = file.path.reduce("") { $0 + ("\\*?[] ".contains($1) ? "\\" : "") + String($1) }
                Button("此文件") { Task { await appState.ignore("/" + escaped) } }
                let ext = (escaped as NSString).pathExtension
                if !ext.isEmpty { Button("*." + ext) { Task { await appState.ignore("*." + ext) } } }
                if escaped.contains("/") {
                    Button("所在目录") { Task { await appState.ignore("/" + (escaped as NSString).deletingLastPathComponent + "/") } }
                }
            }
            Button("复制相对路径") {
                ExternalToolsService.copyToPasteboard(file.path)
            }
            Button("在 Finder 中显示", action: onRevealInFinder)
            Button("用默认编辑器打开", action: onOpenInEditor)
        }
    }
}
