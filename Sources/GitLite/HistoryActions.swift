import AppKit
import GitLiteCore
import SwiftUI

extension AppState {
    func inspectHistory(file: String? = nil, commit: CommitInfo? = nil) async {
        guard let path = activeRepositoryPath else { return }
        do {
            let content: String
            if let file {
                content = try await gitService.fileHistory(at: path, file: file)
                activeTextViewerSheet = TextViewerSheetState(
                    title: "文件提交历史",
                    subtitle: file,
                    content: content,
                    isDiff: false
                )
            } else if let commit {
                content = try await gitService.runner.runChecked(arguments: ["diff", "--no-ext-diff", commit.hash, "--"], in: path)
                activeTextViewerSheet = TextViewerSheetState(
                    title: "与当前工作区比较",
                    subtitle: "提交 \(commit.shortHash) · \(commit.subject)（仅包含已跟踪文件）",
                    content: content,
                    isDiff: true
                )
            }
        } catch {
            handleError(error)
        }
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

    func execute(_ args: [String], title: String, detail: String, requireConfirmation: Bool = true) {
        guard let path = activeRepositoryPath else { return }
        if requireConfirmation && !confirm(title, "\(path)\n\(detail)") { return }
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
                state.activeInputSheet = InputDialogState(
                    title: "确认硬重置 (Reset --hard)？",
                    message: "将把当前分支 “\(state.activeSummary?.branchName ?? "")” 强制重置到 \(commit.shortHash)，工作区与暂存区所有未提交改动都将永久丢失。",
                    primaryLabel: "输入 \(commit.shortHash) 以确认",
                    primaryPlaceholder: commit.shortHash,
                    requiredMatch: commit.shortHash,
                    confirmTitle: "强制硬重置",
                    isDestructive: true
                ) { _, _ in
                    state.execute(["reset", "--hard", commit.hash], title: "正在硬重置到 \(commit.shortHash)...", detail: "", requireConfirmation: false)
                }
            }
        }.disabled(state.activeSummary?.isDetachedHead != false || state.activeSummary?.hasSpecialOperation == true)
    }

    private func reset(_ mode: String, _ warning: String) {
        state.execute(["reset", "--" + mode, commit.hash], title: "重置 \(state.activeSummary?.branchName ?? "") 到 \(commit.shortHash)？", detail: warning)
    }
}
