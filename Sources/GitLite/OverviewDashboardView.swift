import GitLiteCore
import SwiftUI

struct OverviewDashboardView: View {
    enum Filter: String, CaseIterable, Identifiable {
        case all = "全部"
        case dirty = "有未提交"
        case ahead = "待推送"
        case behind = "待拉取"
        case stashed = "有储藏"
        case conflict = "有冲突"

        var id: String { rawValue }
    }

    @Bindable var appState: AppState
    @ViewState private var selectedFilter: Filter = .all
    @ViewState private var searchText: String = ""

    private var filteredRepos: [RepositoryItem] {
        appState.allSortedRepositories.filter { repo in
            if !searchText.isEmpty {
                let q = searchText.lowercased()
                let match = repo.name.lowercased().contains(q)
                    || repo.path.lowercased().contains(q)
                    || (appState.summaries[repo.path]?.branchName.lowercased().contains(q) ?? false)
                if !match { return false }
            }
            guard let summary = appState.summaries[repo.path] else {
                return selectedFilter == .all
            }
            switch selectedFilter {
            case .all: return true
            case .dirty: return summary.hasChanges
            case .ahead: return summary.needsPush
            case .behind: return summary.needsPull
            case .stashed: return summary.stashCount > 0
            case .conflict: return summary.conflictedCount > 0
            }
        }
    }

    var body: some View {
        VStack(spacing: 0) {
            // Header
            HStack(spacing: 12) {
                VStack(alignment: .leading, spacing: 2) {
                    Text("多仓库状态总览")
                        .font(.system(size: 18, weight: .bold))
                    Text("一眼掌握所有本地 Git 项目的未提交改动、待推送提交与远端同步状态")
                        .font(.system(size: 12))
                        .foregroundStyle(.secondary)
                }
                Spacer()

                HStack(spacing: 8) {
                    Menu {
                        Button {
                            appState.chooseAndAddRepository()
                        } label: {
                            Label("添加单个仓库…", systemImage: "plus")
                        }
                        Button {
                            appState.chooseAndScanDirectory()
                        } label: {
                            Label("扫描工作目录…", systemImage: "folder.badge.gearshape")
                        }
                    } label: {
                        Label("添加仓库", systemImage: "plus")
                    } primaryAction: {
                        appState.chooseAndAddRepository()
                    }
                    .controlSize(.regular)
                    .fixedSize()
                    .help("添加本地仓库（下拉可批量扫描工作目录）")

                    Menu {
                        Button {
                            Task { await appState.fetchAllRepositories() }
                        } label: {
                            Label("全部获取 (Fetch All)", systemImage: "arrow.triangle.2.circlepath")
                        }
                        Button {
                            Task { await appState.pullAllRepositories() }
                        } label: {
                            Label("安全批量拉取 (Pull All)", systemImage: "arrow.down.to.line")
                        }
                        .disabled(appState.isPullingAll)
                    } label: {
                        Label("批量同步", systemImage: "arrow.down.circle")
                    } primaryAction: {
                        Task { await appState.fetchAllRepositories() }
                    }
                    .disabled(appState.repositories.isEmpty)
                    .controlSize(.regular)
                    .fixedSize()
                    .help("一键全部 Fetch（下拉可选安全批量 Pull）")

                    Button {
                        Task { await appState.refreshAllSummaries() }
                    } label: {
                        Label("全部刷新", systemImage: "arrow.clockwise")
                    }
                    .buttonStyle(.borderedProminent)
                    .disabled(appState.isRefreshingAll || appState.repositories.isEmpty)
                    .controlSize(.regular)
                    .fixedSize()
                }
            }
            .padding(.horizontal, 18)
            .padding(.vertical, 14)
            .background(Color(nsColor: .windowBackgroundColor))

            Divider()

            if appState.repositories.isEmpty {
                emptyOnboardingView
            } else {
                ScrollView {
                    VStack(alignment: .leading, spacing: 16) {
                        // KPI Cards
                        LazyVGrid(columns: [GridItem(.adaptive(minimum: 145), spacing: 12)], spacing: 12) {
                            kpiCard(
                                title: "纳管仓库",
                                value: "\(appState.repositories.count)",
                                icon: "books.vertical.fill",
                                tint: .blue,
                                isSelected: selectedFilter == .all
                            ) { selectedFilter = .all }

                            kpiCard(
                                title: "有未提交改动",
                                value: "\(appState.totalDirtyReposCount)",
                                subtitle: appState.totalDirtyFilesCount > 0 ? "共 \(appState.totalDirtyFilesCount) 个文件" : "全部干净",
                                icon: "pencil.and.outline",
                                tint: .orange,
                                isSelected: selectedFilter == .dirty
                            ) { selectedFilter = .dirty }

                            kpiCard(
                                title: "待推送 (Ahead)",
                                value: "\(appState.totalAheadReposCount)",
                                icon: "arrow.up.circle.fill",
                                tint: .indigo,
                                isSelected: selectedFilter == .ahead
                            ) { selectedFilter = .ahead }

                            kpiCard(
                                title: "待拉取 (Behind)",
                                value: "\(appState.totalBehindReposCount)",
                                icon: "arrow.down.circle.fill",
                                tint: .green,
                                isSelected: selectedFilter == .behind
                            ) { selectedFilter = .behind }

                            kpiCard(
                                title: "储藏",
                                value: "\(appState.totalStashCount)",
                                icon: "tray.full.fill", tint: .secondary,
                                isSelected: selectedFilter == .stashed
                            ) { selectedFilter = .stashed }

                            kpiCard(
                                title: "冲突仓库",
                                value: "\(appState.totalConflictedReposCount)",
                                icon: "exclamationmark.triangle.fill",
                                tint: appState.totalConflictedReposCount > 0 ? .red : .secondary,
                                isSelected: selectedFilter == .conflict
                            ) { selectedFilter = .conflict }
                        }

                        // Filter & Search Bar
                        HStack(spacing: 10) {
                            Picker("", selection: $selectedFilter) {
                                ForEach(Filter.allCases) { f in
                                    Text(f.rawValue).tag(f)
                                }
                            }
                            .pickerStyle(.segmented)
                            .labelsHidden()
                            .frame(maxWidth: 400)

                            Spacer()

                            HStack(spacing: 6) {
                                Image(systemName: "magnifyingglass")
                                    .foregroundStyle(.secondary)
                                    .font(.system(size: 12))
                                TextField("筛选仓库名、路径或分支...", text: $searchText)
                                    .textFieldStyle(.plain)
                                    .font(.system(size: 12))
                            }
                            .padding(.horizontal, 8)
                            .padding(.vertical, 5)
                            .background(Color(nsColor: .windowBackgroundColor), in: RoundedRectangle(cornerRadius: 7))
                            .overlay(RoundedRectangle(cornerRadius: 7).strokeBorder(Color.primary.opacity(0.12), lineWidth: 0.75))
                            .frame(width: 230)
                        }

                        // Repo Status Cards
                        if filteredRepos.isEmpty {
                            ContentUnavailableView(
                                "没有符合当前筛选条件的仓库",
                                systemImage: "checkmark.circle",
                                description: Text("切换到“全部”可查看所有纳管仓库。")
                            )
                            .padding(.top, 40)
                        } else {
                            LazyVStack(spacing: 10) {
                                ForEach(filteredRepos) { repo in
                                    repoOverviewCard(repo)
                                }
                            }
                        }
                    }
                    .padding(18)
                }
                .background(Color(nsColor: .textBackgroundColor))
            }
        }
    }

    private var emptyOnboardingView: some View {
        VStack(spacing: 18) {
            Image(systemName: "arrow.triangle.branch")
                .font(.system(size: 46, weight: .light))
                .foregroundStyle(.blue)
                .padding(18)
                .background(Color.blue.opacity(0.1), in: Circle())

            VStack(spacing: 6) {
                Text("欢迎使用 GitLite")
                    .font(.system(size: 20, weight: .bold))
                Text("添加本地 Git 仓库，或直接扫描你的代码工作目录，一站式掌握所有项目状态。")
                    .font(.system(size: 13))
                    .foregroundStyle(.secondary)
                    .multilineTextAlignment(.center)
                    .frame(maxWidth: 420)
            }

            HStack(spacing: 12) {
                Button {
                    appState.chooseAndScanDirectory()
                } label: {
                    Label("扫描工作目录", systemImage: "folder.badge.gearshape")
                        .padding(.horizontal, 8)
                }
                .buttonStyle(.borderedProminent)
                .controlSize(.large)

                Button {
                    appState.chooseAndAddRepository()
                } label: {
                    Label("添加单个仓库", systemImage: "plus.circle")
                        .padding(.horizontal, 8)
                }
                .buttonStyle(.bordered)
                .controlSize(.large)
            }

            Text("提示：也可以直接将任意文件夹拖放到左侧边栏添加")
                .font(.system(size: 11.5))
                .foregroundStyle(.tertiary)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(Color(nsColor: .textBackgroundColor))
    }

    private func kpiCard(
        title: String,
        value: String,
        subtitle: String? = nil,
        icon: String,
        tint: Color,
        isSelected: Bool,
        action: @escaping () -> Void
    ) -> some View {
        Button(action: action) {
            VStack(alignment: .leading, spacing: 6) {
                HStack {
                    Image(systemName: icon)
                        .foregroundStyle(tint)
                        .font(.system(size: 14))
                    Spacer()
                    if isSelected {
                        Circle()
                            .fill(tint)
                            .frame(width: 6, height: 6)
                    }
                }

                Text(value).monospacedDigit()
                    .font(.system(size: 22, weight: .bold, design: .rounded))
                    .foregroundStyle(.primary)

                HStack(spacing: 4) {
                    Text(title)
                        .font(.system(size: 11.5, weight: .medium))
                        .foregroundStyle(.secondary)
                    if let subtitle {
                        Text("· \(subtitle)")
                            .font(.system(size: 10.5))
                            .foregroundStyle(.tertiary)
                            .lineLimit(1)
                    }
                }
            }
            .padding(12)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(
                RoundedRectangle(cornerRadius: 10, style: .continuous)
                    .fill(Color(nsColor: .windowBackgroundColor))
            )
            .overlay(
                RoundedRectangle(cornerRadius: 10, style: .continuous)
                    .strokeBorder(isSelected ? tint.opacity(0.75) : Color.primary.opacity(0.09), lineWidth: isSelected ? 1.5 : 0.75)
            )
        }
        .buttonStyle(.plain)
    }

    private func repoOverviewCard(_ repo: RepositoryItem) -> some View {
        let summary = appState.summaries[repo.path]
        return HStack(spacing: 14) {
            // Left Info
            VStack(alignment: .leading, spacing: 5) {
                HStack(spacing: 8) {
                    Button {
                        appState.togglePinRepository(path: repo.path)
                    } label: {
                        Image(systemName: repo.isPinned ? "pin.fill" : "pin")
                            .font(.system(size: 11))
                            .foregroundStyle(repo.isPinned ? .orange : .secondary.opacity(0.6))
                    }
                    .buttonStyle(.plain)
                    .help(repo.isPinned ? "取消置顶" : "置顶仓库")

                    if appState.busyOperations[repo.path] != nil { ProgressView().controlSize(.mini) }
                    Text(repo.name)
                        .font(.system(size: 14, weight: .semibold))

                    if let summary {
                        CompactBadge(
                            text: summary.branchName,
                            color: summary.isDetachedHead ? GitLiteTheme.warning : GitLiteTheme.neutral,
                            icon: "arrow.triangle.branch"
                        )

                        if let err = summary.errorMessage {
                            CompactBadge(text: "异常", color: .red, icon: "exclamationmark.triangle")
                                .help(err)
                        } else if summary.isClean && !summary.needsPush && !summary.needsPull {
                            CompactBadge(text: "已同步", color: GitLiteTheme.neutral, icon: "checkmark")
                        } else {
                            if summary.conflictedCount > 0 {
                                CompactBadge(text: "冲突 \(summary.conflictedCount)", color: .pink, icon: "exclamationmark.triangle.fill")
                            }
                            if summary.totalDirtyCount > 0 {
                                CompactBadge(text: "未提交 \(summary.totalDirtyCount)", color: .orange, icon: "circle.fill")
                            }
                            if summary.ahead > 0 {
                                CompactBadge(text: "待推送 ↑\(summary.ahead)", color: GitLiteTheme.push)
                            }
                            if summary.behind > 0 {
                                CompactBadge(text: "待拉取 ↓\(summary.behind)", color: GitLiteTheme.pull)
                            }
                            if summary.stashCount > 0 {
                                CompactBadge(text: "储藏 \(summary.stashCount)", color: GitLiteTheme.neutral, icon: "tray")
                            }
                        }
                    } else {
                        ProgressView().controlSize(.mini)
                    }
                }

                HStack(spacing: 12) {
                    Text(repo.path.abbreviatingHomeDirectory)
                        .font(.system(size: 11, design: .monospaced))
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                        .truncationMode(.middle)

                    if let subject = summary?.lastCommitSubject {
                        Text("最近提交：\(subject)")
                            .font(.system(size: 11))
                            .foregroundStyle(.tertiary)
                            .lineLimit(1)
                    }
                    if let rel = summary?.lastCommitRelativeDate {
                        GitTime(rel)
                            .font(.system(size: 10.5))
                            .foregroundStyle(.tertiary)
                            .lineLimit(1)
                    }
                }
            }

            Spacer(minLength: 10)

            // Inline Quick Actions
            HStack(spacing: 6) {
                if let summary, summary.behind > 0 {
                    Button {
                        Task { await appState.pullRepo(at: repo.path) }
                    } label: {
                        Label("Pull", systemImage: "arrow.down")
                    }
                    .controlSize(.small)
                    .tint(.green)
                }

                if let summary, summary.ahead > 0 {
                    Button {
                        Task { await appState.pushRepo(at: repo.path) }
                    } label: {
                        Label("Push", systemImage: "arrow.up")
                    }
                    .controlSize(.small)
                    .buttonStyle(.borderedProminent)
                }

                Button {
                    Task { await appState.fetchRepo(at: repo.path) }
                } label: {
                    Image(systemName: "arrow.triangle.2.circlepath")
                }
                .controlSize(.small)
                .help("获取远程更新 (Fetch)")

                Button {
                    appState.openInTerminal(path: repo.path)
                } label: {
                    Image(systemName: "terminal")
                }
                .controlSize(.small)
                .help("在终端打开")

                Button {
                    appState.openInFinder(path: repo.path)
                } label: {
                    Image(systemName: "folder")
                }
                .controlSize(.small)
                .help("在 Finder 中打开")

                if summary?.errorMessage != nil {
                    Menu("修复") {
                        Button("重新定位目录…") { appState.relocate(repo) }
                        Button("从列表移除") { appState.removeRepository(path: repo.path) }
                    }.fixedSize()
                }
                Button("管理") {
                    appState.selectRepository(path: repo.path, tab: .changes)
                }
                .buttonStyle(.bordered)
                .controlSize(.small)
            }
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 11)
        .background(Color(nsColor: .windowBackgroundColor), in: RoundedRectangle(cornerRadius: 10, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 10, style: .continuous)
                .strokeBorder(Color.primary.opacity(0.09), lineWidth: 0.75)
        )
        .contentShape(Rectangle())
        .onTapGesture(count: 2) {
            appState.selectRepository(path: repo.path, tab: .changes)
        }
    }
}
