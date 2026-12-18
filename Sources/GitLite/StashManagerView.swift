import GitLiteCore
import SwiftUI

struct StashManagerView: View {
    @Bindable var appState: AppState
    @ViewState private var filePath = ""
    @ViewState private var stashPendingDrop: StashEntry?

    var body: some View {
        HSplitView {
            // Left: Stash List
            VStack(spacing: 0) {
                HStack {
                    Text("储藏列表 (\(appState.stashes.count))")
                        .font(.system(size: 12, weight: .semibold))
                        .foregroundStyle(.secondary)
                    Spacer()
                    Button {
                        appState.showNewStashSheet = true
                    } label: {
                        Label("新建储藏", systemImage: "plus")
                    }
                    .buttonStyle(.borderedProminent)
                    .controlSize(.small)
                }
                .padding(.horizontal, 10)
                .padding(.vertical, 8)
                .background(Color(nsColor: .windowBackgroundColor))

                Divider()

                if appState.stashes.isEmpty {
                    ContentUnavailableView(
                        "暂无储藏记录",
                        systemImage: "tray",
                        description: Text("点击上方“新建储藏”可临时保存工作区改动以便切换分支。")
                    )
                } else {
                    KeyboardList(
                        items: appState.stashes,
                        selected: appState.selectedStash,
                        select: { item in Task { await appState.selectStash(item) } }
                    ) {
                        LazyVStack(spacing: 4) {
                            ForEach(appState.stashes) { stash in
                                stashRow(stash)
                                    .id(stash.id)
                            }
                        }
                        .padding(8)
                    }
                }
            }
            .frame(minWidth: 280, idealWidth: 330, maxWidth: 440)
            .background(Color(nsColor: .controlBackgroundColor))

            // Right: Stash Diff Preview
            VStack(spacing: 0) {
                if let stash = appState.selectedStash {
                    HStack(spacing: 10) {
                        VStack(alignment: .leading, spacing: 2) {
                            HStack(spacing: 6) {
                                Text(stash.id)
                                    .font(.system(size: 12, weight: .bold, design: .monospaced))
                                    .foregroundStyle(.blue)
                                if !stash.branchName.isEmpty {
                                    CompactBadge(text: stash.branchName, color: .secondary, icon: "arrow.triangle.branch")
                                }
                                GitTime(stash.relativeDate)
                                    .font(.system(size: 11))
                                    .foregroundStyle(.secondary)
                            }
                            Text(stash.message)
                                .font(.system(size: 13, weight: .medium))
                                .lineLimit(1)
                        }

                        Spacer()

                        Picker("", selection: Binding(
                            get: { appState.preferences.diffViewMode },
                            set: {
                                appState.preferences.diffViewMode = $0
                                appState.persistState()
                            }
                        )) {
                            ForEach(DiffViewMode.allCases, id: \.self) { mode in
                                Text(mode.title).tag(mode)
                            }
                        }
                        .pickerStyle(.segmented)
                        .labelsHidden()
                        .frame(width: 150)

                        Button("应用 (Apply)") {
                            Task { await appState.applyStash(stash) }
                        }
                        .controlSize(.small)

                        Button("弹出 (Pop)") {
                            Task { await appState.popStash(stash) }
                        }
                        .buttonStyle(.borderedProminent)
                        .controlSize(.small)

                        Button(role: .destructive) {
                            stashPendingDrop = stash
                        } label: {
                            Image(systemName: "trash")
                        }
                        .buttonStyle(.bordered)
                        .tint(.red)
                        .controlSize(.small)
                        .help("删除此储藏")
                    }
                    .padding(.horizontal, 12)
                    .padding(.vertical, 8)
                    .background(Color(nsColor: .windowBackgroundColor))

                    Divider()

                    if appState.selectedStashDiffs.isEmpty {
                        ContentUnavailableView(
                            "暂无可预览差异",
                            systemImage: "doc.text",
                            description: Text("该储藏可能为空或仅包含二进制变更。")
                        )
                        .background(Color(nsColor: .textBackgroundColor))
                    } else {
                        let diffs = appState.selectedStashDiffs
                        let totalAdd = diffs.reduce(0) { $0 + $1.totalAdditions }
                        let totalDel = diffs.reduce(0) { $0 + $1.totalDeletions }

                        HStack(spacing: 10) {
                            Image(systemName: "doc.on.doc")
                                .font(.system(size: 11))
                                .foregroundStyle(.secondary)
                            Picker("文件过滤", selection: $filePath) {
                                Text("全部改动文件 (\(diffs.count))").tag("")
                                ForEach(diffs) { diff in
                                    Text("\(diff.filePath)  (+\(diff.totalAdditions) -\(diff.totalDeletions))").tag(diff.filePath)
                                }
                            }
                            .labelsHidden()
                            .frame(maxWidth: 380)
                            .onChange(of: stash.hash) { filePath = "" }

                            Spacer()

                            HStack(spacing: 4) {
                                if totalAdd > 0 { Text("+\(totalAdd)").foregroundStyle(.green) }
                                if totalDel > 0 { Text("-\(totalDel)").foregroundStyle(.red) }
                            }
                            .font(.system(size: 11, weight: .semibold, design: .monospaced))
                            .monospacedDigit()
                            .padding(.horizontal, 7)
                            .padding(.vertical, 2)
                            .background(Color.primary.opacity(0.05), in: Capsule())
                        }
                        .padding(.horizontal, 12)
                        .padding(.vertical, 7)
                        .background(Color(nsColor: .controlBackgroundColor))

                        Divider()

                        ScrollView {
                            LazyVStack(alignment: .leading, spacing: 14) {
                                ForEach(diffs.filter { filePath.isEmpty || $0.filePath == filePath }) { file in
                                    StashFilePreview(
                                        diff: file,
                                        mode: appState.preferences.diffViewMode,
                                        wrapLines: appState.preferences.wrapDiffLines,
                                        showWhitespace: appState.preferences.showWhitespace,
                                        fontName: appState.preferences.diffFontName,
                                        fontSize: appState.preferences.diffFontSize
                                    )
                                }
                            }
                            .padding(12)
                        }
                        .background(Color(nsColor: .textBackgroundColor))
                    }
                } else {
                    ContentUnavailableView(
                        "选择一个储藏条目",
                        systemImage: "tray.full",
                        description: Text("点击左侧储藏记录查看保存的代码变更内容。")
                    )
                    .background(Color(nsColor: .textBackgroundColor))
                }
            }
            .frame(minWidth: 400)
        }
        .alert(
            "确认删除储藏记录？",
            isPresented: Binding(
                get: { stashPendingDrop != nil },
                set: { if !$0 { stashPendingDrop = nil } }
            ),
            presenting: stashPendingDrop
        ) { stash in
            Button("取消", role: .cancel) {}
            Button("永久删除", role: .destructive) {
                Task { await appState.dropStash(stash) }
                stashPendingDrop = nil
            }
        } message: { stash in
            Text("确定要删除 \(stash.id)（\(stash.message)）吗？删除后无法找回。")
        }
    }

    private func stashRow(_ stash: StashEntry) -> some View {
        let isSelected = appState.selectedStash?.id == stash.id
        return VStack(alignment: .leading, spacing: 5) {
            HStack {
                Text(stash.id)
                    .font(.system(size: 11, weight: .bold, design: .monospaced))
                    .foregroundStyle(.blue)
                if !stash.branchName.isEmpty {
                    Text(stash.branchName)
                        .font(.system(size: 10.5, weight: .medium))
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                }
                Spacer()
                GitTime(stash.relativeDate)
                    .font(.system(size: 10.5))
                    .foregroundStyle(.secondary)
            }

            Text(stash.message)
                .font(.system(size: 12.5, weight: isSelected ? .semibold : .regular))
                .foregroundStyle(.primary)
                .lineLimit(2)
        }
        .padding(9)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(
            RoundedRectangle(cornerRadius: 8, style: .continuous)
                .fill(isSelected ? GitLiteTheme.selection : Color(nsColor: .windowBackgroundColor))
        )
        .overlay(
            RoundedRectangle(cornerRadius: 8, style: .continuous)
                .strokeBorder(isSelected ? Color.accentColor.opacity(0.45) : Color.primary.opacity(0.08), lineWidth: 0.75)
        )
        .contentShape(Rectangle())
        .onTapGesture {
            Task { await appState.selectStash(stash) }
        }
        .contextMenu {
            Button("从储藏创建分支…") { Task { await appState.branchFromStash(stash) } }
            Button("应用 (保留储藏)") { Task { await appState.applyStash(stash) } }
            Button("弹出 (应用并移除)") { Task { await appState.popStash(stash) } }
            Divider()
            Button("删除储藏...", role: .destructive) { stashPendingDrop = stash }
        }
    }
}

private struct StashFilePreview: View {
    let diff: FileDiff
    let mode: DiffViewMode
    let wrapLines: Bool
    let showWhitespace: Bool
    let fontName: String
    let fontSize: Int
    @ViewState private var expanded: Bool

    init(diff: FileDiff, mode: DiffViewMode, wrapLines: Bool, showWhitespace: Bool, fontName: String, fontSize: Int) {
        self.diff = diff
        self.mode = mode
        self.wrapLines = wrapLines
        self.showWhitespace = showWhitespace
        self.fontName = fontName
        self.fontSize = fontSize
        _expanded = SwiftUI.State(initialValue: !diff.exceedsPreviewLimit)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Button {
                withAnimation(.easeInOut(duration: 0.14)) {
                    expanded.toggle()
                }
            } label: {
                HStack(spacing: 7) {
                    Image(systemName: expanded ? "chevron.down" : "chevron.right")
                        .font(.system(size: 9.5, weight: .bold))
                        .foregroundStyle(.secondary)
                        .frame(width: 10)
                    Image(systemName: "doc.text")
                        .font(.system(size: 11.5))
                        .foregroundStyle(.secondary)
                    Text(diff.filePath)
                        .font(.system(size: 12, weight: .semibold, design: .monospaced))
                        .foregroundStyle(.primary)
                        .lineLimit(1)
                        .truncationMode(.middle)
                    Spacer()
                    HStack(spacing: 4) {
                        if diff.totalAdditions > 0 { Text("+\(diff.totalAdditions)").foregroundStyle(.green) }
                        if diff.totalDeletions > 0 { Text("-\(diff.totalDeletions)").foregroundStyle(.red) }
                    }
                    .font(.system(size: 11, weight: .semibold, design: .monospaced))
                    .monospacedDigit()
                }
                .padding(.horizontal, 10)
                .padding(.vertical, 6)
                .background(Color(nsColor: .windowBackgroundColor), in: RoundedRectangle(cornerRadius: 7, style: .continuous))
                .overlay(
                    RoundedRectangle(cornerRadius: 7, style: .continuous)
                        .strokeBorder(Color.primary.opacity(0.08), lineWidth: 0.75)
                )
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)

            if expanded {
                if diff.isBinary {
                    Text("二进制文件，无法以文本展示差异")
                        .font(.system(size: 12))
                        .foregroundStyle(.secondary)
                        .padding(.horizontal, 12)
                        .padding(.vertical, 6)
                } else {
                    let ext = (diff.filePath as NSString).pathExtension
                    let inner = LazyVStack(alignment: .leading, spacing: 0) {
                        ForEach(Array(diff.hunks.enumerated()), id: \.element.id) { idx, hunk in
                            if idx > 0 { Color.clear.frame(height: 10) }
                            DiffHunkCardView(
                                hunk: hunk,
                                viewMode: mode,
                                isStaged: false,
                                allowHunkActions: false,
                                wrapLines: wrapLines,
                                fileExtension: ext,
                                showWhitespace: showWhitespace,
                                fontName: fontName,
                                fontSize: fontSize,
                                onStageHunk: {},
                                onUnstageHunk: {},
                                onRequestDiscardHunk: {}
                            )
                        }
                    }
                    if wrapLines {
                        inner
                    } else {
                        ScrollView(.horizontal, showsIndicators: true) {
                            inner.frame(minWidth: 560, alignment: .leading)
                        }
                    }
                }
            }
        }
    }
}
