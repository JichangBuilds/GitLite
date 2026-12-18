import GitLiteCore
import SwiftUI

struct WorkingTreeView: View {
    @Bindable var appState: AppState
    @AppStorage("treeMode") private var tree = false
    @ViewState private var folded: Set<String> = []
    @ViewState private var selected: Set<String> = []
    @ViewState private var anchor: String?
    @ViewState private var filePendingDiscard: FileChange?
    @ViewState private var showStagedSection = true
    @ViewState private var showUnstagedSection = true

    private var staged: [FileChange] {
        appState.workingStatus?.staged ?? []
    }

    private var unstaged: [FileChange] {
        appState.workingStatus?.unstaged ?? []
    }

    private var conflicted: [FileChange] {
        appState.workingStatus?.conflicted ?? []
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
                .frame(minWidth: 270, idealWidth: 310, maxWidth: 440)

            DiffViewerView(appState: appState,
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
        VStack(spacing: 0) {
            if let summary = appState.activeSummary, summary.hasSpecialOperation {
                specialOperationBanner(summary: summary)
                Divider()
            }

            HStack {
                Toggle("目录树", isOn: $tree).toggleStyle(.button)
                Spacer()
                let batch = (staged + unstaged).filter { selected.contains($0.id) }
                if let first = batch.first {
                    Button((first.isStaged ? "取消暂存" : "暂存") + " \(batch.count)") {
                        Task { await appState.applyFiles(batch); selected = [] }
                    }
                    if !first.isStaged {
                        Button("丢弃…") { Task { await appState.applyFiles(batch, discard: true); selected = [] } }
                    }
                }
            }.padding(6).controlSize(.small)
                .onChange(of: (staged + unstaged).map(\.id)) {
                    selected.formIntersection((staged + unstaged).map(\.id))
                }
                .onChange(of: appState.activeRepositoryPath) { selected = []; folded = []; anchor = nil }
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
                KeyboardList(items: conflicted + (showStagedSection ? visible(staged) : []) + (showUnstagedSection ? visible(unstaged) : []), selected: appState.selectedFile, select: { item in selected = []; Task { await appState.loadDiff(for: item) } }, space: { file in
                    Task {
                        if file.isStaged { await appState.unstageFile(file) }
                        else if !file.isConflicted { await appState.stageFile(file) }
                    }
                }) {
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
                                FileChangeRowView(appState: appState,
                                    file: file,
                                    isSelected: appState.selectedFile?.id == file.id,
                                    onSelect: { Task { await appState.loadDiff(for: file) } },
                                    onPrimaryAction: { Task { await appState.stageFile(file) } },
                                    onDiscard: nil,
                                    onRevealInFinder: { reveal(file) },
                                    onOpenInEditor: { openInEditor(file) }
                                )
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
                                fileRows(staged)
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
                                Button("全部丢弃…") { Task { await appState.applyFiles(unstaged, discard: true) } }
                                    .buttonStyle(.borderless).foregroundStyle(.red).font(.caption)
                                Button("全部暂存") {
                                    Task { await appState.stageAll() }
                                }
                                .buttonStyle(.borderless)
                                .font(.system(size: 11, weight: .medium))
                                .foregroundStyle(.blue)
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
                                fileRows(unstaged)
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
                }.controlSize(.small).buttonStyle(.borderedProminent)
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

    private var commitComposer: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                Text("提交变更")
                    .font(.system(size: 11.5, weight: .semibold))
                    .foregroundStyle(.secondary)
                Spacer()
                let len = appState.commitSummaryText.count
                if len > 0 {
                    Text("\(len) 字")
                        .font(.system(size: 10, design: .monospaced))
                        .foregroundStyle(len > 72 ? .orange : .secondary)
                }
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
                    .frame(height: 58)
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
                Menu {
                    Button("撤回上次提交…") { Task { await appState.undoCommit() } }
                        .disabled(appState.activeSummary?.lastCommitHash == nil)
                    ForEach(["feat", "fix", "docs", "refactor", "chore"], id: \.self) { prefix in
                        Button(prefix + ":") { appState.commitSummaryText = prefix + ": " + appState.commitSummaryText }
                    }
                    Button("复用最近提交…") {
                        Task {
                            guard let path = appState.activeRepositoryPath else { return }
                            do {
                                let list = try await appState.gitService.fetchCommits(at: path, limit: 5, allBranches: false)
                                guard appState.activeRepositoryPath == path else { return }
                                let alert = NSAlert()
                                alert.messageText = "复用提交说明"
                                let picker = NSPopUpButton(frame: NSRect(x: 0, y: 0, width: 360, height: 26))
                                for commit in list { picker.addItem(withTitle: commit.shortHash + " " + commit.subject) }
                                alert.accessoryView = picker
                                alert.addButton(withTitle: "使用")
                                alert.addButton(withTitle: "取消")
                                if alert.runModal() == .alertFirstButtonReturn, list.indices.contains(picker.indexOfSelectedItem) {
                                    let item = list[picker.indexOfSelectedItem]
                                    appState.commitSummaryText = item.subject
                                    appState.commitBodyText = item.body
                                }
                            } catch { appState.handleError(error) }
                        }
                    }
                } label: { Image(systemName: "ellipsis.circle") }.fixedSize()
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
                Button {
                    Task { await appState.performCommit(stageAllFirst: canStageAllAndCommit, push: true) }
                } label: { Image(systemName: "arrow.up.circle.fill") }
                .help("提交并推送 ⇧⌘↩").keyboardShortcut(.return, modifiers: [.command, .shift])
                .disabled(!canStageAllAndCommit && !canCommitDirectly)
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
            }
        }
        .padding(10)
        .background(Color(nsColor: .windowBackgroundColor))
    }

    private func folders(_ file: FileChange) -> [String] {
        guard tree else { return [] }
        let parts = file.path.split(separator: "/").dropLast()
        return parts.indices.map { parts[...$0].joined(separator: "/") }
    }

    private func visible(_ files: [FileChange]) -> [FileChange] {
        guard tree else { return files }
        return files.filter { item in
            !folders(item).contains { folded.contains("\(item.isStaged):" + $0) }
        }
    }

    private func fileRows(_ files: [FileChange]) -> some View {
        let ordered = visible(files)
        return ForEach(Array(files.enumerated()), id: \.element.id) { i, file in
            let ancestors = folders(file)
            let previous = i == 0 ? [] : folders(files[i - 1])
            ForEach(ancestors, id: \.self) { folder in
                let key = "\(file.isStaged):" + folder
                if !previous.contains(folder) && !ancestors.prefix(while: { $0 != folder }).contains(where: { folded.contains("\(file.isStaged):" + $0) }) {
                    Button {
                        if !folded.insert(key).inserted { folded.remove(key) }
                    } label: {
                        Label((folder as NSString).lastPathComponent, systemImage: folded.contains(key) ? "folder" : "folder.fill")
                    }.buttonStyle(.plain).padding(.vertical, 4)
                        .padding(.leading, CGFloat(folder.split(separator: "/").count * 10))
                        .contextMenu {
                            let group = files.filter { $0.path.hasPrefix(folder + "/") }
                            Button(file.isStaged ? "取消暂存目录" : "暂存目录") { Task { await appState.applyFiles(group) } }
                            if !file.isStaged {
                                Button("丢弃目录改动…") { Task { await appState.applyFiles(group, discard: true) } }
                            }
                        }
                }
            }
            if !ancestors.contains(where: { folded.contains("\(file.isStaged):" + $0) }) {
                FileChangeRowView(appState: appState, file: file,
                    isSelected: selected.contains(file.id) || (selected.isEmpty && appState.selectedFile?.id == file.id),
                    onSelect: {
                        selected.formIntersection(ordered.map(\.id))
                        if NSEvent.modifierFlags.contains(.shift), let start = ordered.firstIndex(where: { $0.id == anchor }),
                           let end = ordered.firstIndex(of: file) {
                            selected = Set(ordered[min(start,end)...max(start,end)].map(\.id))
                        } else {
                            if NSEvent.modifierFlags.contains(.command) {
                                if !selected.insert(file.id).inserted { selected.remove(file.id) }
                            } else { selected = [file.id] }
                            anchor = file.id
                        }
                        Task { await appState.loadDiff(for: file) }
                    },
                    onPrimaryAction: { Task { await appState.applyFiles([file]); selected = [] } },
                    onDiscard: file.isStaged ? nil : { filePendingDiscard = file },
                    onRevealInFinder: { reveal(file) }, onOpenInEditor: { openInEditor(file) }
                ).padding(.leading, CGFloat(min(6, ancestors.count) * 10)).id(file.id)
            }
        }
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

private struct FileChangeRowView: View {
    let appState: AppState
    let file: FileChange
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

                if !file.directoryPath.isEmpty {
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
                            .foregroundStyle((file.isStaged ? .orange : .green))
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
