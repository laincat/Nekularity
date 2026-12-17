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
        // Stop at a URL separator or whitespace. A space later in a path or
        // query must not turn an address into a keyword, while “Dr.STONE is
        // good” has whitespace before any address delimiter.
        let delimiter = trimmed.firstIndex { "/?#".contains($0) || $0.isWhitespace } ?? trimmed.endIndex
        let rawAuthority = String(trimmed[..<delimiter])
        if let at = rawAuthority.lastIndex(of: "@") {
            return isAddressAuthority(String(rawAuthority[rawAuthority.index(after: at)...]),
                                     hasPath: delimiter != trimmed.endIndex && !trimmed[delimiter].isWhitespace,
                                     original: rawAuthority, hadUserInfo: true)
        }
        return isAddressAuthority(rawAuthority,
                                  hasPath: delimiter != trimmed.endIndex && !trimmed[delimiter].isWhitespace,
                                  original: rawAuthority, hadUserInfo: false)
    }

    private static func isAddressAuthority(_ authority: String, hasPath: Bool, original: String, hadUserInfo: Bool) -> Bool {
        guard !authority.isEmpty else { return false }
        // IDNA treats the ideographic, fullwidth and halfwidth full stops as dots.
        var host = String(authority.lowercased().map { "。．｡".contains($0) ? Character(".") : $0 })
        var hasPort = false
        var bracketHost = false
        if host.hasPrefix("[") {
            guard let close = host.firstIndex(of: "]"), close > host.index(after: host.startIndex) else { return false }
            let inside = host[host.index(after: host.startIndex)..<close]
            let pieces = inside.split(separator: "%", maxSplits: 1)
            let zone = pieces.count == 2 ? pieces[1] : nil
            if let zone {
                let validZone = !zone.isEmpty && zone.allSatisfy({ $0.isASCII && ($0.isLetter || $0.isNumber || $0 == "_" || $0 == "-" || $0 == "%") })
                guard validZone else { return false }
            }
            let address = zone == nil ? inside[...] : inside[..<inside.firstIndex(of: "%")!]
            let rest = host[host.index(after: close)...]
            guard address.contains(":"), address.allSatisfy({ $0.isHexDigit || $0 == ":" || $0 == "." }) else { return false }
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
            let asciiName = name.allSatisfy { $0.isASCII && ($0.isLetter || $0.isNumber || $0 == "-") }
            let versionLike = !hasPath && port.count <= 2 && asciiName && name.first?.isLetter == true
                && name.contains(where: \.isNumber)
            guard !versionLike else { return false }
            host = String(name)
            hasPort = true
        }
        // Authentication fields are user info, not part of the host name.
        guard !host.contains("@") else { return false }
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
            && ((host.split(separator: ".").last?.allSatisfy(\.isLetter) ?? false)
                || (host.split(separator: ".").last?.hasPrefix("xn--") == true
                    && (host.split(separator: ".").last?.count ?? 0) > 4))
        let asciiLabel = host.allSatisfy { $0.isASCII && ($0.isLetter || $0.isNumber || $0 == "-") }
        let singleHost = (hasPort || hasPath) && !host.contains(".") && asciiLabel
            && host.contains(where: \.isLetter) && host.first != "-" && host.last != "-"
        guard local || ipv4 || bracketHost || domain || singleHost else { return false }
        // A bare dotted name can be a book title (Dr.STONE). It only becomes a
        // link when syntax makes it an address, never by guessing a possible host.
        let normalizedOriginal = original.lowercased().map { "。．｡".contains($0) ? "." : $0 }
        let explicitlyWeb = String(normalizedOriginal).hasPrefix("www.")
        return hadUserInfo || hasPort || hasPath || hadTrailingDot || explicitlyWeb
    }

    private static func validPort<S: StringProtocol>(_ text: S) -> Bool {
        guard !text.isEmpty, text.count <= 5, text.allSatisfy({ $0.isASCII && $0.isNumber }) else { return false }
        return (Int(text) ?? 0) > 0
    }
}

public enum SearchLinkResult: Equatable, Sendable {
    case opened(LinkTarget), unclaimed, failed

    public static func resolve(_ lookup: @Sendable () async throws -> LinkTarget) async -> Self {
        do {
            let target = try await lookup()
            return target.isEmpty ? .unclaimed : .opened(target)
        } catch { return .failed }
    }

    public var notice: String? {
        switch self {
        case .opened: return nil
        case .unclaimed: return "已启用的漫画源无法打开此链接。"
        case .failed: return "暂时无法识别此链接。请检查来源后重试。"
        }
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
