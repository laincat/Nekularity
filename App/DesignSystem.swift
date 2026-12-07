import SwiftUI
import NekularityKit

/// The shared look.
///
/// Liquid Glass is a **navigation-layer** material: Apple's guidance is that content
/// stays primary and the controls float above it. So glass goes on bars, toolbars and
/// buttons, and the cards that hold comics, episodes and text keep a plain surface.
/// Applying it to both is the "glass everywhere" anti-pattern, and stacking two glass
/// layers is worse: they refract each other and neither reads.
///
/// The deployment target is iOS 26, so `glassEffect` is available without a fallback.
///
/// The system supplies navigation glass; installed themes supply the accent,
/// page background and content surfaces.
enum Design {
    static let cardRadius: CGFloat = 16
    static let smallRadius: CGFloat = 10
    static let sectionTitle = Font.system(.title2, design: .serif, weight: .semibold)
    static let spacing: CGFloat = 12
    /// Failure text. The system red rather than a fixed one: it has a dark-mode
    /// variant and a higher-contrast variant, which a literal hex does not.
    static let danger = Color(.systemRed)
}

/// Content uses a stable surface; navigation owns the system glass material.
struct GlassCard: ViewModifier {
    @Environment(ThemeStore.self) private var themes: ThemeStore?
    var radius: CGFloat = Design.cardRadius
    var padding: CGFloat = 14

    func body(content: Content) -> some View {
        content
            .padding(padding)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(themes?.active.cardSurface ?? Color(.secondarySystemGroupedBackground),
                        in: RoundedRectangle(cornerRadius: radius, style: .continuous))
            .overlay {
                RoundedRectangle(cornerRadius: radius, style: .continuous)
                    .strokeBorder(.separator, lineWidth: 0.5)
                    .allowsHitTesting(false).accessibilityHidden(true)
            }
    }
}

extension View {
    func glassCard(radius: CGFloat = Design.cardRadius, padding: CGFloat = 14) -> some View {
        modifier(GlassCard(radius: radius, padding: padding))
    }
}

/// The small wobble an editable board gives its cards.
///
/// It is the difference between a screen that happens to have drag targets and one that
/// says so: without it the gesture is invisible until someone guesses it.
struct Jiggle: ViewModifier {
    let active: Bool
    @State private var tilt = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    func body(content: Content) -> some View {
        content
            // A repeated rotation is exactly what Reduce Motion exists to stop.
            .rotationEffect(.degrees(active && !reduceMotion ? (tilt ? 0.7 : -0.7) : 0))
            .animation(active && !reduceMotion
                       ? .easeInOut(duration: 0.16).repeatForever(autoreverses: true) : .default,
                       value: tilt)
            .onAppear { tilt = active }
            .onChange(of: active) { _, on in tilt = on }
    }
}

extension View {
    /// Wobbles while `active`, the way an editable home board does.
    func jiggling(_ active: Bool) -> some View { modifier(Jiggle(active: active)) }

}

struct Pill: ButtonStyle {
    // Optional on purpose: a ButtonStyle that traps when the theme is absent turns a
    // preview or a sheet built outside the root into a crash, and white is the same
    // fallback the kit picks when an accent cannot be read.
    @Environment(ThemeStore.self) private var themes: ThemeStore?
    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency
    var filled = false
    func makeBody(configuration: Configuration) -> some View {
        // Named so the type checker does not have to work it out of a ternary
        // inside a modifier chain.
        let surface: Glass = filled || reduceTransparency ? .identity : .regular
        return configuration.label
            .font(.subheadline)
            .padding(.horizontal, 16)
            .padding(.vertical, 9)
            .frame(minHeight: 44)
            // A filled pill carries an action's meaning, so it is tinted rather than
            // glass; an unfilled one is a floating control and is glass.
            .background {
                if filled { Capsule().fill(.tint) }
                else if reduceTransparency { Capsule().fill(.background) }
            }
            .glassEffect(surface, in: .capsule)
            .foregroundStyle(filled ? AnyShapeStyle(themes?.active.onAccent ?? .white) : AnyShapeStyle(.primary))
            .opacity(configuration.isPressed ? 0.7 : 1)
    }
}

extension Theme {
    var onAccent: Color { accentTextIsDark ? .black : .white }
    var pageSurface: Color { background.flatMap { Color(hex: $0) } ?? Color(.systemGroupedBackground) }
    var cardSurface: Color { surface.flatMap { Color(hex: $0) } ?? Color(.secondarySystemGroupedBackground) }
}

/// Applied inside navigation so pushed pages and root pages share the same floor.
struct ThemedPage: ViewModifier {
    @Environment(ThemeStore.self) private var themes: ThemeStore?

    func body(content: Content) -> some View {
        content
            .scrollContentBackground(.hidden)
            .background((themes?.active.pageSurface ?? Color(.systemGroupedBackground)).ignoresSafeArea())
    }
}

extension View {
    func themedPage() -> some View { modifier(ThemedPage()) }
}

struct CatalogFilterLabel: View {
    let title: String
    let selected: Bool
    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency
    @Environment(ThemeStore.self) private var themes

    var body: some View {
        HStack(spacing: 5) {
            if selected { Image(systemName: "checkmark").accessibilityHidden(true) }
            Text(title).font(.callout.weight(selected ? .bold : .regular))
        }
        .padding(.horizontal, 14).frame(minHeight: 44)
        .foregroundStyle(selected ? themes.active.onAccent : Color.primary)
        .background(selected ? Color.accentColor : (reduceTransparency ? Color(.secondarySystemBackground) : .clear), in: Capsule())
        .glassEffect(selected || reduceTransparency ? .identity : .regular, in: .capsule)
    }
}

/// A consistent symbol and text hierarchy for links into a collection.
struct CollectionRow: View {
    let title: String
    let detail: String
    let symbol: String

    var body: some View {
        HStack(spacing: 12) {
            Image(systemName: symbol)
                .font(.title3.weight(.medium)).foregroundStyle(.tint)
                .frame(width: 42, height: 44)
                .background(.tint.opacity(0.1), in: RoundedRectangle(cornerRadius: 9))
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 4) {
                Text(title).font(.headline)
                Text(detail).font(.footnote).foregroundStyle(.secondary)
            }
            Spacer(minLength: 4)
            Image(systemName: "chevron.forward").font(.caption.bold()).foregroundStyle(.secondary)
                .accessibilityHidden(true)
        }
        .contentShape(Rectangle())
        .accessibilityElement(children: .combine)
    }
}

/// A section title with the chevron that says "there is more behind this".
struct SectionHeader: View {
    let title: String
    var subtitle: String?
    var showsChevron = true

    var body: some View {
        HStack(spacing: 6) {
            VStack(alignment: .leading, spacing: 1) {
                Text(title).font(Design.sectionTitle).accessibilityAddTraits(.isHeader)
                if let subtitle {
                    Text(subtitle).font(.caption2).foregroundStyle(.secondary)
                }
            }
            Spacer()
            if showsChevron {
                Image(systemName: "chevron.right").font(.caption.weight(.semibold)).foregroundStyle(.tertiary)
            }
        }
    }
}

/// A poster with the "看到 12:30" strip the reference app draws over it.
struct PosterTile: View {
    let source: String
    let cover: String?
    var title: String?
    var caption: String?
    var progress: Double?
    var width: CGFloat = 104
    var height: CGFloat = 144

    var body: some View {
        VStack(alignment: .leading, spacing: 5) {
            ZStack(alignment: .bottomLeading) {
                Group {
                    if let cover, let url = URL(string: cover) {
                        SourceImage(key: .init(source: source, url: url.absoluteString, isThumbnail: true),
                                    maxPixel: 400)
                    } else {
                        Color.secondary.opacity(0.18)
                    }
                }
                .frame(width: width, height: height)
                .clipShape(RoundedRectangle(cornerRadius: Design.smallRadius, style: .continuous))

                if let caption {
                    Text(caption)
                        .font(.caption2.weight(.medium))
                        .padding(.horizontal, 6).padding(.vertical, 3)
                        .background(.ultraThinMaterial, in: Capsule())
                        .padding(6)
                }
                if let progress {
                    VStack {
                        Spacer()
                        GeometryReader { proxy in
                            Capsule()
                                .fill(.white.opacity(0.85))
                                .frame(width: max(3, proxy.size.width * progress), height: 3)
                        }
                        .frame(height: 3)
                        .padding(6)
                    }
                }
            }
            if let title {
                Text(title).font(.caption.weight(.medium)).lineLimit(2)
            }
        }
        .frame(width: width)
        .accessibilityElement(children: .combine)
    }
}

/// The big number and its unit, as the reference app's statistics cards show.
struct StatValue: View {
    let value: String
    var unit: String?
    let label: String
    var body: some View {
        VStack(alignment: .leading, spacing: 2) {
            HStack(alignment: .firstTextBaseline, spacing: 4) {
                Text(value).font(.system(.title, design: .serif, weight: .bold)).monospacedDigit()
                if let unit { Text(unit).font(.caption).foregroundStyle(.secondary) }
            }
            Text(label).font(.caption2).foregroundStyle(.secondary)
        }
    }
}

/// What one screen is doing instead of showing its content.
///
/// Every page used to answer this question its own way: a bare spinner here, a
/// red sentence there, a blank list that read as "the source has nothing". One
/// panel keeps the vocabulary stable, and the symbol is what tells a reader
/// apart from a network failure.
enum ScreenState: Equatable {
    case loading
    case empty
    case error
    case offline

    var symbol: String {
        switch self {
        case .loading: return "hourglass"
        case .empty: return "tray"
        case .error: return "exclamationmark.triangle"
        case .offline: return "wifi.slash"
        }
    }

    var name: String {
        switch self {
        case .loading: return "loading"
        case .empty: return "empty"
        case .error: return "error"
        case .offline: return "offline"
        }
    }

    /// A failed call is not always the source's fault. A dropped connection, a
    /// DNS failure and a timeout all mean "this device has no route", and a
    /// reader needs to know that the source is not the thing to blame.
    static func of(_ message: String) -> ScreenState {
        let lowered = message.lowercased()
        let offlineMarkers = ["offline", "network connection", "not connected", "no internet",
                              "网络", "未连接", "连接失败", "timeout", "timed out", "超时",
                              "cannot find host", "cannot connect"]
        return offlineMarkers.contains { lowered.contains($0) } ? .offline : .error
    }
}

/// One action offered beside a state.
struct StateAction: Identifiable {
    let id = UUID()
    let title: String
    let run: () -> Void
}

/// The whole of what a screen shows while it has nothing to show.
struct StatePanel: View {
    let state: ScreenState
    let title: String
    var message: String?
    var actions: [StateAction] = []
    var identifier: String?
    @Environment(\.dynamicTypeSize) private var typeSize

    var body: some View {
        VStack(spacing: 12) {
            if state == .loading {
                ProgressView()
                    .accessibilityLabel(title)
            } else {
                Image(systemName: state.symbol)
                    .font(typeSize.isAccessibilitySize ? .largeTitle : .title)
                    .foregroundStyle(.secondary)
                    .accessibilityHidden(true)
            }
            Text(title)
                .font(.headline)
                .multilineTextAlignment(.center)
            if let message, !message.isEmpty {
                Text(message)
                    .font(.footnote)
                    .foregroundStyle(.secondary)
                    .multilineTextAlignment(.center)
                    .textSelection(.enabled)
            }
            if !actions.isEmpty {
                let layout = typeSize.isAccessibilitySize
                    ? AnyLayout(VStackLayout(spacing: 8)) : AnyLayout(HStackLayout(spacing: 10))
                layout {
                    ForEach(actions) { action in
                        Button(action.title, action: action.run)
                            .buttonStyle(.bordered)
                            .frame(minHeight: 44)
                    }
                }
            }
        }
        .frame(maxWidth: 420)
        .padding(.horizontal, 24)
        .padding(.vertical, 32)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier(identifier ?? "state.\(state.name)")
    }
}

/// A placeholder that reserves the artwork's box, so a list does not jump when
/// the real covers and posters arrive.
struct SkeletonTile: View {
    var width: CGFloat = 104
    var height: CGFloat = 144
    var radius: CGFloat = Design.smallRadius
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var lit = false

    var body: some View {
        RoundedRectangle(cornerRadius: radius, style: .continuous)
            .fill(.secondary.opacity(lit ? 0.22 : 0.12))
            .frame(width: width, height: height)
            .animation(reduceMotion ? nil
                       : .easeInOut(duration: 0.9).repeatForever(autoreverses: true),
                       value: lit)
            .onAppear { lit = true }
            .accessibilityHidden(true)
    }
}

/// The text lines under a skeleton tile, at the widths a caption would take.
struct SkeletonLines: View {
    var width: CGFloat = 104
    var lines: Int = 2

    var body: some View {
        VStack(alignment: .leading, spacing: 5) {
            ForEach(0..<max(1, lines), id: \.self) { index in
                RoundedRectangle(cornerRadius: 3)
                    .fill(.secondary.opacity(index == 0 ? 0.18 : 0.12))
                    .frame(width: index == 0 ? width : width * 0.6, height: 9)
            }
        }
        .accessibilityHidden(true)
    }
}

extension Array where Element == StateAction {
    /// Keeps the panel's call sites short: one button is the common case.
    static func one(_ title: String, _ run: @escaping () -> Void) -> [StateAction] {
        [StateAction(title: title, run: run)]
    }
}

extension Color {
    /// A danmaku colour, as the files carry it: one integer, 0xRRGGBB.
    ///
    /// White rather than clear for an unreadable value: a comment that vanishes is
    /// indistinguishable from a comment that never arrived.
    init(hex: Int) {
        let value = max(0, min(0xFFFFFF, hex))
        self.init(.sRGB,
                  red: Double((value >> 16) & 0xFF) / 255,
                  green: Double((value >> 8) & 0xFF) / 255,
                  blue: Double(value & 0xFF) / 255,
                  opacity: 1)
    }
}
