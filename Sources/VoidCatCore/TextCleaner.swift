import Foundation

public enum TextCleaner {
    /// Normalizes line endings, trims leading/trailing whitespace, collapses excessive blank lines,
    /// and strips invisible control characters (e.g. zero-width spaces / object replacement chars).
    public static func cleanPlainText(_ input: String) -> String {
        let normalizedNewlines = input
            .replacingOccurrences(of: "\r\n", with: "\n")
            .replacingOccurrences(of: "\r", with: "\n")

        let forbiddenScalars: Set<UnicodeScalar> = [
            UnicodeScalar(0x200B)!, // zero-width space
            UnicodeScalar(0xFEFF)!, // BOM
            UnicodeScalar(0xFFFC)!  // object replacement character
        ]

        let filtered = String(normalizedNewlines.unicodeScalars.filter { !forbiddenScalars.contains($0) })
        let lines = filtered
            .components(separatedBy: "\n")
            .map { $0.replacingOccurrences(of: "\u{00A0}", with: " ").trimmingCharacters(in: .whitespaces) }

        var result: [String] = []
        var lastWasBlank = false
        for line in lines {
            if line.isEmpty {
                if !lastWasBlank {
                    result.append("")
                    lastWasBlank = true
                }
            } else {
                result.append(line)
                lastWasBlank = false
            }
        }

        return result.joined(separator: "\n").trimmingCharacters(in: .whitespacesAndNewlines)
    }

    /// Produces a short single-line title preview for text snippets.
    public static func makeSnippetTitle(_ input: String, maxLength: Int = 36) -> String {
        let cleaned = cleanPlainText(input)
            .replacingOccurrences(of: "\n", with: " ")
        guard !cleaned.isEmpty else { return "Text Snippet" }
        if cleaned.count <= maxLength {
            return cleaned
        }
        let idx = cleaned.index(cleaned.startIndex, offsetBy: maxLength)
        return String(cleaned[..<idx]) + "…"
    }

    /// Returns a normalized http/https URL if the input string is a valid web URL.
    public static func parseWebURL(_ input: String) -> URL? {
        let trimmed = input.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.contains(" "), !trimmed.contains("\n") else { return nil }
        guard let url = URL(string: trimmed),
              let scheme = url.scheme?.lowercased(),
              (scheme == "http" || scheme == "https"),
              let host = url.host, !host.isEmpty else {
            return nil
        }
        return url
    }
}
