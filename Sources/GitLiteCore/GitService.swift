import Foundation

public enum HistorySearch: String, CaseIterable, Sendable {
    case recent = "综合"
    case message = "说明"
    case author = "作者"
    case code = "代码"
}

public final class GitService: Sendable {
    public let runner: GitCommandRunner

    public init(runner: GitCommandRunner = GitCommandRunner()) {
        self.runner = runner
    }

    // MARK: - Repository Detection

    public func isGitRepository(at path: String) async -> Bool {
        var isDir: ObjCBool = false
        guard FileManager.default.fileExists(atPath: path, isDirectory: &isDir), isDir.boolValue else {
            return false
        }
        guard let result = try? await runner.run(
            arguments: ["rev-parse", "--is-inside-work-tree"],
            in: path,
            timeoutSeconds: 5
        ) else {
            return false
        }
        return result.succeeded && result.stdout.trimmingCharacters(in: .whitespacesAndNewlines) == "true"
    }

    public func repositoryRoot(for path: String) async throws -> String {
        let output = try await runner.runChecked(
            arguments: ["rev-parse", "--show-toplevel"],
            in: path,
            timeoutSeconds: 10
        )
        let root = output.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !root.isEmpty else {
            throw GitError.notAGitRepository(path)
        }
        return URL(fileURLWithPath: root).standardizedFileURL.path
    }

    // MARK: - Status & Summary

    public func fetchStatus(at repoPath: String) async throws -> WorkingTreeStatus {
        let statusOutput = try await runner.runChecked(
            arguments: ["--no-optional-locks", "status", "--porcelain=v2", "--branch", "--untracked-files=all", "-z"],
            in: repoPath,
            timeoutSeconds: 15
        )
        let parsed = GitParsers.parseStatusV2(statusOutput)

        async let stashCountTask = fetchStashCount(at: repoPath)
        async let gitDirTask = resolveGitDir(at: repoPath)
        async let lastCommitTask = fetchLastCommitBrief(at: repoPath)

        let stashCount = await stashCountTask
        let gitDir = await gitDirTask
        let lastCommit = await lastCommitTask

        let fm = FileManager.default
        let isMerging = gitDir.map { fm.fileExists(atPath: ($0 as NSString).appendingPathComponent("MERGE_HEAD")) } ?? false
        let isRebasing = gitDir.map { dir in
            fm.fileExists(atPath: (dir as NSString).appendingPathComponent("rebase-merge")) ||
            fm.fileExists(atPath: (dir as NSString).appendingPathComponent("rebase-apply"))
        } ?? false
        let isCherryPicking = gitDir.map { fm.fileExists(atPath: ($0 as NSString).appendingPathComponent("CHERRY_PICK_HEAD")) } ?? false

        let untrackedCount = parsed.unstaged.filter(\.isUntracked).count
        let trackedUnstagedCount = parsed.unstaged.count - untrackedCount

        let summary = RepositorySummary(
            path: repoPath,
            branchName: parsed.branchName,
            isDetachedHead: parsed.isDetachedHead,
            isUnbornBranch: parsed.isUnbornBranch,
            upstream: parsed.upstream,
            ahead: parsed.ahead,
            behind: parsed.behind,
            stagedCount: parsed.staged.count,
            unstagedCount: trackedUnstagedCount,
            untrackedCount: untrackedCount,
            conflictedCount: parsed.conflicted.count,
            stashCount: stashCount,
            isMerging: isMerging,
            isRebasing: isRebasing,
            isCherryPicking: isCherryPicking,
            lastCommitSubject: lastCommit?.subject,
            lastCommitRelativeDate: lastCommit?.relativeDate,
            lastCommitHash: lastCommit?.shortHash,
            lastUpdated: Date(),
            errorMessage: nil
        )

        return WorkingTreeStatus(
            summary: summary,
            staged: parsed.staged,
            unstaged: parsed.unstaged,
            conflicted: parsed.conflicted
        )
    }

    public func fetchSummary(at repoPath: String) async -> RepositorySummary {
        var isDir: ObjCBool = false
        guard FileManager.default.fileExists(atPath: repoPath, isDirectory: &isDir), isDir.boolValue else {
            return RepositorySummary(path: repoPath, branchName: "-", errorMessage: "仓库目录不存在或已被移动")
        }
        do {
            let status = try await fetchStatus(at: repoPath)
            return status.summary
        } catch {
            return RepositorySummary(
                path: repoPath,
                branchName: "-",
                errorMessage: error.localizedDescription
            )
        }
    }

    private func resolveGitDir(at repoPath: String) async -> String? {
        let directory = repoPath + "/.git"
        var isDir: ObjCBool = false
        if FileManager.default.fileExists(atPath: directory, isDirectory: &isDir), isDir.boolValue { return directory }
        guard let result = try? await runner.run(
            arguments: ["rev-parse", "--git-dir"],
            in: repoPath,
            timeoutSeconds: 5
        ), result.succeeded else {
            return nil
        }
        let raw = result.stdout.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !raw.isEmpty else { return nil }
        if raw.hasPrefix("/") {
            return raw
        }
        return URL(fileURLWithPath: repoPath).appendingPathComponent(raw).standardizedFileURL.path
    }

    private func fetchStashCount(at repoPath: String) async -> Int {
        let base = repoPath + "/.git"
        if FileManager.default.fileExists(atPath: base + "/objects"),
           !FileManager.default.fileExists(atPath: base + "/reftable") {
            let log = base + "/logs/refs/stash"
            if !FileManager.default.fileExists(atPath: log) { return 0 }
            if let data = try? Data(contentsOf: URL(fileURLWithPath: log), options: .mappedIfSafe) {
                return data.reduce(0) { $1 == 10 ? $0 + 1 : $0 }
            }
        }
        guard let result = try? await runner.run(
            arguments: ["stash", "list", "--format=%gd"],
            in: repoPath,
            timeoutSeconds: 5
        ), result.succeeded else {
            return 0
        }
        return result.stdout.split(separator: "\n").count
    }

    private func fetchLastCommitBrief(at repoPath: String) async -> (shortHash: String, relativeDate: String, subject: String)? {
        guard let result = try? await runner.run(
            arguments: ["log", "-1", "--format=%h%x1f%at%x1f%s"],
            in: repoPath,
            timeoutSeconds: 5
        ), result.succeeded else {
            return nil
        }
        let trimmed = result.stdout.trimmingCharacters(in: .whitespacesAndNewlines)
        let parts = trimmed.split(separator: "\u{1F}", omittingEmptySubsequences: false).map(String.init)
        guard parts.count >= 3 else { return nil }
        return (parts[0], parts[1], parts[2])
    }

    // MARK: - Diff

    public func fetchDiff(at repoPath: String, file: FileChange, ignoreSpace: Bool = false, context: Int = 3) async throws -> FileDiff {
        if file.isUntracked && !file.isStaged {
            let fullURL = URL(fileURLWithPath: repoPath).appendingPathComponent(file.path)
            var isDir: ObjCBool = false
            if FileManager.default.fileExists(atPath: fullURL.path, isDirectory: &isDir), isDir.boolValue {
                return FileDiff(filePath: file.path, isNewFile: true)
            }
            let values = try fullURL.resourceValues(forKeys: [.fileSizeKey, .isSymbolicLinkKey, .isRegularFileKey])
            if values.isSymbolicLink == true {
                let target = try FileManager.default.destinationOfSymbolicLink(atPath: fullURL.path)
                return GitParsers.buildUntrackedFileDiff(relativePath: file.path, data: Data(target.utf8))
            }
            if values.isRegularFile != true || (values.fileSize ?? 0) > 1_500_000 {
                return FileDiff(filePath: file.path, isNewFile: true, isTruncated: true)
            }
            let data = try Data(contentsOf: fullURL)
            return GitParsers.buildUntrackedFileDiff(relativePath: file.path, data: data)
        }

        var args = ["--literal-pathspecs", "diff", "--no-ext-diff", "--unified=\(context)"]
        if ignoreSpace { args.append("-w") }
        if file.isStaged {
            args.append("--cached")
        }
        args.append("--")
        args.append(file.path)

        let output = try await runner.runChecked(arguments: args, in: repoPath, timeoutSeconds: 15)
        let parsed = GitParsers.parseUnifiedDiff(output)
        if let first = parsed.first {
            return first
        }
        return FileDiff(filePath: file.path, oldPath: file.originalPath)
    }

    // MARK: - Staging, Unstaging, Discarding (File & Hunk level)

    public func stageFile(at repoPath: String, path: String) async throws {
        try await runner.runChecked(arguments: ["--literal-pathspecs", "add", "--", path], in: repoPath)
    }

    public func changeIndex(at path: String, files: [FileChange], stage: Bool) async throws {
        let paths = Array(Set(files.flatMap { [$0.path] + [$0.originalPath].compactMap { $0 } }))
        guard !paths.isEmpty else { return }
        var args = ["add", "-A", "--"]
        if !stage {
            let head = try await runner.run(arguments: ["rev-parse", "--verify", "HEAD"], in: path)
            args = head.succeeded ? ["reset", "-q", "HEAD", "--"] : ["rm", "--cached", "-f", "--"]
        }
        try await runner.runChecked(arguments: ["--literal-pathspecs"] + args + paths, in: path)
    }

    public func stageAll(at repoPath: String) async throws {
        try await runner.runChecked(arguments: ["add", "-A"], in: repoPath)
    }

    public func unstageFile(at repoPath: String, path: String) async throws {
        let result = try await runner.run(arguments: ["--literal-pathspecs", "reset", "-q", "HEAD", "--", path], in: repoPath)
        if !result.succeeded {
            let lower = result.stderr.lowercased()
            if lower.contains("ambiguous argument 'head'") || lower.contains("unknown revision") || lower.contains("bad revision") {
                try await runner.runChecked(arguments: ["--literal-pathspecs", "rm", "--cached", "-f", "-r", "--", path], in: repoPath)
            } else {
                throw GitError.commandFailed(command: "git reset HEAD", exitCode: result.exitCode, stderr: result.stderr)
            }
        }
    }

    public func unstageAll(at repoPath: String) async throws {
        let result = try await runner.run(arguments: ["reset", "-q", "HEAD"], in: repoPath)
        if !result.succeeded {
            let lower = result.stderr.lowercased()
            if lower.contains("ambiguous argument 'head'") || lower.contains("unknown revision") || lower.contains("bad revision") {
                try await runner.runChecked(arguments: ["rm", "--cached", "-r", "-f", "."], in: repoPath)
            } else {
                throw GitError.commandFailed(command: "git reset HEAD", exitCode: result.exitCode, stderr: result.stderr)
            }
        }
    }

    public func discardFile(at repoPath: String, file: FileChange) async throws {
        if file.isUntracked {
            let fileURL = URL(fileURLWithPath: repoPath).appendingPathComponent(file.path)
            do {
                try FileManager.default.trashItem(at: fileURL, resultingItemURL: nil)
            } catch {
                throw GitError.fileOperationFailed(error.localizedDescription)
            }
        } else {
            try await runner.runChecked(arguments: ["--literal-pathspecs", "restore", "--worktree", "--", file.path], in: repoPath)
        }
    }

    public func stageHunk(at repoPath: String, fileDiff: FileDiff, hunk: DiffHunk) async throws {
        if fileDiff.isNewFile && fileDiff.hunks.count == 1 {
            try await stageFile(at: repoPath, path: fileDiff.filePath)
            return
        }
        let patch = try GitParsers.buildHunkPatch(fileDiff: fileDiff, hunk: hunk)
        let data = Data(patch.utf8)
        try await runner.runChecked(
            arguments: ["apply", "--cached", "--whitespace=nowarn", "-"],
            in: repoPath,
            stdinData: data
        )
    }

    public func unstageHunk(at repoPath: String, fileDiff: FileDiff, hunk: DiffHunk) async throws {
        if fileDiff.isNewFile && fileDiff.hunks.count == 1 {
            try await unstageFile(at: repoPath, path: fileDiff.filePath)
            return
        }
        let patch = try GitParsers.buildHunkPatch(fileDiff: fileDiff, hunk: hunk)
        let data = Data(patch.utf8)
        try await runner.runChecked(
            arguments: ["apply", "--cached", "--reverse", "--whitespace=nowarn", "-"],
            in: repoPath,
            stdinData: data
        )
    }

    public func discardHunk(at repoPath: String, fileDiff: FileDiff, hunk: DiffHunk) async throws {
        if fileDiff.isNewFile && fileDiff.hunks.count == 1 {
            try await discardFile(at: repoPath, file: FileChange(
                path: fileDiff.filePath,
                status: .untracked,
                isStaged: false,
                isUntracked: true
            ))
            return
        }
        let patch = try GitParsers.buildHunkPatch(fileDiff: fileDiff, hunk: hunk)
        let data = Data(patch.utf8)
        try await runner.runChecked(
            arguments: ["apply", "--reverse", "--whitespace=nowarn", "-"],
            in: repoPath,
            stdinData: data
        )
    }

    public func resolve(at path: String, file: FileChange, ours: Bool) async throws {
        guard file.isConflicted else { return }
        try await runner.runChecked(arguments: ["--literal-pathspecs", "checkout", ours ? "--ours" : "--theirs", "--", file.path], in: path)
        try await stageFile(at: path, path: file.path)
    }

    public func undoLast(at path: String) async throws -> (summary: String, body: String) {
        let message = try await lastMessage(at: path)
        try await runner.runChecked(arguments: ["reset", "--soft", "HEAD~1"], in: path)
        return message
    }

    public func ignore(at path: String, pattern: String) throws {
        let url = URL(fileURLWithPath: path).appendingPathComponent(".gitignore")
        guard !pattern.contains("\n"), !pattern.contains("\r"),
              (try? FileManager.default.destinationOfSymbolicLink(atPath: url.path)) == nil else {
            throw GitError.fileOperationFailed("无法安全写入此忽略规则")
        }
        var text = FileManager.default.fileExists(atPath: url.path) ? try String(contentsOf: url, encoding: .utf8) : ""
        if text.split(separator: "\n").contains(Substring(pattern)) { return }
        if !text.isEmpty && !text.hasSuffix("\n") { text += "\n" }
        try (text + pattern + "\n").write(to: url, atomically: true, encoding: .utf8)
    }

    // MARK: - Commit & Sync

    public func commit(at repoPath: String, message: String, amend: Bool = false) async throws -> String {
        let trimmed = message.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else {
            throw GitError.commandFailed(command: "git commit", exitCode: 1, stderr: "提交信息不能为空。")
        }
        var args = ["commit", "-F", "-"]
        if amend {
            args.append("--amend")
        }
        let data = Data((trimmed + "\n").utf8)
        return try await runner.runChecked(arguments: args, in: repoPath, stdinData: data)
    }

    public func fetch(at repoPath: String, remote: String? = nil, prune: Bool = true) async throws {
        var args = ["fetch"]
        if prune { args.append("--prune") }
        if let remote, !remote.isEmpty {
            args.append(remote)
        } else {
            args.append("--all")
        }
        try await runner.runChecked(arguments: args, in: repoPath, timeoutSeconds: 120)
    }

    public func pull(at repoPath: String, rebase: Bool = false, ffOnly: Bool = false) async throws {
        var args = ["pull"]
        if ffOnly { args += ["--ff-only", "--no-rebase"] } else { args.append(rebase ? "--rebase" : "--no-rebase") }
        try await runner.runChecked(arguments: args, in: repoPath, timeoutSeconds: 120)
    }

    public func push(at repoPath: String, setUpstream: Bool = false, forceWithLease: Bool = false) async throws {
        var args = ["push"]
        if forceWithLease {
            args.append("--force-with-lease")
        }
        if setUpstream {
            let branch = try await currentBranchName(at: repoPath)
            let remotes = try await fetchRemotes(at: repoPath)
            let remoteName = remotes.first(where: { $0.name == "origin" })?.name ?? remotes.first?.name ?? "origin"
            args.append(contentsOf: ["-u", remoteName, branch])
        }
        try await runner.runChecked(arguments: args, in: repoPath, timeoutSeconds: 120)
    }

    public func currentBranchName(at repoPath: String) async throws -> String {
        let out = try await runner.runChecked(
            arguments: ["symbolic-ref", "--short", "HEAD"],
            in: repoPath,
            timeoutSeconds: 5
        )
        return out.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    // MARK: - Branches & Merge / Rebase Control

    public func mergedBranches(at path: String) async throws -> [String] {
        let text = try await runner.runChecked(arguments: ["branch", "--merged", "HEAD", "--format=%(HEAD)%(refname:lstrip=2)"], in: path)
        let protected: Set<String> = ["main", "master", "develop", "trunk"]
        return text.split(separator: "\n").filter { $0.first == " " }
            .map { String($0.dropFirst()) }.filter { !protected.contains($0) }
    }

    public func fetchBranches(at repoPath: String) async throws -> [BranchInfo] {
        let format = "%(refname)%00" // unused placeholder, use unit/record separators below
        _ = format
        let sepFormat = "%(refname)%1f%(refname:short)%1f%(HEAD)%1f%(upstream:short)%1f%(upstream:track)%1f%(objectname:short)%1f%(contents:subject)%1f%(committerdate:unix)%1e"
        let output = try await runner.runChecked(
            arguments: [
                "for-each-ref",
                "--sort=-HEAD",
                "--sort=-committerdate",
                "--format=\(sepFormat)",
                "refs/heads",
                "refs/remotes"
            ],
            in: repoPath,
            timeoutSeconds: 15
        )
        return GitParsers.parseBranches(output)
    }

    public func checkoutBranch(at repoPath: String, name: String) async throws {
        try await runner.runChecked(arguments: ["checkout", name], in: repoPath)
    }

    public func checkoutRemoteBranch(at repoPath: String, remoteBranch: String, localName: String? = nil) async throws {
        let targetLocal: String
        if let localName, !localName.isEmpty {
            targetLocal = localName
        } else if let slashIdx = remoteBranch.firstIndex(of: "/") {
            targetLocal = String(remoteBranch[remoteBranch.index(after: slashIdx)...])
        } else {
            targetLocal = remoteBranch
        }
        try await runner.runChecked(
            arguments: ["checkout", "-b", targetLocal, "--track", remoteBranch],
            in: repoPath
        )
    }

    public func createBranch(at repoPath: String, name: String, startPoint: String? = nil, checkout: Bool = true) async throws {
        let clean = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !clean.isEmpty else {
            throw GitError.commandFailed(command: "git branch", exitCode: 1, stderr: "分支名称不能为空。")
        }
        var args: [String] = checkout ? ["checkout", "-b", clean] : ["branch", clean]
        if let startPoint, !startPoint.isEmpty {
            args.append(startPoint)
        }
        try await runner.runChecked(arguments: args, in: repoPath)
    }

    public func deleteBranch(at repoPath: String, name: String, force: Bool = false) async throws {
        let flag = force ? "-D" : "-d"
        try await runner.runChecked(arguments: ["branch", flag, name], in: repoPath)
    }

    public func mergeBranch(at repoPath: String, name: String) async throws {
        try await runner.runChecked(arguments: ["merge", name], in: repoPath)
    }

    public func abortMerge(at repoPath: String) async throws {
        try await runner.runChecked(arguments: ["merge", "--abort"], in: repoPath)
    }

    public func abortRebase(at repoPath: String) async throws {
        try await runner.runChecked(arguments: ["rebase", "--abort"], in: repoPath)
    }

    public func continueRebase(at repoPath: String) async throws {
        try await runner.runChecked(arguments: ["rebase", "--continue"], in: repoPath)
    }

    public func abortCherryPick(at repoPath: String) async throws {
        try await runner.runChecked(arguments: ["cherry-pick", "--abort"], in: repoPath)
    }

    // MARK: - Commit History & Details

    public func lastMessage(at path: String) async throws -> (summary: String, body: String) {
        let text = try await runner.runChecked(arguments: ["log", "-1", "--format=%B", "HEAD"], in: path)
        let lines = text.split(separator: "\n", maxSplits: 1, omittingEmptySubsequences: false)
        return (String(lines[0]), lines.count > 1 ? lines[1].trimmingCharacters(in: .newlines) : "")
    }

    public func fetchCommits(
        at repoPath: String,
        limit: Int = 200,
        skip: Int = 0,
        allBranches: Bool = true,
        searchQuery: String = "", mode: HistorySearch = .recent
    ) async throws -> [CommitInfo] {
        let format = "%H%x1f%h%x1f%P%x1f%an%x1f%ae%x1f%at%x1f%at%x1f%D%x1f%s%x1f%b%x1e"
        let trimmedQuery = searchQuery.trimmingCharacters(in: .whitespacesAndNewlines)
        let effectiveLimit = trimmedQuery.isEmpty || mode != .recent ? limit : max(limit, 600)

        var args = [
            "log",
            "--topo-order",
            "--decorate=full",
            "--max-count=\(effectiveLimit)",
            "--skip=\(trimmedQuery.isEmpty ? skip : 0)",
            "--format=\(format)"
        ]
        if allBranches {
            args.append("--all")
        }

        if !trimmedQuery.isEmpty {
            switch mode {
            case .recent: break
            case .message: args += ["-i", "-F", "--grep=" + trimmedQuery]
            case .author: args += ["-i", "-F", "--author=" + trimmedQuery]
            case .code: args += ["-S" + trimmedQuery]
            }
        }
        let result = try await runner.run(arguments: args, in: repoPath, timeoutSeconds: 20)
        if !result.succeeded {
            let lower = result.stderr.lowercased()
            if lower.contains("does not have any commits yet") || lower.contains("bad default revision") {
                return []
            }
            throw GitError.commandFailed(command: "git log", exitCode: result.exitCode, stderr: result.stderr)
        }

        let commits = GitParsers.parseCommits(result.stdout)
        guard !trimmedQuery.isEmpty, mode == .recent else {
            return commits
        }

        let needle = trimmedQuery.lowercased()
        return commits.filter { commit in
            commit.subject.lowercased().contains(needle) ||
            commit.body.lowercased().contains(needle) ||
            commit.authorName.lowercased().contains(needle) ||
            commit.authorEmail.lowercased().contains(needle) ||
            commit.hash.lowercased().hasPrefix(needle) ||
            commit.shortHash.lowercased().contains(needle) ||
            commit.refs.contains { $0.name.lowercased().contains(needle) }
        }
    }

    public func fileHistory(at path: String, file: String) async throws -> String {
        try await runner.runChecked(arguments: ["--literal-pathspecs", "log", "--follow", "--date=short", "--format=%ad  %h  %an  %s", "--", file], in: path)
    }

    public func exportPatch(at path: String, hash: String) async throws -> Data {
        let result = try await runner.run(arguments: ["format-patch", "-1", "--stdout", "--binary", hash], in: path)
        guard result.succeeded, !result.bytes.isEmpty else { throw GitError.invalidPatch("无法导出此提交") }
        return result.bytes
    }

    public func fetchCommitFiles(at repoPath: String, hash: String) async throws -> [CommitFileChange] {
        async let nameStatusTask = runner.runChecked(
            arguments: ["show", "--format=", "-m", "--first-parent", "--name-status", "-z", "-M", hash],
            in: repoPath,
            timeoutSeconds: 15
        )
        async let numstatTask = runner.runChecked(
            arguments: ["show", "--format=", "-m", "--first-parent", "--numstat", "-z", "-M", hash],
            in: repoPath,
            timeoutSeconds: 15
        )
        let (nameStatus, numstat) = try await (nameStatusTask, numstatTask)
        return GitParsers.parseCommitFiles(nameStatusOutput: nameStatus, numstatOutput: numstat)
    }

    public func fetchCommitFileDiff(at repoPath: String, hash: String, filePath: String, ignoreSpace: Bool = false, context: Int = 3) async throws -> FileDiff {
        let output = try await runner.runChecked(
            arguments: ["--literal-pathspecs", "show", "--format=", "-m", "--first-parent", "--no-ext-diff", "--unified=\(context)"] + (ignoreSpace ? ["-w"] : []) + [hash, "--", filePath],
            in: repoPath,
            timeoutSeconds: 15
        )
        return GitParsers.parseUnifiedDiff(output).first ?? FileDiff(filePath: filePath)
    }

    public func cherryPick(at repoPath: String, hash: String) async throws {
        try await runner.runChecked(arguments: ["cherry-pick", hash], in: repoPath)
    }

    public func revertCommit(at repoPath: String, hash: String) async throws {
        try await runner.runChecked(arguments: ["revert", "--no-edit", hash], in: repoPath)
    }

    // MARK: - Stash

    public func fetchStashes(at repoPath: String) async throws -> [StashEntry] {
        let output = try await runner.runChecked(
            arguments: ["stash", "list", "--format=%gd%x1f%H%x1f%at%x1f%gs%x1e"],
            in: repoPath,
            timeoutSeconds: 10
        )
        return GitParsers.parseStashes(output)
    }

    public func createStash(at repoPath: String, message: String = "", includeUntracked: Bool = true, keepIndex: Bool = false) async throws {
        var args = ["stash", "push"]
        if keepIndex { args.append("--keep-index") }
        if includeUntracked {
            args.append("--include-untracked")
        }
        let trimmed = message.trimmingCharacters(in: .whitespacesAndNewlines)
        if !trimmed.isEmpty {
            args.append(contentsOf: ["-m", trimmed])
        }
        try await runner.runChecked(arguments: args, in: repoPath)
    }

    public func validateStash(at path: String, entry: StashEntry) async throws {
        let ref = try await runner.runChecked(arguments: ["rev-parse", "--verify", entry.id], in: path)
        guard ref.trimmingCharacters(in: .newlines) == entry.hash else {
            throw GitError.fileOperationFailed("储藏列表已变化，请重新选择")
        }
    }

    public func applyStash(at repoPath: String, index: Int) async throws {
        try await runner.runChecked(arguments: ["stash", "apply", "stash@{\(index)}"], in: repoPath)
    }

    public func popStash(at repoPath: String, index: Int) async throws {
        try await runner.runChecked(arguments: ["stash", "pop", "stash@{\(index)}"], in: repoPath)
    }

    public func dropStash(at repoPath: String, index: Int) async throws {
        try await runner.runChecked(arguments: ["stash", "drop", "stash@{\(index)}"], in: repoPath)
    }

    public func fetchStashDiffs(at repoPath: String, index: Int) async throws -> [FileDiff] {
        let result = try await runner.run(
            arguments: ["stash", "show", "-p", "--include-untracked", "--no-ext-diff", "stash@{\(index)}"],
            in: repoPath,
            timeoutSeconds: 15
        )
        if result.succeeded {
            return GitParsers.parseUnifiedDiff(result.stdout)
        }
        let fallback = try await runner.runChecked(
            arguments: ["stash", "show", "-p", "--no-ext-diff", "stash@{\(index)}"],
            in: repoPath,
            timeoutSeconds: 15
        )
        return GitParsers.parseUnifiedDiff(fallback)
    }

    // MARK: - Tags & Remotes

    public func fetchTags(at repoPath: String) async throws -> [TagInfo] {
        let output = try await runner.runChecked(
            arguments: [
                "tag",
                "--sort=-creatordate",
                "--format=%(refname:short)%1f%(objectname:short)%1f%(creatordate:unix)%1f%(contents:subject)%1e"
            ],
            in: repoPath,
            timeoutSeconds: 10
        )
        return GitParsers.parseTags(output)
    }

    public func createTag(at repoPath: String, name: String, target: String = "HEAD", message: String? = nil) async throws {
        let clean = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !clean.isEmpty else {
            throw GitError.commandFailed(command: "git tag", exitCode: 1, stderr: "标签名称不能为空。")
        }
        var args = ["tag"]
        if let message, !message.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            args.append(contentsOf: ["-a", clean, target, "-m", message])
        } else {
            args.append(contentsOf: [clean, target])
        }
        try await runner.runChecked(arguments: args, in: repoPath)
    }

    public func deleteTag(at repoPath: String, name: String) async throws {
        try await runner.runChecked(arguments: ["tag", "-d", name], in: repoPath)
    }

    public func fetchRemotes(at repoPath: String) async throws -> [RemoteInfo] {
        let output = try await runner.runChecked(
            arguments: ["remote", "-v"],
            in: repoPath,
            timeoutSeconds: 5
        )
        return GitParsers.parseRemotes(output)
    }
}
