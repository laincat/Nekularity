import Foundation
import Testing
@testable import NekularityKit

/// A theme's three-way answer about light and dark. The model stores it as an
/// optional so an absent key means "follow the system", and that resolution now
/// lives in one tested place instead of a ternary in the view.
@Suite("Theme appearance")
struct ThemeAppearanceTests {
    /// Built as a dictionary rather than JSON text: the repository's syntax
    /// checker counts braces per line, so a fragment ending in a closing brace
    /// would unbalance it.
    private func theme(dark: Bool?) throws -> Theme {
        var raw: [String: Any] = ["id": "t", "name": "t", "accent": "#8E7BFF", "radius": 12]
        if let dark {
            raw["dark"] = dark
        }
        let data = try JSONSerialization.data(withJSONObject: raw)
        return try JSONDecoder().decode(Theme.self, from: data)
    }

    @Test("an absent dark key follows the system")
    func absentFollowsSystem() throws {
        let decoded = try theme(dark: nil)
        #expect(decoded.appearance == .system)
        #expect(decoded.dark == nil)
    }

    @Test("the two explicit answers keep their meaning")
    func explicitAnswers() throws {
        #expect(try theme(dark: true).appearance == .dark)
        #expect(try theme(dark: false).appearance == .light)
    }

    @Test("the built-in theme does not force an appearance")
    func builtinFollowsSystem() {
        #expect(BuiltinThemes.system.appearance == .system)
    }

    /// A store over a throwaway defaults domain and theme directory, so one test
    /// cannot see another's choice.
    @MainActor
    private func store(_ name: String) -> (ThemeStore, UserDefaults) {
        let defaults = UserDefaults(suiteName: name)!
        defaults.removePersistentDomain(forName: name)
        let directory = FileManager.default.temporaryDirectory
            .appending(path: "themes-\(name)-\(UUID().uuidString)")
        return (ThemeStore(directory: directory, defaults: defaults), defaults)
    }

    @Test("a fresh store uses dark without writing a choice")
    @MainActor
    func freshStoreUsesDark() {
        let (themes, defaults) = store("theme-appearance-1")
        #expect(themes.appearance == .dark)
        #expect(defaults.object(forKey: "theme") == nil)
        #expect(defaults.object(forKey: "appearance") == nil)
        #expect(themes.appearanceOverride == nil)
        // The picker reads the choice, so it says 跟随系统 even while the page is dark.
        // Showing the effective value would claim a decision the reader never made.
        #expect(themes.appearanceSelection == .system)
    }

    /// The three things the settings picker can show after a choice, and what a
    /// relaunch sees. Before this, the picker bound to the effective value, so an
    /// untouched install displayed 暗 on its first dark screen.
    @Test("the picker follows the reader's choice, not the default")
    @MainActor
    func pickerFollowsChoice() {
        let name = "theme-appearance-4"
        let (themes, defaults) = store(name)
        defer { defaults.removePersistentDomain(forName: name) }
        #expect(themes.appearanceSelection == .system)
        #expect(themes.appearance == .dark)

        themes.select(appearance: .light)
        #expect(themes.appearanceSelection == .light)
        #expect(themes.appearance == .light)

        // Relaunch: the same defaults, a fresh store.
        let again = ThemeStore(directory: FileManager.default.temporaryDirectory
                                .appending(path: "themes-again-\(UUID().uuidString)"),
                               defaults: defaults)
        #expect(again.appearanceSelection == .light)
        #expect(again.appearance == .light)

        // Clearing the stored choice is what a reinstall or `-appearance ""` leaves
        // behind, and it has to come back to 跟随系统 rather than stay on 亮.
        defaults.removeObject(forKey: "appearance")
        let cleared = ThemeStore(directory: FileManager.default.temporaryDirectory
                                  .appending(path: "themes-cleared-\(UUID().uuidString)"),
                                 defaults: defaults)
        #expect(cleared.appearanceOverride == nil)
        #expect(cleared.appearanceSelection == .system)
        #expect(cleared.appearance == .dark)
    }

    @Test("an explicit choice wins over the theme and survives a new store")
    @MainActor
    func explicitChoicePersists() {
        let name = "theme-appearance-2"
        let (themes, defaults) = store(name)
        themes.select(appearance: .dark)
        #expect(themes.appearance == .dark)
        // A second store over the same defaults is what a relaunch sees.
        let again = ThemeStore(directory: FileManager.default.temporaryDirectory
                                .appending(path: "themes-again-\(UUID().uuidString)"),
                               defaults: defaults)
        #expect(again.appearanceOverride == .dark)
        #expect(again.appearance == .dark)
        defaults.removePersistentDomain(forName: name)
    }

    @Test("picking the system is a choice, not the absence of one")
    @MainActor
    func systemIsAChoice() {
        let name = "theme-appearance-3"
        let (themes, defaults) = store(name)
        themes.select(appearance: .dark)
        themes.select(appearance: .system)
        #expect(themes.appearanceOverride == .system)
        #expect(themes.appearance == .system)
        #expect(defaults.string(forKey: "appearance") == "system")
        defaults.removePersistentDomain(forName: name)
    }

    @Test("legacy choices survive reopening with and without an appearance override")
    @MainActor
    func legacyRecords() {
        let name = "theme-appearance-legacy"
        let (_, defaults) = store(name)
        defer { defaults.removePersistentDomain(forName: name) }
        let directory = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
        defaults.set(BuiltinThemes.system.id, forKey: "theme")
        #expect(ThemeStore(directory: directory, defaults: defaults).appearance == .system)
        defaults.removeObject(forKey: "theme")
        for choice in ThemeAppearance.allCases {
            defaults.set(choice.rawValue, forKey: "appearance")
            #expect(ThemeStore(directory: directory, defaults: defaults).appearance == choice)
        }
    }

    @Test("every case has a name for the picker")
    func labelsAreUnique() {
        let labels = ThemeAppearance.allCases.map(\.label)
        #expect(Set(labels).count == labels.count)
        #expect(!labels.contains(""))
    }
}
