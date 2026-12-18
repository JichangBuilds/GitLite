import AppKit
import GitLiteCore
import SwiftUI

extension AppState {
    func prompt(_ title: String, value: String = "") -> String? {
        let alert = NSAlert()
        alert.messageText = title
        let field = NSTextField(frame: NSRect(x: 0, y: 0, width: 360, height: 24))
        field.stringValue = value
        alert.accessoryView = field
        alert.window.initialFirstResponder = field
        alert.addButton(withTitle: "确定")
        alert.addButton(withTitle: "取消")
        let response = alert.runModal()
        let result = field.stringValue.trimmingCharacters(in: .whitespacesAndNewlines)
        return response == .alertFirstButtonReturn && !result.isEmpty ? result : nil
    }

    func inspectHistory(file: String? = nil, commit: CommitInfo? = nil) async {
        guard let path = activeRepositoryPath else { return }
        do {
            let content: String
            if let file {
                content = try await gitService.fileHistory(at: path, file: file)
            } else if let commit {
                content = try await gitService.runner.runChecked(arguments: ["diff", "--no-ext-diff", commit.hash, "--"], in: path)
            } else { return }
            let alert = NSAlert()
            alert.messageText = file.map { "文件历史 · " + $0 } ?? "与工作区比较 · \(commit?.shortHash ?? "")（已跟踪文件）"
            let scroll = NSScrollView(frame: NSRect(x: 0, y: 0, width: 680, height: 420))
            scroll.hasVerticalScroller = true
            let text = NSTextView(frame: scroll.bounds)
            text.isEditable = false
            text.isVerticallyResizable = true
            text.font = .monospacedSystemFont(ofSize: 12, weight: .regular)
            text.string = content.isEmpty ? "暂无记录或差异" : content
            scroll.documentView = text
            alert.accessoryView = scroll
            alert.runModal()
        } catch { handleError(error) }
    }

    func export(_ commit: CommitInfo) async {
        guard let path = activeRepositoryPath else { return }
        let panel = NSSavePanel()
        panel.nameFieldStringValue = commit.shortHash + ".patch"
        guard panel.runModal() == .OK, let url = panel.url else { return }
        do {
            let data = try await gitService.exportPatch(at: path, hash: commit.hash)
            try data.write(to: url, options: .atomic)
            showToast(.success, "补丁已导出")
        } catch { handleError(error) }
    }

    func execute(_ args: [String], title: String, detail: String) {
        guard let path = activeRepositoryPath, confirm(title, "\(path)\n\(detail)") else { return }
        Task {
            await runGitAction(path, title) {
                try await self.gitService.runner.runChecked(arguments: args, in: path, timeoutSeconds: 120)
                if self.activeRepositoryPath == path { await self.refreshActiveRepository() }
                self.showToast(.success, "操作完成")
            }
        }
    }
}

struct HistoryActions: View {
    let state: AppState
    let commit: CommitInfo

    var body: some View {
        Button("与工作区比较") { Task { await state.inspectHistory(commit: commit) } }
        Button("导出补丁…") { Task { await state.export(commit) } }.disabled(commit.isMergeCommit)
        Button("检出此提交…") {
            state.execute(["switch", "--detach", commit.hash], title: "检出 \(commit.shortHash)？", detail: "将进入游离 HEAD，请新建分支保存后续提交。")
        }
        Menu("重置当前分支到此提交") {
            Button("Soft · 保留暂存区") { reset("soft", "移动分支，保留暂存区和工作区。") }
            Button("Mixed · 保留工作区") { reset("mixed", "重置暂存区，保留工作区。") }
            Button("Hard · 丢弃本地更改…", role: .destructive) {
                if state.prompt("将丢弃工作区和暂存区改动。输入 \(commit.shortHash) 确认") == commit.shortHash {
                    reset("hard", "未保存的改动无法恢复。")
                }
            }
        }.disabled(state.activeSummary?.isDetachedHead != false || state.activeSummary?.hasSpecialOperation == true)
    }

    private func reset(_ mode: String, _ warning: String) {
        state.execute(["reset", "--" + mode, commit.hash], title: "重置 \(state.activeSummary?.branchName ?? "") 到 \(commit.shortHash)？", detail: warning)
    }
}
