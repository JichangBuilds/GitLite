import GitLiteCore
import SwiftUI

struct CommandPalette: View {
    let state: AppState
    @ViewState private var query = ""
    @ViewState private var cursor = 0
    @FocusState private var focused: Bool

    struct Entry: Identifiable {
        let id: String
        let icon: String
        let iconTint: Color
        let category: String
        let title: String
        let subtitle: String?
        let shortcut: String?
        let searchText: String
        let perform: () -> Void
    }

    static func matches(_ query: String, _ title: String) -> Bool {
        var rest = title.lowercased()[...]
        for char in query.lowercased() where !char.isWhitespace {
            guard let index = rest.firstIndex(of: char) else { return false }
            rest = rest[rest.index(after: index)...]
        }
        return true
    }

    private var entries: [Entry] {
        var result: [Entry] = []

        if state.activeRepositoryPath != nil {
            result += [
                Entry(
                    id: "act:fetch",
                    icon: "arrow.triangle.2.circlepath",
                    iconTint: .blue,
                    category: "Git",
                    title: "获取远程引用 (Fetch)",
                    subtitle: nil,
                    shortcut: "⌘⇧F",
                    searchText: "获取 Fetch 同步 远程"
                ) { Task { await state.fetchRepo() } },
                Entry(
                    id: "act:pull",
                    icon: "arrow.down.circle",
                    iconTint: GitLiteTheme.pull,
                    category: "Git",
                    title: "拉取远程更新 (Pull)",
                    subtitle: nil,
                    shortcut: "⌘⇧L",
                    searchText: "拉取 Pull 更新"
                ) { Task { await state.pullRepo() } },
                Entry(
                    id: "act:push",
                    icon: "arrow.up.circle",
                    iconTint: GitLiteTheme.push,
                    category: "Git",
                    title: "推送本地提交 (Push)",
                    subtitle: nil,
                    shortcut: "⌘⇧P",
                    searchText: "推送 Push 发布"
                ) { Task { await state.pushRepo() } },
                Entry(
                    id: "act:newbranch",
                    icon: "arrow.triangle.branch",
                    iconTint: .purple,
                    category: "Git",
                    title: "新建分支 (New Branch)",
                    subtitle: nil,
                    shortcut: "⌘⇧B",
                    searchText: "新建分支 New Branch 创建"
                ) { state.newBranchStartPoint = nil; state.showNewBranchSheet = true },
                Entry(
                    id: "act:newstash",
                    icon: "tray.and.arrow.down",
                    iconTint: .orange,
                    category: "Git",
                    title: "新建储藏 (Stash)",
                    subtitle: nil,
                    shortcut: "⌘⌥S",
                    searchText: "新建储藏 Stash 暂存现场"
                ) { state.showNewStashSheet = true },
                Entry(
                    id: "act:editor",
                    icon: "chevron.left.forwardslash.chevron.right",
                    iconTint: .secondary,
                    category: "工具",
                    title: "在默认编辑器中打开",
                    subtitle: state.preferredEditor?.name,
                    shortcut: nil,
                    searchText: "编辑器打开 Open in Editor"
                ) { state.openInEditor() },
                Entry(
                    id: "act:terminal",
                    icon: "terminal",
                    iconTint: .secondary,
                    category: "工具",
                    title: "在默认终端中打开",
                    subtitle: state.preferredTerminal?.name,
                    shortcut: nil,
                    searchText: "终端打开 Open in Terminal"
                ) { state.openInTerminal() }
            ]
        }

        result.append(
            Entry(
                id: "nav:overview",
                icon: "square.grid.2x2",
                iconTint: .blue,
                category: "视图",
                title: "多仓库状态总览",
                subtitle: "\(state.repositories.count) 个仓库",
                shortcut: "⌘0",
                searchText: "多仓库总览 Overview 工作台"
            ) { state.selectOverview() }
        )

        result += state.allSortedRepositories.map { repo in
            let branch = state.summaries[repo.path]?.branchName
            return Entry(
                id: "repo:\(repo.path)",
                icon: repo.isPinned ? "pin.fill" : "folder.fill",
                iconTint: repo.isPinned ? .orange : .blue,
                category: "仓库",
                title: repo.name,
                subtitle: [branch, repo.path.abbreviatingHomeDirectory].compactMap { $0 }.joined(separator: " · "),
                shortcut: nil,
                searchText: "仓库 \(repo.name) \(repo.path) \(branch ?? "")"
            ) { state.selectRepository(path: repo.path) }
        }

        result += state.branches.filter { !$0.isCurrent }.map { branch in
            Entry(
                id: "branch:\(branch.id)",
                icon: branch.isRemote ? "cloud" : "arrow.triangle.branch",
                iconTint: branch.isRemote ? .purple : .blue,
                category: "分支",
                title: "切换到 \(branch.name)",
                subtitle: branch.lastCommitSubject.isEmpty ? nil : branch.lastCommitSubject,
                shortcut: nil,
                searchText: "切换分支 checkout \(branch.name)"
            ) { Task { await state.checkoutBranch(branch) } }
        }

        guard !query.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return result }
        return result.filter { Self.matches(query, $0.searchText) }
    }

    private func run(_ item: Entry) {
        state.showPalette = false
        item.perform()
    }

    var body: some View {
        let options = entries
        VStack(spacing: 0) {
            // Search Bar
            HStack(spacing: 10) {
                Image(systemName: "magnifyingglass")
                    .font(.system(size: 16, weight: .medium))
                    .foregroundStyle(.secondary)

                TextField("搜索仓库、分支或 Git 命令...", text: $query)
                    .textFieldStyle(.plain)
                    .font(.system(size: 16))
                    .focused($focused)
                    .onAppear {
                        cursor = 0
                        focused = true
                    }
                    .onChange(of: query) { cursor = 0 }
                    .onKeyPress(.upArrow) {
                        if !options.isEmpty { cursor = max(0, cursor - 1) }
                        return .handled
                    }
                    .onKeyPress(.downArrow) {
                        if !options.isEmpty { cursor = min(options.count - 1, cursor + 1) }
                        return .handled
                    }
                    .onKeyPress(.escape) {
                        state.showPalette = false
                        return .handled
                    }
                    .onSubmit {
                        if options.indices.contains(cursor) { run(options[cursor]) }
                    }

                if !query.isEmpty {
                    Button {
                        query = ""
                    } label: {
                        Image(systemName: "xmark.circle.fill")
                            .foregroundStyle(.secondary)
                    }
                    .buttonStyle(.plain)
                }

                Button("ESC") {
                    state.showPalette = false
                }
                .buttonStyle(.plain)
                .font(.system(size: 10, weight: .semibold, design: .monospaced))
                .foregroundStyle(.secondary)
                .padding(.horizontal, 6)
                .padding(.vertical, 3)
                .background(Color.primary.opacity(0.07), in: RoundedRectangle(cornerRadius: 5, style: .continuous))
                .keyboardShortcut(.cancelAction)
            }
            .padding(.horizontal, 16)
            .padding(.vertical, 13)

            Divider()

            if options.isEmpty {
                VStack(spacing: 8) {
                    Image(systemName: "magnifyingglass")
                        .font(.system(size: 26, weight: .light))
                        .foregroundStyle(.tertiary)
                    Text("没有匹配 “\(query)” 的仓库、分支或命令")
                        .font(.system(size: 12.5))
                        .foregroundStyle(.secondary)
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                ScrollViewReader { proxy in
                    ScrollView {
                        LazyVStack(spacing: 2) {
                            ForEach(Array(options.enumerated()), id: \.element.id) { idx, item in
                                let isSelected = idx == cursor
                                Button {
                                    run(item)
                                } label: {
                                    HStack(spacing: 10) {
                                        Image(systemName: item.icon)
                                            .font(.system(size: 13))
                                            .foregroundStyle(item.iconTint)
                                            .frame(width: 20)

                                        VStack(alignment: .leading, spacing: 1) {
                                            Text(item.title)
                                                .font(.system(size: 13, weight: isSelected ? .semibold : .regular))
                                                .foregroundStyle(.primary)
                                                .lineLimit(1)
                                            if let subtitle = item.subtitle, !subtitle.isEmpty {
                                                Text(subtitle)
                                                    .font(.system(size: 11))
                                                    .foregroundStyle(.secondary)
                                                    .lineLimit(1)
                                                    .truncationMode(.middle)
                                            }
                                        }

                                        Spacer(minLength: 8)

                                        if let shortcut = item.shortcut {
                                            Text(shortcut)
                                                .font(.system(size: 10.5, weight: .medium, design: .monospaced))
                                                .foregroundStyle(.secondary)
                                                .padding(.horizontal, 5)
                                                .padding(.vertical, 2)
                                                .background(Color.primary.opacity(0.06), in: RoundedRectangle(cornerRadius: 4))
                                        } else {
                                            Text(item.category)
                                                .font(.system(size: 10.5))
                                                .foregroundStyle(.tertiary)
                                        }
                                    }
                                    .padding(.horizontal, 10)
                                    .padding(.vertical, 7)
                                    .background(
                                        RoundedRectangle(cornerRadius: 7, style: .continuous)
                                            .fill(isSelected ? GitLiteTheme.selection : .clear)
                                    )
                                    .contentShape(Rectangle())
                                }
                                .buttonStyle(.plain)
                                .id(idx)
                            }
                        }
                        .padding(8)
                    }
                    .onChange(of: cursor) { _, target in
                        proxy.scrollTo(target)
                    }
                }
            }

            Divider()

            HStack(spacing: 14) {
                Label("↑↓ 选择", systemImage: "arrow.up.arrow.down")
                Label("↩ 执行", systemImage: "return")
                Label("Esc 关闭", systemImage: "escape")
                Spacer()
                Text("共 \(options.count) 项")
                    .monospacedDigit()
            }
            .font(.system(size: 10.5))
            .foregroundStyle(.tertiary)
            .padding(.horizontal, 14)
            .padding(.vertical, 7)
            .background(Color(nsColor: .controlBackgroundColor))
        }
        .frame(width: 560, height: 390)
        .background(Color(nsColor: .windowBackgroundColor))
    }
}
