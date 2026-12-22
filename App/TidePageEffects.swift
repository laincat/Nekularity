import NekularityKit
import SwiftUI

extension EnvironmentValues {
    /// Presentation hints from the applied page. The default keeps every
    /// existing screen exactly as the app draws it.
    @Entry var tidePresentation = TidePresentationSpec()
    /// Whether the liquid press stretch is enabled for this page.
    @Entry var tideLiquidPress = true
}

extension View {
    /// Hides the root tab bar only when an applied page asks for an immersive
    /// detail screen. The default path is untouched.
    @ViewBuilder
    func tideDetailPresentation(_ presentation: TidePresentationSpec) -> some View {
        if presentation.detail.mode == .immersive {
            toolbar(.hidden, for: .tabBar)
        } else {
            self
        }
    }

    /// Hides system overlays in an immersive player. The default path is
    /// untouched, so the released player keeps its chrome.
    @ViewBuilder
    func tidePlayerPresentation(_ presentation: TidePresentationSpec) -> some View {
        if presentation.player.mode == .immersive {
            persistentSystemOverlays(.hidden)
        } else {
            self
        }
    }
}

/// Colours resolved from the declarative appearance. A user page can tint the
/// renderer without changing the app-wide theme or touching system controls.
struct TidePageTheme {
    let accent: Color
    let background: Color
    let surface: Color
    let radius: CGFloat
    let dark: Bool?
    /// Dark or light text drawn on the accent colour, chosen by contrast.
    let accentInk: Color

    init(document: TidePageDocument) {
        let appearance = document.appearance
        accent = Color(hex: appearance.accent) ?? .accentColor
        background = appearance.background.flatMap { Color(hex: $0) } ?? Color(.systemGroupedBackground)
        surface = appearance.surface.flatMap { Color(hex: $0) } ?? Color(.secondarySystemGroupedBackground)
        radius = CGFloat(appearance.radius)
        dark = appearance.dark
        let contrast = Theme(id: "page", name: "page", accent: appearance.accent)
        accentInk = contrast.accentTextIsDark ? .black : .white
    }
}

/// A pressable control with a soft liquid stretch. Dragging far enough while
/// pressed cancels the action and springs back to rest, so an accidental touch
/// on a scrolling page does not open anything.
struct TideLiquidButton<Label: View>: View {
    let action: () -> Void
    var duration: Double = 0.19
    var onPressChanged: (Bool) -> Void = { _ in }
    @ViewBuilder let label: () -> Label
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.tideLiquidPress) private var liquidPress
    @GestureState private var drag: CGSize = .zero
    @State private var pressing = false

    private var cancelled: Bool {
        abs(drag.width) > 56 || abs(drag.height) > 56
    }

    var body: some View {
        label()
            .scaleEffect(x: pressing && liquidPress && !reduceMotion && !cancelled ? 1.045 : 1,
                         y: pressing && liquidPress && !reduceMotion && !cancelled ? 0.935 : 1)
            .offset(x: pressing && liquidPress && !reduceMotion ? clamped(drag.width * 0.28) : 0)
            .opacity(cancelled ? 0.72 : 1)
            .contentShape(Rectangle())
            .gesture(
                DragGesture(minimumDistance: 0)
                    .updating($drag) { value, state, _ in state = value.translation }
                    .onChanged { _ in
                        if !pressing {
                            pressing = true
                            onPressChanged(true)
                        }
                    }
                    .onEnded { value in
                        let wasCancelled = abs(value.translation.width) > 56 || abs(value.translation.height) > 56
                        pressing = false
                        onPressChanged(false)
                        if !wasCancelled { action() }
                    }
            )
            .animation(reduceMotion ? nil : .spring(response: duration, dampingFraction: 0.68), value: pressing)
            .animation(reduceMotion ? nil : .spring(response: duration, dampingFraction: 0.72), value: drag)
            .onChange(of: drag) { _, value in
                // A cancelled gesture resets GestureState without an end
                // callback; release the pressed state here as well.
                if value == .zero, pressing {
                    pressing = false
                    onPressChanged(false)
                }
            }
            .onDisappear {
                if pressing {
                    pressing = false
                    onPressChanged(false)
                }
            }
            .accessibilityAddTraits(.isButton)
            .accessibilityAction { action() }
    }

    private func clamped(_ value: CGFloat) -> CGFloat {
        max(-16, min(16, value))
    }
}

/// A spring press for standard SwiftUI buttons and NavigationLinks.
struct TideLiquidButtonStyle: ButtonStyle {
    var duration: Double = 0.19
    var radius: CGFloat = 22
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.tideLiquidPress) private var liquidPress

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .scaleEffect(x: configuration.isPressed && liquidPress && !reduceMotion ? 1.035 : 1,
                         y: configuration.isPressed && liquidPress && !reduceMotion ? 0.94 : 1)
            .brightness(configuration.isPressed ? -0.05 : 0)
            .animation(reduceMotion ? nil : .spring(response: duration, dampingFraction: 0.66),
                       value: configuration.isPressed)
    }
}

/// The second liquid motion: a two-arrow control that splits apart while one
/// side is held. The arrows stay ordinary 44pt buttons; reduce motion keeps
/// the spacing still.
struct TideSplitArrows: View {
    let canPrevious: Bool
    let canNext: Bool
    var enabled: Bool = true
    var split: Bool = true
    var duration: Double = 0.21
    let step: (Int) -> Void
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var held: Int?

    private var shouldSplit: Bool { split && !reduceMotion }

    var body: some View {
        HStack(spacing: shouldSplit ? (held == nil ? 3 : 12) : 3) {
            arrow(-1, symbol: "chevron.left", label: "上一部", disabled: !canPrevious)
            arrow(1, symbol: "chevron.right", label: "下一部", disabled: !canNext)
        }
        .padding(4)
        .background(.ultraThinMaterial, in: Capsule())
        .overlay {
            Capsule().strokeBorder(.white.opacity(0.38), lineWidth: 1)
        }
        .animation(shouldSplit ? .spring(response: duration, dampingFraction: 0.72) : nil, value: held)
        .accessibilityElement(children: .contain)
    }

    private func arrow(_ delta: Int, symbol: String, label: String, disabled: Bool) -> some View {
        TideLiquidButton(action: {
            guard enabled, !disabled else { return }
            step(delta)
        }, duration: duration, onPressChanged: { down in
            if down { held = delta } else if held == delta { held = nil }
            if disabled { held = nil }
        }) {
            Image(systemName: symbol)
                .font(.callout.weight(.bold))
                .frame(width: 44, height: 44)
                .contentShape(Rectangle())
        }
        .opacity(disabled ? 0.32 : 1)
        .accessibilityLabel(label)
    }
}

/// The third liquid motion: a ribbon page indicator that stretches to the
/// active screen and slides its highlight as the page changes.
struct TideRibbonIndicator: View {
    let count: Int
    let index: Int
    var duration: Double = 0.21
    var enabled: Bool = true
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        HStack(spacing: 6) {
            ForEach(0..<max(0, count), id: \.self) { item in
                Capsule()
                    .fill(item == index ? Color.white : Color.white.opacity(0.42))
                    .frame(width: item == index ? 24 : 7, height: 6)
                    .animation(enabled && !reduceMotion
                               ? .spring(response: duration, dampingFraction: 0.74) : nil,
                               value: index)
            }
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 8)
        .background(.ultraThinMaterial, in: Capsule())
        .overlay { Capsule().strokeBorder(.white.opacity(0.28), lineWidth: 0.75) }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("第 \(min(count, index + 1)) 屏，共 \(count) 屏")
    }
}
