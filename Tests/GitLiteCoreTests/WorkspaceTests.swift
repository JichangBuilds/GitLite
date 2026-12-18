import Foundation
import Testing
import GitLiteCore
@testable import GitLite

@MainActor
struct WorkspaceTests {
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
