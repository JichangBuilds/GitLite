import AppKit
import Foundation

public enum ExternalToolsService {
    private struct AppCandidate {
        let id: String
        let name: String
        let kind: ExternalTool.Kind
        let paths: [String]
        let iconSymbol: String
    }

    private static let candidates: [AppCandidate] = [
        // Terminals
        AppCandidate(
            id: "terminal",
            name: "终端 (Terminal)",
            kind: .terminal,
            paths: ["/System/Applications/Utilities/Terminal.app", "/Applications/Utilities/Terminal.app"],
            iconSymbol: "terminal"
        ),
        AppCandidate(
            id: "iterm",
            name: "iTerm2",
            kind: .terminal,
            paths: ["/Applications/iTerm.app"],
            iconSymbol: "terminal.fill"
        ),
        AppCandidate(
            id: "tabby",
            name: "Tabby",
            kind: .terminal,
            paths: ["/Applications/Tabby.app"],
            iconSymbol: "terminal.fill"
        ),
        AppCandidate(
            id: "warp",
            name: "Warp",
            kind: .terminal,
            paths: ["/Applications/Warp.app"],
            iconSymbol: "terminal.fill"
        ),
        AppCandidate(
            id: "ghostty",
            name: "Ghostty",
            kind: .terminal,
            paths: ["/Applications/Ghostty.app"],
            iconSymbol: "terminal.fill"
        ),
        AppCandidate(
            id: "wezterm",
            name: "WezTerm",
            kind: .terminal,
            paths: ["/Applications/WezTerm.app"],
            iconSymbol: "terminal.fill"
        ),
        AppCandidate(
            id: "kitty",
            name: "kitty",
            kind: .terminal,
            paths: ["/Applications/kitty.app"],
            iconSymbol: "terminal.fill"
        ),
        AppCandidate(
            id: "alacritty",
            name: "Alacritty",
            kind: .terminal,
            paths: ["/Applications/Alacritty.app"],
            iconSymbol: "terminal.fill"
        ),
        // Editors
        AppCandidate(
            id: "antigravity",
            name: "Antigravity",
            kind: .editor,
            paths: ["/Applications/Antigravity.app"],
            iconSymbol: "sparkles.rectangle.stack"
        ),
        AppCandidate(
            id: "vscode",
            name: "VS Code",
            kind: .editor,
            paths: ["/Applications/Visual Studio Code.app"],
            iconSymbol: "chevron.left.forwardslash.chevron.right"
        ),
        AppCandidate(
            id: "cursor",
            name: "Cursor",
            kind: .editor,
            paths: ["/Applications/Cursor.app"],
            iconSymbol: "chevron.left.forwardslash.chevron.right"
        ),
        AppCandidate(
            id: "zed",
            name: "Zed",
            kind: .editor,
            paths: ["/Applications/Zed.app"],
            iconSymbol: "chevron.left.forwardslash.chevron.right"
        ),
        AppCandidate(
            id: "windsurf",
            name: "Windsurf",
            kind: .editor,
            paths: ["/Applications/Windsurf.app"],
            iconSymbol: "chevron.left.forwardslash.chevron.right"
        ),
        AppCandidate(
            id: "trae",
            name: "Trae",
            kind: .editor,
            paths: ["/Applications/Trae.app"],
            iconSymbol: "chevron.left.forwardslash.chevron.right"
        ),
        AppCandidate(
            id: "xcode",
            name: "Xcode",
            kind: .editor,
            paths: ["/Applications/Xcode.app"],
            iconSymbol: "hammer"
        ),
        AppCandidate(
            id: "sublime",
            name: "Sublime Text",
            kind: .editor,
            paths: ["/Applications/Sublime Text.app"],
            iconSymbol: "doc.text"
        ),
        AppCandidate(
            id: "webstorm",
            name: "WebStorm",
            kind: .editor,
            paths: ["/Applications/WebStorm.app"],
            iconSymbol: "chevron.left.forwardslash.chevron.right"
        ),
        AppCandidate(
            id: "idea",
            name: "IntelliJ IDEA",
            kind: .editor,
            paths: ["/Applications/IntelliJ IDEA.app", "/Applications/IntelliJ IDEA CE.app"],
            iconSymbol: "chevron.left.forwardslash.chevron.right"
        ),
        AppCandidate(
            id: "pycharm",
            name: "PyCharm",
            kind: .editor,
            paths: ["/Applications/PyCharm.app", "/Applications/PyCharm CE.app"],
            iconSymbol: "chevron.left.forwardslash.chevron.right"
        ),
        AppCandidate(
            id: "goland",
            name: "GoLand",
            kind: .editor,
            paths: ["/Applications/GoLand.app"],
            iconSymbol: "chevron.left.forwardslash.chevron.right"
        ),
        AppCandidate(
            id: "textedit",
            name: "文本编辑 (TextEdit)",
            kind: .editor,
            paths: ["/System/Applications/TextEdit.app"],
            iconSymbol: "doc.plaintext"
        )
    ]

    public static func detectInstalledTools() -> [ExternalTool] {
        let fm = FileManager.default
        let userAppsDir = (NSHomeDirectory() as NSString).appendingPathComponent("Applications")
        var tools: [ExternalTool] = []

        for candidate in candidates {
            var searchPaths = candidate.paths
            for p in candidate.paths where p.hasPrefix("/Applications/") {
                let rel = String(p.dropFirst("/Applications/".count))
                searchPaths.append((userAppsDir as NSString).appendingPathComponent(rel))
            }

            if let existingPath = searchPaths.first(where: { fm.fileExists(atPath: $0) }) {
                tools.append(ExternalTool(
                    id: candidate.id,
                    name: candidate.name,
                    kind: candidate.kind,
                    appPath: existingPath,
                    iconSymbol: candidate.iconSymbol
                ))
            }
        }

        return tools
    }

    public static func detectTerminals() -> [ExternalTool] {
        detectInstalledTools().filter { $0.kind == .terminal }
    }

    public static func detectEditors() -> [ExternalTool] {
        detectInstalledTools().filter { $0.kind == .editor }
    }

    @MainActor
    public static func openInFinder(path: String, selectFile: Bool = false) {
        let url = URL(fileURLWithPath: path)
        if selectFile {
            NSWorkspace.shared.activateFileViewerSelecting([url])
        } else {
            NSWorkspace.shared.open(url)
        }
    }

    @MainActor
    public static func openInTool(_ tool: ExternalTool, path: String) {
        let targetURL = URL(fileURLWithPath: path)
        let appURL = URL(fileURLWithPath: tool.appPath)
        let config = NSWorkspace.OpenConfiguration()
        config.activates = true
        NSWorkspace.shared.open([targetURL], withApplicationAt: appURL, configuration: config) { _, error in
            if error != nil {
                // Fallback via /usr/bin/open -a
                let process = Process()
                process.executableURL = URL(fileURLWithPath: "/usr/bin/open")
                process.arguments = ["-a", tool.appPath, path]
                try? process.run()
            }
        }
    }

    @MainActor
    public static func copyToPasteboard(_ text: String) {
        let pb = NSPasteboard.general
        pb.clearContents()
        pb.setString(text, forType: .string)
    }
}
