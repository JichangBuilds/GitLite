import Foundation

public enum GitParsers {
    // MARK: - Status v2 (-z)

    public struct ParsedStatus: Sendable {
        public var branchName: String
        public var isDetachedHead: Bool
        public var isUnbornBranch: Bool
        public var headOid: String?
        public var upstream: String?
        public var ahead: Int
        public var behind: Int
        public var staged: [FileChange]
        public var unstaged: [FileChange]
        public var conflicted: [FileChange]
    }

    /// Parses output of `git status --porcelain=v2 --branch --untracked-files=all -z`.
    public static func parseStatusV2(_ output: String) -> ParsedStatus {
        var branchName = "HEAD"
        var isDetachedHead = false
        var isUnbornBranch = false
        var headOid: String?
        var upstream: String?
        var ahead = 0
        var behind = 0
        var staged: [FileChange] = []
        var unstaged: [FileChange] = []
        var conflicted: [FileChange] = []

        let records = output.split(separator: "\0", omittingEmptySubsequences: false).map(String.init)
        var i = 0
        while i < records.count {
            let record = records[i]
            i += 1
            guard !record.isEmpty else { continue }

            if record.hasPrefix("# ") {
                let content = String(record.dropFirst(2))
                if content.hasPrefix("branch.oid ") {
                    let oid = String(content.dropFirst("branch.oid ".count))
                    if oid == "(initial)" {
                        isUnbornBranch = true
                    } else {
                        headOid = oid
                    }
                } else if content.hasPrefix("branch.head ") {
                    let head = String(content.dropFirst("branch.head ".count))
                    if head == "(detached)" {
                        isDetachedHead = true
                    } else {
                        branchName = head
                    }
                } else if content.hasPrefix("branch.upstream ") {
                    upstream = String(content.dropFirst("branch.upstream ".count))
                } else if content.hasPrefix("branch.ab ") {
                    let ab = String(content.dropFirst("branch.ab ".count)).split(separator: " ")
                    if ab.count == 2 {
                        ahead = Int(ab[0].replacingOccurrences(of: "+", with: "")) ?? 0
                        behind = abs(Int(ab[1].replacingOccurrences(of: "-", with: "")) ?? 0)
                    }
                }
            } else if record.hasPrefix("1 ") {
                // 1 <XY> <sub> <mH> <mI> <mW> <hH> <hI> <path>
                let parts = record.split(separator: " ", maxSplits: 8, omittingEmptySubsequences: false)
                guard parts.count == 9 else { continue }
                let xy = Array(parts[1])
                let path = String(parts[8])
                guard xy.count == 2 else { continue }

                let x = xy[0]
                let y = xy[1]
                if x != "." {
                    staged.append(FileChange(
                        path: path,
                        status: FileChangeStatus.fromCode(x),
                        isStaged: true
                    ))
                }
                if y != "." {
                    unstaged.append(FileChange(
                        path: path,
                        status: FileChangeStatus.fromCode(y),
                        isStaged: false
                    ))
                }
            } else if record.hasPrefix("2 ") {
                // 2 <XY> <sub> <mH> <mI> <mW> <hH> <hI> <X><score> <path>\0<origPath>
                let parts = record.split(separator: " ", maxSplits: 9, omittingEmptySubsequences: false)
                let origPath: String? = (i < records.count) ? records[i] : nil
                if origPath != nil { i += 1 }
                guard parts.count == 10 else { continue }
                let xy = Array(parts[1])
                let path = String(parts[9])
                guard xy.count == 2 else { continue }

                let x = xy[0]
                let y = xy[1]
                if x != "." {
                    staged.append(FileChange(
                        path: path,
                        originalPath: origPath,
                        status: FileChangeStatus.fromCode(x),
                        isStaged: true
                    ))
                }
                if y != "." {
                    unstaged.append(FileChange(
                        path: path,
                        originalPath: origPath,
                        status: FileChangeStatus.fromCode(y),
                        isStaged: false
                    ))
                }
            } else if record.hasPrefix("u ") {
                // u <XY> <sub> <m1> <m2> <m3> <mW> <h1> <h2> <h3> <path>
                let parts = record.split(separator: " ", maxSplits: 10, omittingEmptySubsequences: false)
                guard parts.count == 11 else { continue }
                let path = String(parts[10])
                conflicted.append(FileChange(
                    path: path,
                    status: .conflicted,
                    isStaged: false,
                    isUntracked: false,
                    isConflicted: true
                ))
            } else if record.hasPrefix("? ") {
                let path = String(record.dropFirst(2))
                unstaged.append(FileChange(
                    path: path,
                    status: .untracked,
                    isStaged: false,
                    isUntracked: true
                ))
            }
        }

        if isDetachedHead {
            if let oid = headOid {
                branchName = "游离 HEAD (\(String(oid.prefix(7))))"
            } else {
                branchName = "游离 HEAD"
            }
        }

        staged.sort { $0.path.localizedStandardCompare($1.path) == .orderedAscending }
        unstaged.sort { $0.path.localizedStandardCompare($1.path) == .orderedAscending }
        conflicted.sort { $0.path.localizedStandardCompare($1.path) == .orderedAscending }

        return ParsedStatus(
            branchName: branchName,
            isDetachedHead: isDetachedHead,
            isUnbornBranch: isUnbornBranch,
            headOid: headOid,
            upstream: upstream,
            ahead: ahead,
            behind: behind,
            staged: staged,
            unstaged: unstaged,
            conflicted: conflicted
        )
    }

    // MARK: - Unified Diff Parser

    /// Parses standard unified diff output (single or multi-file) from `git diff`.
    public static func parseUnifiedDiff(_ output: String) -> [FileDiff] {
        guard !output.isEmpty else { return [] }

        var allLines = output.split(separator: "\n", omittingEmptySubsequences: false).map(String.init)
        if allLines.last == "" {
            allLines.removeLast()
        }

        var sections: [[String]] = []
        var current: [String] = []
        for line in allLines {
            if line.hasPrefix("diff --git ") {
                if !current.isEmpty {
                    sections.append(current)
                }
                current = [line]
            } else {
                current.append(line)
            }
        }
        if !current.isEmpty {
            sections.append(current)
        }

        return sections.compactMap { parseSingleFileDiffSection($0) }
    }

    private static func parseSingleFileDiffSection(_ lines: [String]) -> FileDiff? {
        guard !lines.isEmpty else { return nil }

        var headerLines: [String] = []
        var filePath = ""
        var oldPath: String?
        var isBinary = false
        var isNewFile = false
        var isDeletedFile = false
        var hunks: [DiffHunk] = []

        var i = 0
        // Parse header until first hunk
        while i < lines.count {
            let line = lines[i]
            if line.hasPrefix("@@ ") {
                break
            }
            headerLines.append(line)

            if line.hasPrefix("diff --git ") {
                let parsedPaths = extractPathsFromDiffGitHeader(line)
                if let a = parsedPaths.oldPath { oldPath = a }
                if let b = parsedPaths.newPath { filePath = b }
            } else if line.hasPrefix("new file mode") {
                isNewFile = true
            } else if line.hasPrefix("deleted file mode") {
                isDeletedFile = true
            } else if line.hasPrefix("rename from ") {
                oldPath = String(line.dropFirst("rename from ".count))
            } else if line.hasPrefix("rename to ") {
                filePath = String(line.dropFirst("rename to ".count))
            } else if line.hasPrefix("--- ") {
                let raw = stripGitDiffPathPrefix(String(line.dropFirst(4)))
                if raw != "/dev/null" && !raw.isEmpty {
                    oldPath = raw
                }
            } else if line.hasPrefix("+++ ") {
                let raw = stripGitDiffPathPrefix(String(line.dropFirst(4)))
                if raw != "/dev/null" && !raw.isEmpty {
                    filePath = raw
                }
            } else if line.hasPrefix("Binary files ") || line == "GIT binary patch" {
                isBinary = true
            }
            i += 1
        }

        if filePath.isEmpty, let oldPath {
            filePath = oldPath
        }

        // Parse hunks
        var hunkIndex = 0
        while i < lines.count {
            let headerLine = lines[i]
            guard headerLine.hasPrefix("@@ "), let rangeInfo = parseHunkHeader(headerLine) else {
                i += 1
                continue
            }
            i += 1

            var diffLines: [DiffLine] = []
            var rawLines: [String] = []
            var oldLine = rangeInfo.oldStart
            var newLine = rangeInfo.newStart
            var lineId = 0

            while i < lines.count && !lines[i].hasPrefix("@@ ") {
                let raw = lines[i]
                i += 1

                if raw.hasPrefix("+") {
                    rawLines.append(raw)
                    diffLines.append(DiffLine(
                        id: lineId,
                        kind: .addition,
                        oldLineNumber: nil,
                        newLineNumber: newLine,
                        content: String(raw.dropFirst()),
                        rawLine: raw
                    ))
                    newLine += 1
                    lineId += 1
                } else if raw.hasPrefix("-") {
                    rawLines.append(raw)
                    diffLines.append(DiffLine(
                        id: lineId,
                        kind: .deletion,
                        oldLineNumber: oldLine,
                        newLineNumber: nil,
                        content: String(raw.dropFirst()),
                        rawLine: raw
                    ))
                    oldLine += 1
                    lineId += 1
                } else if raw.hasPrefix(" ") {
                    rawLines.append(raw)
                    diffLines.append(DiffLine(
                        id: lineId,
                        kind: .context,
                        oldLineNumber: oldLine,
                        newLineNumber: newLine,
                        content: String(raw.dropFirst()),
                        rawLine: raw
                    ))
                    oldLine += 1
                    newLine += 1
                    lineId += 1
                } else if raw.hasPrefix("\\") {
                    rawLines.append(raw)
                    diffLines.append(DiffLine(
                        id: lineId,
                        kind: .noNewline,
                        oldLineNumber: nil,
                        newLineNumber: nil,
                        content: raw,
                        rawLine: raw
                    ))
                    lineId += 1
                } else if raw.isEmpty {
                    // Empty context line (some tools omit trailing space on blank lines)
                    rawLines.append(" ")
                    diffLines.append(DiffLine(
                        id: lineId,
                        kind: .context,
                        oldLineNumber: oldLine,
                        newLineNumber: newLine,
                        content: "",
                        rawLine: " "
                    ))
                    oldLine += 1
                    newLine += 1
                    lineId += 1
                }
            }

            hunks.append(DiffHunk(
                index: hunkIndex,
                header: headerLine,
                oldStart: rangeInfo.oldStart,
                oldCount: rangeInfo.oldCount,
                newStart: rangeInfo.newStart,
                newCount: rangeInfo.newCount,
                sectionHeader: rangeInfo.sectionHeader,
                lines: diffLines,
                rawLines: rawLines
            ))
            hunkIndex += 1
        }

        return FileDiff(
            filePath: filePath,
            oldPath: oldPath == filePath ? nil : oldPath,
            headerLines: headerLines,
            isBinary: isBinary,
            isNewFile: isNewFile,
            isDeletedFile: isDeletedFile,
            hunks: hunks,
            rawText: lines.joined(separator: "\n")
        )
    }

    public struct HunkHeaderInfo: Sendable, Equatable {
        public let oldStart: Int
        public let oldCount: Int
        public let newStart: Int
        public let newCount: Int
        public let sectionHeader: String
    }

    public static func parseHunkHeader(_ line: String) -> HunkHeaderInfo? {
        // Format: @@ -10,6 +10,8 @@ optional section header
        guard line.hasPrefix("@@ ") else { return nil }
        let afterFirst = line.dropFirst(3)
        guard let closingRange = afterFirst.range(of: " @@") else { return nil }
        let rangesPart = String(afterFirst[..<closingRange.lowerBound])
        let sectionHeader = String(afterFirst[closingRange.upperBound...]).trimmingCharacters(in: .whitespaces)

        let tokens = rangesPart.split(separator: " ")
        guard tokens.count >= 2, tokens[0].hasPrefix("-"), tokens[1].hasPrefix("+") else {
            return nil
        }

        let oldParts = tokens[0].dropFirst().split(separator: ",")
        let newParts = tokens[1].dropFirst().split(separator: ",")
        guard let oldStart = Int(oldParts[0]), let newStart = Int(newParts[0]) else {
            return nil
        }
        let oldCount = oldParts.count > 1 ? (Int(oldParts[1]) ?? 1) : 1
        let newCount = newParts.count > 1 ? (Int(newParts[1]) ?? 1) : 1

        return HunkHeaderInfo(
            oldStart: oldStart,
            oldCount: oldCount,
            newStart: newStart,
            newCount: newCount,
            sectionHeader: sectionHeader
        )
    }

    private static func stripGitDiffPathPrefix(_ raw: String) -> String {
        var s = raw
        // Strip optional trailing tab (timestamp or disambiguation)
        if let tabIdx = s.firstIndex(of: "\t") {
            s = String(s[..<tabIdx])
        }
        // Unquote if wrapped in double quotes
        if s.hasPrefix("\"") && s.hasSuffix("\"") && s.count >= 2 {
            s = String(s.dropFirst().dropLast())
        }
        if s.hasPrefix("a/") || s.hasPrefix("b/") {
            s = String(s.dropFirst(2))
        }
        return s
    }

    private static func extractPathsFromDiffGitHeader(_ line: String) -> (oldPath: String?, newPath: String?) {
        // diff --git a/foo bar.txt b/foo bar.txt
        let body = String(line.dropFirst("diff --git ".count))
        for range in body.ranges(of: " b/") where body.dropFirst(2)[..<range.lowerBound] == body[range.upperBound...] {
            return (String(body[range.upperBound...]), String(body[range.upperBound...]))
        }
        if let range = body.range(of: " b/") {
            let left = String(body[..<range.lowerBound])
            let right = String(body[range.upperBound...])
            let oldP = left.hasPrefix("a/") ? String(left.dropFirst(2)) : left
            return (oldP, right)
        }
        return (nil, nil)
    }

    // MARK: - Synthetic Untracked File Diff & Hunk Patch Builder

    /// Builds a synthetic `FileDiff` for an untracked file so it renders cleanly in Unified & Split Diff views.
    public static func buildUntrackedFileDiff(relativePath: String, data: Data, maxPreviewBytes: Int = 1_500_000) -> FileDiff {
        if data.count > maxPreviewBytes {
            return FileDiff(
                filePath: relativePath,
                isNewFile: true,
                isTruncated: true
            )
        }
        // Check first 8KB for NUL bytes to detect binary content
        let sampleCount = min(data.count, 8192)
        if data.prefix(sampleCount).contains(0) {
            return FileDiff(
                filePath: relativePath,
                isBinary: true,
                isNewFile: true
            )
        }

        let content = String(decoding: data, as: UTF8.self)
        if content.isEmpty {
            return FileDiff(
                filePath: relativePath,
                headerLines: [
                    "diff --git a/\(relativePath) b/\(relativePath)",
                    "new file mode 100644",
                    "--- /dev/null",
                    "+++ b/\(relativePath)"
                ],
                isNewFile: true,
                hunks: []
            )
        }

        let endsWithNewline = content.hasSuffix("\n")
        var rawSplit = content.split(separator: "\n", omittingEmptySubsequences: false).map(String.init)
        if endsWithNewline && rawSplit.last == "" {
            rawSplit.removeLast()
        }

        var diffLines: [DiffLine] = []
        var rawLines: [String] = []
        for (idx, text) in rawSplit.enumerated() {
            let raw = "+\(text)"
            rawLines.append(raw)
            diffLines.append(DiffLine(
                id: idx,
                kind: .addition,
                oldLineNumber: nil,
                newLineNumber: idx + 1,
                content: text,
                rawLine: raw
            ))
        }
        if !endsWithNewline {
            let marker = "\\ No newline at end of file"
            rawLines.append(marker)
            diffLines.append(DiffLine(
                id: diffLines.count,
                kind: .noNewline,
                oldLineNumber: nil,
                newLineNumber: nil,
                content: marker,
                rawLine: marker
            ))
        }

        let lineCount = rawSplit.count
        let header = "@@ -0,0 +1,\(lineCount) @@"
        let hunk = DiffHunk(
            index: 0,
            header: header,
            oldStart: 0,
            oldCount: 0,
            newStart: 1,
            newCount: lineCount,
            sectionHeader: "",
            lines: diffLines,
            rawLines: rawLines
        )

        let headerLines = [
            "diff --git a/\(relativePath) b/\(relativePath)",
            "new file mode 100644",
            "--- /dev/null",
            "+++ b/\(relativePath)"
        ]
        return FileDiff(
            filePath: relativePath,
            headerLines: headerLines,
            isNewFile: true,
            hunks: [hunk],
            rawText: (headerLines + [header] + rawLines).joined(separator: "\n") + "\n"
        )
    }

    /// Reconstructs a self-contained unified diff patch for a single hunk suitable for `git apply`.
    public static func buildHunkPatch(fileDiff: FileDiff, hunk: DiffHunk) throws -> String {
        guard !fileDiff.isBinary else {
            throw GitError.invalidPatch("二进制文件不支持代码块级暂存。")
        }

        var patchLines: [String] = []

        // Keep essential file-level diff headers (diff --git, mode lines if single-hunk new/deleted, ---, +++)
        let hasMinus = fileDiff.headerLines.contains { $0.hasPrefix("--- ") }
        let hasPlus = fileDiff.headerLines.contains { $0.hasPrefix("+++ ") }

        if hasMinus && hasPlus {
            for line in fileDiff.headerLines {
                if line.hasPrefix("diff --git ") ||
                   line.hasPrefix("--- ") ||
                   line.hasPrefix("+++ ") {
                    patchLines.append(line)
                } else if (line.hasPrefix("new file mode ") || line.hasPrefix("deleted file mode ")) && fileDiff.hunks.count == 1 {
                    patchLines.append(line)
                }
            }
        } else {
            let oldRef = fileDiff.isNewFile ? "/dev/null" : "a/\(fileDiff.oldPath ?? fileDiff.filePath)"
            let newRef = fileDiff.isDeletedFile ? "/dev/null" : "b/\(fileDiff.filePath)"
            patchLines.append("diff --git a/\(fileDiff.oldPath ?? fileDiff.filePath) b/\(fileDiff.filePath)")
            patchLines.append("--- \(oldRef)")
            patchLines.append("+++ \(newRef)")
        }

        patchLines.append(hunk.header)
        patchLines.append(contentsOf: hunk.rawLines)

        return patchLines.joined(separator: "\n") + "\n"
    }

    // MARK: - Branches, Commits, Stashes, Tags, Remotes

    /// Parses `git for-each-ref` output formatted with unit/record separators.
    public static func parseBranches(_ output: String) -> [BranchInfo] {
        let records = output.split(separator: "\u{1E}", omittingEmptySubsequences: true)
        var branches: [BranchInfo] = []

        for rawRecord in records {
            let trimmed = rawRecord.trimmingCharacters(in: CharacterSet.newlines)
            guard !trimmed.isEmpty else { continue }
            let fields = trimmed.split(separator: "\u{1F}", omittingEmptySubsequences: false).map(String.init)
            guard fields.count >= 8 else { continue }

            let fullName = fields[0]
            let shortName = fields[1]
            let headMarker = fields[2]
            let upstream = fields[3].isEmpty ? nil : fields[3]
            let track = fields[4]
            let hash = fields[5]
            let subject = fields[6]
            let relDate = fields[7]

            // Skip symbolic remote HEAD refs like origin/HEAD
            if fullName.hasSuffix("/HEAD") { continue }

            let isRemote = fullName.hasPrefix("refs/remotes/")
            let isCurrent = headMarker == "*"
            let (ahead, behind) = parseUpstreamTrack(track)

            branches.append(BranchInfo(
                name: shortName,
                fullName: fullName,
                isRemote: isRemote,
                isCurrent: isCurrent,
                upstream: upstream,
                ahead: ahead,
                behind: behind,
                lastCommitHash: hash,
                lastCommitSubject: subject,
                lastCommitRelativeDate: relDate
            ))
        }

        return branches
    }

    public static func parseUpstreamTrack(_ track: String) -> (ahead: Int, behind: Int) {
        // Examples: "[ahead 2]", "[behind 3]", "[ahead 1, behind 4]", "[gone]"
        var ahead = 0
        var behind = 0
        let cleaned = track.trimmingCharacters(in: CharacterSet(charactersIn: "[] "))
        for part in cleaned.split(separator: ",") {
            let trimmed = part.trimmingCharacters(in: .whitespaces)
            if trimmed.hasPrefix("ahead ") {
                ahead = Int(trimmed.dropFirst("ahead ".count)) ?? 0
            } else if trimmed.hasPrefix("behind ") {
                behind = Int(trimmed.dropFirst("behind ".count)) ?? 0
            }
        }
        return (ahead, behind)
    }

    /// Parses `git log` formatted with record/unit separators.
    /// Format: `%H%x1f%h%x1f%P%x1f%an%x1f%ae%x1f%at%x1f%ar%x1f%D%x1f%s%x1f%b%x1e`
    public static func parseCommits(_ output: String) -> [CommitInfo] {
        let records = output.split(separator: "\u{1E}", omittingEmptySubsequences: true)
        var commits: [CommitInfo] = []

        for rawRecord in records {
            let trimmed = rawRecord.trimmingCharacters(in: .newlines)
            guard !trimmed.isEmpty else { continue }
            let fields = trimmed.split(separator: "\u{1F}", omittingEmptySubsequences: false).map(String.init)
            guard fields.count >= 10 else { continue }

            let hash = fields[0]
            let shortHash = fields[1]
            let parents = fields[2].split(separator: " ").map(String.init)
            let authorName = fields[3]
            let authorEmail = fields[4]
            let timestamp = TimeInterval(fields[5]) ?? 0
            let relativeDate = fields[6]
            let decorations = fields[7]
            let subject = fields[8]
            let body = fields[9].trimmingCharacters(in: .whitespacesAndNewlines)

            commits.append(CommitInfo(
                hash: hash,
                shortHash: shortHash,
                parentHashes: parents,
                authorName: authorName,
                authorEmail: authorEmail,
                authorDate: Date(timeIntervalSince1970: timestamp),
                relativeDate: relativeDate,
                subject: subject,
                body: body,
                refs: parseDecorations(decorations)
            ))
        }

        return commits
    }

    public static func parseDecorations(_ raw: String, knownRemotes: Set<String> = ["origin", "upstream"]) -> [CommitRef] {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return [] }

        var refs: [CommitRef] = []
        for token in trimmed.split(separator: ",") {
            let item = token.trimmingCharacters(in: .whitespaces)
            guard !item.isEmpty else { continue }

            if item.hasPrefix("HEAD -> ") {
                let rawBranch = String(item.dropFirst("HEAD -> ".count))
                let branch = rawBranch.hasPrefix("refs/heads/")
                    ? String(rawBranch.dropFirst("refs/heads/".count))
                    : rawBranch
                refs.append(CommitRef(name: "HEAD", kind: .head))
                refs.append(CommitRef(name: branch, kind: .localBranch))
            } else if item == "HEAD" {
                refs.append(CommitRef(name: "HEAD", kind: .head))
            } else if item.hasPrefix("tag: ") {
                let rawTag = String(item.dropFirst("tag: ".count))
                let tag = rawTag.hasPrefix("refs/tags/")
                    ? String(rawTag.dropFirst("refs/tags/".count))
                    : rawTag
                refs.append(CommitRef(name: tag, kind: .tag))
            } else if item.hasPrefix("refs/tags/") {
                let tag = String(item.dropFirst("refs/tags/".count))
                refs.append(CommitRef(name: tag, kind: .tag))
            } else if item.hasPrefix("refs/heads/") {
                let branch = String(item.dropFirst("refs/heads/".count))
                refs.append(CommitRef(name: branch, kind: .localBranch))
            } else if item.hasPrefix("refs/remotes/") {
                let remoteBranch = String(item.dropFirst("refs/remotes/".count))
                if remoteBranch.hasSuffix("/HEAD") { continue }
                refs.append(CommitRef(name: remoteBranch, kind: .remoteBranch))
            } else if let slashIdx = item.firstIndex(of: "/") {
                let prefix = String(item[..<slashIdx])
                if knownRemotes.contains(prefix) {
                    if item.hasSuffix("/HEAD") { continue }
                    refs.append(CommitRef(name: item, kind: .remoteBranch))
                } else {
                    refs.append(CommitRef(name: item, kind: .localBranch))
                }
            } else {
                refs.append(CommitRef(name: item, kind: .localBranch))
            }
        }
        return refs
    }

    /// Parses `git show --name-status --numstat` or separate name-status + numstat output.
    public static func parseCommitFiles(nameStatusOutput: String, numstatOutput: String) -> [CommitFileChange] {
        var statsMap: [String: (Int?, Int?)] = [:]
        if nameStatusOutput.contains("\0") {
            var stats = numstatOutput.split(separator: "\0").makeIterator()
            while let record = stats.next() {
                let fields = record.split(separator: "\t", maxSplits: 2, omittingEmptySubsequences: false)
                guard fields.count == 3 else { continue }
                var path = fields[2]
                if path.isEmpty {
                    guard stats.next() != nil, let destination = stats.next() else { break }
                    path = destination
                }
                statsMap[String(path)] = (Int(fields[0]), Int(fields[1]))
            }
            var names = nameStatusOutput.split(separator: "\0").makeIterator()
            var result: [CommitFileChange] = []
            while let code = names.next()?.first, let first = names.next() {
                let status = FileChangeStatus.fromCode(code)
                let renamed = status == .renamed || status == .copied
                guard let path = renamed ? names.next() : first else { break }
                let stat = statsMap[String(path)]
                result.append(CommitFileChange(status: status, path: String(path),
                    oldPath: renamed ? String(first) : nil, additions: stat?.0, deletions: stat?.1))
            }
            return result
        }
        for line in numstatOutput.split(separator: "\n") {
            let cols = line.split(separator: "\t", omittingEmptySubsequences: false).map(String.init)
            guard cols.count >= 3 else { continue }
            let adds = Int(cols[0])
            let dels = Int(cols[1])
            let path = cols.last ?? cols[2]
            statsMap[path] = (adds, dels)
        }

        var files: [CommitFileChange] = []
        for line in nameStatusOutput.split(separator: "\n") {
            let cols = line.split(separator: "\t", omittingEmptySubsequences: false).map(String.init)
            guard cols.count >= 2, let firstChar = cols[0].first else { continue }
            let status = FileChangeStatus.fromCode(firstChar)
            if (status == .renamed || status == .copied) && cols.count >= 3 {
                let oldPath = cols[1]
                let newPath = cols[2]
                let stat = statsMap[newPath] ?? (nil, nil)
                files.append(CommitFileChange(
                    status: status,
                    path: newPath,
                    oldPath: oldPath,
                    additions: stat.0,
                    deletions: stat.1
                ))
            } else {
                let path = cols[1]
                let stat = statsMap[path] ?? (nil, nil)
                files.append(CommitFileChange(
                    status: status,
                    path: path,
                    additions: stat.0,
                    deletions: stat.1
                ))
            }
        }
        return files
    }

    /// Parses `git stash list --format=%gd%x1f%H%x1f%ar%x1f%gs%x1e`.
    public static func parseStashes(_ output: String) -> [StashEntry] {
        let records = output.split(separator: "\u{1E}", omittingEmptySubsequences: true)
        var entries: [StashEntry] = []

        for rawRecord in records {
            let trimmed = rawRecord.trimmingCharacters(in: .newlines)
            guard !trimmed.isEmpty else { continue }
            let fields = trimmed.split(separator: "\u{1F}", omittingEmptySubsequences: false).map(String.init)
            guard fields.count >= 4 else { continue }

            let refName = fields[0] // stash@{0}
            let hash = fields[1]
            let relDate = fields[2]
            let rawMsg = fields[3]

            let indexStr = refName
                .replacingOccurrences(of: "stash@{", with: "")
                .replacingOccurrences(of: "}", with: "")
            let index = Int(indexStr) ?? entries.count

            // Typical rawMsg: "WIP on main: abc1234 subject" or "On main: custom message"
            var branchName = ""
            var message = rawMsg
            if let colonRange = rawMsg.range(of: ": ") {
                let prefix = String(rawMsg[..<colonRange.lowerBound])
                message = String(rawMsg[colonRange.upperBound...])
                if prefix.hasPrefix("WIP on ") {
                    branchName = String(prefix.dropFirst("WIP on ".count))
                } else if prefix.hasPrefix("On ") {
                    branchName = String(prefix.dropFirst("On ".count))
                } else {
                    branchName = prefix
                }
            }

            entries.append(StashEntry(
                index: index,
                branchName: branchName,
                message: message,
                relativeDate: relDate,
                hash: hash
            ))
        }

        return entries
    }

    /// Parses `git tag --sort=-creatordate --format=%(refname:short)%x1f%(objectname:short)%x1f%(creatordate:relative)%x1f%(contents:subject)%x1e`.
    public static func parseTags(_ output: String) -> [TagInfo] {
        let records = output.split(separator: "\u{1E}", omittingEmptySubsequences: true)
        var tags: [TagInfo] = []
        for rawRecord in records {
            let trimmed = rawRecord.trimmingCharacters(in: .newlines)
            guard !trimmed.isEmpty else { continue }
            let fields = trimmed.split(separator: "\u{1F}", omittingEmptySubsequences: false).map(String.init)
            guard fields.count >= 4 else { continue }
            tags.append(TagInfo(
                name: fields[0],
                hash: fields[1],
                subject: fields[3],
                relativeDate: fields[2]
            ))
        }
        return tags
    }

    /// Parses `git remote -v`.
    public static func parseRemotes(_ output: String) -> [RemoteInfo] {
        var fetchMap: [String: String] = [:]
        var pushMap: [String: String] = [:]
        var order: [String] = []

        for line in output.split(separator: "\n") {
            let parts = line.split(whereSeparator: { $0 == "\t" || $0 == " " }).map(String.init)
            guard parts.count >= 3 else { continue }
            let name = parts[0]
            let url = parts[1]
            let kind = parts[2]
            if !order.contains(name) { order.append(name) }
            if kind == "(fetch)" {
                fetchMap[name] = url
            } else if kind == "(push)" {
                pushMap[name] = url
            }
        }

        return order.map { name in
            RemoteInfo(
                name: name,
                fetchURL: fetchMap[name] ?? "",
                pushURL: pushMap[name] ?? fetchMap[name] ?? ""
            )
        }
    }
}
