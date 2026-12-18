import GitLiteCore
import SwiftUI

struct SettingsView: View {
    @Bindable var appState: AppState

    var body: some View {
        TabView {
            generalSettingsTab
                .tabItem {
                    Label("通用与外部工具", systemImage: "gearshape")
                }

            workspaceScanTab
                .tabItem {
                    Label("工作区扫描", systemImage: "folder.badge.gearshape")
                }
        }
        .frame(width: 500, height: 340)
    }

    private var generalSettingsTab: some View {
        Form {
            Section("显示与交互") {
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
