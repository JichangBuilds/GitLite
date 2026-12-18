import GitLiteCore
import SwiftUI

struct CommitHistoryView: View {
    @Bindable var appState: AppState

    @AppStorage("graphAvatar") private var avatar = true
    @AppStorage("graphHash") private var hashVisible = true
    @ViewState private var expandedHash: String?
    private let rowHeight: CGFloat = 32
    private var maxGraphLanes: Int {
        max(1, min(10, appState.graphRows.map(\.laneCount).max() ?? 1))
    }

    var body: some View {
        VStack(spacing: 0) {
            historyToolbar
            HStack(spacing: 8) {
                if appState.commitSearchQuery.isEmpty {
                    Text("分支图").frame(width: CGFloat(maxGraphLanes) * 16 + 18)
                }
                Text("提交信息").frame(maxWidth: .infinity, alignment: .leading)
                Button("作者") { avatar.toggle() }.frame(width: 112, alignment: .trailing).help("切换头像")
                Text("时间").frame(width: 90, alignment: .trailing)
                Button(hashVisible ? "Hash" : "+") { hashVisible.toggle() }
                    .frame(width: hashVisible ? 60 : 12, alignment: .trailing)
            }.font(.caption).buttonStyle(.plain).foregroundStyle(.secondary)
                .padding(.horizontal, 10).padding(.vertical, 5)
            if let count = appState.activeSummary?.totalDirtyCount, count > 0, appState.commitSearchQuery.isEmpty {
                Button {
                    appState.activeTab = .changes
                } label: {
                    HStack {
                        Canvas { context, size in
                            var path = Path()
                            path.move(to: CGPoint(x: 11, y: 19))
                            path.addLine(to: CGPoint(x: 11, y: size.height))
                            context.stroke(path, with: .color(.secondary), style: StrokeStyle(lineWidth: 1.5, dash: [3, 2]))
                            context.stroke(Path(ellipseIn: CGRect(x: 6, y: 9, width: 10, height: 10)), with: .color(.orange), lineWidth: 2)
                        }.frame(width: CGFloat(maxGraphLanes) * 16 + 18, height: 28)
                        Text("未提交的更改 · \(count) 个文件").font(.callout)
                        Spacer()
                    }.padding(.horizontal, 10).contentShape(Rectangle())
                }.buttonStyle(.plain)
            }
            Divider()

            VSplitView {
                commitGraphList
                    .frame(minHeight: 200, idealHeight: 330)

                commitDetailInspector
                    .frame(minHeight: 220, idealHeight: 300)
            }
        }
    }

    private var historyToolbar: some View {
        HStack(spacing: 10) {
            Picker("检索", selection: $appState.searchMode) {
                ForEach(HistorySearch.allCases, id: \.self) { Text($0.rawValue).tag($0) }
            }.labelsHidden().frame(width: 84)
                .help("综合检索最近 600 条，说明、作者和代码检索全部历史")
                .onChange(of: appState.searchMode) { appState.updateCommitSearchQuery(appState.commitSearchQuery) }
            HStack(spacing: 6) {
                Image(systemName: "magnifyingglass")
                    .foregroundStyle(.secondary)
                    .font(.system(size: 12))
                TextField(
                    "搜索提交说明、作者、Hash 或分支标签...",
                    text: Binding(
                        get: { appState.commitSearchQuery },
                        set: { appState.updateCommitSearchQuery($0) }
                    )
                )
                .textFieldStyle(.plain)
                .font(.system(size: 12.5))

                if !appState.commitSearchQuery.isEmpty {
                    Button {
                        appState.updateCommitSearchQuery("")
                    } label: {
                        Image(systemName: "xmark.circle.fill")
                            .foregroundStyle(.secondary)
                            .font(.system(size: 12))
                    }
                    .buttonStyle(.plain)
                }
            }
            .padding(.horizontal, 8)
            .padding(.vertical, 5)
            .background(Color(nsColor: .textBackgroundColor), in: RoundedRectangle(cornerRadius: 7))
            .overlay(
                RoundedRectangle(cornerRadius: 7)
                    .strokeBorder(Color.primary.opacity(0.12), lineWidth: 0.75)
            )
            .frame(maxWidth: 360)

            Picker("", selection: Binding(
                get: { appState.showAllBranchesInGraph },
                set: {
                    appState.showAllBranchesInGraph = $0
                    Task { await appState.loadCommits() }
                }
            )) {
                Text("全部分支").tag(true)
                Text("当前分支").tag(false)
            }
            .pickerStyle(.segmented)
            .labelsHidden()
            .frame(width: 156)

            Spacer()

            if appState.isLoadingCommits {
                ProgressView()
                    .controlSize(.small)
            }

            Text("共 \(appState.commits.count) 条提交")
                .font(.system(size: 11.5))
                .foregroundStyle(.secondary)

            Button {
                Task { await appState.loadCommits() }
            } label: {
                Image(systemName: "arrow.clockwise")
            }
            .buttonStyle(.borderless)
            .help("刷新提交历史")
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 8)
        .background(Color(nsColor: .windowBackgroundColor))
    }

    private var commitGraphList: some View {
        Group {
            if appState.graphRows.isEmpty && !appState.isLoadingCommits {
                ContentUnavailableView(
                    appState.commitSearchQuery.isEmpty ? "暂无提交历史" : "未找到匹配的提交",
                    systemImage: "point.topleft.down.to.point.bottomright.curvepath",
                    description: Text(appState.commitSearchQuery.isEmpty
                        ? "当前仓库还没有提交记录。"
                        : "尝试更换关键词（支持提交说明、作者、短 Hash 或分支名）。")
                )
            } else {
                let graphColumnWidth = CGFloat(maxGraphLanes) * 16 + 18
                KeyboardList(items: appState.commits, selected: appState.selectedCommit, select: { item in Task { await appState.selectCommit(item) } }) {
                    LazyVStack(spacing: 0) {
                        ForEach(appState.graphRows) { row in
                            CommitGraphRowView(
                                state: appState, row: row, query: appState.commitSearchQuery,
                                rowHeight: rowHeight,
                                graphWidth: graphColumnWidth,
                                isSelected: appState.selectedCommit?.hash == row.commit.hash,
                                onSelect: {
                                    Task { await appState.selectCommit(row.commit) }
                                },
                                onCopyHash: {
                                    ExternalToolsService.copyToPasteboard(row.commit.hash)
                                    appState.showToast(.info, "已复制 Hash：\(row.commit.shortHash)")
                                },
                                onCreateBranch: {
                                    appState.newBranchStartPoint = row.commit.hash
                                    appState.showNewBranchSheet = true
                                },
                                onCreateTag: {
                                    appState.newTagTargetHash = row.commit.hash
                                    appState.showNewTagSheet = true
                                },
                                onCherryPick: {
                                    Task { await appState.cherryPickCommit(row.commit) }
                                },
                                onRevert: {
                                    Task { await appState.revertCommit(row.commit) }
                                }
                            )
                        }

                        if appState.commits.count >= appState.commitLimit {
                            Button("加载更多历史提交...") {
                                Task { await appState.loadMoreCommits() }
                            }
                            .buttonStyle(.bordered)
                            .controlSize(.small)
                            .padding(.vertical, 12)
                        }
                    }
                }
                .background(Color(nsColor: .textBackgroundColor))
            }
        }
    }

    @ViewBuilder
    private var commitDetailInspector: some View {
        if let commit = appState.selectedCommit {
            VStack(spacing: 0) {
                // Commit Metadata Header
                VStack(alignment: .leading, spacing: 6) {
                    HStack(alignment: .firstTextBaseline, spacing: 8) {
                        Text(commit.subject)
                            .font(.system(size: 13.5, weight: .semibold))
                            .textSelection(.enabled)
                        Spacer()
                        Button {
                            ExternalToolsService.copyToPasteboard(commit.hash)
                            appState.showToast(.info, "已复制完整 Hash")
                        } label: {
                            HStack(spacing: 4) {
                                Text(commit.shortHash)
                                    .font(.system(size: 11.5, weight: .medium, design: .monospaced))
                                Image(systemName: "doc.on.doc")
                                    .font(.system(size: 10))
                            }
                        }
                        .buttonStyle(.bordered)
                        .controlSize(.small)
                        .help("点击复制完整提交 Hash：\(commit.hash)")
                    }

                    if !commit.body.isEmpty {
                        let expanded = expandedHash == commit.hash
                        HStack(alignment: .top) {
                            if expanded {
                                ScrollView { Text(commit.body).frame(maxWidth: .infinity, alignment: .leading) }
                                    .frame(maxHeight: 160)
                            } else {
                                Text(commit.body).lineLimit(3)
                            }
                            Button(expanded ? "收起" : "展开全部") { expandedHash = expanded ? nil : commit.hash }
                                .buttonStyle(.link)
                        }.font(.system(size: 12)).textSelection(.enabled)
                    }

                    HStack(spacing: 14) {
                        Label("\(commit.authorName) <\(commit.authorEmail)>", systemImage: "person")
                        Label(commit.authorDate.formatted(date: .abbreviated, time: .shortened), systemImage: "clock")
                        if !commit.parentHashes.isEmpty {
                            Label(
                                "父提交: \(commit.parentHashes.map { String($0.prefix(7)) }.joined(separator: ", "))",
                                systemImage: "arrow.turn.up.left"
                            )
                        }
                    }
                    .font(.system(size: 11))
                    .foregroundStyle(.secondary)
                }
                .padding(.horizontal, 12)
                .padding(.vertical, 9)
                .background(Color(nsColor: .windowBackgroundColor))

                Divider()

                // Changed files + Diff
                HSplitView {
                    VStack(alignment: .leading, spacing: 0) {
                        HStack {
                            Text("变更文件 (\(appState.selectedCommitFiles.count))")
                                .font(.system(size: 11, weight: .semibold))
                                .foregroundStyle(.secondary)
                            Spacer()
                        }
                        .padding(.horizontal, 10)
                        .padding(.vertical, 6)
                        .background(Color(nsColor: .controlBackgroundColor))

                        Divider()

                        ScrollView {
                            LazyVStack(spacing: 1) {
                                ForEach(appState.selectedCommitFiles) { file in
                                    let isSel = appState.selectedCommitFile?.id == file.id
                                    HStack(spacing: 6) {
                                        FileStatusBadge(status: file.status)
                                        VStack(alignment: .leading, spacing: 1) {
                                            Text(file.oldPath.map { "\(($0 as NSString).lastPathComponent) → \(file.fileName)" } ?? file.fileName)
                                                .font(.system(size: 11.5, weight: isSel ? .semibold : .regular))
                                                .foregroundStyle(.primary)
                                                .lineLimit(1)
                                            let dir = (file.path as NSString).deletingLastPathComponent
                                            if dir != "/" && dir != "." && !dir.isEmpty {
                                                Text(dir.trimmingCharacters(in: CharacterSet(charactersIn: "/")))
                                                    .font(.system(size: 10))
                                                    .foregroundStyle(.secondary)
                                                    .lineLimit(1)
                                            }
                                        }
                                        Spacer()
                                        if let a = file.additions, let d = file.deletions {
                                            HStack(spacing: 3) {
                                                if a > 0 { Text("+\(a)").foregroundStyle(.green) }
                                                if d > 0 { Text("-\(d)").foregroundStyle(.red) }
                                            }
                                            .font(.system(size: 10, design: .monospaced))
                                        }
                                    }
                                    .padding(.horizontal, 8)
                                    .padding(.vertical, 4)
                                    .background(
                                        RoundedRectangle(cornerRadius: 5)
                                            .fill(isSel ? GitLiteTheme.selection : .clear)
                                            .padding(.horizontal, 4)
                                    )
                                    .contentShape(Rectangle())
                                    .onTapGesture {
                                        Task { await appState.selectCommitFile(file) }
                                    }
                                }
                            }
                            .padding(.vertical, 4)
                        }
                        .background(Color(nsColor: .controlBackgroundColor))
                    }
                    .frame(minWidth: 210, idealWidth: 250, maxWidth: 360)

                    DiffViewerView(appState: appState,
                        fileDiff: appState.selectedCommitFileDiff,
                        fileChange: nil,
                        repoPath: appState.activeRepositoryPath,
                        viewMode: Binding(
                            get: { appState.preferences.diffViewMode },
                            set: {
                                appState.preferences.diffViewMode = $0
                                appState.persistState()
                            }
                        ),
                        allowHunkActions: false
                    )
                    .frame(minWidth: 360)
                }
            }
        } else {
            ContentUnavailableView(
                "选择一条提交查看详情",
                systemImage: "doc.text.magnifyingglass",
                description: Text("点击上方提交历史列表中的任意记录，查看具体改动文件和代码差异。")
            )
        }
    }
}

private struct CommitGraphRowView: View {
    let state: AppState
    @AppStorage("graphAvatar") private var avatar = true
    @AppStorage("graphHash") private var hashVisible = true
    private var refs: [CommitRef] {
        let priorities: [CommitRef.Kind: Int] = [.head: 0, .localBranch: 1, .tag: 2, .remoteBranch: 3]
        return row.commit.refs.sorted { priorities[$0.kind, default: 4] < priorities[$1.kind, default: 4] }
    }

    let row: CommitGraphRow
    let query: String
    private func highlighted(_ value: String) -> Text {
        var text = AttributedString(value)
        if !query.isEmpty, let range = text.range(of: query, options: .caseInsensitive) {
            text[range].backgroundColor = .yellow.opacity(0.36)
        }
        return Text(text)
    }
    let rowHeight: CGFloat
    let graphWidth: CGFloat
    let isSelected: Bool
    let onSelect: () -> Void
    let onCopyHash: () -> Void
    let onCreateBranch: () -> Void
    let onCreateTag: () -> Void
    let onCherryPick: () -> Void
    let onRevert: () -> Void

    @ViewState private var isHovering = false

    var body: some View {
        HStack(spacing: 8) {
            if query.isEmpty && row.laneCount > 0 {
                CommitGraphCellCanvas(row: row, laneSpacing: 16)
                    .frame(width: graphWidth, height: rowHeight)
            }

            // Ref pills + Commit Subject
            HStack(spacing: 5) {
                ForEach(refs.prefix(2)) { ref in
                    RefBadgePill(ref: ref).fixedSize().frame(maxWidth: 106, alignment: .leading).clipped().fixedSize(horizontal: true, vertical: false).help(ref.name)
                }
                if refs.count > 2 {
                    Text("+\(refs.count - 2)").font(.caption).padding(3)
                        .background(.quaternary, in: Capsule()).help(refs.map(\.name).joined(separator: "\n"))
                }
                highlighted(row.commit.subject)
                    .font(.system(size: 12.5, weight: (row.commit.isHead || isSelected) ? .semibold : .regular))
                    .foregroundStyle(.primary)
                    .lineLimit(1)
                    .truncationMode(.tail)
            }
            .frame(maxWidth: .infinity, alignment: .leading)

            HStack(spacing: 4) {
                if avatar {
                    let seed = row.commit.authorEmail.utf8.reduce(0) { ($0 * 31 + Int($1)) % 997 }
                    Text(String(row.commit.authorName.prefix(1)).uppercased()).font(.caption2)
                        .frame(width: 18, height: 18)
                        .background(GitLiteTheme.graphColor(for: seed).opacity(0.22), in: Circle())
                }
                highlighted(row.commit.authorName)
                .font(.system(size: 11.5))
                .foregroundStyle(.secondary)
                .lineLimit(1)
            }.frame(width: 112, alignment: .trailing)

            GitTime(row.commit.relativeDate)
                .font(.system(size: 11))
                .foregroundStyle(.secondary)
                .lineLimit(1)
                .frame(width: 90, alignment: .trailing)

            if hashVisible {
            Button(action: onCopyHash) {
                highlighted(row.commit.shortHash)
                    .font(.system(size: 11, design: .monospaced))
                    .foregroundStyle(.secondary)
            }
            .buttonStyle(.plain)
            .frame(width: 60, alignment: .trailing)
            .help("点击复制提交 Hash")
            } else { Color.clear.frame(width: 12) }
        }
        .padding(.horizontal, 10)
        .frame(height: rowHeight)
        .background(
            isSelected
                ? GitLiteTheme.selection
                : (isHovering ? Color.primary.opacity(0.04) : Color.clear)
        )
        .contentShape(Rectangle())
        .overlay(alignment: .leading) { if isSelected { Color.accentColor.frame(width: 2.5) } }
        .onTapGesture(perform: onSelect)
        .onHover { isHovering = $0 }
        .contextMenu {
            HistoryActions(state: state, commit: row.commit)
            Divider()
            Button("复制完整 Hash", action: onCopyHash)
            Button("复制提交信息") {
                ExternalToolsService.copyToPasteboard(row.commit.subject)
            }
            Divider()
            Button("基于此提交新建分支...", action: onCreateBranch)
            Button("在此提交创建标签...", action: onCreateTag)
            Divider()
            Button("Cherry-pick 到当前分支", action: onCherryPick)
            Button("撤销此提交 (Revert)", action: onRevert)
        }
    }
}

private struct CommitGraphCellCanvas: View {
    let row: CommitGraphRow
    let laneSpacing: CGFloat

    private func laneX(_ lane: Int) -> CGFloat {
        11 + CGFloat(lane) * laneSpacing
    }

    var body: some View {
        Canvas { context, size in
            let midY = size.height / 2
            let strokeStyle = StrokeStyle(lineWidth: 2, lineCap: .round, lineJoin: .round)

            // 1. Pass-through lanes (vertical top -> bottom)
            for item in row.passThroughLanes {
                let x = laneX(item.lane)
                var path = Path()
                path.move(to: CGPoint(x: x, y: 0))
                path.addLine(to: CGPoint(x: x, y: size.height))
                context.stroke(path, with: .color(GitLiteTheme.graphColor(for: item.colorIndex)), style: strokeStyle)
            }

            // 2. Incoming edges (top -> node)
            for edge in row.incomingEdges {
                let startX = laneX(edge.fromLane)
                let endX = laneX(edge.toLane)
                var path = Path()
                path.move(to: CGPoint(x: startX, y: 0))
                if edge.fromLane == edge.toLane {
                    path.addLine(to: CGPoint(x: endX, y: midY))
                } else {
                    path.addCurve(
                        to: CGPoint(x: endX, y: midY),
                        control1: CGPoint(x: startX, y: midY * 0.6),
                        control2: CGPoint(x: endX, y: midY * 0.4)
                    )
                }
                context.stroke(path, with: .color(GitLiteTheme.graphColor(for: edge.colorIndex)), style: strokeStyle)
            }

            // 3. Outgoing edges (node -> bottom)
            for edge in row.outgoingEdges {
                let startX = laneX(edge.fromLane)
                let endX = laneX(edge.toLane)
                var path = Path()
                path.move(to: CGPoint(x: startX, y: midY))
                if edge.fromLane == edge.toLane {
                    path.addLine(to: CGPoint(x: endX, y: size.height))
                } else {
                    path.addCurve(
                        to: CGPoint(x: endX, y: size.height),
                        control1: CGPoint(x: startX, y: midY + (size.height - midY) * 0.55),
                        control2: CGPoint(x: endX, y: midY + (size.height - midY) * 0.45)
                    )
                }
                context.stroke(path, with: .color(GitLiteTheme.graphColor(for: edge.colorIndex)), style: strokeStyle)
            }

            // 4. Commit node dot
            let nodeX = laneX(row.lane)
            let nodeColor = GitLiteTheme.graphColor(for: row.colorIndex)
            let radius: CGFloat = row.commit.isHead ? 5.2 : (row.commit.isMergeCommit ? 4.6 : 4.0)

            if row.commit.isHead {
                let haloRect = CGRect(x: nodeX - 8, y: midY - 8, width: 16, height: 16)
                context.fill(Path(ellipseIn: haloRect), with: .color(nodeColor.opacity(0.24)))
            }

            let dotRect = CGRect(x: nodeX - radius, y: midY - radius, width: radius * 2, height: radius * 2)
            context.stroke(Path(ellipseIn: dotRect), with: .color(Color(nsColor: .textBackgroundColor)), lineWidth: 3)
            context.fill(Path(ellipseIn: dotRect), with: .color(nodeColor))

            if row.commit.isMergeCommit {
                let innerRect = CGRect(x: nodeX - 2, y: midY - 2, width: 4, height: 4)
                context.fill(Path(ellipseIn: innerRect), with: .color(Color(nsColor: .textBackgroundColor)))
            }
        }
    }
}
