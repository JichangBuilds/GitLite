import Foundation
import Testing
@testable import GitLiteCore

@Suite("GitParsers 单元测试")
struct GitParsersTests {

    @Test("解析 porcelain v2 状态：混合暂存/未暂存、重命名、冲突、未跟踪与中文路径")
    func parseStatusV2Comprehensive() {
        let records = [
            "# branch.oid 0123456789abcdef0123456789abcdef01234567",
            "# branch.head main",
            "# branch.upstream origin/main",
            "# branch.ab +3 -2",
            "1 MM N... 100644 100644 100644 aaa bbb src/App Delegate.swift",
            "1 A. N... 000000 100644 100644 000 ccc 文档/说明.md",
            "2 R. N... 100644 100644 100644 ddd eee R100 new name.txt",
            "old name.txt",
            "u UU N... 100644 100644 100644 100644 111 222 333 conflict file.swift",
            "? untracked/测试 文件.json"
        ]
        let raw = records.joined(separator: "\0") + "\0"
        let parsed = GitParsers.parseStatusV2(raw)

        #expect(parsed.branchName == "main")
        #expect(parsed.upstream == "origin/main")
        #expect(parsed.ahead == 3)
        #expect(parsed.behind == 2)
        #expect(!parsed.isDetachedHead)
        #expect(!parsed.isUnbornBranch)

        // Staged: App Delegate.swift (M), 文档/说明.md (A), new name.txt (R from old name.txt)
        #expect(parsed.staged.count == 3)
        let renamed = parsed.staged.first { $0.path == "new name.txt" }
        #expect(renamed?.status == .renamed)
        #expect(renamed?.originalPath == "old name.txt")
        #expect(parsed.staged.contains { $0.path == "文档/说明.md" && $0.status == .added })

        // Unstaged: App Delegate.swift (M) + untracked/测试 文件.json (?)
        #expect(parsed.unstaged.count == 2)
        #expect(parsed.unstaged.contains { $0.path == "src/App Delegate.swift" && $0.status == .modified })
        #expect(parsed.unstaged.contains { $0.path == "untracked/测试 文件.json" && $0.isUntracked })

        // Conflicted
        #expect(parsed.conflicted.count == 1)
        #expect(parsed.conflicted.first?.path == "conflict file.swift")
    }

    @Test("解析游离 HEAD 与未初始化初始分支")
    func parseDetachedAndUnbornStatus() {
        let detachedRaw = [
            "# branch.oid deadbeef1234567890",
            "# branch.head (detached)"
        ].joined(separator: "\0") + "\0"
        let detached = GitParsers.parseStatusV2(detachedRaw)
        #expect(detached.isDetachedHead)
        #expect(detached.branchName.contains("deadbee"))

        let unbornRaw = [
            "# branch.oid (initial)",
            "# branch.head main"
        ].joined(separator: "\0") + "\0"
        let unborn = GitParsers.parseStatusV2(unbornRaw)
        #expect(unborn.isUnbornBranch)
        #expect(unborn.branchName == "main")
    }

    @Test("解析多 Hunk Unified Diff、行号计算、无尾换行标记与 Split Diff 对齐")
    func parseUnifiedDiffAndSplitRows() throws {
        let diffText = """
        diff --git a/hello.swift b/hello.swift
        index 1111111..2222222 100644
        --- a/hello.swift
        +++ b/hello.swift
        @@ -1,5 +1,6 @@ func greet()
         line 1
        -old line 2
        -old line 3
        +new line 2
        +new line 3
        +new line 4
         line 4
         line 5
        @@ -20,2 +21,2 @@ func end()
         tail 1
        -tail old
        \\ No newline at end of file
        +tail new
        \\ No newline at end of file
        """

        let files = GitParsers.parseUnifiedDiff(diffText)
        #expect(files.count == 1)
        let file = try #require(files.first)
        #expect(file.filePath == "hello.swift")
        #expect(!file.isBinary)
        #expect(file.hunks.count == 2)
        #expect(file.totalAdditions == 4)
        #expect(file.totalDeletions == 3)

        let h0 = file.hunks[0]
        #expect(h0.oldStart == 1 && h0.oldCount == 5)
        #expect(h0.newStart == 1 && h0.newCount == 6)
        #expect(h0.sectionHeader == "func greet()")

        // Check split diff row alignment: 2 deletions paired with 3 additions => 3 aligned rows + 3 context rows = 6 rows
        let split = h0.splitRows
        #expect(split.count == 6)
        #expect(split[0].left?.content == "line 1" && split[0].right?.content == "line 1")
        #expect(split[1].left?.content == "old line 2" && split[1].right?.content == "new line 2")
        #expect(split[2].left?.content == "old line 3" && split[2].right?.content == "new line 3")
        #expect(split[3].left == nil && split[3].right?.content == "new line 4")
        #expect(split[4].left?.content == "line 4" && split[4].right?.content == "line 4")

        // Check no-newline preservation in second hunk
        let h1 = file.hunks[1]
        #expect(h1.rawLines.contains("\\ No newline at end of file"))

        // Check hunk patch generation
        let patch = try GitParsers.buildHunkPatch(fileDiff: file, hunk: h0)
        #expect(patch.contains("--- a/hello.swift"))
        #expect(patch.contains("+++ b/hello.swift"))
        #expect(patch.contains("@@ -1,5 +1,6 @@ func greet()"))
        #expect(!patch.contains("@@ -20,2 +21,2 @@"))
    }

    @Test("未跟踪文件合成 Diff：文本、二进制与超大文件截断")
    func syntheticUntrackedDiffs() {
        let textData = Data("第一行\n第二行".utf8)
        let textDiff = GitParsers.buildUntrackedFileDiff(relativePath: "note.txt", data: textData)
        #expect(textDiff.isNewFile)
        #expect(!textDiff.isBinary)
        #expect(textDiff.hunks.count == 1)
        #expect(textDiff.totalAdditions == 2)
        #expect(textDiff.hunks[0].lines.last?.kind == .noNewline)

        let binaryData = Data([0x89, 0x50, 0x4E, 0x47, 0x00, 0x0D, 0x0A])
        let binDiff = GitParsers.buildUntrackedFileDiff(relativePath: "img.png", data: binaryData)
        #expect(binDiff.isBinary)
        #expect(binDiff.hunks.isEmpty)

        let hugeData = Data(repeating: 0x41, count: 2048)
        let truncatedDiff = GitParsers.buildUntrackedFileDiff(relativePath: "big.log", data: hugeData, maxPreviewBytes: 1024)
        #expect(truncatedDiff.isTruncated)
    }

    @Test("解析分支、装饰器、提交、储藏、标签与远程仓库")
    func parseMetadataCollections() {
        let refs = GitParsers.parseDecorations("HEAD -> main, origin/main, origin/HEAD, tag: v1.2.0, feature/ui")
        #expect(refs.contains { $0.kind == .head && $0.name == "HEAD" })
        #expect(refs.contains { $0.kind == .localBranch && $0.name == "main" })
        #expect(refs.contains { $0.kind == .remoteBranch && $0.name == "origin/main" })
        #expect(!refs.contains { $0.name == "origin/HEAD" })
        #expect(refs.contains { $0.kind == .tag && $0.name == "v1.2.0" })
        #expect(refs.contains { $0.kind == .localBranch && $0.name == "feature/ui" })

        let fullRefs = GitParsers.parseDecorations("HEAD -> refs/heads/feature/ui, refs/remotes/company/feature/ui, refs/remotes/company/HEAD, tag: refs/tags/v2.0")
        #expect(fullRefs.contains { $0.kind == .localBranch && $0.name == "feature/ui" })
        #expect(fullRefs.contains { $0.kind == .remoteBranch && $0.name == "company/feature/ui" })
        #expect(!fullRefs.contains { $0.name.hasSuffix("/HEAD") })
        #expect(fullRefs.contains { $0.kind == .tag && $0.name == "v2.0" })

        let track = GitParsers.parseUpstreamTrack("[ahead 4, behind 2]")
        #expect(track.ahead == 4 && track.behind == 2)

        let stashRaw = "stash@{0}\u{1F}abc123\u{1F}2 minutes ago\u{1F}On main: 临时保存登录改动\u{1E}"
        let stashes = GitParsers.parseStashes(stashRaw)
        #expect(stashes.count == 1)
        #expect(stashes[0].index == 0)
        #expect(stashes[0].branchName == "main")
        #expect(stashes[0].message == "临时保存登录改动")

        let remotesRaw = """
        origin\thttps://github.com/user/repo.git (fetch)
        origin\thttps://github.com/user/repo.git (push)
        upstream\tgit@github.com:org/repo.git (fetch)
        """
        let remotes = GitParsers.parseRemotes(remotesRaw)
        #expect(remotes.count == 2)
        #expect(remotes[0].name == "origin")
        #expect(remotes[1].name == "upstream")
    }
}
