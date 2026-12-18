import GitLiteCore
import SwiftUI

struct CommandPalette: View {
    let state: AppState
    @ViewState private var query = ""
    @ViewState private var cursor = 0
    @FocusState private var focused: Bool

    struct Entry {
        let title: String
        let perform: () -> Void
        init(_ title: String, _ perform: @escaping () -> Void) {
            self.title = title
            self.perform = perform
        }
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
            result = [
                Entry("获取 Fetch") { Task { await state.fetchRepo() } },
                Entry("拉取 Pull") { Task { await state.pullRepo() } },
                Entry("推送 Push") { Task { await state.pushRepo() } },
                Entry("新建分支 New Branch") { state.newBranchStartPoint = nil; state.showNewBranchSheet = true },
                Entry("编辑器打开 Open in Editor") { state.openInEditor() }
            ]
        }
        result += state.allSortedRepositories.map { repo in
            Entry("仓库 · \(repo.name)   \(repo.path)") { state.selectRepository(path: repo.path) }
        }
        result += state.branches.filter { !$0.isCurrent }.map { branch in
            Entry("切换分支 · " + branch.name) { Task { await state.checkoutBranch(branch) } }
        }
        return result.filter { Self.matches(query, $0.title) }
    }

    private func run(_ item: Entry) {
        state.showPalette = false
        item.perform()
    }

    var body: some View {
        let options = entries
        VStack {
            TextField("搜索仓库、分支或 Git 操作", text: $query).textFieldStyle(.plain).font(.title3)
                .focused($focused).onAppear { focused = true }
                .onChange(of: query) { cursor = 0 }
                .onKeyPress(.upArrow) { cursor = max(0, cursor - 1); return .handled }
                .onKeyPress(.downArrow) { cursor = max(0, min(options.count - 1, cursor + 1)); return .handled }
                .onSubmit { if options.indices.contains(cursor) { run(options[cursor]) } }
            Divider()
            ScrollViewReader { proxy in
                ScrollView {
                    LazyVStack {
                        ForEach(options.indices, id: \.self) { i in
                            Button { run(options[i]) } label: {
                                Text(options[i].title).lineLimit(1).truncationMode(.middle)
                                    .frame(maxWidth: .infinity, alignment: .leading).padding(7)
                                    .background(i == cursor ? GitLiteTheme.selection : .clear, in: RoundedRectangle(cornerRadius: 6))
                            }.buttonStyle(.plain)
                        }
                    }
                }.onChange(of: cursor) { proxy.scrollTo(cursor) }
            }
            Button("取消") { state.showPalette = false }.keyboardShortcut(.cancelAction)
        }.padding(16).frame(width: 520, height: 340)
    }
}
