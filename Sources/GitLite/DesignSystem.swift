import GitLiteCore
import SwiftUI

// SDK 27 also defines a State macro whose plugin is absent from standalone
// Command Line Tools. Resolve the native property wrapper unambiguously.
typealias ViewState<Value> = SwiftUI.State<Value>

enum GitLiteTheme {
    static let selection = Color.accentColor.opacity(0.14)
    static let neutral = Color.secondary
    static let push = Color.blue
    static let pull = Color.mint
    static let warning = Color.red
    // Crisp, distinct Commit Graph lane colors tuned for both Light & Dark macOS Sequoia
    static let graphColors: [Color] = [
        Color(red: 0.16, green: 0.52, blue: 0.96), // Blue (main)
        Color(red: 0.18, green: 0.72, blue: 0.45), // Emerald
        Color(red: 0.92, green: 0.49, blue: 0.16), // Amber/Orange
        Color(red: 0.65, green: 0.36, blue: 0.92), // Purple
        Color(red: 0.90, green: 0.28, blue: 0.44), // Rose
        Color(red: 0.12, green: 0.68, blue: 0.76), // Teal
        Color(red: 0.80, green: 0.62, blue: 0.14), // Gold
        Color(red: 0.46, green: 0.56, blue: 0.94)  // Indigo
    ]

    static func graphColor(for index: Int) -> Color {
        graphColors[abs(index) % graphColors.count]
    }

    static func statusColor(_ status: FileChangeStatus) -> Color {
        switch status {
        case .modified: return .orange
        case .added: return .green
        case .deleted: return .red
        case .renamed, .copied: return .blue
        case .typeChanged: return .purple
        case .untracked: return .teal
        case .conflicted: return .pink
        case .unmodified: return .secondary
        }
    }

    static let diffAdditionBackground = Color(nsColor: NSColor(name: nil) { appearance in
        NSColor.systemGreen.withAlphaComponent(appearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua ? 0.18 : 0.11)
    })
    static let diffAdditionGutter = Color.green.opacity(0.22)
    static let diffDeletionBackground = Color(nsColor: NSColor(name: nil) { appearance in
        NSColor.systemRed.withAlphaComponent(appearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua ? 0.16 : 0.10)
    })
    static let diffDeletionGutter = Color.red.opacity(0.22)
    static let diffEmptyFiller = Color.primary.opacity(0.03)
}

struct FileStatusBadge: View {
    let status: FileChangeStatus

    var body: some View {
        Text(status.rawValue)
            .font(.system(size: 10, weight: .bold, design: .monospaced))
            .foregroundStyle(GitLiteTheme.statusColor(status))
            .frame(width: 18, height: 18)
            .background(
                RoundedRectangle(cornerRadius: 4, style: .continuous)
                    .fill(GitLiteTheme.statusColor(status).opacity(0.15))
            )
            .help(status.localizedLabel)
    }
}

struct RefBadgePill: View {
    let ref: CommitRef

    private var tint: Color {
        switch ref.kind {
        case .head: return .green
        case .localBranch: return .blue
        case .remoteBranch: return .purple
        case .tag: return .orange
        }
    }

    private var icon: String {
        switch ref.kind {
        case .head: return "location.fill"
        case .localBranch: return "arrow.triangle.branch"
        case .remoteBranch: return "cloud"
        case .tag: return "tag.fill"
        }
    }

    var body: some View {
        HStack(spacing: 3) {
            Image(systemName: icon)
                .font(.system(size: 8.5, weight: .semibold))
            Text(ref.name)
                .font(.system(size: 10.5, weight: .semibold))
                .lineLimit(1)
                .truncationMode(.middle)
        }
        .foregroundStyle(tint)
        .padding(.horizontal, 6)
        .padding(.vertical, 2)
        .background(
            Capsule()
                .fill(tint.opacity(0.14))
        )
        .overlay(
            Capsule()
                .strokeBorder(tint.opacity(0.32), lineWidth: 0.75)
        )
        .frame(maxWidth: 124, alignment: .leading)
        .fixedSize(horizontal: false, vertical: true)
    }
}

struct CompactBadge: View {
    let text: String
    let color: Color
    var icon: String? = nil

    var body: some View {
        HStack(spacing: 2) {
            if let icon {
                Image(systemName: icon)
                    .font(.system(size: 8.5, weight: .bold))
            }
            Text(text)
                .font(.system(size: 10, weight: .semibold, design: .monospaced))
        }
        .foregroundStyle(color)
        .padding(.horizontal, 5)
        .padding(.vertical, 1.5)
        .background(
            Capsule()
                .fill(color.opacity(0.14))
        )
    }
}

struct ToastBannerView: View {
    let toast: ToastMessage
    let onDismiss: () -> Void

    private var icon: String {
        switch toast.kind {
        case .success: return "checkmark.circle.fill"
        case .error: return "exclamationmark.triangle.fill"
        case .info: return "info.circle.fill"
        }
    }

    private var tint: Color {
        switch toast.kind {
        case .success: return .green
        case .error: return .red
        case .info: return .blue
        }
    }

    var body: some View {
        HStack(alignment: .top, spacing: 10) {
            Image(systemName: icon)
                .font(.system(size: 15))
                .foregroundStyle(tint)
                .padding(.top, 1)

            VStack(alignment: .leading, spacing: 3) {
                Text(toast.title)
                    .font(.system(size: 12.5, weight: .medium))
                    .foregroundStyle(.primary)
                    .lineLimit(3)
                if let detail = toast.detail, !detail.isEmpty {
                    Text(detail)
                        .font(.system(size: 11, design: .monospaced))
                        .foregroundStyle(.secondary)
                        .lineLimit(3)
                }
            }

            Spacer(minLength: 4)

            if let detail = toast.detail, !detail.isEmpty {
                Button {
                    ExternalToolsService.copyToPasteboard(detail)
                } label: {
                    Image(systemName: "doc.on.doc")
                        .font(.system(size: 11))
                }
                .buttonStyle(.borderless)
                .help("复制详细输出")
            }

            Button(action: onDismiss) {
                Image(systemName: "xmark")
                    .font(.system(size: 10, weight: .semibold))
                    .foregroundStyle(.secondary)
            }
            .buttonStyle(.borderless)
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 10)
        .frame(maxWidth: 420)
        .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 10, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 10, style: .continuous)
                .strokeBorder(tint.opacity(0.35), lineWidth: 1)
        )
        .shadow(color: .black.opacity(0.14), radius: 10, y: 4)
    }
}

extension String {
    /// Abbreviates user home prefix with `~` for cleaner macOS path presentation.
    var abbreviatingHomeDirectory: String {
        let home = NSHomeDirectory()
        if self == home { return "~" }
        if self.hasPrefix(home + "/") {
            return "~" + String(self.dropFirst(home.count))
        }
        return self
    }
}

struct GitTime: View {
    let timestamp: String
    init(_ timestamp: String) { self.timestamp = timestamp }

    private static let relative: RelativeDateTimeFormatter = {
        let formatter = RelativeDateTimeFormatter()
        formatter.locale = Locale(identifier: "zh_Hans")
        formatter.unitsStyle = .short
        return formatter
    }()
    private static let exact: DateFormatter = {
        let formatter = DateFormatter()
        formatter.dateFormat = "yyyy-MM-dd HH:mm:ss"
        return formatter
    }()

    var body: some View {
        if let seconds = TimeInterval(timestamp) {
            let date = Date(timeIntervalSince1970: seconds)
            Text(Self.relative.localizedString(for: date, relativeTo: Date()))
                .monospacedDigit().help(Self.exact.string(from: date))
        }
    }
}
