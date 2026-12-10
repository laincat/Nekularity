import UIKit
import NekularityKit

/// The UIKit counterpart of `App/DesignSystem.swift`.
///
/// The SwiftUI file is a set of modifiers; UIKit has none, so the same decisions
/// arrive here as `UIColor`, `UIFont` and numbers. Nothing resolves itself by
/// reading the environment: a screen builds a `Palette` from the installed theme
/// and applies it again whenever the traits, the type size, the Reduce Motion
/// setting or the theme change. That is the UIKit spelling of what SwiftUI does
/// by re-running a body — see `ThemedViewController`.
enum Tokens {
    /// Radii and gaps mirror the SwiftUI tokens, so the two shells look alike
    /// while they run side by side.
    static let cardRadius: CGFloat = 16
    static let smallRadius: CGFloat = 10
    static let spacing: CGFloat = 12
    static let cardPadding: CGFloat = 14
    /// Apple's minimum touch target. Every tappable row in this shell takes it.
    static let minimumTap: CGFloat = 44
    static let pageMargin: CGFloat = 20

    /// Serif for section titles, as `Font.system(.title2, design: .serif, weight: .semibold)`.
    static func sectionTitle(compatibleWith traits: UITraitCollection) -> UIFont {
        serif(size: 22, weight: .semibold, style: .title2, traits: traits)
    }

    /// The serif hero a page opens with.
    static func hero(compatibleWith traits: UITraitCollection) -> UIFont {
        serif(size: 30, weight: .bold, style: .largeTitle, traits: traits)
    }

    /// The system text styles already scale with Dynamic Type; asking for one by
    /// style is what keeps a screen readable at AX5.
    static func text(_ style: UIFont.TextStyle, compatibleWith traits: UITraitCollection) -> UIFont {
        UIFont.preferredFont(forTextStyle: style, compatibleWith: traits)
    }

    private static func serif(size: CGFloat, weight: UIFont.Weight, style: UIFont.TextStyle,
                              traits: UITraitCollection) -> UIFont {
        let base = UIFont.systemFont(ofSize: size, weight: weight)
        // A design that cannot be substituted keeps the plain descriptor rather
        // than dropping the text: the app still has to draw a title.
        let descriptor = base.fontDescriptor.withDesign(.serif) ?? base.fontDescriptor
        let font = UIFont(descriptor: descriptor, size: size)
        return UIFontMetrics(forTextStyle: style).scaledFont(for: font, compatibleWith: traits)
    }
}

/// What one screen draws with, resolved from a theme.
///
/// A value type on purpose: `applyPalette()` is the only place a screen may take
/// colours from, so "did dark mode change" is answered by whether the palette was
/// rebuilt, not by which view remembered to update.
struct Palette {
    let accent: UIColor
    let onAccent: UIColor
    let page: UIColor
    let card: UIColor
    let separator: UIColor
    let label: UIColor
    let secondaryLabel: UIColor
    let danger: UIColor
    /// Resolved once per palette so a screen does not ask the system mid-animation.
    let reduceMotion: Bool
    let cardRadius: CGFloat

    init(theme: Theme, reduceMotion: Bool) {
        accent = UIColor(hex: theme.accent) ?? .systemBlue
        onAccent = theme.accentTextIsDark ? .black : .white
        // A theme may leave either surface unset. The system's own colours are then
        // used: they carry the dark-mode and increased-contrast variants, which a
        // literal hex does not.
        page = theme.background.flatMap { UIColor(hex: $0) } ?? .systemGroupedBackground
        card = theme.surface.flatMap { UIColor(hex: $0) } ?? .secondarySystemGroupedBackground
        separator = .separator
        label = .label
        secondaryLabel = .secondaryLabel
        danger = .systemRed
        self.reduceMotion = reduceMotion
        // The theme's own radius, unless a file asked for something unusable.
        cardRadius = theme.radius > 0 ? CGFloat(theme.radius) : Tokens.cardRadius
    }

    /// Whether animation may run. Reduce Motion is a setting whose whole purpose is
    /// to stop things moving, so a screen asks this rather than the system.
    var allowsMotion: Bool { !reduceMotion }
}

extension UIColor {
    /// A theme's colour: `#RRGGBB` or `RRGGBB`, either with an alpha byte.
    ///
    /// Nil for anything else, so a broken theme file falls back to a system colour
    /// instead of painting the screen an unrelated one. White is not the fallback:
    /// white on white is indistinguishable from a screen that failed to draw.
    convenience init?(hex: String) {
        var text = hex.trimmingCharacters(in: .whitespacesAndNewlines)
        if text.hasPrefix("#") { text.removeFirst() }
        guard text.count == 6 || text.count == 8, let value = UInt32(text, radix: 16) else { return nil }
        let hasAlpha = text.count == 8
        let red = CGFloat((value >> (hasAlpha ? 24 : 16)) & 0xFF) / 255
        let green = CGFloat((value >> (hasAlpha ? 16 : 8)) & 0xFF) / 255
        let blue = CGFloat((value >> (hasAlpha ? 8 : 0)) & 0xFF) / 255
        self.init(red: red, green: green, blue: blue, alpha: hasAlpha ? CGFloat(value & 0xFF) / 255 : 1)
    }
}
