import GitLiteCore
import SwiftUI

struct CodeText: View {
    let line: DiffLine
    let other: DiffLine?
    let search: String

    private static let syntax = try! NSRegularExpression(pattern: #"(//.*|#.*|<!--.*?-->|/\*.*?\*/)|("(?:\\.|[^"\\])*"|'[^']*')|(\b\d+(?:\.\d+)?\b)|(\b(?:if|else|let|var|func|return|class|switch|case|struct|enum|import|def|for|while|in|const|function|export|from|async|await|public|private|static|new|true|false|null|nil|fn|mut|impl|type|package|interface|extends|do|done|fi|then|echo)\b)|(\b[A-Z]\w*\b|</?[\w-]+|[\w-]+(?=:))"#)

    var styled: AttributedString {
        let source = line.content
        var text = AttributedString(source.isEmpty ? " " : source)
        guard source.utf8.count < 4096 else { return text }
        let colors: [Color] = [.secondary, .orange, .blue, .purple, .teal]
        for match in Self.syntax.matches(in: source, range: NSRange(source.startIndex..., in: source)) {
            guard let group = (1...5).first(where: { match.range(at: $0).location != NSNotFound }),
                  let range = Range(match.range, in: source),
                  let start = AttributedString.Index(range.lowerBound, within: text),
                  let end = AttributedString.Index(range.upperBound, within: text) else { continue }
            text[start..<end].foregroundColor = colors[group - 1]
        }
        if let other, other.kind != line.kind, max(source.utf8.count, other.content.utf8.count) < 768 {
            for change in source.difference(from: other.content).insertions {
                if case let .insert(offset, _, _) = change {
                    let i = text.characters.index(text.startIndex, offsetBy: offset)
                    text[i..<text.characters.index(after: i)].backgroundColor =
                        line.kind == .addition ? .green.opacity(0.28) : .red.opacity(0.26)
                }
            }
        }
        if !search.isEmpty, let range = text.range(of: search, options: .caseInsensitive) {
            text[range].backgroundColor = .yellow.opacity(0.45)
        }
        if whitespace {
            for index in source.indices.reversed() where source[index] == " " || source[index] == "\t" {
                let i = text.characters.index(text.startIndex, offsetBy: source.distance(from: source.startIndex, to: index))
                text.replaceSubrange(i..<text.characters.index(after: i), with: AttributedString(source[index] == " " ? "·" : "→   "))
            }
        }
        return text
    }

    @AppStorage("whiteSpace") private var whitespace = false
    @AppStorage("diffFont") private var font = "系统等宽"
    @AppStorage("diffSize") private var size = 12
    var body: some View {
        Text(styled).font(font == "系统等宽" ? .system(size: CGFloat(size), design: .monospaced) : .custom(font, size: CGFloat(size)))
    }
}
