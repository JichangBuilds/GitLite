import Foundation

public struct GraphEdge: Hashable, Sendable {
    public let fromLane: Int
    public let toLane: Int
    public let colorIndex: Int

    public init(fromLane: Int, toLane: Int, colorIndex: Int) {
        self.fromLane = fromLane
        self.toLane = toLane
        self.colorIndex = colorIndex
    }
}

public struct CommitGraphRow: Identifiable, Hashable, Sendable {
    public var id: String { commit.hash }
    public let commit: CommitInfo
    public let lane: Int
    public let colorIndex: Int
    /// Vertical lines passing uninterrupted from top to bottom of this row.
    public let passThroughLanes: [(lane: Int, colorIndex: Int)]
    /// Lines coming from top edge into this commit's node `(lane, center)`.
    public let incomingEdges: [GraphEdge]
    /// Lines going from this commit's node `(lane, center)` down to bottom edge.
    public let outgoingEdges: [GraphEdge]
    /// Maximum active lane width in this row.
    public let laneCount: Int

    public static func == (lhs: CommitGraphRow, rhs: CommitGraphRow) -> Bool {
        lhs.commit == rhs.commit &&
        lhs.lane == rhs.lane &&
        lhs.colorIndex == rhs.colorIndex &&
        lhs.incomingEdges == rhs.incomingEdges &&
        lhs.outgoingEdges == rhs.outgoingEdges &&
        lhs.laneCount == rhs.laneCount &&
        lhs.passThroughLanes.count == rhs.passThroughLanes.count &&
        zip(lhs.passThroughLanes, rhs.passThroughLanes).allSatisfy { $0.lane == $1.lane && $0.colorIndex == $1.colorIndex }
    }

    public func hash(into hasher: inout Hasher) {
        hasher.combine(commit.hash)
        hasher.combine(lane)
        hasher.combine(colorIndex)
        hasher.combine(laneCount)
    }
}

/// Deterministic Git Commit Graph lane layout engine.
/// Keeps primary branch lineage straight on the leftmost available lane while rendering smooth merges & forks.
public enum CommitGraphLayout {
    private struct LaneSlot {
        var expectedHash: String
        var colorIndex: Int
    }

    public static func buildRows(for commits: [CommitInfo], searching: Bool = false) -> [CommitGraphRow] {
        if searching {
            return commits.map { CommitGraphRow(commit: $0, lane: 0, colorIndex: 0, passThroughLanes: [], incomingEdges: [], outgoingEdges: [], laneCount: 0) }
        }
        guard !commits.isEmpty else { return [] }

        var activeLanes: [LaneSlot?] = []
        var nextColorIndex = 0
        var rows: [CommitGraphRow] = []
        rows.reserveCapacity(commits.count)

        for commit in commits {
            // 1. Find every active lane expecting this commit
            var matchingIndices: [Int] = []
            for (idx, slot) in activeLanes.enumerated() {
                if slot?.expectedHash == commit.hash {
                    matchingIndices.append(idx)
                }
            }

            let commitLane: Int
            let commitColor: Int
            var incomingEdges: [GraphEdge] = []

            if let primaryLane = matchingIndices.first, let primarySlot = activeLanes[primaryLane] {
                commitLane = primaryLane
                commitColor = primarySlot.colorIndex
                for laneIdx in matchingIndices {
                    if let slot = activeLanes[laneIdx] {
                        incomingEdges.append(GraphEdge(
                            fromLane: laneIdx,
                            toLane: commitLane,
                            colorIndex: slot.colorIndex
                        ))
                    }
                    if laneIdx != commitLane {
                        activeLanes[laneIdx] = nil
                    }
                }
            } else {
                // New branch tip not yet tracked by any active lane
                commitColor = nextColorIndex
                nextColorIndex += 1
                if let freeIdx = activeLanes.firstIndex(where: { $0 == nil }) {
                    commitLane = freeIdx
                    activeLanes[freeIdx] = LaneSlot(expectedHash: commit.hash, colorIndex: commitColor)
                } else {
                    commitLane = activeLanes.count
                    activeLanes.append(LaneSlot(expectedHash: commit.hash, colorIndex: commitColor))
                }
            }

            // 2. Capture pass-through lanes (all other active lanes unaffected by this commit)
            var passThrough: [(lane: Int, colorIndex: Int)] = []
            for (idx, slot) in activeLanes.enumerated() where idx != commitLane {
                if let slot {
                    passThrough.append((lane: idx, colorIndex: slot.colorIndex))
                }
            }

            // 3. Route outgoing edges to parents
            var outgoingEdges: [GraphEdge] = []

            if commit.parentHashes.isEmpty {
                // Root commit: free its lane
                activeLanes[commitLane] = nil
            } else {
                // Primary parent continues straight down in commitLane (keeping main branch vertical)
                let primaryParent = commit.parentHashes[0]
                activeLanes[commitLane] = LaneSlot(expectedHash: primaryParent, colorIndex: commitColor)
                outgoingEdges.append(GraphEdge(
                    fromLane: commitLane,
                    toLane: commitLane,
                    colorIndex: commitColor
                ))

                // Secondary / merge parents curve out to existing lane or allocate a new lane
                for parentHash in commit.parentHashes.dropFirst() {
                    if let existingIdx = activeLanes.firstIndex(where: { $0?.expectedHash == parentHash }),
                       let existingSlot = activeLanes[existingIdx] {
                        outgoingEdges.append(GraphEdge(
                            fromLane: commitLane,
                            toLane: existingIdx,
                            colorIndex: existingSlot.colorIndex
                        ))
                    } else {
                        let branchColor = nextColorIndex
                        nextColorIndex += 1
                        let targetLane: Int
                        if let freeIdx = activeLanes.firstIndex(where: { $0 == nil }) {
                            targetLane = freeIdx
                            activeLanes[freeIdx] = LaneSlot(expectedHash: parentHash, colorIndex: branchColor)
                        } else {
                            targetLane = activeLanes.count
                            activeLanes.append(LaneSlot(expectedHash: parentHash, colorIndex: branchColor))
                        }
                        outgoingEdges.append(GraphEdge(
                            fromLane: commitLane,
                            toLane: targetLane,
                            colorIndex: branchColor
                        ))
                    }
                }
            }

            // Trim trailing empty slots
            while activeLanes.last.map({ $0 == nil }) == true {
                activeLanes.removeLast()
            }

            let maxReferencedLane = max(
                commitLane,
                activeLanes.count - 1,
                incomingEdges.map(\.fromLane).max() ?? 0,
                outgoingEdges.map(\.toLane).max() ?? 0,
                passThrough.map(\.lane).max() ?? 0
            )

            rows.append(CommitGraphRow(
                commit: commit,
                lane: commitLane,
                colorIndex: commitColor,
                passThroughLanes: passThrough,
                incomingEdges: incomingEdges,
                outgoingEdges: outgoingEdges,
                laneCount: max(1, maxReferencedLane + 1)
            ))
        }

        return rows
    }
}
