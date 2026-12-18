import Foundation

public struct BatchFetchReport: Sendable {
    public let total: Int
    public let succeeded: Int
    public let failed: [(path: String, error: String)]

    public init(total: Int, succeeded: Int, failed: [(path: String, error: String)]) {
        self.total = total
        self.succeeded = succeeded
        self.failed = failed
    }
}

public final class RepositoryScanner: Sendable {
    private static let ignoredDirectoryNames: Set<String> = [
        "node_modules", ".build", "DerivedData", "Pods", "Carthage",
        ".venv", "venv", "__pycache__", "target", "dist", "build",
        ".Trash", "Library", ".cache", ".npm", ".cargo", ".rustup",
        ".gradle", ".idea", ".vscode", ".swiftpm"
    ]

    public let gitService: GitService

    public init(gitService: GitService = GitService()) {
        self.gitService = gitService
    }

    /// Recursively discovers Git repository root paths inside `rootDirectories` up to `maxDepth`.
    public func discoverRepositories(in rootDirectories: [String], maxDepth: Int = 3) -> [String] {
        let fm = FileManager.default
        var found: Set<String> = []

        func scan(dirPath: String, depth: Int) {
            let standardized = URL(fileURLWithPath: dirPath).standardizedFileURL.path
            guard !found.contains(standardized) else { return }

            let gitMarker = (standardized as NSString).appendingPathComponent(".git")
            if fm.fileExists(atPath: gitMarker) {
                found.insert(standardized)
                // Don't recurse deeply into an already discovered git repo unless depth == 0
                return
            }

            guard depth < maxDepth else { return }
            guard let entries = try? fm.contentsOfDirectory(atPath: standardized) else { return }

            for name in entries {
                if name.hasPrefix(".") || Self.ignoredDirectoryNames.contains(name) {
                    continue
                }
                let childPath = (standardized as NSString).appendingPathComponent(name)
                var isDir: ObjCBool = false
                if fm.fileExists(atPath: childPath, isDirectory: &isDir), isDir.boolValue {
                    // Skip symbolic links to avoid infinite directory loops
                    if let attrs = try? fm.attributesOfItem(atPath: childPath),
                       let type = attrs[.type] as? FileAttributeType,
                       type == .typeSymbolicLink {
                        continue
                    }
                    // Skip macOS bundles like .app / .xcodeproj / .xcworkspace
                    if name.hasSuffix(".app") || name.hasSuffix(".xcodeproj") || name.hasSuffix(".xcworkspace") || name.hasSuffix(".framework") {
                        continue
                    }
                    scan(dirPath: childPath, depth: depth + 1)
                }
            }
        }

        for root in rootDirectories {
            var isDir: ObjCBool = false
            if fm.fileExists(atPath: root, isDirectory: &isDir), isDir.boolValue {
                scan(dirPath: root, depth: 0)
            }
        }

        return found.sorted { $0.localizedStandardCompare($1) == .orderedAscending }
    }

    /// Concurrently refreshes summaries for multiple repositories with bounded parallelism.
    public func refreshSummaries(for paths: [String], maxConcurrency: Int = 6) async -> [String: RepositorySummary] {
        guard !paths.isEmpty else { return [:] }
        let service = self.gitService

        return await withTaskGroup(of: (String, RepositorySummary).self) { group in
            var results: [String: RepositorySummary] = [:]
            var iterator = paths.makeIterator()
            var inFlight = 0

            while inFlight < maxConcurrency, let next = iterator.next() {
                inFlight += 1
                group.addTask {
                    let summary = await service.fetchSummary(at: next)
                    return (next, summary)
                }
            }

            for await (path, summary) in group {
                results[path] = summary
                if let next = iterator.next() {
                    group.addTask {
                        let summary = await service.fetchSummary(at: next)
                        return (next, summary)
                    }
                }
            }

            return results
        }
    }

    /// Concurrently runs `git fetch --prune --all` across repositories that have remotes configured.
    public func fetchAllRepositories(paths: [String], maxConcurrency: Int = 4) async -> BatchFetchReport {
        guard !paths.isEmpty else {
            return BatchFetchReport(total: 0, succeeded: 0, failed: [])
        }
        let service = self.gitService

        return await withTaskGroup(of: (String, String?).self) { group in
            var iterator = paths.makeIterator()
            var inFlight = 0

            while inFlight < maxConcurrency, let next = iterator.next() {
                inFlight += 1
                group.addTask {
                    do {
                        let remotes = try await service.fetchRemotes(at: next)
                        if !remotes.isEmpty {
                            try await service.fetch(at: next, prune: true)
                        }
                        return (next, nil)
                    } catch {
                        return (next, error.localizedDescription)
                    }
                }
            }

            var succeeded = 0
            var failed: [(path: String, error: String)] = []

            for await (path, err) in group {
                if let err {
                    failed.append((path: path, error: err))
                } else {
                    succeeded += 1
                }
                if let next = iterator.next() {
                    group.addTask {
                        do {
                            let remotes = try await service.fetchRemotes(at: next)
                            if !remotes.isEmpty {
                                try await service.fetch(at: next, prune: true)
                            }
                            return (next, nil)
                        } catch {
                            return (next, error.localizedDescription)
                        }
                    }
                }
            }

            return BatchFetchReport(total: paths.count, succeeded: succeeded, failed: failed)
        }
    }

    /// Concurrently runs `git pull` across repositories that have remotes configured.
    public func pullAllRepositories(paths: [String], maxConcurrency: Int = 4) async -> BatchFetchReport {
        guard !paths.isEmpty else {
            return BatchFetchReport(total: 0, succeeded: 0, failed: [])
        }
        let service = self.gitService

        return await withTaskGroup(of: (String, String?).self) { group in
            var iterator = paths.makeIterator()
            var inFlight = 0

            while inFlight < maxConcurrency, let next = iterator.next() {
                inFlight += 1
                group.addTask {
                    do {
                        let remotes = try await service.fetchRemotes(at: next)
                        if !remotes.isEmpty {
                            try await service.pull(at: next)
                        }
                        return (next, nil)
                    } catch {
                        return (next, error.localizedDescription)
                    }
                }
            }

            var succeeded = 0
            var failed: [(path: String, error: String)] = []

            for await (path, err) in group {
                if let err {
                    failed.append((path: path, error: err))
                } else {
                    succeeded += 1
                }
                if let next = iterator.next() {
                    group.addTask {
                        do {
                            let remotes = try await service.fetchRemotes(at: next)
                            if !remotes.isEmpty {
                                try await service.pull(at: next)
                            }
                            return (next, nil)
                        } catch {
                            return (next, error.localizedDescription)
                        }
                    }
                }
            }

            return BatchFetchReport(total: paths.count, succeeded: succeeded, failed: failed)
        }
    }
}
