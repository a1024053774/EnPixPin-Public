import AppKit

/// last-closed-pin archive) is preserved — reset covers settings, not user content.
enum AppSettingsReset {
    private static let preservedKeys: Set<String> = [
        "pinGroups.list",
        "pinGroups.current",
        "lastClosedPinGroup",
        "lastClosedPinPath",
        "lastClosedPinScale",
    ]

    @discardableResult
    static func resetToDefaults() -> [String] {
        let defaults = UserDefaults.standard
        let removed = defaults.dictionaryRepresentation().keys
            .filter { !preservedKeys.contains($0) && !$0.hasPrefix("pinGroups.") }
        for key in removed {
            defaults.removeObject(forKey: key)
        }
        defaults.synchronize()
        return removed
    }
}
