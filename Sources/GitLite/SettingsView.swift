import GitLiteCore
import SwiftUI
import ServiceManagement

struct SettingsView: View {
    @Bindable var appState: AppState

    @AppStorage("menuOnly") private var menuOnly = false
    @AppStorage("theme") private var theme = "auto"
    @AppStorage("pullStrategy") private var strategy = "merge"
    @AppStorage("wrapLines") private var wrap = true
    @AppStorage("whiteSpace") private var whitespace = false
    @AppStorage("diffFont") private var font = "系统等宽"
    @AppStorage("diffSize") private var size = 12
    @AppStorage("autoScan") private var autoScan = false
    @AppStorage("scanExclude") private var exclude = ""
    @ViewState private var login = SMAppService.mainApp.status == .enabled
    @ViewState private var git = UserDefaults.standard.string(forKey: "gitBinary") ?? ""
    @ViewState private var version = ""
    @ViewState private var failure = ""

    private var general: some View {
        Form {
            Toggle("登录时自动启动", isOn: Binding(get: { login }, set: { enabled in
                Task {
                    do {
                        if enabled { try SMAppService.mainApp.register() }
                        else { try await SMAppService.mainApp.unregister() }
                        login = SMAppService.mainApp.status == .enabled
                        if enabled && !login { SMAppService.openSystemSettingsLoginItems() }
                    } catch { failure = error.localizedDescription }
                }
            }))
            Toggle("仅常驻菜单栏，隐藏 Dock 图标", isOn: $menuOnly)
                .onChange(of: menuOnly) { DisplayPreferences.apply() }
            Picker("外观", selection: $theme) {
                Text("跟随系统").tag("auto")
                Text("浅色").tag("light")
                Text("深色").tag("dark")
            }.onChange(of: theme) { DisplayPreferences.apply() }
            Picker("默认拉取策略", selection: $strategy) {
                Text("合并").tag("merge")
                Text("变基").tag("rebase")
                Text("仅快进").tag("ff")
            }
        }.formStyle(.grouped)
    }

    var body: some View {
        TabView {
            general.tabItem { Label("通用", systemImage: "gearshape") }
            generalSettingsTab
                .tabItem {
                    Label("视图与编辑器", systemImage: "gearshape")
                }

            workspaceScanTab
                .tabItem {
                    Label("工作区与 Git", systemImage: "folder.badge.gearshape")
                }
        }
        .frame(width: 560, height: 500)
        .alert("设置失败", isPresented: Binding(get: { !failure.isEmpty }, set: { if !$0 { failure = "" } })) {
            Button("好") { failure = "" }
        } message: { Text(failure) }
    }

    private var generalSettingsTab: some View {
        Form {
            Section("显示与交互") {
                Picker("Diff 字体", selection: $font) {
                    ForEach(["系统等宽", "Menlo", "Monaco", "Courier"], id: \.self) { Text($0).tag($0) }
                }
                Stepper("字号 \(size) pt", value: $size, in: 11...15)
                Toggle("自动换行", isOn: $wrap)
                Toggle("显示空白字符", isOn: $whitespace)
                Picker("默认 Diff 对比视图", selection: Binding(
                    get: { appState.preferences.diffViewMode },
                    set: {
                        appState.preferences.diffViewMode = $0
                        appState.persistState()
                    }
                )) {
                    ForEach(DiffViewMode.allCases, id: \.self) { mode in
                        Text(mode.title).tag(mode)
                    }
                }

                Toggle("在顶部菜单栏图标旁显示未提交/待推送计数", isOn: Binding(
                    get: { appState.preferences.showMenuBarBadge },
                    set: {
                        appState.preferences.showMenuBarBadge = $0
                        appState.persistState()
                    }
                ))

                Picker("后台定时静默 Fetch", selection: Binding(
                    get: { appState.preferences.autoFetchInterval },
                    set: {
                        appState.preferences.autoFetchInterval = $0
                        appState.persistState()
                        appState.restartAutoFetchLoop()
                    }
                )) {
                    ForEach(AutoFetchInterval.allCases) { interval in
                        Text(interval.title).tag(interval)
                    }
                }
            }

            Section("默认外部工具（自动检测本机已安装应用）") {
                Picker("默认终端", selection: Binding(
                    get: { appState.preferences.preferredTerminalId ?? appState.installedTerminals.first?.id ?? "" },
                    set: {
                        appState.preferences.preferredTerminalId = $0
                        appState.persistState()
                    }
                )) {
                    ForEach(appState.installedTerminals) { tool in
                        Text(tool.name).tag(tool.id)
                    }
                }

                Picker("默认代码编辑器", selection: Binding(
                    get: { appState.preferences.preferredEditorId ?? appState.installedEditors.first?.id ?? "" },
                    set: {
                        appState.preferences.preferredEditorId = $0
                        appState.persistState()
                    }
                )) {
                    ForEach(appState.installedEditors) { tool in
                        Text(tool.name).tag(tool.id)
                    }
                }

                HStack {
                    Spacer()
                    Button("重新检测本机应用") {
                        appState.detectExternalTools()
                    }
                    .controlSize(.small)
                }
            }
        }
        .formStyle(.grouped)
    }

    private var workspaceScanTab: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                Stepper(
                    "最大递归扫描深度：\(appState.preferences.scanMaxDepth) 层",
                    value: Binding(
                        get: { appState.preferences.scanMaxDepth },
                        set: {
                            appState.preferences.scanMaxDepth = $0
                            appState.persistState()
                        }
                    ),
                    in: 1...6
                )
                Spacer()
                Button("添加并扫描目录") {
                    appState.chooseAndScanDirectory()
                }
                .controlSize(.small)
            }

            Divider()

            Toggle("启动时扫描已记录目录", isOn: $autoScan)
            TextField("额外排除目录名，用英文逗号分隔", text: $exclude)
            HStack {
                TextField("自定义 Git 绝对路径，留空自动检测", text: $git)
                Button("验证并应用") {
                    Task {
                        do { version = try await appState.setGit(git) }
                        catch { failure = error.localizedDescription }
                    }
                }
            }
            Text(appState.gitService.runner.gitExecutablePath + " · " + version).font(.caption).textSelection(.enabled)
                .task {
                    version = (try? await appState.gitService.runner.runChecked(arguments: ["--version"], in: "/")) ?? "未检测到 Git"
                }
            Text("已记录的工作区父目录")
                .font(.system(size: 12, weight: .semibold))
                .foregroundStyle(.secondary)

            if appState.preferences.watchedScanDirectories.isEmpty {
                ContentUnavailableView(
                    "暂无常用扫描目录",
                    systemImage: "folder",
                    description: Text("点击右上角“添加并扫描目录”快速发现目录下的所有 Git 仓库。")
                )
            } else {
                List {
                    ForEach(appState.preferences.watchedScanDirectories, id: \.self) { dir in
                        HStack {
                            Image(systemName: "folder.fill")
                                .foregroundStyle(.blue)
                            Text(dir.abbreviatingHomeDirectory)
                                .font(.system(size: 12, design: .monospaced))
                                .lineLimit(1)
                                .truncationMode(.middle)
                            Spacer()
                            Button("重新扫描") {
                                Task { await appState.scanDirectories([dir], rememberDirectories: false) }
                            }
                            .controlSize(.small)

                            Button(role: .destructive) {
                                appState.preferences.watchedScanDirectories.removeAll { $0 == dir }
                                appState.persistState()
                            } label: {
                                Image(systemName: "trash")
                            }
                            .buttonStyle(.borderless)
                        }
                    }
                }
                .listStyle(.bordered)
            }
        }
        .padding(16)
    }
}
