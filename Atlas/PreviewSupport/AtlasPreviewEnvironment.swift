import SwiftUI

private struct AtlasPreviewModeKey: EnvironmentKey {
    static let defaultValue = false
}

extension EnvironmentValues {
    /// Prevents asynchronous loaders from reaching HealthKit/Supabase in Xcode previews.
    var atlasPreviewMode: Bool {
        get { self[AtlasPreviewModeKey.self] }
        set { self[AtlasPreviewModeKey.self] = newValue }
    }
}
