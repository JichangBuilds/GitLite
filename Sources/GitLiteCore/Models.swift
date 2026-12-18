import Foundation

// MARK: - Repository Configuration & Summary

public struct RepositoryItem: Identifiable, Hashable, Codable, Sendable {
    public let id: UUID
    public var path: String
    public var name: String
    public var addedAt: Date
    public var group: String?
    public var isPinned: Bool

    public init(
        id: UUID = UUID(),
        path: String,
        name: String? = nil,
        addedAt: Date = Date(),
        isPinned: Bool = false
    ) {
        self.id = id
        let normalized = URL(fileURLWithPath: path).standardizedFileURL.path
        self.path = normalized
        self.name = name ?? URL(fileURLWithPath: normalized).lastPathComponent
        self.addedAt = addedAt
        self.isPinned = isPinned
    }
}

public struct RepositorySummary: Identifiable, Hashable, Sendable {
    public var id: String { path }
    public let path: String
    public let name: String
    public var branchName: String
    public var isDetachedHead: Bool
    public var isUnbornBranch: Bool
    public var upstream: String?
    public var ahead: Int
    public var behind: Int
    public var stagedCount: Int
    public var unstagedCount: Int
    public var untrackedCount: Int
    public var conflictedCount: Int
    public var stashCount: Int
    public var isMerging: Bool
    public var isRebasing: Bool
    public var isCherryPicking: Bool
    public var lastCommitSubject: String?
    public var lastCommitRelativeDate: String?
    public var lastCommitHash: String?
    public var lastUpdated: Date
    public var errorMessage: String?

    public init(
        path: String,
        name: String? = nil,
        branchName: String = "HEAD",
        isDetachedHead: Bool = false,
        isUnbornBranch: Bool = false,
        upstream: String? = nil,
        ahead: Int = 0,
        behind: Int = 0,
        stagedCount: Int = 0,
        unstagedCount: Int = 0,
        untrackedCount: Int = 0,
        conflictedCount: Int = 0,
        stashCount: Int = 0,
        isMerging: Bool = false,
        isRebasing: Bool = false,
        isCherryPicking: Bool = false,
        lastCommitSubject: String? = nil,
        lastCommitRelativeDate: String? = nil,
        lastCommitHash: String? = nil,
        lastUpdated: Date = Date(),
        errorMessage: String? = nil
    ) {
        let normalized = URL(fileURLWithPath: path).standardizedFileURL.path
        self.path = normalized
        self.name = name ?? URL(fileURLWithPath: normalized).lastPathComponent
        self.branchName = branchName
        self.isDetachedHead = isDetachedHead
        self.isUnbornBranch = isUnbornBranch
        self.upstream = upstream
        self.ahead = ahead
        self.behind = behind
        self.stagedCount = stagedCount
        self.unstagedCount = unstagedCount
        self.untrackedCount = untrackedCount
        self.conflictedCount = conflictedCount
        self.stashCount = stashCount
        self.isMerging = isMerging
        self.isRebasing = isRebasing
        self.isCherryPicking = isCherryPicking
        self.lastCommitSubject = lastCommitSubject
        self.lastCommitRelativeDate = lastCommitRelativeDate
        self.lastCommitHash = lastCommitHash
        self.lastUpdated = lastUpdated
        self.errorMessage = errorMessage
    }

    public var totalDirtyCount: Int {
        stagedCount + unstagedCount + untrackedCount + conflictedCount
    }

    public var hasChanges: Bool {
        totalDirtyCount > 0
    }

    public var needsPush: Bool {
        ahead > 0
    }

    public var needsPull: Bool {
        behind > 0
    }

    public var isClean: Bool {
        totalDirtyCount == 0 && errorMessage == nil
    }

    public var hasSpecialOperation: Bool {
        isMerging || isRebasing || isCherryPicking
    }

    public var specialOperationLabel: String? {
        if isMerging { return "合并中" }
        if isRebasing { return "变基中" }
        if isCherryPicking { return "拣选中" }
        return nil
    }
}

// MARK: - Working Tree Status

public enum FileChangeStatus: String, Hashable, Codable, Sendable {
    case modified = "M"
    case added = "A"
    case deleted = "D"
    case renamed = "R"
    case copied = "C"
    case typeChanged = "T"
    case untracked = "?"
    case conflicted = "U"
    case unmodified = "."

    public var localizedLabel: String {
        switch self {
        case .modified: return "修改"
        case .added: return "新增"
        case .deleted: return "删除"
        case .renamed: return "重命名"
        case .copied: return "复制"
        case .typeChanged: return "类型变更"
        case .untracked: return "未跟踪"
        case .conflicted: return "冲突"
        case .unmodified: return "未变更"
        }
    }

    public static func fromCode(_ char: Character) -> FileChangeStatus {
        switch char {
        case "M": return .modified
        case "A": return .added
        case "D": return .deleted
        case "R": return .renamed
        case "C": return .copied
        case "T": return .typeChanged
        case "?": return .untracked
        case "U": return .conflicted
        default: return .unmodified
        }
    }
}

public struct FileChange: Identifiable, Hashable, Sendable {
    public let id: String
    public let path: String
    public let originalPath: String?
    public let status: FileChangeStatus
    public let isStaged: Bool
    public let isUntracked: Bool
    public let isConflicted: Bool

    public init(
        path: String,
        originalPath: String? = nil,
        status: FileChangeStatus,
        isStaged: Bool,
        isUntracked: Bool = false,
        isConflicted: Bool = false
    ) {
        let prefix = isConflicted ? "conflict" : (isStaged ? "staged" : "unstaged")
        self.id = "\(prefix):\(path)"
        self.path = path
        self.originalPath = originalPath
        self.status = status
        self.isStaged = isStaged
        self.isUntracked = isUntracked
        self.isConflicted = isConflicted
    }

    public var fileName: String {
        URL(fileURLWithPath: path).lastPathComponent
    }

    public var directoryPath: String {
        let dir = (path as NSString).deletingLastPathComponent
        return dir == "/" || dir == "." || dir.isEmpty ? "" : dir.trimmingCharacters(in: CharacterSet(charactersIn: "/"))
    }
}

public struct WorkingTreeStatus: Sendable {
    public let summary: RepositorySummary
    public let staged: [FileChange]
    public let unstaged: [FileChange]
    public let conflicted: [FileChange]

    public init(
        summary: RepositorySummary,
        staged: [FileChange],
        unstaged: [FileChange],
        conflicted: [FileChange]
    ) {
        self.summary = summary
        self.staged = staged
        self.unstaged = unstaged
        self.conflicted = conflicted
    }
}

// MARK: - Diff & Hunks

public enum DiffLineKind: Hashable, Sendable {
    case context
    case addition
    case deletion
    case noNewline
}

public struct DiffLine: Identifiable, Hashable, Sendable {
    public let id: Int
    public let kind: DiffLineKind
    public let oldLineNumber: Int?
    public let newLineNumber: Int?
    public let content: String
    public let rawLine: String

    public init(
        id: Int,
        kind: DiffLineKind,
        oldLineNumber: Int?,
        newLineNumber: Int?,
        content: String,
        rawLine: String
    ) {
        self.id = id
        self.kind = kind
        self.oldLineNumber = oldLineNumber
        self.newLineNumber = newLineNumber
        self.content = content
        self.rawLine = rawLine
    }
}

public struct SplitDiffRow: Identifiable, Hashable, Sendable {
    public let id: Int
    public let left: DiffLine?
    public let right: DiffLine?

    public init(id: Int, left: DiffLine?, right: DiffLine?) {
        self.id = id
        self.left = left
        self.right = right
    }
}

public struct DiffHunk: Identifiable, Hashable, Sendable {
    public let id: String
    public let index: Int
    public let header: String
    public let oldStart: Int
    public let oldCount: Int
    public let newStart: Int
    public let newCount: Int
    public let sectionHeader: String
    public let lines: [DiffLine]
    public let rawLines: [String]
    public let additions: Int
    public let deletions: Int

    public init(
        index: Int,
        header: String,
        oldStart: Int,
        oldCount: Int,
        newStart: Int,
        newCount: Int,
        sectionHeader: String,
        lines: [DiffLine],
        rawLines: [String]
    ) {
        self.id = "hunk-\(index)-\(oldStart)-\(newStart)"
        self.index = index
        self.header = header
        self.oldStart = oldStart
        self.oldCount = oldCount
        self.newStart = newStart
        self.newCount = newCount
        self.sectionHeader = sectionHeader
        self.lines = lines
        self.rawLines = rawLines
        self.additions = lines.filter { $0.kind == .addition }.count
        self.deletions = lines.filter { $0.kind == .deletion }.count
    }

    /// Generates aligned left/right rows for side-by-side Split Diff rendering.
    public var splitRows: [SplitDiffRow] {
        var rows: [SplitDiffRow] = []
        var rowId = 0
        var i = 0
        while i < lines.count {
            let line = lines[i]
            switch line.kind {
            case .context, .noNewline:
                rows.append(SplitDiffRow(id: rowId, left: line, right: line))
                rowId += 1
                i += 1
            case .deletion:
                var deletions: [DiffLine] = []
                while i < lines.count && lines[i].kind == .deletion {
                    deletions.append(lines[i])
                    i += 1
                }
                var additions: [DiffLine] = []
                while i < lines.count && lines[i].kind == .addition {
                    additions.append(lines[i])
                    i += 1
                }
                let pairCount = max(deletions.count, additions.count)
                for p in 0..<pairCount {
                    let left = p < deletions.count ? deletions[p] : nil
                    let right = p < additions.count ? additions[p] : nil
                    rows.append(SplitDiffRow(id: rowId, left: left, right: right))
                    rowId += 1
                }
            case .addition:
                rows.append(SplitDiffRow(id: rowId, left: nil, right: line))
                rowId += 1
                i += 1
            }
        }
        return rows
    }
}

public struct FileDiff: Identifiable, Hashable, Sendable {
    public var id: String { filePath }
    public let filePath: String
    public let oldPath: String?
    public let headerLines: [String]
    public let isBinary: Bool
    public let isNewFile: Bool
    public let isDeletedFile: Bool
    public let isTruncated: Bool
    public let hunks: [DiffHunk]
    public let rawText: String

    public init(
        filePath: String,
        oldPath: String? = nil,
        headerLines: [String] = [],
        isBinary: Bool = false,
        isNewFile: Bool = false,
        isDeletedFile: Bool = false,
        isTruncated: Bool = false,
        hunks: [DiffHunk] = [],
        rawText: String = ""
    ) {
        self.filePath = filePath
        self.oldPath = oldPath
        self.headerLines = headerLines
        self.isBinary = isBinary
        self.isNewFile = isNewFile
        self.isDeletedFile = isDeletedFile
        self.isTruncated = isTruncated
        self.hunks = hunks
        self.rawText = rawText
    }

    public var totalAdditions: Int {
        hunks.reduce(0) { $0 + $1.additions }
    }

    public var totalDeletions: Int {
        hunks.reduce(0) { $0 + $1.deletions }
    }

    public var isEmpty: Bool {
        hunks.isEmpty && !isBinary && !isTruncated
    }
}

public enum DiffViewMode: String, Codable, CaseIterable, Sendable {
    case unified = "unified"
    case split = "split"

    public var title: String {
        switch self {
        case .unified: return "统一视图"
        case .split: return "分栏对比"
        }
    }
}

// MARK: - Branches, Commits, Tags, Stashes, Remotes

public struct BranchInfo: Identifiable, Hashable, Sendable {
    public var id: String { fullName }
    public let name: String
    public let fullName: String
    public let isRemote: Bool
    public let isCurrent: Bool
    public let upstream: String?
    public let ahead: Int
    public let behind: Int
    public let lastCommitHash: String
    public let lastCommitSubject: String
    public let lastCommitRelativeDate: String

    public init(
        name: String,
        fullName: String,
        isRemote: Bool,
        isCurrent: Bool,
        upstream: String? = nil,
        ahead: Int = 0,
        behind: Int = 0,
        lastCommitHash: String = "",
        lastCommitSubject: String = "",
        lastCommitRelativeDate: String = ""
    ) {
        self.name = name
        self.fullName = fullName
        self.isRemote = isRemote
        self.isCurrent = isCurrent
        self.upstream = upstream
        self.ahead = ahead
        self.behind = behind
        self.lastCommitHash = lastCommitHash
        self.lastCommitSubject = lastCommitSubject
        self.lastCommitRelativeDate = lastCommitRelativeDate
    }
}

public struct CommitRef: Identifiable, Hashable, Sendable {
    public enum Kind: String, Hashable, Sendable {
        case head
        case localBranch
        case remoteBranch
        case tag
    }

    public var id: String { "\(kind.rawValue):\(name)" }
    public let name: String
    public let kind: Kind

    public init(name: String, kind: Kind) {
        self.name = name
        self.kind = kind
    }
}

public struct CommitInfo: Identifiable, Hashable, Sendable {
    public var id: String { hash }
    public let hash: String
    public let shortHash: String
    public let parentHashes: [String]
    public let authorName: String
    public let authorEmail: String
    public let authorDate: Date
    public let relativeDate: String
    public let subject: String
    public let body: String
    public let refs: [CommitRef]

    public init(
        hash: String,
        shortHash: String,
        parentHashes: [String],
        authorName: String,
        authorEmail: String,
        authorDate: Date,
        relativeDate: String,
        subject: String,
        body: String,
        refs: [CommitRef]
    ) {
        self.hash = hash
        self.shortHash = shortHash
        self.parentHashes = parentHashes
        self.authorName = authorName
        self.authorEmail = authorEmail
        self.authorDate = authorDate
        self.relativeDate = relativeDate
        self.subject = subject
        self.body = body
        self.refs = refs
    }

    public var isMergeCommit: Bool {
        parentHashes.count > 1
    }

    public var isHead: Bool {
        refs.contains { $0.kind == .head }
    }
}

public struct CommitFileChange: Identifiable, Hashable, Sendable {
    public var id: String { "\(status):\(path)" }
    public let status: FileChangeStatus
    public let path: String
    public let oldPath: String?
    public let additions: Int?
    public let deletions: Int?

    public init(
        status: FileChangeStatus,
        path: String,
        oldPath: String? = nil,
        additions: Int? = nil,
        deletions: Int? = nil
    ) {
        self.status = status
        self.path = path
        self.oldPath = oldPath
        self.additions = additions
        self.deletions = deletions
    }

    public var fileName: String {
        URL(fileURLWithPath: path).lastPathComponent
    }
}

public struct StashEntry: Identifiable, Hashable, Sendable {
    public let id: String
    public let index: Int
    public let branchName: String
    public let message: String
    public let relativeDate: String
    public let hash: String

    public init(
        index: Int,
        branchName: String,
        message: String,
        relativeDate: String,
        hash: String
    ) {
        self.id = "stash@{\(index)}"
        self.index = index
        self.branchName = branchName
        self.message = message
        self.relativeDate = relativeDate
        self.hash = hash
    }
}

public struct TagInfo: Identifiable, Hashable, Sendable {
    public var id: String { name }
    public let name: String
    public let hash: String
    public let subject: String
    public let relativeDate: String

    public init(name: String, hash: String, subject: String, relativeDate: String) {
        self.name = name
        self.hash = hash
        self.subject = subject
        self.relativeDate = relativeDate
    }
}

public struct RemoteInfo: Identifiable, Hashable, Sendable {
    public var id: String { name }
    public let name: String
    public let fetchURL: String
    public let pushURL: String

    public init(name: String, fetchURL: String, pushURL: String) {
        self.name = name
        self.fetchURL = fetchURL
        self.pushURL = pushURL
    }
}

// MARK: - External Tools & Preferences

public struct ExternalTool: Identifiable, Hashable, Codable, Sendable {
    public enum Kind: String, Hashable, Codable, Sendable {
        case terminal
        case editor
        case finder
    }

    public let id: String
    public let name: String
    public let kind: Kind
    public let appPath: String
    public let iconSymbol: String

    public init(id: String, name: String, kind: Kind, appPath: String, iconSymbol: String) {
        self.id = id
        self.name = name
        self.kind = kind
        self.appPath = appPath
        self.iconSymbol = iconSymbol
    }
}

public enum AutoFetchInterval: Int, Codable, CaseIterable, Identifiable, Sendable {
    case off = 0
    case fiveMinutes = 300
    case fifteenMinutes = 900
    case thirtyMinutes = 1800

    public var id: Int { rawValue }

    public var title: String {
        switch self {
        case .off: return "关闭"
        case .fiveMinutes: return "每 5 分钟"
        case .fifteenMinutes: return "每 15 分钟"
        case .thirtyMinutes: return "每 30 分钟"
        }
    }
}

public struct AppPreferences: Codable, Hashable, Sendable {
    public var diffViewMode: DiffViewMode
    public var autoFetchInterval: AutoFetchInterval
    public var preferredTerminalId: String?
    public var preferredEditorId: String?
    public var showMenuBarBadge: Bool
    public var repositoryOrder: String?
    public var scanMaxDepth: Int
    public var watchedScanDirectories: [String]
    public var appearanceMode: String
    public var menuBarOnly: Bool
    public var pullStrategy: String
    public var wrapDiffLines: Bool
    public var showWhitespace: Bool
    public var diffFontName: String
    public var diffFontSize: Int
    public var autoScanOnLaunch: Bool
    public var scanExcludeNames: String
    public var customGitPath: String
    public var treeViewMode: Bool
    public var showCommitAvatar: Bool
    public var showCommitHash: Bool
    public var menuBarFilter: String

    public init(
        diffViewMode: DiffViewMode = .split,
        autoFetchInterval: AutoFetchInterval = .off,
        preferredTerminalId: String? = nil,
        preferredEditorId: String? = nil,
        showMenuBarBadge: Bool = true,
        repositoryOrder: String? = nil,
        scanMaxDepth: Int = 3,
        watchedScanDirectories: [String] = [],
        appearanceMode: String = "auto",
        menuBarOnly: Bool = false,
        pullStrategy: String = "merge",
        wrapDiffLines: Bool = true,
        showWhitespace: Bool = false,
        diffFontName: String = "系统等宽",
        diffFontSize: Int = 12,
        autoScanOnLaunch: Bool = false,
        scanExcludeNames: String = "",
        customGitPath: String = "",
        treeViewMode: Bool = false,
        showCommitAvatar: Bool = true,
        showCommitHash: Bool = true,
        menuBarFilter: String = "全部"
    ) {
        self.diffViewMode = diffViewMode
        self.autoFetchInterval = autoFetchInterval
        self.preferredTerminalId = preferredTerminalId
        self.preferredEditorId = preferredEditorId
        self.showMenuBarBadge = showMenuBarBadge
        self.repositoryOrder = repositoryOrder
        self.scanMaxDepth = scanMaxDepth
        self.watchedScanDirectories = watchedScanDirectories
        self.appearanceMode = appearanceMode
        self.menuBarOnly = menuBarOnly
        self.pullStrategy = pullStrategy
        self.wrapDiffLines = wrapDiffLines
        self.showWhitespace = showWhitespace
        self.diffFontName = diffFontName
        self.diffFontSize = diffFontSize
        self.autoScanOnLaunch = autoScanOnLaunch
        self.scanExcludeNames = scanExcludeNames
        self.customGitPath = customGitPath
        self.treeViewMode = treeViewMode
        self.showCommitAvatar = showCommitAvatar
        self.showCommitHash = showCommitHash
        self.menuBarFilter = menuBarFilter
    }

    private enum CodingKeys: String, CodingKey {
        case diffViewMode, autoFetchInterval, preferredTerminalId, preferredEditorId
        case showMenuBarBadge, repositoryOrder, scanMaxDepth, watchedScanDirectories
        case appearanceMode, menuBarOnly, pullStrategy, wrapDiffLines, showWhitespace
        case diffFontName, diffFontSize, autoScanOnLaunch, scanExcludeNames, customGitPath
        case treeViewMode, showCommitAvatar, showCommitHash, menuBarFilter
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        diffViewMode = try c.decodeIfPresent(DiffViewMode.self, forKey: .diffViewMode) ?? .split
        autoFetchInterval = try c.decodeIfPresent(AutoFetchInterval.self, forKey: .autoFetchInterval) ?? .off
        preferredTerminalId = try c.decodeIfPresent(String.self, forKey: .preferredTerminalId)
        preferredEditorId = try c.decodeIfPresent(String.self, forKey: .preferredEditorId)
        showMenuBarBadge = try c.decodeIfPresent(Bool.self, forKey: .showMenuBarBadge) ?? true
        repositoryOrder = try c.decodeIfPresent(String.self, forKey: .repositoryOrder)
        scanMaxDepth = try c.decodeIfPresent(Int.self, forKey: .scanMaxDepth) ?? 3
        watchedScanDirectories = try c.decodeIfPresent([String].self, forKey: .watchedScanDirectories) ?? []
        appearanceMode = try c.decodeIfPresent(String.self, forKey: .appearanceMode) ?? "auto"
        menuBarOnly = try c.decodeIfPresent(Bool.self, forKey: .menuBarOnly) ?? false
        pullStrategy = try c.decodeIfPresent(String.self, forKey: .pullStrategy) ?? "merge"
        wrapDiffLines = try c.decodeIfPresent(Bool.self, forKey: .wrapDiffLines) ?? true
        showWhitespace = try c.decodeIfPresent(Bool.self, forKey: .showWhitespace) ?? false
        diffFontName = try c.decodeIfPresent(String.self, forKey: .diffFontName) ?? "系统等宽"
        diffFontSize = try c.decodeIfPresent(Int.self, forKey: .diffFontSize) ?? 12
        autoScanOnLaunch = try c.decodeIfPresent(Bool.self, forKey: .autoScanOnLaunch) ?? false
        scanExcludeNames = try c.decodeIfPresent(String.self, forKey: .scanExcludeNames) ?? ""
        customGitPath = try c.decodeIfPresent(String.self, forKey: .customGitPath) ?? ""
        treeViewMode = try c.decodeIfPresent(Bool.self, forKey: .treeViewMode) ?? false
        showCommitAvatar = try c.decodeIfPresent(Bool.self, forKey: .showCommitAvatar) ?? true
        showCommitHash = try c.decodeIfPresent(Bool.self, forKey: .showCommitHash) ?? true
        menuBarFilter = try c.decodeIfPresent(String.self, forKey: .menuBarFilter) ?? "全部"
    }
}

// MARK: - Errors

public enum GitError: LocalizedError, Sendable, Equatable {
    case gitNotFound
    case notAGitRepository(String)
    case commandFailed(command: String, exitCode: Int32, stderr: String)
    case timedOut(command: String)
    case invalidPatch(String)
    case fileOperationFailed(String)

    public var errorDescription: String? {
        switch self {
        case .gitNotFound:
            return "未在系统中找到 git 可执行文件。"
        case .notAGitRepository(let path):
            return "目录不是有效的 Git 仓库：\(path)"
        case .commandFailed(let command, let exitCode, let stderr):
            let clean = stderr.trimmingCharacters(in: .whitespacesAndNewlines)
            if clean.isEmpty {
                return "Git 命令执行失败（退出码 \(exitCode)）：\(command)"
            }
            return Self.friendlyMessage(from: clean, fallbackCommand: command)
        case .timedOut(let command):
            return "Git 操作超时：\(command)"
        case .invalidPatch(let reason):
            return "无法生成或应用代码差异补丁：\(reason)"
        case .fileOperationFailed(let reason):
            return "文件操作失败：\(reason)"
        }
    }

    public var rawDetail: String? {
        switch self {
        case .commandFailed(_, _, let stderr):
            let trimmed = stderr.trimmingCharacters(in: .whitespacesAndNewlines)
            return trimmed.isEmpty ? nil : trimmed
        default:
            return nil
        }
    }

    private static func friendlyMessage(from stderr: String, fallbackCommand: String) -> String {
        let lower = stderr.lowercased()
        if lower.contains("invalid active developer path") || lower.contains("xcode-select") {
            return "系统尚未安装 Git 命令行工具，请在终端执行 xcode-select --install 或通过 Homebrew 安装 git。"
        }
        if lower.contains("nothing to commit") {
            return "当前没有已暂存的变更可提交。"
        }
        if lower.contains("authentication failed") || lower.contains("could not read username") {
            return "远程仓库身份验证失败，请检查 SSH 密钥或凭据配置。"
        }
        if lower.contains("permission denied (publickey)") {
            return "SSH 公钥认证失败，请检查 ssh-agent 或远程仓库权限。"
        }
        if lower.contains("could not resolve host") || lower.contains("unable to access") {
            return "无法连接到远程仓库，请检查网络连接或代理设置。"
        }
        if lower.contains("non-fast-forward") || lower.contains("fetch first") {
            return "推送被拒绝：远程分支包含本地没有的提交，请先拉取（Pull）再推送。"
        }
        if lower.contains("no upstream branch") || lower.contains("has no upstream branch") {
            return "当前分支尚未关联上游远程分支，请尝试发布分支或指定远程分支。"
        }
        if lower.contains("overwritten by checkout") || lower.contains("would be overwritten by merge") {
            return "操作中止：本地未提交的修改会被覆盖，请先提交或储藏（Stash）变更。"
        }
        if lower.contains("conflict") {
            return "操作产生了合并冲突，请先在工作区解决冲突后再提交。"
        }
        if lower.contains("already exists") {
            return "目标分支或标签已存在。"
        }
        if lower.contains("not fully merged") {
            return "该分支尚有未合并的提交；如需强制删除请勾选强制选项。"
        }
        if lower.contains("patch does not apply") || lower.contains("corrupt patch") {
            return "该代码块补丁无法应用，工作区可能已变化，请刷新后重试。"
        }
        return "Git 执行出错（\(fallbackCommand)）：\(stderr)"
    }
}

extension FileDiff {
    public var exceedsPreviewLimit: Bool {
        rawText.utf8.count > 1_000_000 || hunks.reduce(0) { $0 + $1.lines.count } > 3000
    }
}

extension DiffHunk {
    public var pairedLines: [Int: DiffLine] {
        var pairs: [Int: DiffLine] = [:]
        for row in splitRows {
            if let left = row.left, let right = row.right, left.kind == .deletion, right.kind == .addition {
                pairs[left.id] = right
                pairs[right.id] = left
            }
        }
        return pairs
    }
}
