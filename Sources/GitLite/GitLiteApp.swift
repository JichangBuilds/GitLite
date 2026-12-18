import AppKit
import GitLiteCore
import SwiftUI

final class GitLiteAppDelegate: NSObject, NSApplicationDelegate {
    @MainActor var onReopenMainWindow: (() -> Void)?

    func applicationDidFinishLaunching(_ notification: Notification) {
        DisplayPreferences.apply()
        NSApp.activate(ignoringOtherApps: true)
    }

    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool {
        // Keep MenuBarExtra helper alive when main window is closed
        false
    }

    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool {
        if !flag {
            Task { @MainActor in
                self.onReopenMainWindow?()
            }
        }
        return true
    }
}

private struct MainWindowRoot: View {
    @Bindable var appState: AppState
    let appDelegate: GitLiteAppDelegate
    @Environment(\.openWindow) private var openWindow

    var body: some View {
        MainWindowView(appState: appState)
            .onAppear {
                appDelegate.onReopenMainWindow = {
                    NSApp.activate(ignoringOtherApps: true)
                    openWindow(id: "main")
                }
            }
    }
}

@main
struct GitLiteApp: App {
    @NSApplicationDelegateAdaptor(GitLiteAppDelegate.self) private var appDelegate
    @State private var appState: AppState

    init() {
        let store: RepositoryStore
        if let customConfig = ProcessInfo.processInfo.environment["GITLITE_CONFIG_PATH"], !customConfig.isEmpty {
            store = RepositoryStore(configURL: URL(fileURLWithPath: customConfig))
        } else {
            store = RepositoryStore()
        }
        _appState = State(initialValue: AppState(store: store))
    }

    var body: some Scene {
        Window("GitLite", id: "main") {
            MainWindowRoot(appState: appState, appDelegate: appDelegate)
        }
        .windowToolbarStyle(.unified)
        .defaultSize(width: 1180, height: 760)
        .commands {
            CommandGroup(after: .newItem) {
                Button("命令面板…") { appState.showPalette = true }.keyboardShortcut("k")
                Button("添加本地仓库...") {
                    appState.chooseAndAddRepository()
                }
                .keyboardShortcut("o", modifiers: .command)

                Button("扫描工作区目录...") {
                    appState.chooseAndScanDirectory()
                }
                .keyboardShortcut("o", modifiers: [.command, .shift])

                Divider()

                Button("刷新当前仓库") {
                    Task { await appState.refreshActiveRepository(reloadAllTabs: true) }
                }
                .keyboardShortcut("r", modifiers: .command)

                Button("刷新全部仓库状态") {
                    Task { await appState.refreshAllSummaries() }
                }
                .keyboardShortcut("r", modifiers: [.command, .shift])
            }

            CommandMenu("仓库") {
                Button("获取远程 (Fetch)") {
                    Task { await appState.fetchRepo() }
                }
                .keyboardShortcut("f", modifiers: [.command, .shift])
                .disabled(appState.activeRepositoryPath == nil)

                Button("拉取更新 (Pull)") {
                    Task { await appState.pullRepo() }
                }
                .keyboardShortcut("l", modifiers: [.command, .shift])
                .disabled(appState.activeRepositoryPath == nil)

                Button("推送提交 (Push)") {
                    Task { await appState.pushRepo() }
                }
                .keyboardShortcut("p", modifiers: [.command, .shift])
                .disabled(appState.activeRepositoryPath == nil)

                Divider()

                Button("新建分支...") {
                    appState.newBranchStartPoint = nil
                    appState.showNewBranchSheet = true
                }
                .keyboardShortcut("b", modifiers: [.command, .shift])
                .disabled(appState.activeRepositoryPath == nil)

                Button("新建储藏 (Stash)...") {
                    appState.showNewStashSheet = true
                }
                .keyboardShortcut("s", modifiers: [.command, .option])
                .disabled(appState.activeRepositoryPath == nil)

                Divider()

                Button("在 Finder 中打开") {
                    appState.openInFinder()
                }
                .disabled(appState.activeRepositoryPath == nil)

                Button("在默认终端打开") {
                    appState.openInTerminal()
                }
                .disabled(appState.activeRepositoryPath == nil)

                Button("在默认编辑器打开") {
                    appState.openInEditor()
                }
                .disabled(appState.activeRepositoryPath == nil)
            }

            CommandMenu("视图") {
                Button("多仓库总览") {
                    appState.selectOverview()
                }
                .keyboardShortcut("0", modifiers: .command)

                Divider()

                Button("变更与暂存") {
                    appState.activeTab = .changes
                }
                .keyboardShortcut("1", modifiers: .command)
                .disabled(appState.activeRepositoryPath == nil)

                Button("提交历史与分支图") {
                    appState.activeTab = .history
                    Task { await appState.loadCommits() }
                }
                .keyboardShortcut("2", modifiers: .command)
                .disabled(appState.activeRepositoryPath == nil)

                Button("分支与标签") {
                    appState.activeTab = .branches
                    Task { await appState.loadBranchesTagsAndRemotes() }
                }
                .keyboardShortcut("3", modifiers: .command)
                .disabled(appState.activeRepositoryPath == nil)

                Button("储藏管理") {
                    appState.activeTab = .stashes
                    Task { await appState.loadStashes() }
                }
                .keyboardShortcut("4", modifiers: .command)
                .disabled(appState.activeRepositoryPath == nil)
            }
        }

        MenuBarExtra {
            MenuBarPopoverView(appState: appState)
        } label: {
            HStack(spacing: 3) {
                Image(nsImage: DisplayPreferences.menuIcon)
                if let badge = appState.menuBarBadgeText {
                    Text(badge)
                        .font(.system(size: 11, weight: .semibold, design: .monospaced))
                }
            }
        }
        .menuBarExtraStyle(.window)

        Settings {
            SettingsView(appState: appState)
        }
    }
}

@MainActor
enum DisplayPreferences {
    static func apply() {
        let defaults = UserDefaults.standard
        NSApp.setActivationPolicy(defaults.bool(forKey: "menuOnly") ? .accessory : .regular)
        switch defaults.string(forKey: "theme") {
        case "light": NSApp.appearance = NSAppearance(named: .aqua)
        case "dark": NSApp.appearance = NSAppearance(named: .darkAqua)
        default: NSApp.appearance = nil
        }
    }

    static let menuIcon: NSImage = {
        let image = NSImage(size: NSSize(width: 18, height: 18), flipped: false) { _ in
            NSColor.black.setStroke()
            let path = NSBezierPath()
            path.lineWidth = 1.6
            path.move(to: CGPoint(x: 5, y: 5))
            path.line(to: CGPoint(x: 5, y: 13))
            path.move(to: CGPoint(x: 5, y: 5))
            path.curve(to: CGPoint(x: 13, y: 11), controlPoint1: CGPoint(x: 6, y: 9), controlPoint2: CGPoint(x: 13, y: 6))
            for point in [CGPoint(x: 5, y: 3), CGPoint(x: 5, y: 15), CGPoint(x: 13, y: 13)] {
                path.appendOval(in: CGRect(x: point.x - 2, y: point.y - 2, width: 4, height: 4))
            }
            path.stroke()
            return true
        }
        image.isTemplate = true
        return image
    }()
}
