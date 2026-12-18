import GitLiteCore
import SwiftUI

struct StashManagerView: View {
    @Bindable var appState: AppState
    @State private var stashPendingDrop: StashEntry?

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
                    KeyboardList(items: appState.stashes, selected: appState.selectedStash, select: { item in Task { await appState.selectStash(item) } }) {
                        LazyVStack(spacing: 4) {
                            ForEach(appState.stashes) { stash in
                                stashRow(stash)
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
                    } else {
                        ScrollView {
                            LazyVStack(alignment: .leading, spacing: 14) {
                                ForEach(appState.selectedStashDiffs) { fileDiff in
                                    VStack(alignment: .leading, spacing: 6) {
                                        HStack(spacing: 8) {
                                            Image(systemName: "doc.text")
                                                .foregroundStyle(.secondary)
                                            Text(fileDiff.filePath)
                                                .font(.system(size: 12.5, weight: .semibold, design: .monospaced))
                                            Spacer()
                                            HStack(spacing: 4) {
                                                if fileDiff.totalAdditions > 0 {
                                                    Text("+\(fileDiff.totalAdditions)").foregroundStyle(.green)
                                                }
                                                if fileDiff.totalDeletions > 0 {
                                                    Text("-\(fileDiff.totalDeletions)").foregroundStyle(.red)
                                                }
                                            }
                                            .font(.system(size: 11, weight: .semibold, design: .monospaced))
                                        }

                                        ForEach(fileDiff.hunks) { hunk in
                                            DiffHunkCardView(
                                                hunk: hunk,
                                                viewMode: appState.preferences.diffViewMode,
                                                isStaged: false,
                                                allowHunkActions: false,
                                                onStageHunk: {},
                                                onUnstageHunk: {},
                                                onRequestDiscardHunk: {}
                                            )
                                        }
                                    }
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
                .strokeBorder(isSelected ? .clear : Color.primary.opacity(0.08), lineWidth: 0.75)
        )
        .contentShape(Rectangle())
        .onTapGesture {
            Task { await appState.selectStash(stash) }
        }
        .contextMenu {
            Button("应用 (保留储藏)") { Task { await appState.applyStash(stash) } }
            Button("弹出 (应用并移除)") { Task { await appState.popStash(stash) } }
            Divider()
            Button("删除储藏...", role: .destructive) { stashPendingDrop = stash }
        }
    }
}
