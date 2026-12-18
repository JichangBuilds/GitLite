import AppKit
import Foundation
import GitLiteCore
import Observation
import SwiftUI

public enum SidebarSelection: Hashable {
    case overview
    case repository(String)
}

public enum RepoTab: String, CaseIterable, Identifiable {
    case changes = "变更"
    case history = "历史图"
    case branches = "分支与标签"
    case stashes = "储藏"

    public var id: String { rawValue }

    public var icon: String {
        switch self {
        case .changes: return "doc.badge.ellipsis"
        case .history: return "point.topleft.down.to.point.bottomright.curvepath"
        case .branches: return "arrow.triangle.branch"
        case .stashes: return "tray.full"
        }
    }
}

public struct ToastMessage: Identifiable, Equatable {
    public enum Kind: Equatable {
        case success
        case error
        case info
    }

    public let id = UUID()
    public let kind: Kind
    public let title: String
    public let detail: String?

    public init(kind: Kind, title: String, detail: String? = nil) {
        self.kind = kind
        self.title = title
        self.detail = detail
    }
}

@MainActor
@Observable
public final class AppState {
    // Services
    public private(set) var gitService: GitService
    public private(set) var scanner: RepositoryScanner
    public let store: RepositoryStore

    // Persisted workspace state
    public var repositories: [RepositoryItem] = []
    public var summaries: [String: RepositorySummary] = [:]
    public var preferences: AppPreferences = AppPreferences()

    // Navigation
    public var selection: SidebarSelection = .overview
    public var activeTab: RepoTab = .changes
    public var sidebarSearchQuery: String = ""

    // Active repository working tree state
    public var workingStatus: WorkingTreeStatus?
    var ignoreSpace = false
    var contextLines = 3
    func reloadPreview() async {
        if activeTab == .changes, let selectedFile { await loadDiff(for: selectedFile) }
        if activeTab == .history, let selectedCommitFile { await selectCommitFile(selectedCommitFile) }
    }
    public var selectedFile: FileChange?
    public var selectedFileDiff: FileDiff?
    public var isLoadingDiff: Bool = false
    private struct Draft: Equatable {
        var summary = ""
        var body = ""
        var amend = false
        var request: UUID?
        var filled: [String]?
    }
    private var drafts: [String: Draft] = [:]
    private var draft: Draft {
        get { activeRepositoryPath.flatMap { drafts[$0] } ?? Draft() }
        set { if let path = activeRepositoryPath { drafts[path] = newValue } }
    }
    public var commitSummaryText: String {
        get { draft.summary }
        set { draft.summary = newValue }
    }
    public var commitBodyText: String {
        get { draft.body }
        set { draft.body = newValue }
    }
    public var commitAmend: Bool {
        get { draft.amend }
        set {
            guard let path = activeRepositoryPath, draft.amend != newValue else { return }
            draft.amend = newValue
            draft.request = nil
            if !newValue {
                if draft.filled == [draft.summary, draft.body] {
                    draft.summary = ""
                    draft.body = ""
                }
                draft.filled = nil
                return
            }
            guard draft.summary.isEmpty, draft.body.isEmpty else { return }
            let id = UUID()
            draft.request = id
            Task {
                do {
                    let message = try await gitService.lastMessage(at: path)
                    guard var value = drafts[path], value.request == id,
                          value.summary.isEmpty, value.body.isEmpty else { return }
                    value.summary = message.summary
                    value.body = message.body
                    value.filled = [value.summary, value.body]
                    drafts[path] = value
                } catch {
                    guard drafts[path]?.request == id else { return }
                    drafts[path]?.amend = false
                    if activeRepositoryPath == path { handleError(error) }
                }
            }
        }
    }

    // Active repository history & commit graph state
    public var commits: [CommitInfo] = []
    public var graphRows: [CommitGraphRow] = []
    public var searchMode: HistorySearch = .recent
    public var commitSearchQuery: String = ""
    public var showAllBranchesInGraph: Bool = true
    public var commitLimit: Int = 150
    public var selectedCommit: CommitInfo?
    public var selectedCommitFiles: [CommitFileChange] = []
    public var selectedCommitFile: CommitFileChange?
    public var selectedCommitFileDiff: FileDiff?
    public var isLoadingCommits: Bool = false

    // Branches, Tags, Remotes
    public var branches: [BranchInfo] = []
    public var tags: [TagInfo] = []
    public var remotes: [RemoteInfo] = []

    // Stashes
    public var stashes: [StashEntry] = []
    public var selectedStash: StashEntry?
    public var selectedStashDiffs: [FileDiff] = []

    // External tools
    public var installedTerminals: [ExternalTool] = []
    public var installedEditors: [ExternalTool] = []

    // Activity & Notifications
    public var isRefreshingAll: Bool = false
    public var isPullingAll: Bool = false
    public private(set) var busyOperations: [String: String] = [:]
    public var busyMessage: String? {
        busyOperations[activeRepositoryPath ?? ""] ?? busyOperations.values.first
    }
    private var lastRefresh = Date.distantPast
    private var reads: [String: Task<Void, Never>] = [:]

    private func latest(_ key: String, _ work: @escaping @MainActor () async -> Void) async {
        guard !Task.isCancelled else { return }
        reads[key]?.cancel()
        let task = Task { if !Task.isCancelled { await work() } }
        reads[key] = task
        await task.value
        if !task.isCancelled { reads[key] = nil }
    }

    private func reserve(_ paths: [String], _ message: String) -> Bool {
        guard paths.allSatisfy({ busyOperations[$0] == nil }) else {
            showToast(.info, "仓库正在执行操作，请稍后重试")
            return false
        }
        for path in paths { busyOperations[path] = message }
        return true
    }

    private func release(_ paths: [String]) {
        for path in paths { busyOperations[path] = nil }
    }
    public var toast: ToastMessage?

    // Sheets triggers
    var showPalette = false
    var activeInputSheet: InputDialogState?
    var activeTextViewerSheet: TextViewerSheetState?
    public var showNewBranchSheet: Bool = false
    public var newBranchStartPoint: String?
    public var showNewTagSheet: Bool = false
    public var newTagTargetHash: String = "HEAD"
    public var showNewStashSheet: Bool = false
    public var showScanWorkspaceSheet: Bool = false

    private var loadedTabs: Set<RepoTab> = []
    private var branchesLoaded: Bool = false

    private var toastDismissTask: Task<Void, Never>?
    private var autoFetchTask: Task<Void, Never>?
    private var monitor: RepositoryMonitor?

    private func monitorSelection() {
        monitor?.stop()
        monitor = nil
        guard let path = activeRepositoryPath else { return }
        monitor = RepositoryMonitor(path: path) { [weak self] in
            guard let self, self.activeRepositoryPath == path, self.busyOperations[path] == nil else { return }
            Task { await self.refreshActiveRepository() }
        }
    }

    private var activationObserver: NSObjectProtocol?
    private var searchDebounceTask: Task<Void, Never>?

    public init(
        gitService: GitService = GitService(),
        store: RepositoryStore = RepositoryStore()
    ) {
        self.gitService = gitService
        self.scanner = RepositoryScanner(gitService: gitService)
        self.store = store

        loadInitialState()
        let customGit = preferences.customGitPath.isEmpty
            ? (UserDefaults.standard.string(forKey: "gitBinary") ?? "")
            : preferences.customGitPath
        if !customGit.isEmpty, FileManager.default.isExecutableFile(atPath: customGit) {
            self.gitService = GitService(runner: GitCommandRunner(gitExecutablePath: customGit))
            self.scanner = RepositoryScanner(gitService: self.gitService)
        }
        DisplayPreferences.apply(preferences)
        monitorSelection()
        detectExternalTools()
        setupAppActivationObserver()
        restartAutoFetchLoop()
    }

    // MARK: - Derived Properties

    public var activeRepositoryPath: String? {
        if case .repository(let path) = selection {
            return path
        }
        return nil
    }

    public var activeRepository: RepositoryItem? {
        guard let path = activeRepositoryPath else { return nil }
        return repositories.first { $0.path == path }
    }

    public var activeSummary: RepositorySummary? {
        guard let path = activeRepositoryPath else { return nil }
        return workingStatus?.summary ?? summaries[path]
    }

    public var allSortedRepositories: [RepositoryItem] {
        repositories.sorted { lhs, rhs in
            if lhs.isPinned != rhs.isPinned { return lhs.isPinned }
            let left = summaries[lhs.path], right = summaries[rhs.path]
            switch preferences.repositoryOrder {
            case "有改动优先":
                if (left?.hasChanges ?? false) != (right?.hasChanges ?? false) { return left?.hasChanges == true }
            case "最近提交":
                let x = Int(left?.lastCommitRelativeDate ?? "") ?? 0
                let y = Int(right?.lastCommitRelativeDate ?? "") ?? 0
                if x != y { return x > y }
            default: break
            }
            return lhs.name.localizedStandardCompare(rhs.name) == .orderedAscending
        }
    }

    public var sidebarFilteredRepositories: [RepositoryItem] {
        let q = sidebarSearchQuery.trimmingCharacters(in: .whitespacesAndNewlines)
        return allSortedRepositories.filter {
            q.isEmpty || $0.name.localizedCaseInsensitiveContains(q) ||
            $0.path.localizedCaseInsensitiveContains(q) ||
            (summaries[$0.path]?.branchName.localizedCaseInsensitiveContains(q) ?? false)
        }
    }

    public var totalDirtyReposCount: Int {
        summaries.values.filter(\.hasChanges).count
    }

    public var totalDirtyFilesCount: Int {
        summaries.values.reduce(0) { $0 + $1.totalDirtyCount }
    }

    public var totalAheadReposCount: Int {
        summaries.values.filter(\.needsPush).count
    }

    public var totalBehindReposCount: Int {
        summaries.values.filter(\.needsPull).count
    }

    public var totalConflictedReposCount: Int {
        summaries.values.filter { $0.conflictedCount > 0 }.count
    }

    public var totalStashCount: Int {
        summaries.values.reduce(0) { $0 + $1.stashCount }
    }

    public var menuBarBadgeText: String? {
        guard preferences.showMenuBarBadge else { return nil }
        if totalConflictedReposCount > 0 { return "!" }
        if totalDirtyFilesCount > 0 {
            return "\(totalDirtyFilesCount)"
        }
        let unpushed = summaries.values.reduce(0) { $0 + $1.ahead }
        if unpushed > 0 {
            return "↑\(unpushed)"
        }
        return nil
    }

    public var preferredTerminal: ExternalTool? {
        if let id = preferences.preferredTerminalId,
           let match = installedTerminals.first(where: { $0.id == id }) {
            return match
        }
        return installedTerminals.first
    }

    public var preferredEditor: ExternalTool? {
        if let id = preferences.preferredEditorId,
           let match = installedEditors.first(where: { $0.id == id }) {
            return match
        }
        return installedEditors.first
    }

    // MARK: - Persistence & Lifecycle

    private func loadInitialState() {
        let persisted = store.load()
        self.repositories = persisted.repositories
        var prefs = persisted.preferences
        // One-time compatibility fallback from legacy UserDefaults keys if config.json has default values
        let defaults = UserDefaults.standard
        if prefs.appearanceMode == "auto", let legacyTheme = defaults.string(forKey: "theme"), !legacyTheme.isEmpty {
            prefs.appearanceMode = legacyTheme
        }
        if !prefs.menuBarOnly && defaults.bool(forKey: "menuOnly") {
            prefs.menuBarOnly = true
        }
        if prefs.pullStrategy == "merge", let legacyPull = defaults.string(forKey: "pullStrategy"), !legacyPull.isEmpty {
            prefs.pullStrategy = legacyPull
        }
        if prefs.diffFontName == "系统等宽", let legacyFont = defaults.string(forKey: "diffFont"), !legacyFont.isEmpty {
            prefs.diffFontName = legacyFont
        }
        if prefs.diffFontSize == 12 {
            let legacySize = defaults.integer(forKey: "diffSize")
            if (11...15).contains(legacySize) { prefs.diffFontSize = legacySize }
        }
        if prefs.customGitPath.isEmpty, let legacyGit = defaults.string(forKey: "gitBinary"), !legacyGit.isEmpty {
            prefs.customGitPath = legacyGit
        }
        self.preferences = prefs

        if let lastPath = persisted.lastSelectedRepositoryPath,
           repositories.contains(where: { $0.path == lastPath }) {
            self.selection = .repository(lastPath)
        } else if !repositories.isEmpty {
            self.selection = .overview
        }

        Task {
            if preferences.autoScanOnLaunch && !preferences.watchedScanDirectories.isEmpty {
                await scanDirectories(preferences.watchedScanDirectories, rememberDirectories: false)
            } else { await refreshAllSummaries() }
            if activeRepositoryPath != nil {
                await refreshActiveRepository()
            }
        }
    }

    func setGit(_ raw: String) async throws -> String {
        let value = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        let path = value.isEmpty ? GitCommandRunner.detectGitExecutable() : value
        guard path.hasPrefix("/"), busyOperations.isEmpty else { throw GitError.fileOperationFailed("请在 Git 空闲时输入绝对路径") }
        let runner = GitCommandRunner(gitExecutablePath: path)
        let version = try await runner.runChecked(arguments: ["--version"], in: "/")
        guard version.hasPrefix("git version "), busyOperations.isEmpty else { throw GitError.gitNotFound }
        preferences.customGitPath = value
        UserDefaults.standard.set(value, forKey: "gitBinary")
        persistState()
        gitService = GitService(runner: runner)
        scanner = RepositoryScanner(gitService: gitService)
        await refreshAllSummaries()
        await refreshActiveRepository()
        return version
    }

    public func persistState() {
        let state = PersistedAppState(
            repositories: repositories,
            preferences: preferences,
            lastSelectedRepositoryPath: activeRepositoryPath
        )
        try? store.save(state)
    }

    public func detectExternalTools() {
        installedTerminals = ExternalToolsService.detectTerminals()
        installedEditors = ExternalToolsService.detectEditors()
    }

    private func setupAppActivationObserver() {
        activationObserver = NotificationCenter.default.addObserver(
            forName: NSApplication.didBecomeActiveNotification,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            Task { @MainActor [weak self] in
                guard let self else { return }
                if Date().timeIntervalSince(self.lastRefresh) >= 8 { await self.refreshAllSummaries() }
                if self.activeRepositoryPath != nil {
                    await self.refreshActiveRepository()
                }
            }
        }
    }

    public func restartAutoFetchLoop() {
        autoFetchTask?.cancel()
        let seconds = preferences.autoFetchInterval.rawValue
        guard seconds > 0 else { return }

        autoFetchTask = Task { [weak self] in
            while !Task.isCancelled {
                try? await Task.sleep(for: .seconds(seconds))
                guard !Task.isCancelled, let self else { break }
                guard !self.repositories.isEmpty else { continue }
                let paths = self.repositories.map(\.path).filter { self.busyOperations[$0] == nil }
                guard !paths.isEmpty, self.reserve(paths, "自动获取远程更新…") else { continue }
                _ = await self.scanner.fetchAllRepositories(paths: paths)
                self.release(paths)
                if Date().timeIntervalSince(self.lastRefresh) >= 8 { await self.refreshAllSummaries() }
                if self.activeRepositoryPath != nil {
                    await self.refreshActiveRepository()
                }
            }
        }
    }

    // MARK: - Toast Helpers

    public func showToast(_ kind: ToastMessage.Kind, _ title: String, detail: String? = nil) {
        toastDismissTask?.cancel()
        toast = ToastMessage(kind: kind, title: title, detail: detail)
        let duration: Duration = (kind == .error) ? .seconds(7) : .seconds(3)
        toastDismissTask = Task {
            try? await Task.sleep(for: duration)
            if !Task.isCancelled {
                self.toast = nil
            }
        }
    }

    public func handleError(_ error: Error) {
        if let gitErr = error as? GitError {
            showToast(.error, gitErr.localizedDescription, detail: gitErr.rawDetail)
        } else {
            showToast(.error, error.localizedDescription)
        }
    }

    // MARK: - Repository Management & Scanning

    public func selectRepository(path: String, tab: RepoTab? = nil) {
        selection = .repository(path)
        if let tab {
            activeTab = tab
        }
        persistState()
        clearActiveRepoTransientState()
        Task {
            await refreshActiveRepository()
        }
    }

    public func selectOverview() {
        selection = .overview
        clearActiveRepoTransientState()
        persistState()
        Task {
            await refreshAllSummaries()
        }
    }

    private func clearActiveRepoTransientState() {
        monitorSelection()
        searchDebounceTask?.cancel()
        reads.values.forEach { $0.cancel() }
        reads.removeAll()
        loadedTabs.removeAll()
        branchesLoaded = false
        contextLines = 3
        isLoadingDiff = false
        isLoadingCommits = false
        workingStatus = nil
        selectedFile = nil
        selectedFileDiff = nil
        commits = []
        graphRows = []
        selectedCommit = nil
        selectedCommitFiles = []
        selectedCommitFile = nil
        selectedCommitFileDiff = nil
        branches = []
        tags = []
        remotes = []
        stashes = []
        selectedStash = nil
        selectedStashDiffs = []
        commitSearchQuery = ""
        commitLimit = 150
    }

    public func addRepository(at path: String, selectAfterAdd: Bool = true) async {
        let standardized = URL(fileURLWithPath: path).standardizedFileURL.path
        do {
            let root = try await gitService.repositoryRoot(for: standardized)
            if !repositories.contains(where: { $0.path == root }) {
                repositories.append(RepositoryItem(path: root))
                persistState()
                showToast(.success, "已添加仓库：\(URL(fileURLWithPath: root).lastPathComponent)")
            } else {
                showToast(.info, "该仓库已在列表中")
            }
            let summary = await gitService.fetchSummary(at: root)
            summaries[root] = summary
            if selectAfterAdd {
                selectRepository(path: root)
            }
        } catch {
            showToast(.error, "所选目录不是有效的 Git 仓库", detail: standardized)
        }
    }

    public func removeRepository(path: String) {
        repositories.removeAll { $0.path == path }
        summaries.removeValue(forKey: path)
        drafts[path] = nil
        if activeRepositoryPath == path {
            selection = .overview
            clearActiveRepoTransientState()
        }
        persistState()
    }

    func editGroup(_ repo: RepositoryItem) {
        activeInputSheet = InputDialogState(
            title: "设置仓库分组",
            message: "为 “\(repo.name)” 指定工作区分组名，留空则移出分组。",
            primaryLabel: "分组名称",
            primaryPlaceholder: "例如：公司项目 / 开源工具（留空移出分组）",
            primaryInitial: repo.group ?? "",
            allowEmptyPrimary: true,
            confirmTitle: "保存分组"
        ) { [weak self] name, _ in
            guard let self, let i = self.repositories.firstIndex(where: { $0.id == repo.id }) else { return }
            self.repositories[i].group = name.isEmpty ? nil : name
            self.persistState()
        }
    }

    func relocate(_ repo: RepositoryItem) {
        let panel = NSOpenPanel()
        panel.canChooseDirectories = true
        panel.canChooseFiles = false
        guard panel.runModal() == .OK, let url = panel.url else { return }
        Task {
            do {
                let root = try await gitService.repositoryRoot(for: url.path)
                guard let i = repositories.firstIndex(of: repo), !repositories.contains(where: { $0.path == root && $0.id != repo.id }) else {
                    showToast(.error, "仓库已在列表中")
                    return
                }
                repositories[i].path = root
                repositories[i].name = URL(fileURLWithPath: root).lastPathComponent
                summaries[repo.path] = nil
                if activeRepositoryPath == repo.path { selectRepository(path: root) }
                persistState()
                summaries[root] = await gitService.fetchSummary(at: root)
            } catch { handleError(error) }
        }
    }

    public func togglePinRepository(path: String) {
        if let idx = repositories.firstIndex(where: { $0.path == path }) {
            repositories[idx].isPinned.toggle()
            persistState()
        }
    }

    public func chooseAndAddRepository() {
        let panel = NSOpenPanel()
        panel.title = "选择本地 Git 仓库目录"
        panel.prompt = "添加仓库"
        panel.canChooseFiles = false
        panel.canChooseDirectories = true
        panel.allowsMultipleSelection = true

        if panel.runModal() == .OK {
            let urls = panel.urls
            Task {
                for (index, url) in urls.enumerated() {
                    await addRepository(at: url.path, selectAfterAdd: index == 0)
                }
            }
        }
    }

    public func chooseAndScanDirectory() {
        let panel = NSOpenPanel()
        panel.title = "选择要扫描的工作区父目录"
        panel.prompt = "扫描 Git 仓库"
        panel.canChooseFiles = false
        panel.canChooseDirectories = true
        panel.allowsMultipleSelection = true

        if panel.runModal() == .OK {
            let dirs = panel.urls.map(\.path)
            Task {
                await scanDirectories(dirs, rememberDirectories: true)
            }
        }
    }

    public func scanDirectories(_ directories: [String], rememberDirectories: Bool = true) async {
        let targets = ["scan"]
        guard reserve(targets, "正在扫描工作区 Git 仓库...") else { return }
        defer { release(targets) }

        if rememberDirectories {
            for dir in directories {
                let norm = URL(fileURLWithPath: dir).standardizedFileURL.path
                if !preferences.watchedScanDirectories.contains(norm) {
                    preferences.watchedScanDirectories.append(norm)
                }
            }
            persistState()
        }

        let excluded = Set(preferences.scanExcludeNames.split(separator: ",").map { $0.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty })
        let depth = preferences.scanMaxDepth
        let scannerRef = self.scanner
        let discovered = await Task.detached(priority: .userInitiated) {
            scannerRef.discoverRepositories(in: directories, maxDepth: depth, excluded: excluded)
        }.value

        var newlyAdded = 0
        for repoPath in discovered {
            if !repositories.contains(where: { $0.path == repoPath }) {
                repositories.append(RepositoryItem(path: repoPath))
                newlyAdded += 1
            }
        }
        persistState()
        await refreshAllSummaries()

        if discovered.isEmpty {
            showToast(.info, "未在所选目录（深度 \(depth)）中发现 Git 仓库")
        } else {
            showToast(.success, "扫描完成：发现 \(discovered.count) 个仓库（新增 \(newlyAdded) 个）")
        }
    }

    public func refreshAllSummaries() async {
        guard !repositories.isEmpty else { return }
        guard !isRefreshingAll else { return }
        lastRefresh = Date()
        isRefreshingAll = true
        defer { isRefreshingAll = false }
        let paths = repositories.map(\.path)
        let refreshed = await scanner.refreshSummaries(for: paths)
        for (path, summary) in refreshed {
            summaries[path] = summary
        }
    }

    public func fetchAllRepositories() async {
        guard !repositories.isEmpty else { return }
        let targets = repositories.map(\.path)
        guard reserve(targets, "正在批量获取（Fetch）所有远程仓库...") else { return }
        defer { release(targets) }

        let report = await scanner.fetchAllRepositories(paths: repositories.map(\.path))
        await refreshAllSummaries()
        if activeRepositoryPath != nil {
            await refreshActiveRepository()
        }

        if report.failed.isEmpty {
            showToast(.success, "全部 Fetch 完成（\(report.succeeded)/\(report.total) 个仓库）")
        } else {
            let detail = report.failed.map { "\(URL(fileURLWithPath: $0.path).lastPathComponent): \($0.error)" }.joined(separator: "\n")
            showToast(.error, "批量 Fetch 完成：\(report.succeeded) 成功，\(report.failed.count) 失败", detail: detail)
        }
    }

    func confirm(_ title: String, _ detail: String) -> Bool {
        let dialog = NSAlert()
        dialog.alertStyle = .warning
        dialog.messageText = title
        dialog.informativeText = detail
        dialog.addButton(withTitle: "取消")
        dialog.addButton(withTitle: "确认").hasDestructiveAction = true
        return dialog.runModal() == .alertSecondButtonReturn
    }

    public func pullAllRepositories() async {
        guard confirm("批量拉取 \(repositories.count) 个仓库？", "仅快进干净且跟踪上游的分支，跳过游离 HEAD 和操作中的仓库。") else { return }
        guard !repositories.isEmpty, !isPullingAll else { return }
        let targets = repositories.map(\.path)
        guard reserve(targets, "正在批量拉取（Pull）所有远程仓库...") else { return }
        isPullingAll = true
        defer {
            isPullingAll = false
            release(targets)
        }

        let report = await scanner.pullAllRepositories(paths: repositories.map(\.path))
        await refreshAllSummaries()
        if activeRepositoryPath != nil {
            await refreshActiveRepository()
        }

        var lines: [String] = []
        lines += report.updated.map { "已更新  \(URL(fileURLWithPath: $0).lastPathComponent)  (\($0.abbreviatingHomeDirectory))" }
        lines += report.current.map { "已最新  \(URL(fileURLWithPath: $0).lastPathComponent)  (\($0.abbreviatingHomeDirectory))" }
        lines += report.skipped.map { "跳过    \(URL(fileURLWithPath: $0.path).lastPathComponent)  —  \($0.error)" }
        lines += report.failed.map { "失败    \(URL(fileURLWithPath: $0.path).lastPathComponent)  —  \($0.error)" }
        activeTextViewerSheet = TextViewerSheetState(
            title: "批量拉取结果报告",
            subtitle: "共处理 \(report.total) 个仓库（仅对干净且跟踪上游的分支执行 Fast-Forward 拉取）",
            badges: [
                .init(text: "已更新 \(report.updated.count)", color: .green),
                .init(text: "已最新 \(report.current.count)", color: GitLiteTheme.neutral),
                .init(text: "跳过 \(report.skipped.count)", color: .orange),
                .init(text: "失败 \(report.failed.count)", color: report.failed.isEmpty ? GitLiteTheme.neutral : .red)
            ],
            content: lines.joined(separator: "\n")
        )
    }

    // MARK: - Active Repository Refresh

    public func refreshActiveRepository() async {
        loadedTabs.removeAll()
        branchesLoaded = false
        await latest("refreshActiveRepository") { await self.readRefreshActiveRepository() }
    }

    public func loadTabIfNeeded(_ tab: RepoTab) async {
        guard activeRepositoryPath != nil else { return }
        if loadedTabs.contains(tab) { return }
        switch tab {
        case .changes:
            await refreshActiveRepository()
        case .history:
            await loadCommits()
            if activeRepositoryPath != nil { loadedTabs.insert(.history) }
        case .branches:
            await loadBranchesTagsAndRemotes()
            if activeRepositoryPath != nil {
                loadedTabs.insert(.branches)
                branchesLoaded = true
            }
        case .stashes:
            await loadStashes()
            if activeRepositoryPath != nil { loadedTabs.insert(.stashes) }
        }
    }

    static func retainedFile(_ current: FileChange?, in files: [FileChange]) -> FileChange? {
        guard let current else { return files.first }
        return files.first { $0.id == current.id } ?? files.first { $0.path == current.path } ?? files.first
    }

    private func readRefreshActiveRepository() async {
        guard let repoPath = activeRepositoryPath else { return }

        if activeTab == .branches {
            await loadBranchesTagsAndRemotes()
            if !Task.isCancelled {
                loadedTabs.insert(.branches)
                branchesLoaded = true
            }
        } else if !branchesLoaded, let list = try? await gitService.fetchBranches(at: repoPath), !Task.isCancelled {
            branches = list
            branchesLoaded = true
        }
        guard !Task.isCancelled else { return }
        if activeTab == .history {
            await loadCommits()
            if !Task.isCancelled { loadedTabs.insert(.history) }
        }
        if activeTab == .stashes {
            await loadStashes()
            if !Task.isCancelled { loadedTabs.insert(.stashes) }
        }
        guard !Task.isCancelled else { return }
        do {
            let status = try await gitService.fetchStatus(at: repoPath)
            guard !Task.isCancelled, activeRepositoryPath == repoPath else { return }
            self.workingStatus = status
            self.summaries[repoPath] = status.summary
            loadedTabs.insert(.changes)

            guard activeTab == .changes else { return }
            // Keep selectedFile valid or pick first available change
            let allFiles = status.conflicted + status.staged + status.unstaged
            if let updated = Self.retainedFile(selectedFile, in: allFiles) {
                await loadDiff(for: updated)
            } else {
                self.selectedFile = nil
                self.selectedFileDiff = nil
            }
        } catch {
            guard !Task.isCancelled else { return }
            workingStatus = nil
            selectedFile = nil
            selectedFileDiff = nil
            summaries[repoPath] = RepositorySummary(path: repoPath, branchName: "-", errorMessage: error.localizedDescription)
        }

    }

    public func loadDiff(for file: FileChange) async {
        await latest("loadDiff") { await self.readLoadDiff(for: file) }
    }

    private func readLoadDiff(for file: FileChange) async {
        guard let repoPath = activeRepositoryPath else { return }
        if selectedFile?.path != file.path { contextLines = 3 }
        if selectedFile?.id != file.id { selectedFileDiff = nil }
        selectedFile = file
        isLoadingDiff = selectedFileDiff == nil
        defer { if !Task.isCancelled { isLoadingDiff = false } }
        do {
            let diff = try await gitService.fetchDiff(at: repoPath, file: file, ignoreSpace: ignoreSpace, context: contextLines)
            if !Task.isCancelled, selectedFile?.id == file.id {
                selectedFileDiff = diff
            }
        } catch {
            guard !Task.isCancelled else { return }
            if !Task.isCancelled, selectedFile?.id == file.id {
                selectedFileDiff = nil
            }
            handleError(error)
        }
    }

    // MARK: - Working Tree & Hunk Actions

    func applyFiles(_ files: [FileChange], discard: Bool = false) async {
        guard let path = activeRepositoryPath, let first = files.first,
              files.allSatisfy({ $0.isStaged == first.isStaged && !$0.isConflicted }) else { return }
        if discard {
            let newCount = files.filter(\.isUntracked).count
            guard !first.isStaged, confirm("丢弃 \(files.count) 个文件的改动？",
                "还原 \(files.count - newCount) 个已跟踪文件，将 \(newCount) 个未跟踪文件移入废纸篓。\n" + files.prefix(8).map(\.path).joined(separator: "\n")) else { return }
        }
        await runGitAction(path, "正在处理文件…") {
            if discard {
                let current = try await self.gitService.fetchStatus(at: path)
                guard Set(files).isSubset(of: Set(current.unstaged)) else {
                    throw GitError.fileOperationFailed("文件状态有变化，请重新选择")
                }
                for file in files { try await self.gitService.discardFile(at: path, file: file) }
            } else {
                try await self.gitService.changeIndex(at: path, files: files, stage: !first.isStaged)
            }
            await self.refreshActiveRepository()
        }
    }

    public func stageFile(_ file: FileChange) async {
        guard let repoPath = activeRepositoryPath else { return }
        await runGitAction(repoPath, "正在暂存 \(file.fileName)...") {
            try await self.gitService.stageFile(at: repoPath, path: file.path)
            await self.refreshActiveRepository()
        }
    }

    public func stageAll() async {
        guard let repoPath = activeRepositoryPath else { return }
        await runGitAction(repoPath, "正在暂存全部变更...") {
            try await self.gitService.stageAll(at: repoPath)
            await self.refreshActiveRepository()
        }
    }

    public func unstageFile(_ file: FileChange) async {
        guard let repoPath = activeRepositoryPath else { return }
        await runGitAction(repoPath, "正在取消暂存 \(file.fileName)...") {
            try await self.gitService.changeIndex(at: repoPath, files: [file], stage: false)
            await self.refreshActiveRepository()
        }
    }

    public func unstageAll() async {
        guard let repoPath = activeRepositoryPath else { return }
        await runGitAction(repoPath, "正在取消全部暂存...") {
            try await self.gitService.unstageAll(at: repoPath)
            await self.refreshActiveRepository()
        }
    }

    public func discardFile(_ file: FileChange) async {
        guard let repoPath = activeRepositoryPath else { return }
        await runGitAction(repoPath, "正在丢弃变更 \(file.fileName)...") {
            try await self.gitService.discardFile(at: repoPath, file: file)
            await self.refreshActiveRepository()
            self.showToast(.info, "已丢弃 \(file.fileName) 的变更")
        }
    }

    func applyLines(_ diff: FileDiff, _ hunk: DiffHunk, _ ids: Set<Int>, _ action: GitService.LineAction) async {
        guard let path = activeRepositoryPath, selectedFileDiff == diff, diff.filePath == selectedFile?.path,
              !ignoreSpace, (action == .unstage) == selectedFile?.isStaged else { return }
        if action == .discard && !confirm("丢弃所选行？", diff.filePath + " 中的所选改动将无法恢复。") { return }
        await runGitAction(path, "应用所选行…") {
            try await self.gitService.applyLines(at: path, diff: diff, hunk: hunk, ids: ids, action: action)
            await self.refreshActiveRepository()
        }
    }

    public func stageHunk(_ hunk: DiffHunk) async {
        guard let repoPath = activeRepositoryPath, let fileDiff = selectedFileDiff,
              !ignoreSpace, fileDiff.hunks.contains(hunk), fileDiff.filePath == selectedFile?.path else { return }
        await runGitAction(repoPath, "正在暂存代码块...") {
            try await self.gitService.stageHunk(at: repoPath, fileDiff: fileDiff, hunk: hunk)
            await self.refreshActiveRepository()
        }
    }

    public func unstageHunk(_ hunk: DiffHunk) async {
        guard let repoPath = activeRepositoryPath, let fileDiff = selectedFileDiff,
              !ignoreSpace, fileDiff.hunks.contains(hunk), fileDiff.filePath == selectedFile?.path else { return }
        await runGitAction(repoPath, "正在取消暂存代码块...") {
            try await self.gitService.unstageHunk(at: repoPath, fileDiff: fileDiff, hunk: hunk)
            await self.refreshActiveRepository()
        }
    }

    public func discardHunk(_ hunk: DiffHunk) async {
        guard let repoPath = activeRepositoryPath, let fileDiff = selectedFileDiff,
              !ignoreSpace, fileDiff.hunks.contains(hunk), fileDiff.filePath == selectedFile?.path else { return }
        await runGitAction(repoPath, "正在丢弃代码块...") {
            try await self.gitService.discardHunk(at: repoPath, fileDiff: fileDiff, hunk: hunk)
            await self.refreshActiveRepository()
            self.showToast(.info, "已丢弃所选代码块改动")
        }
    }

    public func performCommit(stageAllFirst: Bool = false, push: Bool = false) async {
        guard let repoPath = activeRepositoryPath else { return }
        let summaryLine = commitSummaryText.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !summaryLine.isEmpty else {
            showToast(.error, "请先填写提交说明")
            return
        }
        let body = commitBodyText.trimmingCharacters(in: .whitespacesAndNewlines)
        let fullMessage = body.isEmpty ? summaryLine : "\(summaryLine)\n\n\(body)"
        let submitted = draft
        let isAmend = commitAmend

        await runGitAction(repoPath, isAmend ? "正在修正上次提交..." : "正在提交变更...") {
            if stageAllFirst {
                try await self.gitService.stageAll(at: repoPath)
            }
            _ = try await self.gitService.commit(at: repoPath, message: fullMessage, amend: isAmend)
            if self.drafts[repoPath] == submitted { self.drafts[repoPath] = nil }
            await self.refreshActiveRepository()
            if push {
                await self.pushAfterCommit(repoPath)
                return
            }
            self.showToast(.success, isAmend ? "已修正上次提交" : "提交成功：\(summaryLine)")
        }
    }

    private func pushAfterCommit(_ path: String) async {
        do {
            let status = try await gitService.fetchStatus(at: path)
            try await gitService.push(at: path, setUpstream: status.summary.upstream == nil)
            summaries[path] = await gitService.fetchSummary(at: path)
            if activeRepositoryPath == path { await refreshActiveRepository() }
            showToast(.success, "提交并推送成功")
        } catch {
            showToast(.error, "本地已提交，推送失败，请勿重复提交", detail: error.localizedDescription)
        }
    }

    func undoCommit() async {
        guard let path = activeRepositoryPath, let summary = activeSummary,
              !summary.hasSpecialOperation, !summary.isDetachedHead,
              confirm("撤回 \(summary.lastCommitHash ?? "HEAD")？", "软重置会保留暂存内容并替换当前草稿。若已推送，远程仍保留此提交。") else { return }
        await runGitAction(path, "正在撤回…") {
            let current = try await self.gitService.fetchStatus(at: path).summary
            guard current.lastCommitHash == summary.lastCommitHash, current.branchName == summary.branchName else {
                throw GitError.fileOperationFailed("分支已变化，请刷新重试")
            }
            let message = try await self.gitService.undoLast(at: path)
            self.drafts[path] = Draft(summary: message.summary, body: message.body)
            await self.refreshActiveRepository()
        }
    }

    func resolve(_ file: FileChange, ours: Bool) async {
        guard let path = activeRepositoryPath,
              confirm("采用\(ours ? "当前" : "传入")版本并暂存？", "将覆盖 \(file.path) 的手动编辑。变基期间 ours 是变基目标，theirs 是正在重放的提交。") else { return }
        await runGitAction(path, "正在解决冲突…") {
            try await self.gitService.resolve(at: path, file: file, ours: ours)
            await self.refreshActiveRepository()
        }
    }

    func finishConflict(merge: Bool) async {
        guard let path = activeRepositoryPath else { return }
        await runGitAction(path, "正在继续…") {
            let args = merge ? ["commit", "--no-edit"] : ["-c", "core.editor=true", "cherry-pick", "--continue"]
            try await self.gitService.runner.runChecked(arguments: args, in: path)
            await self.refreshActiveRepository()
        }
    }

    func ignore(_ pattern: String) async {
        guard let path = activeRepositoryPath, confirm("添加到 .gitignore？", pattern + "\n已跟踪的文件仍会继续跟踪。") else { return }
        await runGitAction(path, "写入忽略规则…") {
            try self.gitService.ignore(at: path, pattern: pattern)
            await self.refreshActiveRepository()
        }
    }

    /// Quick commit directly from MenuBar popover for any repo path.
    public func quickCommit(at repoPath: String, message: String, push: Bool = false) async -> Bool {
        let trimmed = message.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else {
            showToast(.error, "请输入提交说明")
            return false
        }
        let targets = [repoPath]
        guard reserve(targets, "正在快速提交...") else { return false }
        defer { release(targets) }
        do {
            try await gitService.stageAll(at: repoPath)
            _ = try await gitService.commit(at: repoPath, message: trimmed)
            summaries[repoPath] = await gitService.fetchSummary(at: repoPath)
            if activeRepositoryPath == repoPath {
                await refreshActiveRepository()
            }
            if push { await pushAfterCommit(repoPath); return true }
            showToast(.success, "已快速提交到 \(URL(fileURLWithPath: repoPath).lastPathComponent)")
            return true
        } catch {
            handleError(error)
            return false
        }
    }

    // MARK: - Remote Sync (Fetch / Pull / Push)

    public func fetchRepo(at path: String? = nil) async {
        guard let repoPath = path ?? activeRepositoryPath else { return }
        await runGitAction(repoPath, "正在获取远程更新 (Fetch)...") {
            try await self.gitService.fetch(at: repoPath, prune: true)
            self.summaries[repoPath] = await self.gitService.fetchSummary(at: repoPath)
            if self.activeRepositoryPath == repoPath {
                await self.refreshActiveRepository()
            }
            self.showToast(.success, "Fetch 完成")
        }
    }

    public func pullRepo(at path: String? = nil, rebase explicit: Bool? = nil) async {
        guard let repoPath = path ?? activeRepositoryPath else { return }
        let strategy = preferences.pullStrategy
        let rebase = explicit ?? (strategy == "rebase")
        let ff = explicit == nil && strategy == "ff"
        await runGitAction(repoPath, rebase ? "正在变基拉取 (Pull --rebase)..." : "正在拉取远程更新 (Pull)...") {
            try await self.gitService.pull(at: repoPath, rebase: rebase, ffOnly: ff)
            self.summaries[repoPath] = await self.gitService.fetchSummary(at: repoPath)
            if self.activeRepositoryPath == repoPath {
                await self.refreshActiveRepository()
            }
            self.showToast(.success, "拉取完成")
        }
    }

    public func pushRepo(at path: String? = nil, forceWithLease: Bool = false) async {
        guard let repoPath = path ?? activeRepositoryPath else { return }
        if forceWithLease && !confirm("强制推送 \(summaries[repoPath]?.branchName ?? "当前分支")？", "\(repoPath)\n即使使用 lease 保护，仍可能覆盖远程引用并丢失提交。") { return }
        let needsUpstream = (summaries[repoPath]?.upstream == nil)
        await runGitAction(repoPath, "正在推送到远程 (Push)...") {
            try await self.gitService.push(at: repoPath, setUpstream: needsUpstream, forceWithLease: forceWithLease)
            self.summaries[repoPath] = await self.gitService.fetchSummary(at: repoPath)
            if self.activeRepositoryPath == repoPath {
                await self.refreshActiveRepository()
            }
            self.showToast(.success, needsUpstream ? "已发布分支并推送成功" : "推送成功")
        }
    }

    // MARK: - Merge / Rebase Abort & Continue

    public func abortMerge() async {
        guard let repoPath = activeRepositoryPath else { return }
        await runGitAction(repoPath, "正在中止合并...") {
            try await self.gitService.abortMerge(at: repoPath)
            await self.refreshActiveRepository()
            self.showToast(.info, "已中止合并并恢复工作区")
        }
    }

    public func abortRebase() async {
        guard let repoPath = activeRepositoryPath else { return }
        await runGitAction(repoPath, "正在中止变基...") {
            try await self.gitService.abortRebase(at: repoPath)
            await self.refreshActiveRepository()
            self.showToast(.info, "已中止变基")
        }
    }

    public func continueRebase() async {
        guard let repoPath = activeRepositoryPath else { return }
        await runGitAction(repoPath, "正在继续变基...") {
            try await self.gitService.continueRebase(at: repoPath)
            await self.refreshActiveRepository()
            self.showToast(.success, "变基已继续")
        }
    }

    public func abortCherryPick() async {
        guard let repoPath = activeRepositoryPath else { return }
        await runGitAction(repoPath, "正在中止 Cherry-pick...") {
            try await self.gitService.abortCherryPick(at: repoPath)
            await self.refreshActiveRepository()
            self.showToast(.info, "已中止 Cherry-pick")
        }
    }

    // MARK: - History & Commit Graph

    public func loadCommits() async {
        await latest("loadCommits") { await self.readLoadCommits() }
    }

    private func readLoadCommits() async {
        guard let repoPath = activeRepositoryPath else { return }
        isLoadingCommits = true
        defer { if !Task.isCancelled { isLoadingCommits = false } }

        do {
            let list = try await gitService.fetchCommits(
                at: repoPath,
                limit: commitLimit,
                allBranches: showAllBranchesInGraph,
                searchQuery: commitSearchQuery, mode: searchMode
            )
            guard !Task.isCancelled, activeRepositoryPath == repoPath else { return }
            self.commits = list
            self.graphRows = CommitGraphLayout.buildRows(for: list, searching: !commitSearchQuery.isEmpty)

            if let existing = selectedCommit, list.contains(where: { $0.hash == existing.hash }) {
                await selectCommit(existing)
            } else if let first = list.first {
                await selectCommit(first)
            } else {
                selectedCommit = nil
                selectedCommitFiles = []
                selectedCommitFile = nil
                selectedCommitFileDiff = nil
            }
        } catch {
            guard !Task.isCancelled else { return }
            handleError(error)
        }
    }

    public func updateCommitSearchQuery(_ newValue: String) {
        commitLimit = 150
        commitSearchQuery = newValue
        reads["loadCommits"]?.cancel()
        searchDebounceTask?.cancel()
        searchDebounceTask = Task {
            try? await Task.sleep(for: .milliseconds(200))
            guard !Task.isCancelled else { return }
            await loadCommits()
        }
    }

    public func loadMoreCommits() async {
        commitLimit += 150
        await loadCommits()
    }

    public func selectCommit(_ commit: CommitInfo) async {
        await latest("selectCommit") { await self.readSelectCommit(commit) }
    }

    private func readSelectCommit(_ commit: CommitInfo) async {
        guard let repoPath = activeRepositoryPath else { return }
        let previous = selectedCommit?.hash == commit.hash ? selectedCommitFile : nil
        selectedCommit = commit
        if previous == nil {
            selectedCommitFiles = []
            selectedCommitFile = nil
            selectedCommitFileDiff = nil
        }

        do {
            let files = try await gitService.fetchCommitFiles(at: repoPath, hash: commit.hash)
            guard !Task.isCancelled, selectedCommit?.hash == commit.hash else { return }
            self.selectedCommitFiles = files
            if let file = files.first(where: { $0.id == previous?.id }) ?? files.first {
                await selectCommitFile(file)
            } else {
                selectedCommitFile = nil
                selectedCommitFileDiff = nil
            }
        } catch {
            guard !Task.isCancelled else { return }
            handleError(error)
        }
    }

    public func selectCommitFile(_ file: CommitFileChange) async {
        await latest("selectCommitFile") { await self.readSelectCommitFile(file) }
    }

    private func readSelectCommitFile(_ file: CommitFileChange) async {
        guard let repoPath = activeRepositoryPath, let commit = selectedCommit else { return }
        if selectedCommitFile?.path != file.path { contextLines = 3 }
        if selectedCommitFile?.id != file.id { selectedCommitFileDiff = nil }
        selectedCommitFile = file
        do {
            let diff = try await gitService.fetchCommitFileDiff(at: repoPath, hash: commit.hash, filePath: file.path, ignoreSpace: ignoreSpace, context: contextLines)
            if !Task.isCancelled, selectedCommit?.hash == commit.hash && selectedCommitFile?.id == file.id {
                selectedCommitFileDiff = diff
            }
        } catch {
            guard !Task.isCancelled else { return }
            handleError(error)
        }
    }

    public func cherryPickCommit(_ commit: CommitInfo) async {
        guard let repoPath = activeRepositoryPath else { return }
        guard confirm("应用 \(commit.shortHash) 到当前分支？", repoPath) else { return }
        await runGitAction(repoPath, "正在 Cherry-pick \(commit.shortHash)...") {
            try await self.gitService.cherryPick(at: repoPath, hash: commit.hash)
            await self.refreshActiveRepository()
            self.showToast(.success, "已应用提交 \(commit.shortHash)")
        }
    }

    public func revertCommit(_ commit: CommitInfo) async {
        guard let repoPath = activeRepositoryPath else { return }
        guard confirm("生成撤销 \(commit.shortHash) 的新提交？", repoPath) else { return }
        await runGitAction(repoPath, "正在撤销提交 \(commit.shortHash)...") {
            try await self.gitService.revertCommit(at: repoPath, hash: commit.hash)
            await self.refreshActiveRepository()
            self.showToast(.success, "已生成撤销提交（Revert \(commit.shortHash)）")
        }
    }

    // MARK: - Branches, Tags, Remotes

    public func loadBranchesTagsAndRemotes() async {
        await latest("loadBranchesTagsAndRemotes") { await self.readLoadBranchesTagsAndRemotes() }
    }

    private func readLoadBranchesTagsAndRemotes() async {
        guard let repoPath = activeRepositoryPath else { return }
        do {
            async let bTask = gitService.fetchBranches(at: repoPath)
            async let tTask = gitService.fetchTags(at: repoPath)
            async let rTask = gitService.fetchRemotes(at: repoPath)
            let (b, t, r) = try await (bTask, tTask, rTask)
            guard !Task.isCancelled, activeRepositoryPath == repoPath else { return }
            self.branches = b
            self.tags = t
            self.remotes = r
        } catch {
            guard !Task.isCancelled else { return }
            handleError(error)
        }
    }

    public func checkoutBranch(_ branch: BranchInfo) async {
        guard let repoPath = activeRepositoryPath else { return }
        await runGitAction(repoPath, "正在切换到分支 \(branch.name)...") {
            if branch.isRemote {
                try await self.gitService.checkoutRemoteBranch(at: repoPath, remoteBranch: branch.name)
            } else {
                try await self.gitService.checkoutBranch(at: repoPath, name: branch.name)
            }
            await self.refreshActiveRepository()
            self.showToast(.success, "已切换到分支 \(branch.name)")
        }
    }

    public func createBranch(name: String, startPoint: String?, checkout: Bool) async {
        guard let repoPath = activeRepositoryPath else { return }
        await runGitAction(repoPath, "正在创建分支 \(name)...") {
            try await self.gitService.createBranch(at: repoPath, name: name, startPoint: startPoint, checkout: checkout)
            await self.refreshActiveRepository()
            self.showToast(.success, checkout ? "已创建并切换到分支 \(name)" : "已创建分支 \(name)")
        }
    }

    public func deleteBranch(_ branch: BranchInfo, force: Bool = false) async {
        guard let repoPath = activeRepositoryPath else { return }
        await runGitAction(repoPath, "正在删除分支 \(branch.name)...") {
            try await self.gitService.deleteBranch(at: repoPath, name: branch.name, force: force)
            await self.refreshActiveRepository()
            self.showToast(.info, "已删除分支 \(branch.name)")
        }
    }

    public func mergeBranch(_ branch: BranchInfo) async {
        guard let repoPath = activeRepositoryPath else { return }
        guard confirm("将 \(branch.name) 合并到 \(activeSummary?.branchName ?? "当前分支")？", repoPath) else { return }
        await runGitAction(repoPath, "正在合并分支 \(branch.name)...") {
            try await self.gitService.mergeBranch(at: repoPath, name: branch.name)
            await self.refreshActiveRepository()
            self.showToast(.success, "已成功合并 \(branch.name)")
        }
    }

    public func createTag(name: String, target: String, message: String) async {
        guard let repoPath = activeRepositoryPath else { return }
        await runGitAction(repoPath, "正在创建标签 \(name)...") {
            try await self.gitService.createTag(at: repoPath, name: name, target: target, message: message)
            await self.refreshActiveRepository()
            self.showToast(.success, "已创建标签 \(name)")
        }
    }

    public func deleteTag(_ tag: TagInfo) async {
        guard let repoPath = activeRepositoryPath else { return }
        await runGitAction(repoPath, "正在删除标签 \(tag.name)...") {
            try await self.gitService.deleteTag(at: repoPath, name: tag.name)
            await self.refreshActiveRepository()
            self.showToast(.info, "已删除标签 \(tag.name)")
        }
    }

    // MARK: - Stashes

    public func loadStashes() async {
        await latest("loadStashes") { await self.readLoadStashes() }
    }

    private func readLoadStashes() async {
        guard let repoPath = activeRepositoryPath else { return }
        do {
            let list = try await gitService.fetchStashes(at: repoPath)
            guard !Task.isCancelled, activeRepositoryPath == repoPath else { return }
            self.stashes = list
            if let existing = selectedStash, let updated = list.first(where: { $0.id == existing.id }) {
                await selectStash(updated)
            } else if let first = list.first {
                await selectStash(first)
            } else {
                selectedStash = nil
                selectedStashDiffs = []
            }
        } catch {
            guard !Task.isCancelled else { return }
            handleError(error)
        }
    }

    public func selectStash(_ stash: StashEntry) async {
        await latest("selectStash") { await self.readSelectStash(stash) }
    }

    private func readSelectStash(_ stash: StashEntry) async {
        guard let repoPath = activeRepositoryPath else { return }
        selectedStash = stash
        do {
            let diffs = try await gitService.fetchStashDiffs(at: repoPath, index: stash.index)
            if !Task.isCancelled, selectedStash?.id == stash.id {
                selectedStashDiffs = diffs
            }
        } catch {
            guard !Task.isCancelled else { return }
            handleError(error)
        }
    }

    public func createStash(message: String, includeUntracked: Bool, keepIndex: Bool = false) async {
        guard let repoPath = activeRepositoryPath else { return }
        await runGitAction(repoPath, "正在创建储藏 (Stash)...") {
            try await self.gitService.createStash(at: repoPath, message: message, includeUntracked: includeUntracked, keepIndex: keepIndex)
            await self.refreshActiveRepository()
            self.showToast(.success, "工作区改动已存入储藏")
        }
    }

    func branchFromStash(_ entry: StashEntry) async {
        guard let path = activeRepositoryPath else { return }
        activeInputSheet = InputDialogState(
            title: "从储藏创建分支",
            message: "将基于 \(entry.id) 创建并切换到新分支，应用成功后自动移除此储藏。",
            primaryLabel: "新分支名称",
            primaryPlaceholder: "例如：feature/from-stash",
            confirmTitle: "创建并切换"
        ) { [weak self] name, _ in
            guard let self, !name.hasPrefix("-") else {
                self?.showToast(.error, "分支名不能以 - 开头")
                return
            }
            Task {
                await self.runGitAction(path, "正在从储藏创建分支…") {
                    try await self.gitService.validateStash(at: path, entry: entry)
                    try await self.gitService.runner.runChecked(arguments: ["stash", "branch", name, entry.id], in: path)
                    await self.refreshActiveRepository()
                    self.showToast(.success, "已创建并切换到分支 \(name)")
                }
            }
        }
    }

    public func applyStash(_ stash: StashEntry) async {
        guard let repoPath = activeRepositoryPath else { return }
        await runGitAction(repoPath, "正在应用 \(stash.id)...") {
            try await self.gitService.validateStash(at: repoPath, entry: stash)
            try await self.gitService.applyStash(at: repoPath, index: stash.index)
            await self.refreshActiveRepository()
            self.showToast(.success, "已应用储藏 \(stash.id)")
        }
    }

    public func popStash(_ stash: StashEntry) async {
        guard let repoPath = activeRepositoryPath else { return }
        await runGitAction(repoPath, "正在弹出 \(stash.id)...") {
            try await self.gitService.validateStash(at: repoPath, entry: stash)
            try await self.gitService.popStash(at: repoPath, index: stash.index)
            await self.refreshActiveRepository()
            self.showToast(.success, "已弹出并恢复储藏 \(stash.id)")
        }
    }

    public func dropStash(_ stash: StashEntry) async {
        guard let repoPath = activeRepositoryPath else { return }
        await runGitAction(repoPath, "正在删除 \(stash.id)...") {
            try await self.gitService.validateStash(at: repoPath, entry: stash)
            try await self.gitService.dropStash(at: repoPath, index: stash.index)
            await self.refreshActiveRepository()
            self.showToast(.info, "已删除储藏 \(stash.id)")
        }
    }

    // MARK: - External Tool Actions

    public func openInFinder(path: String? = nil, selectFile: Bool = false) {
        guard let target = path ?? activeRepositoryPath else { return }
        ExternalToolsService.openInFinder(path: target, selectFile: selectFile)
    }

    public func openInTerminal(path: String? = nil, tool: ExternalTool? = nil) {
        guard let target = path ?? activeRepositoryPath else { return }
        if let chosen = tool ?? preferredTerminal {
            ExternalToolsService.openInTool(chosen, path: target)
        } else {
            showToast(.error, "未检测到可用的终端应用")
        }
    }

    public func openInEditor(path: String? = nil, tool: ExternalTool? = nil) {
        guard let target = path ?? activeRepositoryPath else { return }
        if let chosen = tool ?? preferredEditor {
            ExternalToolsService.openInTool(chosen, path: target)
        } else {
            showToast(.error, "未检测到可用的编辑器应用")
        }
    }

    // MARK: - Internal Action Wrapper

    func runGitAction(_ path: String, _ message: String, _ work: @escaping () async throws -> Void) async {
        guard reserve([path], message) else { return }
        defer { release([path]) }
        do {
            try await work()
        } catch {
            handleError(error)
            if activeRepositoryPath == path { await refreshActiveRepository() }
        }
        if activeRepositoryPath != path, repositories.contains(where: { $0.path == path }) {
            summaries[path] = await gitService.fetchSummary(at: path)
        }
    }
}
