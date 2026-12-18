import GitLiteCore
import SwiftUI
import UniformTypeIdentifiers

struct MainWindowView: View {
    @Bindable var appState: AppState
    @ViewState private var branchQuery = ""
    @ViewState private var includeRemote = false
    @ViewState private var cursor = 0
    @FocusState private var searchingBranch: Bool
    @ViewState private var showBranchPopover = false
    @ViewState private var isDropTargeted = false

    var body: some View {
        ZStack(alignment: .bottomTrailing) {
            NavigationSplitView {
                sidebarView
                    .navigationSplitViewColumnWidth(min: 225, ideal: 255, max: 340)
            } detail: {
                detailView
            }
            .navigationTitle(windowTitle)
            .toolbar {
                toolbarContent
            }

            // Floating Toast & Activity Pill
            VStack(alignment: .trailing, spacing: 8) {
                if let busy = appState.busyMessage {
                    HStack(spacing: 8) {
                        ProgressView()
                            .controlSize(.small)
                        Text(busy)
                            .font(.system(size: 12, weight: .medium))
                    }
                    .padding(.horizontal, 12)
                    .padding(.vertical, 8)
                    .background(.regularMaterial, in: Capsule())
                    .overlay(Capsule().strokeBorder(Color.primary.opacity(0.12), lineWidth: 0.75))
                    .shadow(color: .black.opacity(0.1), radius: 6, y: 2)
                }

                if let toast = appState.toast {
                    ToastBannerView(toast: toast) {
                        appState.toast = nil
                    }
                    .transition(.move(edge: .bottom).combined(with: .opacity))
                }
            }
            .padding(16)
            .animation(.easeInOut(duration: 0.2), value: appState.toast)
        }
        .frame(minWidth: 960, minHeight: 620)
        .sheet(isPresented: $appState.showPalette) { CommandPalette(state: appState) }
        .sheet(item: $appState.activeInputSheet) { state in
            InputDialogSheet(state: state)
        }
        .sheet(item: $appState.activeTextViewerSheet) { state in
            TextViewerSheet(state: state)
        }
        .sheet(isPresented: $appState.showNewBranchSheet) {
            NewBranchSheet(appState: appState)
        }
        .sheet(isPresented: $appState.showNewTagSheet) {
            NewTagSheet(appState: appState)
        }
        .sheet(isPresented: $appState.showNewStashSheet) {
            NewStashSheet(appState: appState)
        }
    }

    private var windowTitle: String {
        if let repo = appState.activeRepository {
            return repo.name
        }
        return "GitLite — 多仓库总览"
    }

    // MARK: - Sidebar

    private var sidebarView: some View {
        VStack(spacing: 0) {
            // Search & Sort row
            HStack(spacing: 6) {
                HStack(spacing: 6) {
                    Image(systemName: "magnifyingglass")
                        .font(.system(size: 11))
                        .foregroundStyle(.secondary)
                    TextField("过滤仓库...", text: $appState.sidebarSearchQuery)
                        .textFieldStyle(.plain)
                        .font(.system(size: 12))
                    if !appState.sidebarSearchQuery.isEmpty {
                        Button {
                            appState.sidebarSearchQuery = ""
                        } label: {
                            Image(systemName: "xmark.circle.fill")
                                .font(.system(size: 11))
                                .foregroundStyle(.secondary)
                        }
                        .buttonStyle(.plain)
                    }
                }
                .padding(.horizontal, 8)
                .padding(.vertical, 5)
                .background(Color.primary.opacity(0.06), in: RoundedRectangle(cornerRadius: 7, style: .continuous))

                Menu {
                    ForEach(["名称 A-Z", "有改动优先", "最近提交"], id: \.self) { option in
                        Button {
                            appState.preferences.repositoryOrder = option
                            appState.persistState()
                        } label: {
                            if (appState.preferences.repositoryOrder ?? "名称 A-Z") == option {
                                Label(option, systemImage: "checkmark")
                            } else {
                                Text(option)
                            }
                        }
                    }
                } label: {
                    Image(systemName: "arrow.up.arrow.down")
                        .font(.system(size: 11.5))
                        .foregroundStyle((appState.preferences.repositoryOrder ?? "名称 A-Z") == "名称 A-Z" ? .secondary : Color.accentColor)
                        .frame(width: 24, height: 24)
                        .background(Color.primary.opacity(0.05), in: RoundedRectangle(cornerRadius: 6, style: .continuous))
                }
                .menuStyle(.borderlessButton)
                .menuIndicator(.hidden)
                .fixedSize()
                .help("排序方式：\(appState.preferences.repositoryOrder ?? "名称 A-Z")")
            }
            .padding(.horizontal, 10)
            .padding(.top, 8)
            .padding(.bottom, 6)

            List(selection: Binding<SidebarSelection?>(
                get: { appState.selection },
                set: { newSel in
                    guard let newSel else { return }
                    switch newSel {
                    case .overview:
                        appState.selectOverview()
                    case .repository(let path):
                        appState.selectRepository(path: path)
                    }
                }
            )) {
                Section("工作台") {
                    HStack(spacing: 8) {
                        Image(systemName: "square.grid.2x2")
                            .foregroundStyle(.blue)
                        Text("多仓库总览")
                            .font(.system(size: 12.5, weight: .medium))
                        Spacer()
                        if appState.totalDirtyReposCount > 0 {
                            CompactBadge(text: "\(appState.totalDirtyReposCount)", color: .orange)
                        }
                    }
                    .tag(SidebarSelection.overview)
                }

                Section("本地仓库 (\(appState.repositories.count))") {
                    if appState.sidebarFilteredRepositories.isEmpty {
                        Text(appState.repositories.isEmpty ? "暂无仓库，点击下方添加或拖入文件夹" : "无匹配仓库")
                            .font(.system(size: 11.5))
                            .foregroundStyle(.tertiary)
                            .padding(.vertical, 8)
                    } else {
                        let repos = appState.sidebarFilteredRepositories
                        ForEach(repos.filter { $0.isPinned || $0.group == nil }) { repo in
                            sidebarRepoRow(repo).tag(SidebarSelection.repository(repo.path))
                        }
                        let groups = Dictionary(grouping: repos.filter { !$0.isPinned && $0.group != nil }) { $0.group ?? "" }
                        ForEach(groups.keys.sorted(), id: \.self) { group in
                            DisclosureGroup(group) {
                                ForEach(groups[group] ?? []) { repo in
                                    sidebarRepoRow(repo).tag(SidebarSelection.repository(repo.path))
                                }
                            }
                        }
                    }
                }
            }
            .listStyle(.sidebar)

            Divider()

            // Bottom Sidebar Footer
            HStack(spacing: 8) {
                Button {
                    appState.chooseAndAddRepository()
                } label: {
                    Image(systemName: "plus")
                }
                .buttonStyle(.borderless)
                .help("添加本地 Git 仓库 (⌘O)")

                Button {
                    appState.chooseAndScanDirectory()
                } label: {
                    Image(systemName: "folder.badge.gearshape")
                }
                .buttonStyle(.borderless)
                .help("扫描工作目录批量导入 (⌘⇧O)")

                Spacer()

                if appState.isRefreshingAll {
                    ProgressView().controlSize(.mini)
                }

                Button {
                    Task { await appState.refreshAllSummaries() }
                } label: {
                    Image(systemName: "arrow.clockwise")
                }
                .buttonStyle(.borderless)
                .help("刷新全部仓库状态 (⌘⇧R)")
            }
            .padding(.horizontal, 12)
            .padding(.vertical, 8)
        }
        .overlay(
            RoundedRectangle(cornerRadius: 8)
                .strokeBorder(Color.accentColor, style: StrokeStyle(lineWidth: 2, dash: [6]))
                .padding(4)
                .opacity(isDropTargeted ? 1 : 0)
        )
        .onDrop(of: [.fileURL], isTargeted: $isDropTargeted) { providers in
            handleDroppedFolders(providers)
        }
    }

    private func sidebarRepoRow(_ repo: RepositoryItem) -> some View {
        let summary = appState.summaries[repo.path]
        return VStack(alignment: .leading, spacing: 3) {
            HStack(spacing: 5) {
                if repo.isPinned {
                    Image(systemName: "pin.fill")
                        .font(.system(size: 9))
                        .foregroundStyle(.orange)
                }
                if appState.busyOperations[repo.path] != nil { ProgressView().controlSize(.mini) }
                    Text(repo.name)
                    .font(.system(size: 12.5, weight: .medium))
                    .lineLimit(1)
                Spacer(minLength: 4)

                if let summary {
                    if summary.errorMessage != nil {
                        Image(systemName: "exclamationmark.triangle.fill")
                            .font(.system(size: 10))
                            .foregroundStyle(.red)
                    } else {
                        HStack(spacing: 3) {
                            if summary.conflictedCount > 0 {
                                CompactBadge(text: "!\(summary.conflictedCount)", color: GitLiteTheme.warning)
                            }
                            if summary.totalDirtyCount > 0 {
                                CompactBadge(text: "\(summary.totalDirtyCount)", color: .orange)
                            }
                            if summary.ahead > 0 {
                                CompactBadge(text: "↑\(summary.ahead)", color: GitLiteTheme.push)
                            }
                            if summary.behind > 0 {
                                CompactBadge(text: "↓\(summary.behind)", color: GitLiteTheme.pull)
                            }
                        }
                    }
                }
            }

            HStack(spacing: 4) {
                Image(systemName: "arrow.triangle.branch")
                    .font(.system(size: 9))
                    .foregroundStyle(.secondary)
                Text(summary?.branchName ?? "加载中...")
                    .font(.system(size: 10.5))
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
                if let stashCount = summary?.stashCount, stashCount > 0 {
                    Spacer()
                    Label("\(stashCount)", systemImage: "tray")
                        .font(.system(size: 9.5))
                        .monospacedDigit()
                        .foregroundStyle(.secondary)
                }
            }
        }
        .padding(.vertical, 2)
        .contextMenu {
            Button("设置分组…") { appState.editGroup(repo) }
            if summary?.errorMessage != nil {
                Button("重新定位目录…") { appState.relocate(repo) }
            }
            Button("刷新状态") {
                Task {
                    appState.summaries[repo.path] = await appState.gitService.fetchSummary(at: repo.path)
                    if appState.activeRepositoryPath == repo.path {
                        await appState.refreshActiveRepository()
                    }
                }
            }
            Button("获取远程 (Fetch)") {
                Task { await appState.fetchRepo(at: repo.path) }
            }
            Divider()
            Button("在 Finder 中打开") { appState.openInFinder(path: repo.path) }
            Button("在终端中打开") { appState.openInTerminal(path: repo.path) }
            Button("在编辑器中打开") { appState.openInEditor(path: repo.path) }
            Button("复制仓库路径") {
                ExternalToolsService.copyToPasteboard(repo.path)
                appState.showToast(.info, "已复制仓库路径")
            }
            Divider()
            Button(repo.isPinned ? "取消置顶" : "置顶仓库") {
                appState.togglePinRepository(path: repo.path)
            }
            Button("从列表移除", role: .destructive) {
                appState.removeRepository(path: repo.path)
            }
        }
    }

    // MARK: - Detail Workspace

    @ViewBuilder
    private var detailView: some View {
        switch appState.selection {
        case .overview:
            OverviewDashboardView(appState: appState)
        case .repository:
            VStack(spacing: 0) {

                switch appState.activeTab {
                case .changes:
                    WorkingTreeView(appState: appState)
                case .history:
                    CommitHistoryView(appState: appState)
                case .branches:
                    BranchesAndTagsView(appState: appState)
                case .stashes:
                    StashManagerView(appState: appState)
                }
            }
        }
    }

    private var branchButton: some View {
        HStack(spacing: 12) {
            // Quick Branch Switcher Button
            if let summary = appState.activeSummary {
                Button {
                    showBranchPopover.toggle()
                } label: {
                    HStack(spacing: 5) {
                        Image(systemName: "arrow.triangle.branch")
                            .font(.system(size: 11, weight: .semibold))
                            .foregroundStyle(.blue)
                        Text(summary.branchName).frame(maxWidth: 130)
                            .font(.system(size: 12.5, weight: .semibold))
                            .lineLimit(1)
                        Image(systemName: "chevron.down")
                            .font(.system(size: 9, weight: .bold))
                            .foregroundStyle(.secondary)
                    }
                    .padding(.horizontal, 9)
                    .padding(.vertical, 4)
                    .background(Color.primary.opacity(0.06), in: RoundedRectangle(cornerRadius: 6))
                }
                .buttonStyle(.plain)
                .popover(isPresented: $showBranchPopover, arrowEdge: .bottom) {
                    branchQuickSwitchPopover
                }
                .help("快速切换或新建分支")
            } else {
                ProgressView().controlSize(.small).frame(width: 24, height: 20)
            }

        }
    }

    private var branchQuickSwitchPopover: some View {
        let localBranches = appState.branches.filter {
            (includeRemote || !$0.isRemote) && (branchQuery.isEmpty || $0.name.localizedCaseInsensitiveContains(branchQuery))
        }
        return VStack(alignment: .leading, spacing: 8) {
            HStack {
                Text("快速切换分支")
                    .font(.system(size: 13, weight: .semibold))
                Spacer()
                Button {
                    showBranchPopover = false
                    appState.newBranchStartPoint = nil
                    appState.showNewBranchSheet = true
                } label: {
                    Label("新建", systemImage: "plus")
                        .font(.system(size: 11.5))
                }
                .controlSize(.small)
            }

            Divider()

            TextField("搜索分支", text: $branchQuery)
                .focused($searchingBranch)
                .onAppear { cursor = 0; searchingBranch = true }
                .onChange(of: branchQuery) { cursor = 0 }
                .onChange(of: includeRemote) { cursor = 0 }
                .onKeyPress(.upArrow) { cursor = max(0, cursor - 1); return .handled }
                .onKeyPress(.downArrow) { cursor = max(0, min(localBranches.count - 1, cursor + 1)); return .handled }
                .onSubmit {
                    guard localBranches.indices.contains(cursor) else { return }
                    let branch = localBranches[cursor]
                    showBranchPopover = false
                    if !branch.isCurrent { Task { await appState.checkoutBranch(branch) } }
                }
            Toggle("包含远程分支", isOn: $includeRemote)
            ScrollViewReader { proxy in
              ScrollView {
                VStack(alignment: .leading, spacing: 2) {
                    ForEach(localBranches) { branch in
                        Button {
                            showBranchPopover = false
                            if !branch.isCurrent {
                                Task { await appState.checkoutBranch(branch) }
                            }
                        } label: {
                            HStack(spacing: 6) {
                                Image(systemName: branch.isCurrent ? "checkmark" : "arrow.triangle.branch")
                                    .font(.system(size: 11, weight: .semibold))
                                    .foregroundStyle(branch.isCurrent ? .green : .secondary)
                                    .frame(width: 14)
                                Text(branch.name)
                                    .font(.system(size: 12.5, weight: branch.isCurrent ? .semibold : .regular))
                                    .lineLimit(1)
                                Spacer()
                                if branch.ahead > 0 {
                                    Text("↑\(branch.ahead)")
                                        .font(.system(size: 10, design: .monospaced))
                                        .foregroundStyle(.blue)
                                }
                                if branch.behind > 0 {
                                    Text("↓\(branch.behind)")
                                        .font(.system(size: 10, design: .monospaced))
                                        .foregroundStyle(.green)
                                }
                            }
                            .padding(.horizontal, 8)
                            .padding(.vertical, 5)
                            .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                        .background(localBranches.indices.contains(cursor) && branch.id == localBranches[cursor].id ? GitLiteTheme.selection : .clear)
                    }
                }
              }
              .onChange(of: cursor) {
                  if localBranches.indices.contains(cursor) { proxy.scrollTo(localBranches[cursor].id) }
              }
            }
            .frame(maxHeight: 240)
        }
        .padding(12)
        .frame(width: 260)
    }

    // MARK: - Window Toolbar

    @ToolbarContentBuilder
    private var toolbarContent: some ToolbarContent {
        if appState.activeRepositoryPath != nil {
            ToolbarItem(placement: .navigation) { branchButton }
            ToolbarItem(placement: .principal) {
                Picker("页面", selection: $appState.activeTab) {
                    ForEach(RepoTab.allCases) { tab in
                        let count = tab == .changes ? appState.activeSummary?.totalDirtyCount : (tab == .stashes ? appState.activeSummary?.stashCount : nil)
                        Text(tab.rawValue + ((count ?? 0) > 0 ? " \(count ?? 0)" : "")).tag(tab)
                    }
                }.labelsHidden().pickerStyle(.segmented).monospacedDigit().fixedSize()
                    .onChange(of: appState.activeTab) { _, newTab in
                        Task { await appState.loadTabIfNeeded(newTab) }
                    }
            }
            ToolbarItemGroup(placement: .primaryAction) {
                Menu {
                    Button("在 Finder 中打开") { appState.openInFinder() }
                    Button("在终端中打开") { appState.openInTerminal() }
                    ForEach(appState.installedEditors) { tool in
                        Button(tool.name) { appState.openInEditor(tool: tool) }
                    }
                } label: {
                    Image(systemName: "chevron.left.forwardslash.chevron.right")
                } primaryAction: { appState.openInEditor() }
                .help("在默认编辑器中打开")
                Button {
                    Task { await appState.fetchRepo() }
                } label: {
                    Label("获取", systemImage: "arrow.triangle.2.circlepath")
                }
                .help("从远程获取最新引用 (Fetch · ⌘⇧F)")

                Menu {
                    Button("常规拉取 (Pull)") {
                        Task { await appState.pullRepo(rebase: false) }
                    }
                    Button("变基拉取 (Pull --rebase)") {
                        Task { await appState.pullRepo(rebase: true) }
                    }
                } label: {
                    let behind = appState.activeSummary?.behind ?? 0
                    Label(behind > 0 ? "拉取 (↓\(behind))" : "拉取", systemImage: "arrow.down.circle")
                } primaryAction: {
                    Task { await appState.pullRepo() }
                }
                .help("拉取远程更新 (Pull · ⌘⇧L；点箭头可选 Pull --rebase)")

                Menu {
                    let noUpstream = appState.activeSummary?.upstream == nil
                    Button(noUpstream ? "发布分支并推送 (Push -u)" : "常规推送 (Push)") {
                        Task { await appState.pushRepo(forceWithLease: false) }
                    }
                    Button("安全强推 (Push --force-with-lease)") {
                        Task { await appState.pushRepo(forceWithLease: true) }
                    }
                } label: {
                    let ahead = appState.activeSummary?.ahead ?? 0
                    let noUpstream = appState.activeSummary?.upstream == nil
                    Label(
                        noUpstream ? "发布分支" : (ahead > 0 ? "推送 (↑\(ahead))" : "推送"),
                        systemImage: "arrow.up.circle"
                    )
                } primaryAction: {
                    Task { await appState.pushRepo(forceWithLease: false) }
                }
                .help("推送本地提交到远程 (Push · ⌘⇧P；点箭头可选安全强推)")

                Button {
                    Task { await appState.refreshActiveRepository() }
                } label: {
                    Label("刷新", systemImage: "arrow.clockwise")
                }
                .help("刷新当前仓库 (⌘R)")
            }
        }
    }

    private func handleDroppedFolders(_ providers: [NSItemProvider]) -> Bool {
        var accepted = false
        for provider in providers where provider.hasItemConformingToTypeIdentifier(UTType.fileURL.identifier) {
            accepted = true
            provider.loadItem(forTypeIdentifier: UTType.fileURL.identifier, options: nil) { item, _ in
                guard let data = item as? Data,
                      let url = URL(dataRepresentation: data, relativeTo: nil) else { return }
                Task { @MainActor in
                    let isRepo = await appState.gitService.isGitRepository(at: url.path)
                    if isRepo {
                        await appState.addRepository(at: url.path, selectAfterAdd: true)
                    } else {
                        await appState.scanDirectories([url.path], rememberDirectories: false)
                    }
                }
            }
        }
        return accepted
    }
}
