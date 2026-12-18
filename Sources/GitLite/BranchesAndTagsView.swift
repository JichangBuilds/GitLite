import GitLiteCore
import SwiftUI

struct BranchesAndTagsView: View {
    @Bindable var appState: AppState
    @ViewState private var branchPendingDelete: BranchInfo?
    @ViewState private var tagPendingDelete: TagInfo?
    @ViewState private var filterText = ""

    private var localBranches: [BranchInfo] {
        let base = appState.branches.filter { !$0.isRemote }
        return filterText.isEmpty ? base : base.filter { $0.name.localizedCaseInsensitiveContains(filterText) }
    }

    private var remoteBranches: [BranchInfo] {
        let base = appState.branches.filter(\.isRemote)
        return filterText.isEmpty ? base : base.filter { $0.name.localizedCaseInsensitiveContains(filterText) }
    }

    private var filteredTags: [TagInfo] {
        filterText.isEmpty ? appState.tags : appState.tags.filter { $0.name.localizedCaseInsensitiveContains(filterText) }
    }

    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: 10) {
                HStack(spacing: 6) {
                    Image(systemName: "magnifyingglass")
                        .foregroundStyle(.secondary)
                        .font(.system(size: 12))
                    TextField("筛选分支或标签...", text: $filterText)
                        .textFieldStyle(.plain)
                        .font(.system(size: 12.5))
                }
                .padding(.horizontal, 8)
                .padding(.vertical, 5)
                .background(Color(nsColor: .textBackgroundColor), in: RoundedRectangle(cornerRadius: 7))
                .overlay(RoundedRectangle(cornerRadius: 7).strokeBorder(Color.primary.opacity(0.12), lineWidth: 0.75))
                .frame(maxWidth: 260)

                Spacer()

                Menu("管理") {
                    Button("清理已合并的本地分支…") {
                        Task {
                            guard let path = appState.activeRepositoryPath else { return }
                            do {
                                let names = try await appState.gitService.mergedBranches(at: path)
                                guard path == appState.activeRepositoryPath else { return }
                                guard !names.isEmpty else { appState.showToast(.info, "没有可清理分支"); return }
                                appState.execute(["branch", "-d", "--"] + names, title: "删除 \(names.count) 个已合并分支？", detail: names.joined(separator: "\n"))
                            } catch { appState.handleError(error) }
                        }
                    }
                    Button("新增远程…") {
                        appState.activeInputSheet = InputDialogState(
                            title: "新增远程仓库 (Remote)",
                            message: "为当前仓库添加一个新的远程别名和地址，请勿在 URL 中直接嵌入密码或令牌。",
                            primaryLabel: "远程名称",
                            primaryPlaceholder: "例如：upstream",
                            secondaryLabel: "远程地址",
                            secondaryPlaceholder: "例如：git@github.com:org/repo.git",
                            confirmTitle: "添加远程"
                        ) { name, url in
                            guard !name.hasPrefix("-"), !url.hasPrefix("-") else {
                                appState.showToast(.error, "远程名称或地址不能以 - 开头")
                                return
                            }
                            appState.execute(["remote", "add", name, url], title: "正在添加远程 \(name)…", detail: "", requireConfirmation: false)
                        }
                    }
                    Menu("推送全部标签到") {
                        ForEach(appState.remotes) { remote in
                            Button(remote.name) {
                                appState.execute(["push", "--tags", "--", remote.name], title: "发布全部标签？", detail: remote.name)
                            }
                        }
                    }.disabled(appState.remotes.isEmpty)
                }.fixedSize()
                Button {
                    appState.newBranchStartPoint = nil
                    appState.showNewBranchSheet = true
                } label: {
                    Label("新建分支", systemImage: "plus")
                }
                .buttonStyle(.borderedProminent)
                .controlSize(.small)

                Button {
                    appState.newTagTargetHash = "HEAD"
                    appState.showNewTagSheet = true
                } label: {
                    Label("新建标签", systemImage: "tag")
                }
                .buttonStyle(.bordered)
                .controlSize(.small)
            }
            .padding(.horizontal, 14)
            .padding(.vertical, 9)
            .background(Color(nsColor: .windowBackgroundColor))

            Divider()

            ScrollView {
                VStack(alignment: .leading, spacing: 18) {
                    // Local Branches
                    groupCard(title: "本地分支", count: localBranches.count, icon: "arrow.triangle.branch", tint: .blue) {
                        if localBranches.isEmpty {
                            emptyHint("暂无本地分支")
                        } else {
                            ForEach(localBranches) { branch in
                                localBranchRow(branch)
                                if branch.id != localBranches.last?.id {
                                    Divider().padding(.leading, 12)
                                }
                            }
                        }
                    }

                    // Remote Branches
                    groupCard(title: "远程分支", count: remoteBranches.count, icon: "cloud", tint: .purple) {
                        if remoteBranches.isEmpty {
                            emptyHint("暂无远程分支（点击顶部 Fetch 获取远程分支列表）")
                        } else {
                            ForEach(remoteBranches) { branch in
                                remoteBranchRow(branch)
                                if branch.id != remoteBranches.last?.id {
                                    Divider().padding(.leading, 12)
                                }
                            }
                        }
                    }

                    // Tags & Remotes
                    HStack(alignment: .top, spacing: 14) {
                        groupCard(title: "标签 (Tags)", count: filteredTags.count, icon: "tag.fill", tint: .orange) {
                            if filteredTags.isEmpty {
                                emptyHint("暂无标签")
                            } else {
                                ForEach(filteredTags) { tag in
                                    tagRow(tag)
                                    if tag.id != filteredTags.last?.id {
                                        Divider().padding(.leading, 12)
                                    }
                                }
                            }
                        }

                        groupCard(title: "远程仓库 (Remotes)", count: appState.remotes.count, icon: "network", tint: .teal) {
                            if appState.remotes.isEmpty {
                                emptyHint("尚未配置远程仓库")
                            } else {
                                ForEach(appState.remotes) { remote in
                                    remoteRow(remote)
                                    if remote.id != appState.remotes.last?.id {
                                        Divider().padding(.leading, 12)
                                    }
                                }
                            }
                        }
                    }
                }
                .padding(16)
            }
            .background(Color(nsColor: .textBackgroundColor))
        }
        .alert(
            "确认删除本地分支？",
            isPresented: Binding(
                get: { branchPendingDelete != nil },
                set: { if !$0 { branchPendingDelete = nil } }
            ),
            presenting: branchPendingDelete
        ) { branch in
            Button("取消", role: .cancel) {}
            Button("安全删除 (-d)", role: .destructive) {
                Task { await appState.deleteBranch(branch, force: false) }
                branchPendingDelete = nil
            }
            Button("强制删除 (-D)", role: .destructive) {
                Task { await appState.deleteBranch(branch, force: true) }
                branchPendingDelete = nil
            }
        } message: { branch in
            Text("确定要删除本地分支 “\(branch.name)” 吗？如果该分支包含未合并提交，请选择强制删除。")
        }
        .alert(
            "确认删除标签？",
            isPresented: Binding(
                get: { tagPendingDelete != nil },
                set: { if !$0 { tagPendingDelete = nil } }
            ),
            presenting: tagPendingDelete
        ) { tag in
            Button("取消", role: .cancel) {}
            Button("删除标签", role: .destructive) {
                Task { await appState.deleteTag(tag) }
                tagPendingDelete = nil
            }
        } message: { tag in
            Text("将从本地删除标签 “\(tag.name)”。")
        }
    }

    private func groupCard<Content: View>(
        title: String,
        count: Int,
        icon: String,
        tint: Color,
        @ViewBuilder content: () -> Content
    ) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 6) {
                Image(systemName: icon)
                    .foregroundStyle(tint)
                    .font(.system(size: 12, weight: .semibold))
                Text(title)
                    .font(.system(size: 13, weight: .semibold))
                Text("\(count)")
                    .font(.system(size: 10.5, weight: .semibold, design: .monospaced))
                    .foregroundStyle(.secondary)
                    .padding(.horizontal, 6)
                    .padding(.vertical, 1)
                    .background(Color.primary.opacity(0.06), in: Capsule())
                Spacer()
            }
            .padding(.horizontal, 12)
            .padding(.vertical, 9)
            .background(Color(nsColor: .controlBackgroundColor))

            Divider()

            VStack(spacing: 0) {
                content()
            }
        }
        .background(Color(nsColor: .windowBackgroundColor))
        .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 10, style: .continuous)
                .strokeBorder(Color.primary.opacity(0.1), lineWidth: 0.75)
        )
    }

    private func localBranchRow(_ branch: BranchInfo) -> some View {
        HStack(spacing: 10) {
            Image(systemName: branch.isCurrent ? "checkmark.circle.fill" : "arrow.triangle.branch")
                .foregroundStyle(branch.isCurrent ? .green : .secondary)
                .font(.system(size: 13))

            VStack(alignment: .leading, spacing: 2) {
                HStack(spacing: 6) {
                    Text(branch.name)
                        .font(.system(size: 13, weight: branch.isCurrent ? .semibold : .medium))
                    if branch.isCurrent {
                        CompactBadge(text: "当前", color: .green)
                    }
                    if let upstream = branch.upstream {
                        Text("→ \(upstream)")
                            .font(.system(size: 11))
                            .foregroundStyle(.secondary)
                    }
                    if branch.ahead > 0 {
                        CompactBadge(text: "↑\(branch.ahead)", color: .blue)
                    }
                    if branch.behind > 0 {
                        CompactBadge(text: "↓\(branch.behind)", color: .orange)
                    }
                }

                HStack(spacing: 8) {
                    Text(branch.lastCommitHash)
                        .font(.system(size: 10.5, design: .monospaced))
                        .foregroundStyle(.secondary)
                    Text(branch.lastCommitSubject)
                        .font(.system(size: 11.5))
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                    Spacer()
                    GitTime(branch.lastCommitRelativeDate)
                        .font(.system(size: 10.5))
                        .foregroundStyle(.tertiary)
                }
            }

            Spacer(minLength: 8)

            if !branch.isCurrent {
                HStack(spacing: 6) {
                    Button("切换") {
                        Task { await appState.checkoutBranch(branch) }
                    }
                    .controlSize(.small)

                    Button("合并到当前") {
                        Task { await appState.mergeBranch(branch) }
                    }
                    .controlSize(.small)

                    Button(role: .destructive) {
                        branchPendingDelete = branch
                    } label: {
                        Image(systemName: "trash")
                    }
                    .buttonStyle(.borderless)
                    .foregroundStyle(.red.opacity(0.85))
                    .help("删除分支")
                }
            }
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 8)
        .contentShape(Rectangle())
        .contextMenu {
            Button("重命名…") {
                appState.activeInputSheet = InputDialogState(
                    title: "重命名本地分支",
                    message: "将本地分支 “\(branch.name)” 重命名为新名称。",
                    primaryLabel: "新分支名",
                    primaryPlaceholder: "输入新的分支名称",
                    primaryInitial: branch.name,
                    confirmTitle: "重命名"
                ) { name, _ in
                    guard !name.hasPrefix("-"), name != branch.name else { return }
                    appState.execute(["branch", "-m", "--", branch.name, name], title: "正在重命名分支…", detail: "", requireConfirmation: false)
                }
            }
            if !branch.isCurrent {
                Button("变基当前分支到此分支…") {
                    appState.execute(["rebase", branch.fullName], title: "变基当前分支？", detail: "将当前分支的提交重放到 \(branch.name)，会改写提交历史。")
                }
            }
            Menu("推送分支到") {
                ForEach(appState.remotes) { remote in
                    Button(remote.name) {
                        appState.execute(["push", "-u", "--", remote.name, branch.fullName + ":" + branch.fullName], title: "推送 \(branch.name)？", detail: remote.name)
                    }
                }
            }
        }
    }

    private func remoteBranchRow(_ branch: BranchInfo) -> some View {
        HStack(spacing: 10) {
            Image(systemName: "cloud")
                .foregroundStyle(.purple.opacity(0.85))
                .font(.system(size: 12))

            VStack(alignment: .leading, spacing: 2) {
                Text(branch.name)
                    .font(.system(size: 12.5, weight: .medium))
                HStack(spacing: 8) {
                    Text(branch.lastCommitHash)
                        .font(.system(size: 10.5, design: .monospaced))
                        .foregroundStyle(.secondary)
                    Text(branch.lastCommitSubject)
                        .font(.system(size: 11))
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                }
            }

            Spacer()

            GitTime(branch.lastCommitRelativeDate)
                .font(.system(size: 10.5))
                .foregroundStyle(.tertiary)

            Button("检出为本地分支") {
                Task { await appState.checkoutBranch(branch) }
            }
            .controlSize(.small)
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 7)
        .contentShape(Rectangle())
        .contextMenu {
            Button("变基当前分支到此分支…") {
                appState.execute(["rebase", branch.fullName], title: "变基到 \(branch.name)？", detail: "将改写本地分支历史。")
            }
            Button("删除远程分支…", role: .destructive) {
                let name = String(branch.fullName.dropFirst("refs/remotes/".count))
                guard let remote = appState.remotes.sorted(by: { $0.name.count > $1.name.count }).first(where: { name.hasPrefix($0.name + "/") }) else {
                    appState.showToast(.error, "未找到对应的远程仓库配置")
                    return
                }
                let target = "refs/heads/" + name.dropFirst(remote.name.count + 1)
                appState.activeInputSheet = InputDialogState(
                    title: "永久删除远程分支？",
                    message: "将从远程 “\(remote.name)” 永久删除分支 \(name)，此操作会影响所有协作者且无法直接撤销。",
                    primaryLabel: "输入 \(name) 以确认删除",
                    primaryPlaceholder: name,
                    requiredMatch: name,
                    confirmTitle: "永久删除",
                    isDestructive: true
                ) { _, _ in
                    appState.execute(["push", "--delete", "--", remote.name, String(target)], title: "正在删除远程分支 \(name)…", detail: "", requireConfirmation: false)
                }
            }
        }
    }

    private func tagRow(_ tag: TagInfo) -> some View {
        HStack(spacing: 8) {
            VStack(alignment: .leading, spacing: 2) {
                HStack(spacing: 6) {
                    Text(tag.name)
                        .font(.system(size: 12.5, weight: .semibold))
                    Text(tag.hash)
                        .font(.system(size: 10.5, design: .monospaced))
                        .foregroundStyle(.secondary)
                }
                if !tag.subject.isEmpty {
                    Text(tag.subject)
                        .font(.system(size: 11))
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                }
            }
            Spacer()
            GitTime(tag.relativeDate)
                .font(.system(size: 10.5))
                .foregroundStyle(.tertiary)
            Button(role: .destructive) {
                tagPendingDelete = tag
            } label: {
                Image(systemName: "trash")
                    .font(.system(size: 11))
            }
            .buttonStyle(.borderless)
            .foregroundStyle(.red.opacity(0.8))
            .help("删除标签")
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 7)
        .contentShape(Rectangle())
        .contextMenu {
            Menu("推送标签到") {
                ForEach(appState.remotes) { remote in
                    Button(remote.name) {
                        appState.execute(["push", "--", remote.name, "refs/tags/" + tag.name], title: "发布标签 \(tag.name)？", detail: remote.name)
                    }
                }
            }
        }
    }

    private func remoteRow(_ remote: RemoteInfo) -> some View {
        HStack(spacing: 8) {
            VStack(alignment: .leading, spacing: 2) {
                Text(remote.name)
                    .font(.system(size: 12.5, weight: .semibold))
                Text(remote.fetchURL)
                    .font(.system(size: 11, design: .monospaced))
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
                    .truncationMode(.middle)
            }
            Spacer()
            Button {
                ExternalToolsService.copyToPasteboard(remote.fetchURL)
                appState.showToast(.info, "已复制远程地址")
            } label: {
                Image(systemName: "doc.on.doc")
                    .font(.system(size: 11))
            }
            .buttonStyle(.borderless)
            .help("复制地址")
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 7)
        .contentShape(Rectangle())
        .contextMenu {
            Button("编辑远程地址…") {
                appState.activeInputSheet = InputDialogState(
                    title: "编辑远程地址 (\(remote.name))",
                    message: "修改 \(remote.name) 的拉取/推送地址，请勿嵌入密码或个人令牌。独立配置的 pushurl 将保留。",
                    primaryLabel: "新的远程地址",
                    primaryPlaceholder: "git@github.com:org/repo.git",
                    primaryInitial: remote.fetchURL,
                    confirmTitle: "保存地址"
                ) { url, _ in
                    guard !url.hasPrefix("-") else {
                        appState.showToast(.error, "远程地址不能以 - 开头")
                        return
                    }
                    appState.execute(["remote", "set-url", remote.name, url], title: "正在更新 \(remote.name) 地址…", detail: "", requireConfirmation: false)
                }
            }
            Button("移除远程…", role: .destructive) {
                appState.execute(["remote", "remove", remote.name], title: "移除 \(remote.name)？", detail: "同时移除本地的远程跟踪引用。")
            }
        }
    }

    private func emptyHint(_ text: String) -> some View {
        Text(text)
            .font(.system(size: 12))
            .foregroundStyle(.tertiary)
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(12)
    }
}
