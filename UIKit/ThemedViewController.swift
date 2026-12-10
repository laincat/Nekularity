import UIKit
import NekularityKit
import Observation

/// Base class for every screen in the UIKit shell.
///
/// It does the two things the SwiftUI shell gets for free:
///
/// - resolve the design tokens for the traits it is drawn in, and resolve them
///   again whenever they change — dark mode, Dynamic Type, Reduce Motion, or a
///   theme installed from a file;
/// - keep the active theme under observation, the way `@Environment(ThemeStore.self)`
///   re-runs a body.
///
/// A subclass overrides `applyPalette()` and reads `palette` from there; the
/// palette is the only source of colour, so "the screen did not update" cannot
/// happen quietly in one label out of twenty.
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
        observeTraits()
        observeTheme()
        // Reduce Motion is a setting, not a trait, so it arrives as a notification.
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
    /// Called once after the view loads and again for every change that alters what
    /// the screen should look like, so it has to be safe to run any number of times.
    func applyPalette() {
        view.backgroundColor = palette.page
    }

    /// The font for a card heading, resolved for this screen's type size.
    func font(_ style: UIFont.TextStyle) -> UIFont {
        Tokens.text(style, compatibleWith: traitCollection)
    }

    /// The serif title a page opens with, at this screen's type size.
    func heroFont() -> UIFont {
        Tokens.hero(compatibleWith: traitCollection)
    }

    private func observeTraits() {
        // The block form is used without naming its arguments: `Self` in the
        // signature is the subclass, which a closure parameter type cannot spell.
        registerForTraitChanges([UITraitUserInterfaceStyle.self,
                                  UITraitPreferredContentSizeCategory.self,
                                  UITraitHorizontalSizeClass.self]) { [weak self] _, _ in
            self?.refresh()
        }
    }

    /// `withObservationTracking` reports a change once, so the subscription is
    /// re-armed after each one. That is the documented pattern for driving a
    /// UIKit view from an `@Observable`, and it is why there is no second copy of
    /// the theme's state in this shell.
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
