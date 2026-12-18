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
}
