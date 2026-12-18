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
