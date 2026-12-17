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
        guard !trimmed.contains(where: \.isWhitespace) else { return false }
        let authorityEnd = trimmed.firstIndex { "/?#".contains($0) } ?? trimmed.endIndex
        let authority = String(trimmed[..<authorityEnd])
        guard !authority.isEmpty else { return false }
        let hasPath = authorityEnd != trimmed.endIndex
        var host = authority.lowercased()
        var hasPort = false
        var bracketHost = false
        if host.hasPrefix("[") {
            guard let close = host.firstIndex(of: "]"), close > host.index(after: host.startIndex) else { return false }
            let inside = host[host.index(after: host.startIndex)..<close]
            let rest = host[host.index(after: close)...]
            guard inside.contains(":"), inside.allSatisfy({ $0.isHexDigit || $0 == ":" || $0 == "." }) else { return false }
            if !rest.isEmpty {
                guard rest.first == ":", rest.count > 1, validPort(rest.dropFirst()) else { return false }
                hasPort = true
            }
            host = String(inside)
            bracketHost = true
        } else if let colon = host.lastIndex(of: ":") {
            let port = host[host.index(after: colon)...]
            let name = host[..<colon]
            guard !name.contains(":"), !port.isEmpty, validPort(port) else { return false }
            host = String(name)
            hasPort = true
        }
        let hadTrailingDot = host.hasSuffix(".")
        while host.hasSuffix(".") { host.removeLast() }
        guard !host.isEmpty else { return false }
        let local = host == "localhost"
        let ipv4 = host.split(separator: ".", omittingEmptySubsequences: false).count == 4
            && host.split(separator: ".").allSatisfy { part in
                !part.isEmpty && part.allSatisfy { $0.isASCII && $0.isNumber } && (Int(part) ?? 256) <= 255
            }
        let domain = !bracketHost && !local && host.split(separator: ".", omittingEmptySubsequences: false).count >= 2
            && host.split(separator: ".").allSatisfy { part in
                !part.isEmpty && part.allSatisfy { $0.isLetter || $0.isNumber || $0 == "-" }
            }
            && (host.split(separator: ".").last?.count ?? 0) >= 2
            && (host.split(separator: ".").last?.allSatisfy(\.isLetter) ?? false)
        guard local || ipv4 || bracketHost || domain else { return false }
        // A bare dotted name can be a book title (Dr.STONE). It only becomes a
        // link when syntax makes it an address, never by guessing a possible host.
        let explicitlyWeb = authority.lowercased().hasPrefix("www.")
        return hasPort || hasPath || hadTrailingDot || explicitlyWeb
    }

    private static func validPort<S: StringProtocol>(_ text: S) -> Bool {
        guard !text.isEmpty, text.count <= 5, text.allSatisfy({ $0.isASCII && $0.isNumber }) else { return false }
        return (Int(text) ?? 0) > 0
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
