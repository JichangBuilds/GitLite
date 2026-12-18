import Foundation
import Testing
import GitLiteCore
@testable import GitLite

@MainActor
struct WorkspaceTests {
    @Test func diffHighlights() throws {
        let diff = try #require(GitParsers.parseUnifiedDiff("diff --git a/a b/a\n--- a/a\n+++ b/a\n@@ -1 +1 @@\n-let a = 1\n+let a = 2\n").first)
        let hunk = try #require(diff.hunks.first)
        let line = try #require(hunk.lines.last)
        let text = CodeText(line: line, other: hunk.pairedLines[line.id], search: "").styled
        #expect(text.runs.count >= 3)
        #expect(DiffAnchor.matches(diff.hunks, mode: .unified, query: "LET").count == 2)
        #expect(DiffAnchor.matches(diff.hunks, mode: .split, query: "LET").count == 1)
        #expect(FileDiff(filePath: "large", rawText: String(repeating: "a", count: 1_000_001)).exceedsPreviewLimit)
    }

    @Test func fileEvents() async throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        var count = 0
        let monitor = RepositoryMonitor(path: folder.path) { count += 1 }
        defer { monitor.stop() }
        #expect(!RepositoryMonitor.relevant("/repo/.git/objects/ab/xyz"))
        #expect(RepositoryMonitor.relevant("/repo/.git/refs/heads/main"))
        for i in 0..<4 {
            try Data([UInt8(i)]).write(to: folder.appendingPathComponent("test.txt"))
        }
        for _ in 0..<30 {
            if count > 0 { break }
            try await Task.sleep(for: .milliseconds(100))
        }
        #expect(count == 1)
    }

    @Test func paletteAndSorting() {
        #expect(CommandPalette.matches("ftch", "获取 Fetch"))
        #expect(!CommandPalette.matches("fzz", "获取 Fetch"))
        let state = workspace()
        state.repositories = [RepositoryItem(path: "/A"), RepositoryItem(path: "/B"), RepositoryItem(path: "/Z", isPinned: true)]
        state.summaries["/B"] = RepositorySummary(path: "/B", unstagedCount: 1)
        state.preferences.repositoryOrder = "有改动优先"
        #expect(state.allSortedRepositories.map(\.name) == ["Z", "B", "A"])
    }

    @Test func gitEnvironmentAndIcon() async throws {
        let state = workspace()
        let runner = state.gitService.runner
        let version = try await runner.runChecked(arguments: ["--version"], in: "/")
        #expect(version.hasPrefix("git version "))
        #expect(DisplayPreferences.menuIcon.isTemplate)
        #expect(DisplayPreferences.menuIcon.size.width == 18)
    }

    @Test func fileSelectionSurvivesIndexChanges() {
        let first = FileChange(path: "a.png", status: .added, isStaged: false)
        let before = FileChange(path: "Sources/b.swift", status: .modified, isStaged: true)
        let after = FileChange(path: before.path, status: .modified, isStaged: false)
        #expect(after.directoryPath == "Sources")
        #expect(AppState.retainedFile(before, in: [first, after]) == after)
        #expect(AppState.retainedFile(before, in: [first, after, before]) == before)
    }

    @Test func independentOperations() async {
        let state = workspace()
        var entered = [String]()
        await state.runGitAction("/A", "A") {
            entered.append("A")
            await state.runGitAction("/A", "重复") { entered.append("重复") }
            await state.runGitAction("/B", "B") {
                entered.append("B")
                #expect(state.busyOperations.count == 2)
            }
            #expect(state.busyOperations == ["/A": "A"])
        }
        #expect(entered == ["A", "B"] && state.busyOperations.isEmpty)
    }

    @Test func commitAndPushRoundTrip() async throws {
        let state = workspace()
        let runner = state.gitService.runner
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: dir) }
        try await runner.runChecked(arguments: ["init", "--bare", "-b", "main", "upstream.git"], in: dir.path)
        try await runner.runChecked(arguments: ["clone", "upstream.git", "work"], in: dir.path)
        let work = dir.appendingPathComponent("work")
        for (key, value) in [("user.name", "Test"), ("user.email", "test@gitlite.local")] {
            try await runner.runChecked(arguments: ["config", key, value], in: work.path)
        }
        try "test\n".write(to: work.appendingPathComponent("file"), atomically: true, encoding: .utf8)
        state.selection = .repository(work.path)
        state.commitSummaryText = "测试提交"
        state.commitBodyText = "测试正文"
        await state.performCommit(stageAllFirst: true, push: true)
        let upstream = try await runner.runChecked(arguments: ["log", "-1", "--format=%B"], in: dir.appendingPathComponent("upstream.git").path)
        #expect(upstream.contains("测试提交\n\n测试正文"))
        #expect(state.commitSummaryText.isEmpty && state.commitBodyText.isEmpty)
        state.commitAmend = true
        for _ in 0..<100 {
            if !state.commitSummaryText.isEmpty { break }
            try await Task.sleep(for: .milliseconds(20))
        }
        #expect(state.commitBodyText == "测试正文")
        state.commitBodyText = "修改后的正文"
        state.commitAmend = false
        #expect(state.commitBodyText == "修改后的正文")
        try "next\n".write(to: work.appendingPathComponent("file"), atomically: true, encoding: .utf8)
        let pushed = await state.quickCommit(at: work.path, message: "菜单栏提交", push: true)
        let latest = try await runner.runChecked(arguments: ["log", "-1", "--format=%s"], in: dir.appendingPathComponent("upstream.git").path)
        #expect(pushed && latest.contains("菜单栏提交"))
    }

    @Test func largeDiff() throws {
        let raw = "diff --git a/a b/a\n--- a/a\n+++ b/a\n@@ -0,0 +1,10000 @@\n" + String(repeating: "+line\n", count: 10000)
        let diff = try #require(GitParsers.parseUnifiedDiff(raw).first)
        #expect(diff.exceedsPreviewLimit && diff.totalAdditions == 10000)
        #expect(diff.hunks.first?.splitRows.count == 10000)
    }

    @Test func selectedDiffSurvivesRealIndexRoundTrip() async throws {
        let state = workspace()
        let runner = state.gitService.runner
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: dir) }
        try await runner.runChecked(arguments: ["init", "-b", "main"], in: dir.path)
        let target = dir.appendingPathComponent("z.swift")
        try Data("let value = 1\n".utf8).write(to: target)
        try await state.gitService.stageAll(at: dir.path)
        try await runner.runChecked(arguments: ["-c", "user.name=Tester", "-c", "user.email=test@gitlite.local", "commit", "-m", "base"], in: dir.path)
        try Data("let value = 2\n".utf8).write(to: target)
        try Data([0, 1, 2]).write(to: dir.appendingPathComponent("a.png"))
        state.selection = .repository(dir.path)
        await state.refreshActiveRepository()
        let files = try #require(state.workingStatus?.unstaged)
        let image = try #require(files.first { $0.path == "a.png" })
        let source = try #require(files.first { $0.path == "z.swift" })
        await state.loadDiff(for: image)
        #expect(state.selectedFileDiff?.isBinary == true)
        await state.loadDiff(for: source)
        await state.stageFile(source)
        let staged = try #require(state.selectedFile)
        #expect(staged.isStaged && staged.path == source.path)
        #expect(state.selectedFileDiff?.filePath == source.path)
        await state.unstageFile(staged)
        #expect(state.selectedFile == source)
        #expect(state.workingStatus?.staged.isEmpty == true)
        #expect(state.selectedFileDiff?.rawText.contains("+let value = 2") == true)
        #expect(state.selectedFileDiff?.filePath == source.path)
    }

    private func workspace() -> AppState {
        AppState(store: RepositoryStore(configURL: FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)))
    }

    @Test func independentSearchAndDrafts() {
        let state = workspace()
        state.repositories = [RepositoryItem(path: "/A"), RepositoryItem(path: "/B")]
        state.sidebarSearchQuery = "B"
        #expect(state.sidebarFilteredRepositories.count == 1)
        #expect(state.allSortedRepositories.count == 2)
        state.selection = .repository("/A")
        state.commitSummaryText = "A"
        state.commitBodyText = "body"
        state.commitAmend = true
        state.selection = .repository("/B")
        #expect(state.commitSummaryText.isEmpty && !state.commitAmend)
        state.commitSummaryText = "B"
        state.selection = .repository("/A")
        #expect(state.commitSummaryText == "A" && state.commitBodyText == "body" && state.commitAmend)
    }

    @Test func fileTreeMergesSameDirectoryAcrossHyphenSibling() {
        let files = [
            FileChange(path: "Sources/App.swift", status: .modified, isStaged: false),
            FileChange(path: "Sources-Tests/Test.swift", status: .modified, isStaged: false),
            FileChange(path: "Sources/Sub/View.swift", status: .added, isStaged: false)
        ]
        let expandedRows = FileTreeBuilder.build(files: files, isStaged: false, folded: [])
        let folderPaths: [String] = expandedRows.compactMap { row in
            if case .folder(let path, _, _, _) = row.kind { return path }
            return nil
        }
        #expect(folderPaths == ["Sources", "Sources/Sub", "Sources-Tests"])
        #expect(FileTreeBuilder.visibleFiles(from: expandedRows).map(\.path) == [
            "Sources/Sub/View.swift", "Sources/App.swift", "Sources-Tests/Test.swift"
        ])

        let foldedRows = FileTreeBuilder.build(files: files, isStaged: false, folded: ["false:Sources"])
        #expect(FileTreeBuilder.visibleFiles(from: foldedRows).map(\.path) == ["Sources-Tests/Test.swift"])
    }

    @Test func codeTextHighlightsAllMatchesPreservesWhitespaceBgAndSyntax() {
        let line = DiffLine(id: 1, kind: .addition, oldLineNumber: nil, newLineNumber: 1, content: "let foo = foo + 1", rawLine: "+let foo = foo + 1")
        let styledAll = CodeText(line: line, other: nil, search: "foo", fileExtension: "swift", showWhitespace: true).styled
        let yellowRuns = styledAll.runs.filter { $0.backgroundColor != nil }
        #expect(yellowRuns.count >= 2)
        #expect(String(styledAll.characters).contains("·"))

        // Verify whitespace visualization keeps search background highlight intact
        let spaceLine = DiffLine(id: 2, kind: .addition, oldLineNumber: nil, newLineNumber: 2, content: "a b c", rawLine: "+a b c")
        let withSpaceHighlight = CodeText(line: spaceLine, other: nil, search: "a b", fileExtension: "swift", showWhitespace: true).styled
        let dotRange = withSpaceHighlight.range(of: "·")
        #expect(dotRange != nil)
        #expect(withSpaceHighlight[dotRange!].backgroundColor != nil)

        // Verify Swift `#expect` is not miscolored as a shell comment, while Python `#` is
        let swiftDirective = DiffLine(id: 3, kind: .context, oldLineNumber: 1, newLineNumber: 1, content: "#expect(true)", rawLine: " #expect(true)")
        let swiftStyled = CodeText(line: swiftDirective, other: nil, search: "", fileExtension: "swift").styled
        #expect(swiftStyled.runs.count > 1)

        let pyComment = DiffLine(id: 4, kind: .context, oldLineNumber: 1, newLineNumber: 1, content: "# python comment", rawLine: " # python comment")
        let pyStyled = CodeText(line: pyComment, other: nil, search: "", fileExtension: "py").styled
        #expect(pyStyled.runs.count == 1)
    }

    @Test func preferencesPersistAndDecodeLegacyConfig() throws {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("legacy-\(UUID().uuidString).json")
        defer { try? FileManager.default.removeItem(at: url) }

        // Simulate a v1.0.0 config.json lacking all v1.3 preference fields
        let legacyJSON = """
        {
          "repositories": [],
          "preferences": {
            "diffViewMode": "unified",
            "autoFetchInterval": 300,
            "showMenuBarBadge": false,
            "scanMaxDepth": 4,
            "watchedScanDirectories": []
          }
        }
        """
        try Data(legacyJSON.utf8).write(to: url)
        let store = RepositoryStore(configURL: url)
        let loaded = store.load()
        #expect(loaded.preferences.diffViewMode == .unified)
        #expect(loaded.preferences.scanMaxDepth == 4)
        #expect(loaded.preferences.diffFontSize == 12)
        #expect(loaded.preferences.wrapDiffLines == true)
        #expect(loaded.preferences.pullStrategy == "merge")

        var updated = loaded
        updated.preferences.diffFontSize = 14
        updated.preferences.wrapDiffLines = false
        updated.preferences.showWhitespace = true
        updated.preferences.pullStrategy = "rebase"
        updated.preferences.treeViewMode = true
        try store.save(updated)

        let reloaded = store.load()
        #expect(reloaded.preferences.diffFontSize == 14)
        #expect(reloaded.preferences.wrapDiffLines == false)
        #expect(reloaded.preferences.showWhitespace == true)
        #expect(reloaded.preferences.pullStrategy == "rebase")
        #expect(reloaded.preferences.treeViewMode == true)
    }

    @Test func contextLinesResetWhenSwitchingFiles() async throws {
        let state = workspace()
        let runner = state.gitService.runner
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: dir) }
        try await runner.runChecked(arguments: ["init", "-b", "main"], in: dir.path)
        try "a1\n".write(to: dir.appendingPathComponent("a.swift"), atomically: true, encoding: .utf8)
        try "b1\n".write(to: dir.appendingPathComponent("b.swift"), atomically: true, encoding: .utf8)
        try await state.gitService.stageAll(at: dir.path)
        try await runner.runChecked(arguments: ["-c", "user.name=T", "-c", "user.email=t@t.local", "commit", "-m", "init"], in: dir.path)
        try "a2\n".write(to: dir.appendingPathComponent("a.swift"), atomically: true, encoding: .utf8)
        try "b2\n".write(to: dir.appendingPathComponent("b.swift"), atomically: true, encoding: .utf8)

        state.selection = .repository(dir.path)
        await state.refreshActiveRepository()
        let files = try #require(state.workingStatus?.unstaged)
        let fileA = try #require(files.first { $0.path == "a.swift" })
        let fileB = try #require(files.first { $0.path == "b.swift" })

        await state.loadDiff(for: fileA)
        state.contextLines = 23
        await state.reloadPreview()
        #expect(state.contextLines == 23)

        await state.loadDiff(for: fileB)
        #expect(state.contextLines == 3)
    }
}
