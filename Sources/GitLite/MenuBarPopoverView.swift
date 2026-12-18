import AppKit
import GitLiteCore
import SwiftUI

struct MenuBarPopoverView: View {
    enum QuickFilter: String, CaseIterable, Identifiable {
        case all = "全部"
        case dirty = "有改动"
        case sync = "待同步"
        var id: String { rawValue }
    }

    @Bindable var appState: AppState
    @Environment(\.openWindow) private var openWindow
    @Environment(\.openSettings) private var openSettings

    @FocusState private var composing: Bool
    @ViewState private var preview = ""
    @ViewState private var showPreviewFiles = false
    @ViewState private var quickCommitRepoPath: String?
    @ViewState private var quickCommitMessage: String = ""
    @ViewState private var expandToastDetail = false

    private var filter: QuickFilter {
        QuickFilter(rawValue: appState.preferences.menuBarFilter) ?? .all
    }

    private func setFilter(_ newFilter: QuickFilter) {
        appState.preferences.menuBarFilter = newFilter.rawValue
        appState.persistState()
    }

    private var filteredRepos: [RepositoryItem] {
        appState.allSortedRepositories.filter { repo in
            guard let s = appState.summaries[repo.path] else { return filter == .all }
            switch filter {
            case .all: return true
            case .dirty: return s.hasChanges
            case .sync: return s.needsPush || s.needsPull
            }
        }
    }

    var body: some View {
        VStack(spacing: 0) {
            // Popover Header
            HStack(spacing: 8) {
                Image(nsImage: DisplayPreferences.menuIcon)
                    .foregroundStyle(.blue)

                VStack(alignment: .leading, spacing: 1) {
                    Text("GitLite")
                        .font(.system(size: 13.5, weight: .bold))
                    Text(statusHeadline)
                        .font(.system(size: 11))
                        .foregroundStyle(.secondary)
                        .monospacedDigit()
                }

                Spacer()

                Button {
                    Task { await appState.fetchAllRepositories() }
                } label: {
                    Image(systemName: "arrow.down.circle")
                        .font(.system(size: 13))
                }
                .buttonStyle(.borderless)
                .disabled(appState.repositories.isEmpty)
                .help("全部 Fetch")

                Button {
                    Task { await appState.refreshAllSummaries() }
                } label: {
                    if appState.isRefreshingAll {
                        ProgressView().controlSize(.mini)
                    } else {
                        Image(systemName: "arrow.clockwise")
                            .font(.system(size: 12.5))
                    }
                }
                .buttonStyle(.borderless)
                .help("刷新所有仓库状态")
            }
            .padding(.horizontal, 12)
            .padding(.vertical, 10)
            .background(Color(nsColor: .windowBackgroundColor))

            if let busy = appState.busyMessage {
                Divider()
                HStack(spacing: 7) {
                    ProgressView().controlSize(.mini)
                    Text(busy)
                        .font(.system(size: 11, weight: .medium))
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                    Spacer()
                }
                .padding(.horizontal, 12)
                .padding(.vertical, 6)
                .background(Color.accentColor.opacity(0.07))
            }

            Divider()

            if !appState.repositories.isEmpty {
                // Quick filter strip
                HStack(spacing: 6) {
                    ForEach(QuickFilter.allCases) { item in
                        let selected = filter == item
                        Button {
                            setFilter(item)
                        } label: {
                            Text(item.rawValue)
                                .font(.system(size: 11, weight: selected ? .semibold : .regular))
                                .foregroundStyle(selected ? .white : .secondary)
                                .padding(.horizontal, 9)
                                .padding(.vertical, 3)
                                .background(
                                    Capsule()
                                        .fill(selected ? Color.accentColor : Color.primary.opacity(0.06))
                                )
                        }
                        .buttonStyle(.plain)
                    }
                    Spacer()
                }
                .padding(.horizontal, 12)
                .padding(.vertical, 7)

                Divider()
            }

            // Repository list
            if appState.repositories.isEmpty {
                VStack(spacing: 10) {
                    Image(systemName: "folder.badge.plus")
                        .font(.system(size: 28))
                        .foregroundStyle(.secondary)
                    Text("尚未添加 Git 仓库")
                        .font(.system(size: 13, weight: .medium))
                    Text("打开主窗口或点击下方按钮扫描本地代码目录。")
                        .font(.system(size: 11.5))
                        .foregroundStyle(.secondary)
                        .multilineTextAlignment(.center)
                    Button("扫描工作目录") {
                        activateAndOpenMainWindow()
                        appState.chooseAndScanDirectory()
                    }
                    .buttonStyle(.borderedProminent)
                    .controlSize(.small)
                }
                .padding(24)
                .frame(maxWidth: .infinity, minHeight: 210)
            } else if filteredRepos.isEmpty {
                VStack(spacing: 8) {
                    Image(systemName: "checkmark.circle.fill")
                        .font(.system(size: 26))
                        .foregroundStyle(.green)
                    Text("当前筛选条件下一切干净")
                        .font(.system(size: 12.5, weight: .medium))
                }
                .frame(maxWidth: .infinity, minHeight: 160)
            } else {
                ScrollView {
                    LazyVStack(spacing: 4) {
                        ForEach(filteredRepos) { repo in
                            menuBarRepoRow(repo)
                        }
                    }
                    .padding(8)
                }
                .frame(maxHeight: 340)
            }

            if let toast = appState.toast {
                Divider()
                VStack(alignment: .leading, spacing: 5) {
                    HStack(spacing: 6) {
                        Image(systemName: toast.kind == .error ? "exclamationmark.triangle.fill" : "checkmark.circle.fill")
                            .foregroundStyle(toast.kind == .error ? .red : .green)
                            .font(.system(size: 11))
                        Text(toast.title)
                            .font(.system(size: 11))
                            .lineLimit(2)
                        Spacer(minLength: 4)
                        if let detail = toast.detail, !detail.isEmpty {
                            Button(expandToastDetail ? "收起" : "详情") {
                                withAnimation(.easeInOut(duration: 0.15)) {
                                    expandToastDetail.toggle()
                                }
                            }
                            .buttonStyle(.bordered)
                            .controlSize(.mini)
                        }
                    }
                    if expandToastDetail, let detail = toast.detail, !detail.isEmpty {
                        ScrollView {
                            Text(detail)
                                .font(.system(size: 10.5, design: .monospaced))
                                .foregroundStyle(.secondary)
                                .frame(maxWidth: .infinity, alignment: .leading)
                                .textSelection(.enabled)
                        }
                        .frame(maxHeight: 80)
                        .padding(6)
                        .background(Color(nsColor: .textBackgroundColor), in: RoundedRectangle(cornerRadius: 5))
                    }
                }
                .padding(.horizontal, 12)
                .padding(.vertical, 7)
                .background((toast.kind == .error ? Color.red : Color.green).opacity(0.08))
                .onChange(of: toast.id) { expandToastDetail = false }
            }

            Divider()

            // Footer controls
            HStack(spacing: 8) {
                Button {
                    activateAndOpenMainWindow()
                } label: {
                    Label("打开主窗口", systemImage: "macwindow")
                        .font(.system(size: 12, weight: .medium))
                }
                .buttonStyle(.borderedProminent)
                .controlSize(.small)

                Button {
                    NSApp.activate(ignoringOtherApps: true)
                    openSettings()
                } label: {
                    Image(systemName: "gearshape")
                }
                .buttonStyle(.bordered)
                .controlSize(.small)
                .help("偏好设置")

                Spacer()

                Button("退出") {
                    NSApp.terminate(nil)
                }
                .buttonStyle(.borderless)
                .font(.system(size: 11.5))
                .foregroundStyle(.secondary)
            }
            .padding(.horizontal, 12)
            .padding(.vertical, 9)
            .background(Color(nsColor: .windowBackgroundColor))
        }
        .frame(width: 388)
    }

    private var statusHeadline: String {
        if appState.repositories.isEmpty {
            return "轻量级 macOS Git 助手"
        }
        var parts = ["\(appState.repositories.count) 个仓库"]
        if appState.totalDirtyReposCount > 0 {
            parts.append("\(appState.totalDirtyReposCount) 有改动")
        }
        if appState.totalAheadReposCount > 0 {
            parts.append("\(appState.totalAheadReposCount) 待推送")
        }
        if appState.totalBehindReposCount > 0 {
            parts.append("\(appState.totalBehindReposCount) 待拉取")
        }
        if parts.count == 1 {
            parts.append("全部干净")
        }
        return parts.joined(separator: " · ")
    }

    private func menuBarRepoRow(_ repo: RepositoryItem) -> some View {
        let summary = appState.summaries[repo.path]
        let isQuickCommitting = quickCommitRepoPath == repo.path
        let trimmedMsg = quickCommitMessage.trimmingCharacters(in: .whitespacesAndNewlines)

        return VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 8) {
                VStack(alignment: .leading, spacing: 3) {
                    HStack(spacing: 5) {
                        if appState.busyOperations[repo.path] != nil {
                            ProgressView().controlSize(.mini)
                        }
                        Text(repo.name)
                            .font(.system(size: 12.5, weight: .semibold))
                            .lineLimit(1)

                        if let summary {
                            Text(summary.branchName)
                                .font(.system(size: 10.5, design: .monospaced))
                                .foregroundStyle(.secondary)
                                .lineLimit(1)
                        }
                    }

                    HStack(spacing: 4) {
                        if let summary {
                            if summary.errorMessage != nil {
                                CompactBadge(text: "异常", color: GitLiteTheme.warning)
                            } else if summary.isClean && !summary.needsPush && !summary.needsPull {
                                CompactBadge(text: "已同步", color: GitLiteTheme.neutral, icon: "checkmark")
                            } else {
                                if summary.conflictedCount > 0 {
                                    CompactBadge(text: "冲突 \(summary.conflictedCount)", color: GitLiteTheme.warning)
                                }
                                if summary.totalDirtyCount > 0 {
                                    CompactBadge(text: "改动 \(summary.totalDirtyCount)", color: .orange)
                                }
                                if summary.ahead > 0 {
                                    CompactBadge(text: "↑\(summary.ahead)", color: GitLiteTheme.push)
                                }
                                if summary.behind > 0 {
                                    CompactBadge(text: "↓\(summary.behind)", color: GitLiteTheme.pull)
                                }
                                if summary.stashCount > 0 {
                                    CompactBadge(text: "储藏 \(summary.stashCount)", color: GitLiteTheme.neutral)
                                }
                            }
                        }
                    }
                }

                Spacer(minLength: 4)

                // Quick action icons
                HStack(spacing: 4) {
                    if let summary, summary.hasChanges {
                        Button {
                            withAnimation(.easeInOut(duration: 0.15)) {
                                if isQuickCommitting {
                                    quickCommitRepoPath = nil
                                } else {
                                    quickCommitRepoPath = repo.path
                                    quickCommitMessage = ""
                                    showPreviewFiles = false
                                }
                            }
                        } label: {
                            Image(systemName: "checkmark.bubble")
                                .font(.system(size: 12))
                                .foregroundStyle(isQuickCommitting ? .blue : .orange)
                        }
                        .buttonStyle(.borderless)
                        .help("快速提交全部改动")
                    }

                    if let summary, summary.behind > 0 {
                        Button {
                            Task { await appState.pullRepo(at: repo.path) }
                        } label: {
                            Image(systemName: "arrow.down.circle.fill")
                                .font(.system(size: 13))
                                .foregroundStyle(GitLiteTheme.pull)
                        }
                        .buttonStyle(.borderless)
                        .help("立即拉取 (Pull)")
                    }

                    if let summary, summary.ahead > 0 {
                        Button {
                            Task { await appState.pushRepo(at: repo.path) }
                        } label: {
                            Image(systemName: "arrow.up.circle.fill")
                                .font(.system(size: 13))
                                .foregroundStyle(GitLiteTheme.push)
                        }
                        .buttonStyle(.borderless)
                        .help("立即推送 (Push)")
                    }

                    Button {
                        appState.openInTerminal(path: repo.path)
                    } label: {
                        Image(systemName: "terminal")
                            .font(.system(size: 11.5))
                            .foregroundStyle(.secondary)
                    }
                    .buttonStyle(.borderless)
                    .help("在终端打开")

                    Button {
                        appState.openInFinder(path: repo.path)
                    } label: {
                        Image(systemName: "folder")
                            .font(.system(size: 11.5))
                            .foregroundStyle(.secondary)
                    }
                    .buttonStyle(.borderless)
                    .help("在 Finder 中打开")
                }
            }
            .contentShape(Rectangle())
            .onTapGesture {
                appState.selectRepository(path: repo.path, tab: .changes)
                activateAndOpenMainWindow()
            }

            if isQuickCommitting {
                VStack(alignment: .leading, spacing: 6) {
                    TextField("快速提交说明（将暂存全部改动）...", text: $quickCommitMessage)
                        .focused($composing)
                        .onAppear { composing = true }
                        .textFieldStyle(.roundedBorder)
                        .font(.system(size: 12))
                        .onSubmit {
                            if !trimmedMsg.isEmpty {
                                submitQuickCommit(for: repo.path)
                            }
                        }

                    HStack(spacing: 6) {
                        Button {
                            withAnimation(.easeInOut(duration: 0.15)) {
                                showPreviewFiles.toggle()
                            }
                        } label: {
                            HStack(spacing: 3) {
                                Image(systemName: showPreviewFiles ? "chevron.down" : "chevron.right")
                                    .font(.system(size: 9, weight: .bold))
                                Text("改动文件")
                                    .font(.system(size: 11))
                            }
                            .foregroundStyle(.secondary)
                        }
                        .buttonStyle(.plain)

                        Spacer()

                        Button("提交并推送") {
                            submitQuickCommit(for: repo.path, push: true)
                        }
                        .buttonStyle(.bordered)
                        .controlSize(.small)
                        .keyboardShortcut(.return, modifiers: [.command, .shift])
                        .disabled(trimmedMsg.isEmpty)

                        Button("提交") {
                            submitQuickCommit(for: repo.path)
                        }
                        .buttonStyle(.borderedProminent)
                        .controlSize(.small)
                        .disabled(trimmedMsg.isEmpty)
                    }

                    if showPreviewFiles {
                        ScrollView {
                            Text(preview)
                                .font(.system(size: 10.5, design: .monospaced))
                                .foregroundStyle(.secondary)
                                .frame(maxWidth: .infinity, alignment: .leading)
                                .textSelection(.enabled)
                        }
                        .frame(maxHeight: 90)
                        .padding(6)
                        .background(Color(nsColor: .textBackgroundColor), in: RoundedRectangle(cornerRadius: 6))
                    }
                }
                .padding(.top, 2)
                .task(id: repo.path) {
                    preview = "加载中…"
                    do {
                        let status = try await appState.gitService.fetchStatus(at: repo.path)
                        guard !Task.isCancelled else { return }
                        preview = Set((status.staged + status.unstaged + status.conflicted).map(\.path))
                            .sorted()
                            .joined(separator: "\n")
                    } catch {
                        preview = error.localizedDescription
                    }
                }
            }
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 8)
        .background(Color(nsColor: .controlBackgroundColor), in: RoundedRectangle(cornerRadius: 8, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 8, style: .continuous)
                .strokeBorder(Color.primary.opacity(0.07), lineWidth: 0.75)
        )
    }

    private func submitQuickCommit(for repoPath: String, push: Bool = false) {
        let msg = quickCommitMessage
        Task {
            let ok = await appState.quickCommit(at: repoPath, message: msg, push: push)
            if ok && quickCommitRepoPath == repoPath && quickCommitMessage == msg {
                quickCommitMessage = ""
                quickCommitRepoPath = nil
                showPreviewFiles = false
            }
        }
    }

    private func activateAndOpenMainWindow() {
        NSApp.activate(ignoringOtherApps: true)
        openWindow(id: "main")
    }
}
