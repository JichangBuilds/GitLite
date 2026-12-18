import GitLiteCore
import ServiceManagement
import SwiftUI

struct SettingsView: View {
    @Bindable var appState: AppState

    @ViewState private var login = SMAppService.mainApp.status == .enabled
    @ViewState private var gitPathDraft: String
    @ViewState private var version = ""
    @ViewState private var failure = ""

    init(appState: AppState) {
        self.appState = appState
        _gitPathDraft = SwiftUI.State(initialValue: appState.preferences.customGitPath)
    }

    var body: some View {
        TabView {
            generalTab
                .tabItem {
                    Label("通用", systemImage: "gearshape")
                }

            appearanceAndDiffTab
                .tabItem {
                    Label("视图与编辑器", systemImage: "paintbrush")
                }

            workspaceAndGitTab
                .tabItem {
                    Label("工作区与 Git", systemImage: "folder.badge.gearshape")
                }
        }
        .frame(width: 560, height: 500)
        .alert("设置失败", isPresented: Binding(get: { !failure.isEmpty }, set: { if !$0 { failure = "" } })) {
            Button("好") { failure = "" }
        } message: {
            Text(failure)
        }
    }

    private var generalTab: some View {
        Form {
            Section("启动与驻留") {
                Toggle("登录时自动启动", isOn: Binding(get: { login }, set: { enabled in
                    Task {
                        do {
                            if enabled { try SMAppService.mainApp.register() }
                            else { try await SMAppService.mainApp.unregister() }
                            login = SMAppService.mainApp.status == .enabled
                            if enabled && !login { SMAppService.openSystemSettingsLoginItems() }
                        } catch {
                            failure = error.localizedDescription
                        }
                    }
                }))

                Toggle("仅常驻菜单栏，隐藏 Dock 图标", isOn: Binding(
                    get: { appState.preferences.menuBarOnly },
                    set: {
                        appState.preferences.menuBarOnly = $0
                        UserDefaults.standard.set($0, forKey: "menuOnly")
                        appState.persistState()
                        DisplayPreferences.apply(appState.preferences)
                    }
                ))
                Text("开启后关闭主窗口时应用仅在顶部菜单栏轻量化驻留，点击菜单栏图标可随时呼出主窗口。")
                    .font(.system(size: 11))
                    .foregroundStyle(.secondary)

                Toggle("在顶部菜单栏图标旁显示未提交 / 待推送计数", isOn: Binding(
                    get: { appState.preferences.showMenuBarBadge },
                    set: {
                        appState.preferences.showMenuBarBadge = $0
                        appState.persistState()
                    }
                ))
            }

            Section("外观与同步策略") {
                Picker("应用外观", selection: Binding(
                    get: { appState.preferences.appearanceMode },
                    set: {
                        appState.preferences.appearanceMode = $0
                        UserDefaults.standard.set($0, forKey: "theme")
                        appState.persistState()
                        DisplayPreferences.apply(appState.preferences)
                    }
                )) {
                    Text("跟随系统").tag("auto")
                    Text("浅色模式").tag("light")
                    Text("深色模式").tag("dark")
                }

                Picker("默认拉取 (Pull) 策略", selection: Binding(
                    get: { appState.preferences.pullStrategy },
                    set: {
                        appState.preferences.pullStrategy = $0
                        UserDefaults.standard.set($0, forKey: "pullStrategy")
                        appState.persistState()
                    }
                )) {
                    Text("合并 (Merge)").tag("merge")
                    Text("变基 (Rebase)").tag("rebase")
                    Text("仅快进 (Fast-Forward Only)").tag("ff")
                }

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
        }
        .formStyle(.grouped)
    }

    private var appearanceAndDiffTab: some View {
        Form {
            Section("代码差异 (Diff) 显示") {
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

                Picker("Diff 等宽字体", selection: Binding(
                    get: { appState.preferences.diffFontName },
                    set: {
                        appState.preferences.diffFontName = $0
                        UserDefaults.standard.set($0, forKey: "diffFont")
                        appState.persistState()
                    }
                )) {
                    ForEach(["系统等宽", "Menlo", "Monaco", "Courier"], id: \.self) { Text($0).tag($0) }
                }

                Stepper(
                    "Diff 字号：\(appState.preferences.diffFontSize) pt",
                    value: Binding(
                        get: { appState.preferences.diffFontSize },
                        set: {
                            appState.preferences.diffFontSize = $0
                            UserDefaults.standard.set($0, forKey: "diffSize")
                            appState.persistState()
                        }
                    ),
                    in: 11...15
                )

                Toggle("默认自动换行", isOn: Binding(
                    get: { appState.preferences.wrapDiffLines },
                    set: {
                        appState.preferences.wrapDiffLines = $0
                        appState.persistState()
                    }
                ))

                Toggle("显示空格与制表符标记", isOn: Binding(
                    get: { appState.preferences.showWhitespace },
                    set: {
                        appState.preferences.showWhitespace = $0
                        appState.persistState()
                    }
                ))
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

    private var workspaceAndGitTab: some View {
        Form {
            Section("Git 命令行环境") {
                HStack(spacing: 8) {
                    TextField("自定义 Git 绝对路径（留空则自动检测）", text: $gitPathDraft)
                        .textFieldStyle(.roundedBorder)
                    Button("验证并应用") {
                        Task {
                            do {
                                version = try await appState.setGit(gitPathDraft)
                                appState.showToast(.success, "已应用 Git 环境")
                            } catch {
                                failure = error.localizedDescription
                            }
                        }
                    }
                    .controlSize(.small)
                }

                HStack {
                    Text("当前生效")
                        .foregroundStyle(.secondary)
                    Spacer()
                    Text("\(appState.gitService.runner.gitExecutablePath) · \(version.trimmingCharacters(in: .whitespacesAndNewlines))")
                        .font(.system(size: 11.5, design: .monospaced))
                        .foregroundStyle(.secondary)
                        .textSelection(.enabled)
                        .lineLimit(1)
                        .truncationMode(.middle)
                }
                .task {
                    version = (try? await appState.gitService.runner.runChecked(arguments: ["--version"], in: "/")) ?? "未检测到 Git"
                }
            }

            Section("目录扫描规则") {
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

                Toggle("启动时自动扫描已记录的工作区目录", isOn: Binding(
                    get: { appState.preferences.autoScanOnLaunch },
                    set: {
                        appState.preferences.autoScanOnLaunch = $0
                        appState.persistState()
                    }
                ))

                TextField(
                    "额外排除目录名（英文逗号分隔，如 vendor, tmp）",
                    text: Binding(
                        get: { appState.preferences.scanExcludeNames },
                        set: {
                            appState.preferences.scanExcludeNames = $0
                            appState.persistState()
                        }
                    )
                )
                .textFieldStyle(.roundedBorder)
            }

            Section {
                if appState.preferences.watchedScanDirectories.isEmpty {
                    Text("暂无常用扫描目录，点击右侧按钮添加。")
                        .font(.system(size: 12))
                        .foregroundStyle(.secondary)
                } else {
                    ForEach(appState.preferences.watchedScanDirectories, id: \.self) { dir in
                        HStack(spacing: 8) {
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
            } header: {
                HStack {
                    Text("已记录的工作区父目录")
                    Spacer()
                    Button("添加并扫描目录") {
                        appState.chooseAndScanDirectory()
                    }
                    .controlSize(.small)
                }
            }
        }
        .formStyle(.grouped)
    }
}
