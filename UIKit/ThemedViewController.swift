import UIKit
import NekularityKit
import Observation

/// Base class for every screen in the UIKit shell.
///
/// Its job is the mechanism the SwiftUI shell gets for free: keep the active theme
/// under observation, the way `@Environment(ThemeStore.self)` re-runs a body, so a
/// theme installed from a file reaches a screen that is already on screen.
///
/// It deliberately does **not** listen for trait changes. Everything a screen draws
/// is either a dynamic system colour (`.label`, `.systemGroupedBackground`,
/// `.separator`) or a constant from the installed theme, and the labels carry
/// `adjustsFontForContentSizeCategory`, so dark mode and Dynamic Type are the
/// system's work, not a callback's. Re-resolving them here would be a second copy
/// of an answer UIKit already has.
///
/// A subclass overrides `applyPalette()` and reads `palette` from there; the palette
/// is the only source of colour, so "one label out of twenty kept the old theme"
/// cannot happen quietly.
@MainActor
class ThemedViewController: UIViewController {
    let context: AppContext
    /// What the last `applyPalette()` was given. Read it in `applyPalette()`, not in
    /// `viewDidLoad()`: it is rebuilt before every call.
    private(set) var palette: Palette

    init(context: AppContext) {
        self.context = context
        palette = Palette(theme: context.themes.active, reduceMotion: UIAccessibility.isReduceMotionEnabled)
        super.init(nibName: nil, bundle: nil)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("the UIKit shell builds its screens in code, so there is no nib to load")
    }

    override func viewDidLoad() {
        super.viewDidLoad()
        applyPalette()
        observeTheme()
        // Reduce Motion is a setting rather than a trait, so it arrives as a
        // notification; the palette carries it so a screen does not ask mid-animation.
        NotificationCenter.default.addObserver(
            self, selector: #selector(reduceMotionChanged),
            name: UIAccessibility.reduceMotionStatusDidChangeNotification, object: nil)
    }

    /// Resolves the tokens again and lets the subclass redraw.
    func refresh() {
        palette = Palette(theme: context.themes.active, reduceMotion: UIAccessibility.isReduceMotionEnabled)
        applyPalette()
    }

    /// Override: apply `palette` to the views this screen owns.
    ///
    /// Called once after the view loads and again for every theme change, so it has
    /// to be safe to run any number of times.
    func applyPalette() {
        view.backgroundColor = palette.page
    }

    /// A text style, at this screen's current type size.
    func font(_ style: UIFont.TextStyle) -> UIFont {
        Tokens.text(style, compatibleWith: traitCollection)
    }

    /// The serif title a page opens with, at this screen's current type size.
    func heroFont() -> UIFont {
        Tokens.hero(compatibleWith: traitCollection)
    }

    /// `withObservationTracking` reports a change once, so the subscription is
    /// re-armed after each one. That is the documented pattern for driving a
    /// UIKit view from an `@Observable`, and it is why this shell has no second
    /// copy of the theme's state.
    private func observeTheme() {
        withObservationTracking { [context] in
            _ = context.themes.active
        } onChange: { [weak self] in
            // A change arrives on whichever thread made it; the store is
            // main-actor bound, so hop rather than assume.
            Task { @MainActor in
                self?.refresh()
                self?.observeTheme()
            }
        }
    }

    @objc private func reduceMotionChanged() {
        refresh()
    }
}
