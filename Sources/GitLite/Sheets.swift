import GitLiteCore
import SwiftUI

struct NewBranchSheet: View {
    @Bindable var appState: AppState
    @Environment(\.dismiss) private var dismiss

    @ViewState private var branchName = ""
    @ViewState private var checkoutAfterCreate = true

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text("新建分支")
                .font(.system(size: 16, weight: .bold))

            if let startPoint = appState.newBranchStartPoint {
                HStack(spacing: 6) {
                    Text("起始提交：")
                        .foregroundStyle(.secondary)
                    Text(String(startPoint.prefix(10)))
                        .font(.system(size: 12, design: .monospaced))
                        .padding(.horizontal, 6)
                        .padding(.vertical, 2)
                        .background(Color.blue.opacity(0.12), in: RoundedRectangle(cornerRadius: 4))
                }
                .font(.system(size: 12))
            } else if let current = appState.activeSummary?.branchName {
                Text("将基于当前分支 “\(current)” 创建。")
                    .font(.system(size: 12))
                    .foregroundStyle(.secondary)
            }

            TextField("输入新分支名（例如：feature/user-profile）", text: $branchName)
                .textFieldStyle(.roundedBorder)

            Toggle("创建后立即切换到新分支", isOn: $checkoutAfterCreate)
                .toggleStyle(.checkbox)

            HStack {
                Spacer()
                Button("取消") { dismiss() }
                    .keyboardShortcut(.cancelAction)
                Button("创建分支") {
                    let name = branchName.trimmingCharacters(in: .whitespacesAndNewlines)
                    let start = appState.newBranchStartPoint
                    let checkout = checkoutAfterCreate
                    dismiss()
                    Task {
                        await appState.createBranch(name: name, startPoint: start, checkout: checkout)
                    }
                }
                .buttonStyle(.borderedProminent)
                .disabled(branchName.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                .keyboardShortcut(.defaultAction)
            }
        }
        .padding(20)
        .frame(width: 380)
    }
}

struct NewTagSheet: View {
    @Bindable var appState: AppState
    @Environment(\.dismiss) private var dismiss

    @ViewState private var tagName = ""
    @ViewState private var tagMessage = ""

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text("新建标签 (Tag)")
                .font(.system(size: 16, weight: .bold))

            Text("目标引用：\(String(appState.newTagTargetHash.prefix(10)))")
                .font(.system(size: 12, design: .monospaced))
                .foregroundStyle(.secondary)

            TextField("标签名（例如：v1.0.0）", text: $tagName)
                .textFieldStyle(.roundedBorder)

            TextField("附注说明（留空则创建轻量标签）", text: $tagMessage)
                .textFieldStyle(.roundedBorder)

            HStack {
                Spacer()
                Button("取消") { dismiss() }
                    .keyboardShortcut(.cancelAction)
                Button("创建标签") {
                    let name = tagName.trimmingCharacters(in: .whitespacesAndNewlines)
                    let msg = tagMessage
                    let target = appState.newTagTargetHash
                    dismiss()
                    Task {
                        await appState.createTag(name: name, target: target, message: msg)
                    }
                }
                .buttonStyle(.borderedProminent)
                .disabled(tagName.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                .keyboardShortcut(.defaultAction)
            }
        }
        .padding(20)
        .frame(width: 380)
    }
}

struct NewStashSheet: View {
    @Bindable var appState: AppState
    @Environment(\.dismiss) private var dismiss

    @ViewState private var message = ""
    @ViewState private var keepIndex = false
    @ViewState private var includeUntracked = true

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text("新建储藏 (Stash)")
                .font(.system(size: 16, weight: .bold))

            Text("将当前工作区未提交的改动暂存起来，方便快速切换分支或清理现场。")
                .font(.system(size: 12))
                .foregroundStyle(.secondary)

            TextField("储藏备注（可选，例如：登录页重构草稿）", text: $message)
                .textFieldStyle(.roundedBorder)

            Toggle("保留暂存区（--keep-index）", isOn: $keepIndex)
            Toggle("同时包含未跟踪的新文件 (--include-untracked)", isOn: $includeUntracked)
                .toggleStyle(.checkbox)

            HStack {
                Spacer()
                Button("取消") { dismiss() }
                    .keyboardShortcut(.cancelAction)
                Button("存入储藏") {
                    let msg = message
                    let untracked = includeUntracked
                    dismiss()
                    Task {
                        await appState.createStash(message: msg, includeUntracked: untracked, keepIndex: keepIndex)
                    }
                }
                .buttonStyle(.borderedProminent)
                .keyboardShortcut(.defaultAction)
            }
        }
        .padding(20)
        .frame(width: 400)
    }
}
