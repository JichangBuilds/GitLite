import GitLiteCore
import SwiftUI

struct CodeText: View {
    let line: DiffLine
    let other: DiffLine?
    let search: String
    var fileExtension: String = ""
    var showWhitespace: Bool = false
    var fontName: String = "系统等宽"
    var fontSize: Int = 12

    private static let hashCommentExts: Set<String> = [
        "py", "sh", "bash", "zsh", "yml", "yaml", "toml", "rb", "pl", "r",
        "makefile", "mk", "conf", "ini", "env", "dockerfile", "gitignore", "properties", "tf"
    ]

    private static let syntaxWithHash = try! NSRegularExpression(
        pattern: #"(//.*|(?<![\w&])#.*|<!--.*?-->|/\*.*?\*/)|("(?:\\.|[^"\\])*"|(?<![\w])'(?:\\.|[^'\\])*')|(\b\d+(?:\.\d+)?\b)|(\b(?:if|else|let|var|func|return|class|switch|case|struct|enum|import|def|for|while|in|const|function|export|from|async|await|public|private|static|new|true|false|null|nil|fn|mut|impl|type|package|interface|extends|do|done|fi|then|echo|guard|defer|try|catch|throw|throws|override|protocol|extension|final|self|Self|super)\b)|(\b[A-Z]\w*\b|</?[\w-]+|[\w-]+(?=:))"#
    )

    private static let syntaxSlashOnly = try! NSRegularExpression(
        pattern: #"(//.*|<!--.*?-->|/\*.*?\*/)|("(?:\\.|[^"\\])*"|(?<![\w])'(?:\\.|[^'\\])*')|(\b\d+(?:\.\d+)?\b)|(\b(?:if|else|let|var|func|return|class|switch|case|struct|enum|import|def|for|while|in|const|function|export|from|async|await|public|private|static|new|true|false|null|nil|fn|mut|impl|type|package|interface|extends|do|done|fi|then|echo|guard|defer|try|catch|throw|throws|override|protocol|extension|final|self|Self|super)\b)|(\b[A-Z]\w*\b|</?[\w-]+|[\w-]+(?=:))"#
    )

    /// Tokenizes a line into words, whitespace runs, and single punctuation characters for readable intra-line diffs.
    static func tokenize(_ text: String) -> [String] {
        var tokens: [String] = []
        var i = text.startIndex
        while i < text.endIndex {
            let c = text[i]
            if c.isLetter || c.isNumber || c == "_" {
                var j = text.index(after: i)
                while j < text.endIndex, text[j].isLetter || text[j].isNumber || text[j] == "_" {
                    j = text.index(after: j)
                }
                tokens.append(String(text[i..<j]))
                i = j
            } else if c == " " || c == "\t" {
                var j = text.index(after: i)
                while j < text.endIndex, text[j] == " " || text[j] == "\t" {
                    j = text.index(after: j)
                }
                tokens.append(String(text[i..<j]))
                i = j
            } else {
                let next = text.index(after: i)
                tokens.append(String(text[i..<next]))
                i = next
            }
        }
        return tokens
    }

    var styled: AttributedString {
        let source = line.content
        guard !source.isEmpty else { return AttributedString(" ") }
        var text = AttributedString(source)
        guard source.utf8.count < 4096 else { return text }

        // 1. Lightweight syntax coloring
        let colors: [Color] = [.secondary, .orange, .blue, .purple, .teal]
        let regex = Self.hashCommentExts.contains(fileExtension.lowercased())
            ? Self.syntaxWithHash
            : Self.syntaxSlashOnly
        for match in regex.matches(in: source, range: NSRange(source.startIndex..., in: source)) {
            guard let group = (1...5).first(where: { match.range(at: $0).location != NSNotFound }),
                  let range = Range(match.range, in: source),
                  let start = AttributedString.Index(range.lowerBound, within: text),
                  let end = AttributedString.Index(range.upperBound, within: text) else { continue }
            text[start..<end].foregroundColor = colors[group - 1]
        }

        // 2. Token-level intra-line diff highlight (avoids noisy single-character zebra stripes)
        if let other, other.kind != line.kind, max(source.utf8.count, other.content.utf8.count) < 1024 {
            let newTokens = Self.tokenize(source)
            let oldTokens = Self.tokenize(other.content)
            let diff = newTokens.difference(from: oldTokens)
            let changedIndices: Set<Int> = Set(diff.insertions.compactMap { change in
                if case let .insert(offset, _, _) = change { return offset }
                return nil
            })
            if !changedIndices.isEmpty && changedIndices.count < newTokens.count {
                let tint: Color = line.kind == .addition ? .green.opacity(0.28) : .red.opacity(0.26)
                var cursor = source.startIndex
                for (idx, token) in newTokens.enumerated() {
                    let next = source.index(cursor, offsetBy: token.count)
                    if changedIndices.contains(idx),
                       let start = AttributedString.Index(cursor, within: text),
                       let end = AttributedString.Index(next, within: text) {
                        text[start..<end].backgroundColor = tint
                    }
                    cursor = next
                }
            }
        }

        // 3. Highlight ALL search matches on this line (not just the first one)
        if !search.isEmpty {
            var searchStart = text.startIndex
            while searchStart < text.endIndex,
                  let range = text[searchStart...].range(of: search, options: .caseInsensitive) {
                text[range].backgroundColor = .yellow.opacity(0.45)
                if range.upperBound <= searchStart { break }
                searchStart = range.upperBound
            }
        }

        // 4. Visualize spaces & tabs while PRESERVING background colors (diff/search highlights)
        if showWhitespace {
            for index in source.indices.reversed() where source[index] == " " || source[index] == "\t" {
                let offset = source.distance(from: source.startIndex, to: index)
                let start = text.characters.index(text.startIndex, offsetBy: offset)
                let end = text.characters.index(after: start)
                let existingBg = text[start..<end].backgroundColor
                var replacement = AttributedString(source[index] == " " ? "·" : "→   ")
                replacement.foregroundColor = Color.secondary.opacity(0.45)
                replacement.backgroundColor = existingBg
                text.replaceSubrange(start..<end, with: replacement)
            }
        }

        return text
    }

    var body: some View {
        Text(styled)
            .font(fontName == "系统等宽"
                ? .system(size: CGFloat(fontSize), design: .monospaced)
                : .custom(fontName, size: CGFloat(fontSize)))
    }
}
