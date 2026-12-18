import GitLiteCore
import SwiftUI

struct NewBranchSheet: View {
    @Bindable var appState: AppState
    @Environment(\.dismiss) private var dismiss

    @ViewState private var branchName = ""
    @ViewState private var checkoutAfterCreate = true
    @FocusState private var nameFocused: Bool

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
                .focused($nameFocused)
                .onAppear { nameFocused = true }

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
    @FocusState private var nameFocused: Bool

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text("新建标签 (Tag)")
                .font(.system(size: 16, weight: .bold))

            Text("目标引用：\(String(appState.newTagTargetHash.prefix(10)))")
                .font(.system(size: 12, design: .monospaced))
                .foregroundStyle(.secondary)

            TextField("标签名（例如：v1.0.0）", text: $tagName)
                .textFieldStyle(.roundedBorder)
                .focused($nameFocused)
                .onAppear { nameFocused = true }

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
    @FocusState private var messageFocused: Bool

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text("新建储藏 (Stash)")
                .font(.system(size: 16, weight: .bold))

            Text("将当前工作区未提交的改动暂存起来，方便快速切换分支或清理现场。")
                .font(.system(size: 12))
                .foregroundStyle(.secondary)

            TextField("储藏备注（可选，例如：登录页重构草稿）", text: $message)
                .textFieldStyle(.roundedBorder)
                .focused($messageFocused)
                .onAppear { messageFocused = true }

            VStack(alignment: .leading, spacing: 6) {
                Toggle("同时包含未跟踪的新文件 (--include-untracked)", isOn: $includeUntracked)
                    .toggleStyle(.checkbox)
                Toggle("保留暂存区内容不移出 (--keep-index)", isOn: $keepIndex)
                    .toggleStyle(.checkbox)
            }

            HStack {
                Spacer()
                Button("取消") { dismiss() }
                    .keyboardShortcut(.cancelAction)
                Button("存入储藏") {
                    let msg = message
                    let untracked = includeUntracked
                    let keep = keepIndex
                    dismiss()
                    Task {
                        await appState.createStash(message: msg, includeUntracked: untracked, keepIndex: keep)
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

// MARK: - Unified Modern Input & Viewer Sheets (Replaces Legacy Modal NSAlerts)

struct InputDialogState: Identifiable {
    let id = UUID()
    let title: String
    let message: String
    let primaryLabel: String
    let primaryPlaceholder: String
    let primaryInitial: String
    let secondaryLabel: String?
    let secondaryPlaceholder: String
    let secondaryInitial: String
    let allowEmptyPrimary: Bool
    let requiredMatch: String?
    let confirmTitle: String
    let isDestructive: Bool
    let onSubmit: @MainActor (String, String) -> Void

    init(
        title: String,
        message: String = "",
        primaryLabel: String,
        primaryPlaceholder: String = "",
        primaryInitial: String = "",
        secondaryLabel: String? = nil,
        secondaryPlaceholder: String = "",
        secondaryInitial: String = "",
        allowEmptyPrimary: Bool = false,
        requiredMatch: String? = nil,
        confirmTitle: String = "确定",
        isDestructive: Bool = false,
        onSubmit: @escaping @MainActor (String, String) -> Void
    ) {
        self.title = title
        self.message = message
        self.primaryLabel = primaryLabel
        self.primaryPlaceholder = primaryPlaceholder
        self.primaryInitial = primaryInitial
        self.secondaryLabel = secondaryLabel
        self.secondaryPlaceholder = secondaryPlaceholder
        self.secondaryInitial = secondaryInitial
        self.allowEmptyPrimary = allowEmptyPrimary
        self.requiredMatch = requiredMatch
        self.confirmTitle = confirmTitle
        self.isDestructive = isDestructive
        self.onSubmit = onSubmit
    }
}

struct InputDialogSheet: View {
    let state: InputDialogState
    @Environment(\.dismiss) private var dismiss

    @ViewState private var firstValue: String
    @ViewState private var secondValue: String
    @FocusState private var firstFocused: Bool

    init(state: InputDialogState) {
        self.state = state
        _firstValue = SwiftUI.State(initialValue: state.primaryInitial)
        _secondValue = SwiftUI.State(initialValue: state.secondaryInitial)
    }

    private var trimmedFirst: String {
        firstValue.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    private var trimmedSecond: String {
        secondValue.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    private var canSubmit: Bool {
        if let required = state.requiredMatch {
            return trimmedFirst == required
        }
        if !state.allowEmptyPrimary && trimmedFirst.isEmpty {
            return false
        }
        if state.secondaryLabel != nil && trimmedSecond.isEmpty {
            return false
        }
        return true
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack(spacing: 8) {
                if state.isDestructive {
                    Image(systemName: "exclamationmark.triangle.fill")
                        .foregroundStyle(.red)
                        .font(.system(size: 16))
                }
                Text(state.title)
                    .font(.system(size: 16, weight: .bold))
            }

            if !state.message.isEmpty {
                Text(state.message)
                    .font(.system(size: 12))
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }

            VStack(alignment: .leading, spacing: 5) {
                Text(state.primaryLabel)
                    .font(.system(size: 11.5, weight: .medium))
                    .foregroundStyle(.secondary)
                TextField(state.primaryPlaceholder, text: $firstValue)
                    .textFieldStyle(.roundedBorder)
                    .focused($firstFocused)
                    .onAppear { firstFocused = true }
            }

            if let secondaryLabel = state.secondaryLabel {
                VStack(alignment: .leading, spacing: 5) {
                    Text(secondaryLabel)
                        .font(.system(size: 11.5, weight: .medium))
                        .foregroundStyle(.secondary)
                    TextField(state.secondaryPlaceholder, text: $secondValue)
                        .textFieldStyle(.roundedBorder)
                }
            }

            HStack {
                Spacer()
                Button("取消") { dismiss() }
                    .keyboardShortcut(.cancelAction)

                if state.isDestructive {
                    Button(state.confirmTitle, role: .destructive) {
                        submit()
                    }
                    .buttonStyle(.borderedProminent)
                    .tint(.red)
                    .disabled(!canSubmit)
                    .keyboardShortcut(.defaultAction)
                } else {
                    Button(state.confirmTitle) {
                        submit()
                    }
                    .buttonStyle(.borderedProminent)
                    .disabled(!canSubmit)
                    .keyboardShortcut(.defaultAction)
                }
            }
            .padding(.top, 2)
        }
        .padding(20)
        .frame(width: 420)
    }

    private func submit() {
        guard canSubmit else { return }
        let first = trimmedFirst
        let second = trimmedSecond
        dismiss()
        state.onSubmit(first, second)
    }
}

struct TextViewerSheetState: Identifiable {
    struct Badge: Identifiable {
        let id = UUID()
        let text: String
        let color: Color
    }

    let id = UUID()
    let title: String
    let subtitle: String
    let badges: [Badge]
    let content: String
    let isDiff: Bool

    init(title: String, subtitle: String = "", badges: [Badge] = [], content: String, isDiff: Bool = false) {
        self.title = title
        self.subtitle = subtitle
        self.badges = badges
        self.content = content
        self.isDiff = isDiff
    }
}

struct TextViewerSheet: View {
    let state: TextViewerSheetState
    @Environment(\.dismiss) private var dismiss
    @ViewState private var filter = ""
    @ViewState private var copied = false

    private var lines: [String] {
        let all = state.content.split(separator: "\n", omittingEmptySubsequences: false).map(String.init)
        guard !filter.isEmpty else { return all }
        return all.filter { $0.localizedCaseInsensitiveContains(filter) }
    }

    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: 10) {
                VStack(alignment: .leading, spacing: 3) {
                    Text(state.title)
                        .font(.system(size: 15, weight: .bold))
                        .lineLimit(1)
                    if !state.subtitle.isEmpty {
                        Text(state.subtitle)
                            .font(.system(size: 11.5))
                            .foregroundStyle(.secondary)
                            .lineLimit(1)
                    }
                }
                Spacer()
                HStack(spacing: 5) {
                    ForEach(state.badges) { badge in
                        CompactBadge(text: badge.text, color: badge.color)
                    }
                }
            }
            .padding(.horizontal, 16)
            .padding(.vertical, 12)
            .background(Color(nsColor: .windowBackgroundColor))

            Divider()

            HStack(spacing: 8) {
                HStack(spacing: 5) {
                    Image(systemName: "magnifyingglass")
                        .font(.system(size: 11))
                        .foregroundStyle(.secondary)
                    TextField("过滤行内容...", text: $filter)
                        .textFieldStyle(.plain)
                        .font(.system(size: 12))
                    if !filter.isEmpty {
                        Button { filter = "" } label: {
                            Image(systemName: "xmark.circle.fill")
                                .font(.system(size: 11))
                                .foregroundStyle(.secondary)
                        }
                        .buttonStyle(.plain)
                    }
                }
                .padding(.horizontal, 8)
                .padding(.vertical, 4)
                .background(Color(nsColor: .textBackgroundColor), in: RoundedRectangle(cornerRadius: 6))
                .overlay(RoundedRectangle(cornerRadius: 6).strokeBorder(Color.primary.opacity(0.12), lineWidth: 0.75))
                .frame(maxWidth: 260)

                Spacer()

                Text("共 \(lines.count) 行")
                    .font(.system(size: 11, design: .monospaced))
                    .foregroundStyle(.secondary)
                    .monospacedDigit()

                Button {
                    ExternalToolsService.copyToPasteboard(state.content)
                    copied = true
                    Task {
                        try? await Task.sleep(for: .seconds(1.5))
                        copied = false
                    }
                } label: {
                    Label(copied ? "已复制" : "复制全部", systemImage: copied ? "checkmark" : "doc.on.doc")
                }
                .controlSize(.small)

                Button("关闭") { dismiss() }
                    .buttonStyle(.borderedProminent)
                    .controlSize(.small)
                    .keyboardShortcut(.cancelAction)
            }
            .padding(.horizontal, 14)
            .padding(.vertical, 8)
            .background(Color(nsColor: .controlBackgroundColor))

            Divider()

            if lines.isEmpty || (lines.count == 1 && lines[0].isEmpty) {
                ContentUnavailableView(
                    filter.isEmpty ? "暂无记录或差异" : "无匹配结果",
                    systemImage: "doc.text",
                    description: Text(filter.isEmpty ? "当前操作没有返回可展示的内容。" : "尝试更换过滤关键词。")
                )
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                ScrollView([.vertical, .horizontal]) {
                    LazyVStack(alignment: .leading, spacing: 0) {
                        ForEach(Array(lines.enumerated()), id: \.offset) { _, line in
                            Text(line.isEmpty ? " " : line)
                                .font(.system(size: 12, design: .monospaced))
                                .foregroundStyle(lineColor(line))
                                .padding(.horizontal, 12)
                                .padding(.vertical, 1.5)
                                .frame(maxWidth: .infinity, alignment: .leading)
                                .background(lineBackground(line))
                        }
                    }
                    .padding(.vertical, 8)
                    .textSelection(.enabled)
                }
                .background(Color(nsColor: .textBackgroundColor))
            }
        }
        .frame(minWidth: 680, idealWidth: 780, minHeight: 440, idealHeight: 520)
    }

    private func lineColor(_ line: String) -> Color {
        if state.isDiff {
            if line.hasPrefix("@@") { return .blue }
            if line.hasPrefix("+++") || line.hasPrefix("---") || line.hasPrefix("diff --git") { return .secondary }
            if line.hasPrefix("+") { return .green }
            if line.hasPrefix("-") { return .red }
        } else {
            if line.hasPrefix("失败") { return .red }
            if line.hasPrefix("跳过") { return .orange }
            if line.hasPrefix("已更新") { return .green }
        }
        return .primary
    }

    private func lineBackground(_ line: String) -> Color {
        guard state.isDiff else { return .clear }
        if line.hasPrefix("+") && !line.hasPrefix("+++") { return GitLiteTheme.diffAdditionBackground }
        if line.hasPrefix("-") && !line.hasPrefix("---") { return GitLiteTheme.diffDeletionBackground }
        if line.hasPrefix("@@") { return Color.blue.opacity(0.06) }
        return .clear
    }
}
