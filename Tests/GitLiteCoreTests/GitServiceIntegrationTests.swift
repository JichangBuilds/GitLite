import Foundation
import Testing
@testable import GitLiteCore

@Suite("GitService 真实仓库端到端集成测试")
struct GitServiceIntegrationTests {
    private let runner = GitCommandRunner()
    private let service = GitService()

    private func makeTempDir(prefix: String) throws -> URL {
        let dir = FileManager.default.temporaryDirectory
            .appendingPathComponent("\(prefix)-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        return dir
    }

    private func initRepo(at dir: URL) async throws {
        try await runner.runChecked(arguments: ["init", "-b", "main"], in: dir.path)
        try await runner.runChecked(arguments: ["config", "user.name", "GitLite Tester"], in: dir.path)
        try await runner.runChecked(arguments: ["config", "user.email", "tester@gitlite.local"], in: dir.path)
    }

    @Test func selectedLinesRoundTrip() async throws {
        let repo = try makeTempDir(prefix: "lines")
        defer { try? FileManager.default.removeItem(at: repo) }
        try await initRepo(at: repo)
        let url = repo.appendingPathComponent("a.txt")
        try "one\nold\nthree\n".write(to: url, atomically: true, encoding: .utf8)
        try await service.stageAll(at: repo.path)
        _ = try await service.commit(at: repo.path, message: "start")
        try "one\nnew\ndebug\nthree\n".write(to: url, atomically: true, encoding: .utf8)
        let status = try await service.fetchStatus(at: repo.path)
        let diff = try await service.fetchDiff(at: repo.path, file: status.unstaged[0])
        let hunk = try #require(diff.hunks.first)
        let ids = Set(hunk.lines.filter { ["old", "new"].contains($0.content) }.map(\.id))
        try await service.applyLines(at: repo.path, diff: diff, hunk: hunk, ids: ids, action: .stage)
        let staged = try await runner.runChecked(arguments: ["show", ":a.txt"], in: repo.path)
        #expect(staged == "one\nnew\nthree\n")
        let middle = try await service.fetchStatus(at: repo.path)
        let cached = try await service.fetchDiff(at: repo.path, file: middle.staged[0])
        let block = try #require(cached.hunks.first)
        let addition = try #require(block.lines.first { $0.kind == .addition })
        try await service.applyLines(at: repo.path, diff: cached, hunk: block, ids: [addition.id], action: .unstage)
        let index = try await runner.runChecked(arguments: ["show", ":a.txt"], in: repo.path)
        #expect(index == "one\nthree\n")
        let debug = try #require(hunk.lines.first { $0.content == "debug" })
        try await service.applyLines(at: repo.path, diff: diff, hunk: hunk, ids: [debug.id], action: .discard)
        let text = try String(contentsOf: url, encoding: .utf8)
        #expect(text == "one\nnew\nthree\n")
    }

    @Test func rawImageVersions() async throws {
        let dir = try makeTempDir(prefix: "image")
        defer { try? FileManager.default.removeItem(at: dir) }
        try await initRepo(at: dir)
        let bytes = Data([137,80,78,71,13,10,26,10,0,255])
        try bytes.write(to: dir.appendingPathComponent("图.png"))
        try await service.stageAll(at: dir.path)
        let result = try await runner.run(arguments: ["show", ":图.png"], in: dir.path)
        #expect(result.bytes == bytes)
    }

    @Test func literalBatch() async throws {
        let repo = try makeTempDir(prefix: "batch")
        defer { try? FileManager.default.removeItem(at: repo) }
        try await initRepo(at: repo)
        for name in ["a*", "abc", "中文"] {
            try name.write(to: repo.appendingPathComponent(name), atomically: true, encoding: .utf8)
        }
        let initial = try await service.fetchStatus(at: repo.path)
        try await service.changeIndex(at: repo.path, files: initial.unstaged.filter { $0.path != "abc" }, stage: true)
        let status = try await service.fetchStatus(at: repo.path)
        #expect(status.staged.count == 2 && status.unstaged.first?.path == "abc")
        try await service.changeIndex(at: repo.path, files: status.staged, stage: false)
        let result = try await service.fetchStatus(at: repo.path)
        #expect(result.unstaged.count == 3)
        try await service.stageFile(at: repo.path, path: "a*")
        let single = try await service.fetchStatus(at: repo.path)
        #expect(single.staged.map(\.path) == ["a*"])
        let diff = try await service.fetchDiff(at: repo.path, file: single.staged[0])
        #expect(diff.filePath == "a*")
    }

    @Test("未初始化分支（Unborn Branch）暂存、取消暂存与中文多行提交")
    func unbornBranchStageUnstageAndCommit() async throws {
        let repo = try makeTempDir(prefix: "gitlite-unborn")
        defer { try? FileManager.default.removeItem(at: repo) }
        try await initRepo(at: repo)

        let fileURL = repo.appendingPathComponent("中文 笔记.md")
        try "你好 GitLite\n第二行\n".write(to: fileURL, atomically: true, encoding: .utf8)

        let status1 = try await service.fetchStatus(at: repo.path)
        #expect(status1.summary.isUnbornBranch)
        #expect(status1.unstaged.count == 1)
        #expect(status1.unstaged[0].path == "中文 笔记.md")

        // Stage & then unstage on unborn branch (no HEAD yet!)
        try await service.stageFile(at: repo.path, path: "中文 笔记.md")
        let status2 = try await service.fetchStatus(at: repo.path)
        #expect(status2.staged.count == 1)
        #expect(status2.unstaged.isEmpty)

        try await service.unstageFile(at: repo.path, path: "中文 笔记.md")
        let status3 = try await service.fetchStatus(at: repo.path)
        #expect(status3.staged.isEmpty)
        #expect(status3.unstaged.count == 1)

        // Stage all & commit with Chinese multiline message
        try await service.stageAll(at: repo.path)
        _ = try await service.commit(at: repo.path, message: "初始化仓库\n\n添加中文笔记与基础内容")

        let commits = try await service.fetchCommits(at: repo.path)
        #expect(commits.count == 1)
        for (mode, term) in [(HistorySearch.message, "基础"), (.author, "Tester"), (.code, "你好")] {
            let matches = try await service.fetchCommits(at: repo.path, searchQuery: term, mode: mode)
            #expect(matches.count == 1)
            #expect(CommitGraphLayout.buildRows(for: matches, searching: true).first?.laneCount == 0)
        }
        let previous = try await service.lastMessage(at: repo.path)
        #expect(previous.summary == "初始化仓库" && previous.body == "添加中文笔记与基础内容")
        #expect(commits[0].subject == "初始化仓库")
        #expect(commits[0].body == "添加中文笔记与基础内容")

        let files = try await service.fetchCommitFiles(at: repo.path, hash: commits[0].hash)
        #expect(files.count == 1)
        #expect(files[0].path == "中文 笔记.md")
        let destination = "新\t名字.md"
        try FileManager.default.moveItem(at: fileURL, to: repo.appendingPathComponent(destination))
        try "你好 GitLite\n第二行\n新增\n".write(to: repo.appendingPathComponent(destination), atomically: true, encoding: .utf8)
        try await service.stageAll(at: repo.path)
        _ = try await service.commit(at: repo.path, message: "重命名")
        let renamed = try await service.fetchCommitFiles(at: repo.path, hash: "HEAD")
        let history = try await service.fileHistory(at: repo.path, file: destination)
        #expect(history.contains("初始化仓库") && history.contains("重命名"))
        let patch = try await service.exportPatch(at: repo.path, hash: "HEAD")
        #expect(String(decoding: patch, as: UTF8.self).contains("diff --git"))
        let undone = try await service.undoLast(at: repo.path)
        #expect(undone.summary == "重命名")
        try service.ignore(at: repo.path, pattern: "*.tmp")
        try service.ignore(at: repo.path, pattern: "*.tmp")
        let rules = try String(contentsOf: repo.appendingPathComponent(".gitignore"), encoding: .utf8)
        #expect(rules == "*.tmp\n")
        #expect(renamed.first?.oldPath == "中文 笔记.md")
        #expect(renamed.first?.path == destination && renamed.first?.additions == 1)
    }

    @Test("Hunk 级精细暂存、取消暂存与丢弃代码块")
    func hunkLevelStageUnstageAndDiscard() async throws {
        let repo = try makeTempDir(prefix: "gitlite-hunks")
        defer { try? FileManager.default.removeItem(at: repo) }
        try await initRepo(at: repo)

        let fileURL = repo.appendingPathComponent("code.txt")
        let originalLines = (1...30).map { "line \($0)" }
        try (originalLines.joined(separator: "\n") + "\n").write(to: fileURL, atomically: true, encoding: .utf8)
        try await service.stageAll(at: repo.path)
        _ = try await service.commit(at: repo.path, message: "Initial 30 lines")

        // Edit line 2 (Hunk 0) and line 28 (Hunk 1)
        var modified = originalLines
        modified[1] = "line 2 MODIFIED"
        modified[27] = "line 28 MODIFIED"
        try (modified.joined(separator: "\n") + "\n").write(to: fileURL, atomically: true, encoding: .utf8)

        let statusBefore = try await service.fetchStatus(at: repo.path)
        let unstagedFile = try #require(statusBefore.unstaged.first)
        let unstagedDiff = try await service.fetchDiff(at: repo.path, file: unstagedFile)
        #expect(unstagedDiff.hunks.count == 2)

        // 1. Stage ONLY Hunk 0
        try await service.stageHunk(at: repo.path, fileDiff: unstagedDiff, hunk: unstagedDiff.hunks[0])

        let statusAfterStage = try await service.fetchStatus(at: repo.path)
        #expect(statusAfterStage.staged.count == 1)
        #expect(statusAfterStage.unstaged.count == 1)

        let stagedDiff = try await service.fetchDiff(at: repo.path, file: statusAfterStage.staged[0])
        let remainingUnstagedDiff = try await service.fetchDiff(at: repo.path, file: statusAfterStage.unstaged[0])
        #expect(stagedDiff.hunks.count == 1)
        #expect(stagedDiff.rawText.contains("line 2 MODIFIED"))
        #expect(!stagedDiff.rawText.contains("line 28 MODIFIED"))
        #expect(remainingUnstagedDiff.hunks.count == 1)
        #expect(remainingUnstagedDiff.rawText.contains("line 28 MODIFIED"))

        // 2. Unstage Hunk 0
        try await service.unstageHunk(at: repo.path, fileDiff: stagedDiff, hunk: stagedDiff.hunks[0])
        let statusAfterUnstage = try await service.fetchStatus(at: repo.path)
        #expect(statusAfterUnstage.staged.isEmpty)
        let restoredBothDiff = try await service.fetchDiff(at: repo.path, file: statusAfterUnstage.unstaged[0])
        #expect(restoredBothDiff.hunks.count == 2)

        // 3. Discard ONLY Hunk 1 (line 28) — line 2 edit must remain intact!
        try await service.discardHunk(at: repo.path, fileDiff: restoredBothDiff, hunk: restoredBothDiff.hunks[1])
        let contentAfterDiscard = try String(contentsOf: fileURL, encoding: .utf8)
        #expect(contentAfterDiscard.contains("line 2 MODIFIED"))
        #expect(!contentAfterDiscard.contains("line 28 MODIFIED"))
        #expect(contentAfterDiscard.contains("line 28\n"))
    }

    @Test("分支切换、合并冲突检测、中止合并与 Stash 完整周期")
    func branchesMergeConflictAndStashLifecycle() async throws {
        let repo = try makeTempDir(prefix: "gitlite-branch-stash")
        defer { try? FileManager.default.removeItem(at: repo) }
        try await initRepo(at: repo)

        let targetURL = repo.appendingPathComponent("shared.txt")
        try "base\n".write(to: targetURL, atomically: true, encoding: .utf8)
        try await service.stageAll(at: repo.path)
        _ = try await service.commit(at: repo.path, message: "Base commit")

        // Branch feature/conflict
        try await service.createBranch(at: repo.path, name: "feature/conflict", checkout: true)
        try "feature version\n".write(to: targetURL, atomically: true, encoding: .utf8)
        try await service.stageAll(at: repo.path)
        _ = try await service.commit(at: repo.path, message: "Feature change")

        // Switch back to main and make conflicting edit
        try await service.checkoutBranch(at: repo.path, name: "main")
        try "main version\n".write(to: targetURL, atomically: true, encoding: .utf8)
        try await service.stageAll(at: repo.path)
        _ = try await service.commit(at: repo.path, message: "Main change")

        // Merge should fail with conflict
        await #expect(throws: GitError.self) {
            try await service.mergeBranch(at: repo.path, name: "feature/conflict")
        }

        let conflictStatus = try await service.fetchStatus(at: repo.path)
        #expect(conflictStatus.summary.isMerging)
        #expect(conflictStatus.conflicted.count == 1)
        #expect(conflictStatus.conflicted[0].path == "shared.txt")

        // Abort merge restores clean state
        try await service.resolve(at: repo.path, file: conflictStatus.conflicted[0], ours: true)
        let resolved = try await service.fetchStatus(at: repo.path)
        #expect(resolved.conflicted.isEmpty)
        try await service.abortMerge(at: repo.path)
        let cleanStatus = try await service.fetchStatus(at: repo.path)
        #expect(!cleanStatus.summary.isMerging)
        #expect(cleanStatus.summary.isClean)

        // Stash lifecycle (tracked + untracked)
        try "wip tracked\n".write(to: targetURL, atomically: true, encoding: .utf8)
        let untrackedURL = repo.appendingPathComponent("draft.txt")
        try "wip untracked\n".write(to: untrackedURL, atomically: true, encoding: .utf8)

        try await service.createStash(at: repo.path, message: "保存草稿", includeUntracked: true)
        let afterStash = try await service.fetchStatus(at: repo.path)
        #expect(afterStash.summary.isClean)
        #expect(afterStash.summary.stashCount == 1)

        let stashes = try await service.fetchStashes(at: repo.path)
        #expect(stashes.count == 1)
        #expect(stashes[0].message.contains("保存草稿"))

        let stashDiffs = try await service.fetchStashDiffs(at: repo.path, index: 0)
        #expect(!stashDiffs.isEmpty)

        try await service.popStash(at: repo.path, index: 0)
        let afterPop = try await service.fetchStatus(at: repo.path)
        #expect(afterPop.summary.stashCount == 0)
        try await service.stageFile(at: repo.path, path: "shared.txt")
        try await service.createStash(at: repo.path, keepIndex: true)
        let kept = try await service.fetchStatus(at: repo.path)
        #expect(kept.staged.count == 1 && kept.unstaged.isEmpty)
        let entries = try await service.fetchStashes(at: repo.path)
        try await service.validateStash(at: repo.path, entry: entries[0])
        try await service.unstageAll(at: repo.path)
        try await service.discardFile(at: repo.path, file: afterPop.unstaged.first { $0.path == "shared.txt" }!)
        try await runner.runChecked(arguments: ["stash", "branch", "restored", entries[0].id], in: repo.path)
        let restored = try await service.fetchStatus(at: repo.path)
        #expect(restored.summary.branchName == "restored" && restored.summary.stashCount == 0)
        #expect(FileManager.default.fileExists(atPath: untrackedURL.path))
        #expect(try String(contentsOf: targetURL, encoding: .utf8) == "wip tracked\n")
    }

    @Test("远程仓库 Push / Fetch / Pull、领先/落后计数、搜索与标签管理")
    func remoteSyncSearchAndTags() async throws {
        let root = try makeTempDir(prefix: "gitlite-remote-suite")
        defer { try? FileManager.default.removeItem(at: root) }

        let bareURL = root.appendingPathComponent("origin.git")
        let cloneA = root.appendingPathComponent("cloneA")
        let cloneB = root.appendingPathComponent("cloneB")
        try FileManager.default.createDirectory(at: bareURL, withIntermediateDirectories: true)
        try await runner.runChecked(arguments: ["init", "--bare", "-b", "main"], in: bareURL.path)

        // Clone A & push initial commit
        try await runner.runChecked(arguments: ["clone", bareURL.path, cloneA.path], in: root.path)
        try await runner.runChecked(arguments: ["config", "user.name", "Alice"], in: cloneA.path)
        try await runner.runChecked(arguments: ["config", "user.email", "alice@example.com"], in: cloneA.path)
        try "v1\n".write(to: cloneA.appendingPathComponent("app.txt"), atomically: true, encoding: .utf8)
        try await service.stageAll(at: cloneA.path)
        _ = try await service.commit(at: cloneA.path, message: "feat: initial release")
        try await service.push(at: cloneA.path, setUpstream: true)

        // Clone B & push a second commit
        try await runner.runChecked(arguments: ["clone", bareURL.path, cloneB.path], in: root.path)
        try await runner.runChecked(arguments: ["config", "user.name", "Bob"], in: cloneB.path)
        try await runner.runChecked(arguments: ["config", "user.email", "bob@example.com"], in: cloneB.path)
        try "v2\n".write(to: cloneB.appendingPathComponent("app.txt"), atomically: true, encoding: .utf8)
        try await service.stageAll(at: cloneB.path)
        _ = try await service.commit(at: cloneB.path, message: "fix: remote hotfix from Bob")
        try await service.push(at: cloneB.path)

        // Clone A fetches -> sees behind == 1 -> pulls -> behind == 0
        try await service.fetch(at: cloneA.path)
        let behindStatus = try await service.fetchStatus(at: cloneA.path)
        #expect(behindStatus.summary.behind == 1)
        #expect(behindStatus.summary.ahead == 0)

        try await service.pull(at: cloneA.path)
        let syncedStatus = try await service.fetchStatus(at: cloneA.path)
        #expect(syncedStatus.summary.behind == 0)

        // Create local commit -> ahead == 1 -> push -> ahead == 0
        try "v3\n".write(to: cloneA.appendingPathComponent("app.txt"), atomically: true, encoding: .utf8)
        try await service.stageAll(at: cloneA.path)
        _ = try await service.commit(at: cloneA.path, message: "chore: local bump")
        let aheadStatus = try await service.fetchStatus(at: cloneA.path)
        #expect(aheadStatus.summary.ahead == 1)

        try await service.push(at: cloneA.path)
        let afterPush = try await service.fetchStatus(at: cloneA.path)
        #expect(afterPush.summary.ahead == 0)

        // Search commits by author and subject
        let bobCommits = try await service.fetchCommits(at: cloneA.path, searchQuery: "Bob")
        #expect(bobCommits.count == 1)
        #expect(bobCommits[0].subject.contains("hotfix"))

        // Tag create & delete
        try await service.createTag(at: cloneA.path, name: "v1.0.0", message: "正式发布")
        let tags = try await service.fetchTags(at: cloneA.path)
        #expect(tags.contains { $0.name == "v1.0.0" })
        try await service.deleteTag(at: cloneA.path, name: "v1.0.0")
        let tagsAfterDelete = try await service.fetchTags(at: cloneA.path)
        #expect(tagsAfterDelete.isEmpty)
    }

    @Test("批量 Pull：并发拉取所有落后仓库并汇总结果")
    func pullAllRepositoriesBatch() async throws {
        let root = try makeTempDir(prefix: "gitlite-pull-all")
        defer { try? FileManager.default.removeItem(at: root) }

        let bareURL = root.appendingPathComponent("origin.git")
        try FileManager.default.createDirectory(at: bareURL, withIntermediateDirectories: true)
        try await runner.runChecked(arguments: ["init", "--bare", "-b", "main"], in: bareURL.path)

        let seed = root.appendingPathComponent("seed")
        try await runner.runChecked(arguments: ["clone", bareURL.path, seed.path], in: root.path)
        try await runner.runChecked(arguments: ["config", "user.name", "Alice"], in: seed.path)
        try await runner.runChecked(arguments: ["config", "user.email", "alice@example.com"], in: seed.path)
        try "v1\n".write(to: seed.appendingPathComponent("app.txt"), atomically: true, encoding: .utf8)
        try await service.stageAll(at: seed.path)
        _ = try await service.commit(at: seed.path, message: "feat: initial release")
        try await service.push(at: seed.path, setUpstream: true)

        try await runner.runChecked(arguments: ["branch", "done"], in: seed.path)
        try await runner.runChecked(arguments: ["branch", "-m", "--", "done", "merged"], in: seed.path)
        let candidates = try await service.mergedBranches(at: seed.path)
        #expect(candidates == ["merged"])
        try await runner.runChecked(arguments: ["push", "-u", "--", "origin", "refs/heads/merged:refs/heads/merged"], in: seed.path)
        try await runner.runChecked(arguments: ["push", "--delete", "--", "origin", "refs/heads/merged"], in: seed.path)
        try await runner.runChecked(arguments: ["tag", "v1"], in: seed.path)
        try await runner.runChecked(arguments: ["push", "--", "origin", "refs/tags/v1"], in: seed.path)
        let cloneA = root.appendingPathComponent("cloneA")
        let cloneB = root.appendingPathComponent("cloneB")
        try await runner.runChecked(arguments: ["clone", bareURL.path, cloneA.path], in: root.path)
        try await runner.runChecked(arguments: ["clone", bareURL.path, cloneB.path], in: root.path)

        try "v2\n".write(to: seed.appendingPathComponent("app.txt"), atomically: true, encoding: .utf8)
        try await service.stageAll(at: seed.path)
        _ = try await service.commit(at: seed.path, message: "feat: second release")
        try await service.push(at: seed.path)

        let scanner = RepositoryScanner(gitService: service)
        let report = await scanner.pullAllRepositories(paths: [cloneA.path, cloneB.path])
        #expect(report.total == 2)
        #expect(report.succeeded == 2)
        #expect(report.failed.isEmpty)

        #expect(report.updated.count == 2)
        try "dirty".write(to: cloneA.appendingPathComponent("new"), atomically: true, encoding: .utf8)
        try await runner.runChecked(arguments: ["checkout", "--detach"], in: cloneB.path)
        let second = await scanner.pullAllRepositories(paths: [cloneA.path, cloneB.path, seed.path])
        #expect(second.skipped.count == 2 && second.current == [seed.path])
        for path in [cloneA.path, cloneB.path] {
            let status = try await service.fetchStatus(at: path)
            #expect(status.summary.behind == 0)
            #expect(status.summary.lastCommitSubject == "feat: second release")
        }
    }

    @Test("多仓库目录扫描、并发刷新、持久化配置与外部工具探测")
    func scannerStoreAndExternalTools() async throws {
        let workspace = try makeTempDir(prefix: "gitlite-scan")
        defer { try? FileManager.default.removeItem(at: workspace) }

        let repo1 = workspace.appendingPathComponent("alpha")
        let repo2 = workspace.appendingPathComponent("group/beta")
        let ignoredRepo = workspace.appendingPathComponent("node_modules/ignored-pkg")
        try FileManager.default.createDirectory(at: repo1, withIntermediateDirectories: true)
        try FileManager.default.createDirectory(at: repo2, withIntermediateDirectories: true)
        try FileManager.default.createDirectory(at: ignoredRepo, withIntermediateDirectories: true)

        try await initRepo(at: repo1)
        try await initRepo(at: repo2)
        try await initRepo(at: ignoredRepo)

        try "dirty\n".write(to: repo1.appendingPathComponent("a.txt"), atomically: true, encoding: .utf8)

        let scanner = RepositoryScanner(gitService: service)
        let discovered = scanner.discoverRepositories(in: [workspace.path], maxDepth: 3)
        #expect(discovered.count == 2)
        #expect(discovered.contains(repo1.standardizedFileURL.path))
        #expect(discovered.contains(repo2.standardizedFileURL.path))
        #expect(!discovered.contains(ignoredRepo.standardizedFileURL.path))

        let summaries = await scanner.refreshSummaries(for: discovered)
        #expect(summaries.count == 2)
        #expect(summaries[repo1.standardizedFileURL.path]?.untrackedCount == 1)
        #expect(summaries[repo2.standardizedFileURL.path]?.isClean == true)

        // Persistence round-trip
        let storeURL = workspace.appendingPathComponent("config.json")
        let store = RepositoryStore(configURL: storeURL)
        let initialState = PersistedAppState(
            repositories: discovered.map { RepositoryItem(path: $0) },
            preferences: AppPreferences(diffViewMode: .split, autoFetchInterval: .fifteenMinutes, scanMaxDepth: 4),
            lastSelectedRepositoryPath: discovered.first
        )
        try store.save(initialState)
        let loaded = store.load()
        #expect(loaded.repositories.count == 2)
        #expect(loaded.preferences.autoFetchInterval == .fifteenMinutes)
        #expect(loaded.preferences.scanMaxDepth == 4)

        // External tools detection on macOS must at least detect Terminal.app
        let terminals = ExternalToolsService.detectTerminals()
        #expect(!terminals.isEmpty)
        #expect(terminals.contains { $0.id == "terminal" })
    }

    @Test("边界场景：Amend 提交、丢弃文件、Cherry-pick、Revert、未合并分支保护与不存在路径容错")
    func edgeCasesAmendDiscardCherryPickRevertAndErrors() async throws {
        let repo = try makeTempDir(prefix: "gitlite-edges")
        defer { try? FileManager.default.removeItem(at: repo) }
        try await initRepo(at: repo)

        let fileA = repo.appendingPathComponent("a.txt")
        let fileB = repo.appendingPathComponent("b.txt")
        try "hello\n".write(to: fileA, atomically: true, encoding: .utf8)
        try await service.stageAll(at: repo.path)
        _ = try await service.commit(at: repo.path, message: "feat: first")

        // Amend commit message
        _ = try await service.commit(at: repo.path, message: "feat: first amended", amend: true)
        let afterAmend = try await service.fetchCommits(at: repo.path)
        #expect(afterAmend.count == 1)
        #expect(afterAmend[0].subject == "feat: first amended")

        // Discard modified tracked file & discard untracked file
        try "modified\n".write(to: fileA, atomically: true, encoding: .utf8)
        try "temp\n".write(to: fileB, atomically: true, encoding: .utf8)
        let st = try await service.fetchStatus(at: repo.path)
        let trackedChange = try #require(st.unstaged.first { $0.path == "a.txt" })
        let untrackedChange = try #require(st.unstaged.first { $0.path == "b.txt" })

        try await service.discardFile(at: repo.path, file: trackedChange)
        try await service.discardFile(at: repo.path, file: untrackedChange)
        #expect(try String(contentsOf: fileA, encoding: .utf8) == "hello\n")
        #expect(!FileManager.default.fileExists(atPath: fileB.path))

        // Create unmerged feature branch -> safe delete must fail with friendly message, force delete succeeds
        try await service.createBranch(at: repo.path, name: "feature/exp", checkout: true)
        let expFile = repo.appendingPathComponent("exp.txt")
        try "experiment\n".write(to: expFile, atomically: true, encoding: .utf8)
        try await service.stageAll(at: repo.path)
        _ = try await service.commit(at: repo.path, message: "feat: experiment commit")
        let expCommit = try #require(try await service.fetchCommits(at: repo.path).first)

        try await service.checkoutBranch(at: repo.path, name: "main")

        // Safe delete fails on unmerged branch
        do {
            try await service.deleteBranch(at: repo.path, name: "feature/exp", force: false)
            Issue.record("Safe deleting an unmerged branch should throw an error")
        } catch let err as GitError {
            #expect(err.localizedDescription.contains("未合并"))
        }

        // Cherry-pick experiment commit onto main, then Revert it
        try await service.cherryPick(at: repo.path, hash: expCommit.hash)
        #expect(FileManager.default.fileExists(atPath: expFile.path))
        let pickedHead = try #require(try await service.fetchCommits(at: repo.path).first)

        try await service.revertCommit(at: repo.path, hash: pickedHead.hash)
        #expect(!FileManager.default.fileExists(atPath: expFile.path))

        // Force delete branch succeeds
        try await service.deleteBranch(at: repo.path, name: "feature/exp", force: true)
        let remainingBranches = try await service.fetchBranches(at: repo.path)
        #expect(!remainingBranches.contains { $0.name == "feature/exp" })

        // Non-existent path returns graceful summary with errorMessage instead of throwing
        let missingSummary = await service.fetchSummary(at: "/tmp/non-existent-gitlite-path-\(UUID().uuidString)")
        #expect(missingSummary.errorMessage != nil)
    }

    @Test("Hunk 级暂存在文件末尾无换行符 (No newline at end of file) 时依然精准生效")
    func hunkStageWithNoTrailingNewline() async throws {
        let repo = try makeTempDir(prefix: "gitlite-nonewline")
        defer { try? FileManager.default.removeItem(at: repo) }
        try await initRepo(at: repo)

        let fileURL = repo.appendingPathComponent("no_nl.txt")
        let lines = (1...20).map { "row \($0)" }
        // Intentionally NO trailing newline
        try lines.joined(separator: "\n").write(to: fileURL, atomically: true, encoding: .utf8)
        try await service.stageAll(at: repo.path)
        _ = try await service.commit(at: repo.path, message: "init no newline")

        var edited = lines
        edited[0] = "row 1 CHANGED"
        edited[19] = "row 20 CHANGED"
        try edited.joined(separator: "\n").write(to: fileURL, atomically: true, encoding: .utf8)

        let st = try await service.fetchStatus(at: repo.path)
        let diff = try await service.fetchDiff(at: repo.path, file: try #require(st.unstaged.first))
        #expect(diff.hunks.count == 2)

        // Stage ONLY the last hunk (which contains `\ No newline at end of file`)
        try await service.stageHunk(at: repo.path, fileDiff: diff, hunk: diff.hunks[1])

        let after = try await service.fetchStatus(at: repo.path)
        #expect(after.staged.count == 1)
        #expect(after.unstaged.count == 1)
        let stagedDiff = try await service.fetchDiff(at: repo.path, file: after.staged[0])
        #expect(stagedDiff.rawText.contains("row 20 CHANGED"))
        #expect(!stagedDiff.rawText.contains("row 1 CHANGED"))
    }
}
