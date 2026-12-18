import Foundation

extension GitService {
    public enum LineAction: Sendable { case stage, unstage, discard }

    public func applyLines(at path: String, diff: FileDiff, hunk: DiffHunk,
                           ids: Set<Int>, action: LineAction) async throws {
        let reverse = action != .stage
        let edits = hunk.lines.filter { $0.kind == .addition || $0.kind == .deletion }
        guard !ids.isEmpty, ids.isSubset(of: Set(edits.map(\.id))),
              diff.hunks.contains(hunk), !diff.filePath.contains("\n"),
              !diff.filePath.contains("\t") else { throw GitError.invalidPatch("选区或路径不支持行级补丁") }

        var body: [String] = []
        var old = 0, new = 0
        var kept = false
        for line in hunk.lines {
            if line.kind == .noNewline {
                if kept { body.append(line.rawLine) }
                continue
            }
            kept = true
            if line.kind == .context || ids.contains(line.id) {
                body.append(line.rawLine)
                if line.kind != .addition { old += 1 }
                if line.kind != .deletion { new += 1 }
            } else if line.kind == (reverse ? .addition : .deletion) {
                // Retain unselected source lines as context on the side being patched.
                body.append(" " + line.content)
                old += 1
                new += 1
            } else {
                kept = false
            }
        }
        let start = max(1, reverse ? hunk.newStart : hunk.oldStart)
        let oldStart = old == 0 ? start - 1 : start
        let newStart = new == 0 ? start - 1 : start
        var header = ["diff --git a/\(diff.filePath) b/\(diff.filePath)"]
        let create = diff.isNewFile && old == 0
        let delete = diff.isDeletedFile && new == 0
        if create || delete {
            header += diff.headerLines.filter { $0.hasPrefix("new file mode ") || $0.hasPrefix("deleted file mode ") }
        }
        header += [create ? "--- /dev/null" : "--- a/" + diff.filePath,
                   delete ? "+++ /dev/null" : "+++ b/" + diff.filePath,
                   "@@ -\(oldStart),\(old) +\(newStart),\(new) @@"]
        var args = ["apply", "--whitespace=nowarn"]
        if reverse { args.append("--reverse") }
        if action != .discard { args.append("--cached") }
        let patch = (header + body).joined(separator: "\n") + "\n"
        try await runner.runChecked(arguments: args + ["-"], in: path, stdinData: Data(patch.utf8))
    }
}
