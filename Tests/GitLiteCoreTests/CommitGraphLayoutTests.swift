import Foundation
import Testing
@testable import GitLiteCore

@Suite("CommitGraphLayout 布局算法测试")
struct CommitGraphLayoutTests {
    private func makeCommit(_ hash: String, parents: [String]) -> CommitInfo {
        CommitInfo(
            hash: hash,
            shortHash: String(hash.prefix(7)),
            parentHashes: parents,
            authorName: "Tester",
            authorEmail: "test@example.com",
            authorDate: Date(),
            relativeDate: "just now",
            subject: "Commit \(hash)",
            body: "",
            refs: []
        )
    }

    @Test("空提交列表返回空布局")
    func emptyHistory() {
        #expect(CommitGraphLayout.buildRows(for: []).isEmpty)
    }

    @Test("线性历史全部保持在第 0 列且边连续")
    func linearHistory() {
        let commits = [
            makeCommit("c3", parents: ["c2"]),
            makeCommit("c2", parents: ["c1"]),
            makeCommit("c1", parents: [])
        ]
        let rows = CommitGraphLayout.buildRows(for: commits)
        #expect(rows.count == 3)
        for row in rows {
            #expect(row.lane == 0)
            #expect(row.laneCount == 1)
        }
        #expect(rows[0].incomingEdges.isEmpty)
        #expect(rows[0].outgoingEdges.count == 1)
        #expect(rows[1].incomingEdges.count == 1)
        #expect(rows[1].outgoingEdges.count == 1)
        #expect(rows[2].incomingEdges.count == 1)
        #expect(rows[2].outgoingEdges.isEmpty)
    }

    @Test("分支与合并图：主干保持第 0 列，特性分支展开至第 1 列并在分叉点自然合拢")
    func branchAndMergeTopology() {
        // M merges A (main) and B (feature); both descend from Base -> Init
        let commits = [
            makeCommit("M", parents: ["A", "B"]),
            makeCommit("B", parents: ["Base"]),
            makeCommit("A", parents: ["Base"]),
            makeCommit("Base", parents: ["Init"]),
            makeCommit("Init", parents: [])
        ]
        let rows = CommitGraphLayout.buildRows(for: commits)
        #expect(rows.count == 5)

        // M at lane 0, spawns outgoing edges to lane 0 (A) and lane 1 (B)
        #expect(rows[0].lane == 0)
        #expect(rows[0].outgoingEdges.count == 2)
        #expect(rows[0].outgoingEdges.contains { $0.fromLane == 0 && $0.toLane == 1 })

        // B at lane 1, while lane 0 passes through
        #expect(rows[1].lane == 1)
        #expect(rows[1].passThroughLanes.contains { $0.lane == 0 })

        // A at lane 0, while lane 1 passes through
        #expect(rows[2].lane == 0)
        #expect(rows[2].passThroughLanes.contains { $0.lane == 1 })

        // Base collapses lanes 0 and 1 back into lane 0!
        #expect(rows[3].lane == 0)
        #expect(rows[3].incomingEdges.count == 2)
        #expect(rows[3].incomingEdges.contains { $0.fromLane == 1 && $0.toLane == 0 })

        // Init returns to single lane 0
        #expect(rows[4].lane == 0)
        #expect(rows[4].laneCount == 1)
    }

    @Test("多父节点（Octopus Merge）正常分配多条轨道不崩溃")
    func octopusMerge() {
        let commits = [
            makeCommit("octo", parents: ["p1", "p2", "p3"]),
            makeCommit("p3", parents: ["root"]),
            makeCommit("p2", parents: ["root"]),
            makeCommit("p1", parents: ["root"]),
            makeCommit("root", parents: [])
        ]
        let rows = CommitGraphLayout.buildRows(for: commits)
        #expect(rows.count == 5)
        #expect(rows[0].outgoingEdges.count == 3)
        #expect(rows[4].lane == 0)
        #expect(rows[4].incomingEdges.count == 3)
    }
}
