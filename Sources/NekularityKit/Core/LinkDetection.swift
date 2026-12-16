import Foundation

/// Deciding whether the search box holds an address or a keyword.
///
/// It lives in the kit rather than in the screen so it can be tested: the rule
/// decides whether a press spends a round of source calls on a link lookup, and
/// getting it wrong turns every keyword into one.
public enum LinkDetection {
    /// Whether the text is an address one of the sources might claim.
    ///
    /// A dot alone is not enough: "12.5" and "v1.2" have one and must stay
    /// keywords, so the last label has to look like a domain — at least two
    /// characters, all letters.
    public static func looksLikeLink(_ text: String) -> Bool {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        let lower = trimmed.lowercased()
        if trimmed.contains("://") || trimmed.hasPrefix("//") || lower.hasPrefix("https:") || lower.hasPrefix("http:") {
            return true
        }
        // Check the authority before the path, query or fragment. A dot inside
        // a query parameter says nothing about whether the input is a link.
        let authority = trimmed.prefix { !"/?#".contains($0) }
        guard !authority.contains(where: \.isWhitespace) else { return false }
        let host = authority.split(separator: ":", maxSplits: 1).first ?? authority
        guard let dot = host.lastIndex(of: ".") else { return false }
        let suffix = host[host.index(after: dot)...]
        if suffix.count >= 2 && suffix.allSatisfy(\.isLetter) { return true }
        return authority.count != trimmed.count && host.split(separator: ".").count == 4
            && host.allSatisfy { $0.isASCII && ($0.isNumber || $0 == ".") }
    }
}

/// A nonempty, explicitly submitted search keyword. Link text has no route into
/// the keyword search APIs or history through this value.
public struct SearchKeyword: Hashable, Sendable {
    public let value: String

    public init?(_ text: String) {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty, !LinkDetection.looksLikeLink(trimmed) else { return nil }
        value = trimmed
    }
}
