//
//  DevicePreviewGrid.swift
//  Atlas
//
//  What this file is:
//  - Dev-only preview grid for testing UI across multiple device sizes and Dynamic Type settings.
//
//  Where it's used:
//  - SwiftUI Previews only. Not included in production builds.
//
//  Key concepts:
//  - Tests iPhone SE (small), iPhone 15 (medium), and iPhone 17 Pro Max (large).
//  - Tests Dynamic Type at .medium, .large, and .accessibility1.
//  - Helps catch text clipping and layout issues without running on physical devices.
//
//  Safe to change:
//  - Add or remove device configurations as needed for testing.
//
//  NOT safe to change:
//  - Nothing - this file is development-only and doesn't affect production code.
//

import SwiftUI

#if DEBUG

// MARK: - Device Preview Configurations

/// Device configurations for testing responsive layouts.
enum ResponsivePreviewDevice: String, CaseIterable, Identifiable {
    case iPhoneSE = "iPhone SE (3rd generation)"
    case iPhone15 = "iPhone 15"
    case iPhone15ProMax = "iPhone 15 Pro Max"

    var id: String { rawValue }

    var displayName: String {
        switch self {
        case .iPhoneSE: return "SE (small)"
        case .iPhone15: return "15 (medium)"
        case .iPhone15ProMax: return "Pro Max (large)"
        }
    }
}

/// Dynamic Type sizes for testing text scaling.
enum PreviewDynamicType: CaseIterable, Identifiable {
    case medium
    case large
    case accessibility1

    var id: String { displayName }

    var displayName: String {
        switch self {
        case .medium: return "Medium"
        case .large: return "Large"
        case .accessibility1: return "A11y 1"
        }
    }

    var size: DynamicTypeSize {
        switch self {
        case .medium: return .medium
        case .large: return .large
        case .accessibility1: return .accessibility1
        }
    }
}

// MARK: - Preview Modifiers

extension View {
    /// Applies a device preview configuration.
    func devicePreview(_ device: ResponsivePreviewDevice) -> some View {
        self.previewDevice(SwiftUI.PreviewDevice(rawValue: device.rawValue))
            .previewDisplayName(device.displayName)
    }

    /// Applies a Dynamic Type size for preview.
    func dynamicTypePreview(_ type: PreviewDynamicType) -> some View {
        self.dynamicTypeSize(type.size)
            .previewDisplayName(type.displayName)
    }
}

// MARK: - Sample Preview Content

/// Sample home-like layout for testing responsive behavior.
struct SampleHomePreview: View {
    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 20) {
                // Header
                HStack {
                    Text("Atlas")
                        .appFont(.brand, weight: .bold, italic: true)
                        .responsiveTitle()
                    Spacer()
                    Image(systemName: "gearshape")
                        .font(.system(size: 20, weight: .semibold))
                }

                // Sample Glass Card
                GlassCard {
                    VStack(alignment: .leading, spacing: 12) {
                        Text("Today's Focus")
                            .appFont(.section, weight: .bold)
                        Text("Upper Body • Push")
                            .appFont(.body, weight: .regular)
                            .responsiveSecondary()

                        HStack {
                            Text("Bench Press")
                                .appFont(.body, weight: .semibold)
                                .responsiveTitle()
                                .compressFirst()
                            Spacer(minLength: 8)
                            Text("135 lb × 8")
                                .appFont(.body, weight: .semibold)
                                .responsiveNumeric()
                        }

                        HStack {
                            Text("Overhead Press with Dumbbells")
                                .appFont(.body, weight: .semibold)
                                .responsiveTitle()
                                .compressFirst()
                            Spacer(minLength: 8)
                            Text("45 lb × 12")
                                .appFont(.body, weight: .semibold)
                                .responsiveNumeric()
                        }
                    }
                }

                // Sample Pill Button
                AtlasPillButton("Start Workout", systemImage: "play.fill") { }

                // Sample Row Pill
                AtlasRowPill {
                    HStack {
                        VStack(alignment: .leading, spacing: 4) {
                            Text("Push Day - Chest and Triceps")
                                .appFont(.body, weight: .semibold)
                                .responsiveTitle()
                            Text("6 exercises • Chest, Shoulders")
                                .appFont(.footnote, weight: .semibold)
                                .foregroundStyle(.secondary)
                                .responsiveCaption()
                        }
                        .compressFirst()
                        Spacer(minLength: 8)
                        Image(systemName: "chevron.right")
                            .foregroundStyle(.secondary)
                    }
                }

                // Long text test
                GlassCard {
                    VStack(alignment: .leading, spacing: 8) {
                        Text("Technique Tips")
                            .appFont(.section, weight: .bold)
                        Text("Keep your shoulder blades pinched together throughout the movement. Control the descent for a 2-3 second count and drive through your feet on the press.")
                            .appFont(.body, weight: .regular)
                            .responsiveBody()
                    }
                }
            }
            .padding(20)
        }
        .atlasBackground()
        .atlasBackgroundTheme(.workout)
    }
}

/// Sample stats-like layout for testing number display.
struct SampleStatsPreview: View {
    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 20) {
                Text("Stats")
                    .appFont(.title, weight: .semibold)
                    .responsiveTitle()

                // Trend cards row
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 14) {
                        ForEach(0..<3) { i in
                            GlassCard {
                                VStack(alignment: .leading, spacing: 8) {
                                    Text(["Volume", "Sessions", "Streak"][i])
                                        .appFont(.footnote, weight: .semibold)
                                        .foregroundStyle(.secondary)
                                        .responsiveCaption()
                                    Text(["24,500 lb", "12", "5 weeks"][i])
                                        .appFont(.title3, weight: .bold)
                                        .responsiveNumeric()
                                    Text("+15% vs last week")
                                        .appFont(.caption, weight: .semibold)
                                        .foregroundStyle(.secondary)
                                        .responsiveCaption()
                                }
                            }
                            .frame(minWidth: 160, maxWidth: 200)
                        }
                    }
                }

                // Muscle rows
                GlassCard {
                    VStack(alignment: .leading, spacing: 12) {
                        Text("Muscles")
                            .appFont(.section, weight: .bold)

                        ForEach(["Chest", "Quadriceps", "Posterior Deltoids"], id: \.self) { muscle in
                            HStack {
                                VStack(alignment: .leading, spacing: 2) {
                                    Text(muscle)
                                        .appFont(.body, weight: .semibold)
                                        .responsiveTitle()
                                    Text("12 sets / wk")
                                        .appFont(.caption, weight: .semibold)
                                        .foregroundStyle(.secondary)
                                        .responsiveCaption()
                                }
                                .compressFirst()
                                Spacer(minLength: 8)
                                Rectangle()
                                    .fill(Color.white.opacity(0.2))
                                    .frame(width: 60, height: 30)
                                    .cornerRadius(4)
                            }
                        }
                    }
                }
            }
            .padding(20)
        }
        .atlasBackground()
        .atlasBackgroundTheme(.stats)
    }
}

// MARK: - Preview Grid

/// Multi-device preview grid for comprehensive layout testing.
struct DevicePreviewGrid: View {
    var body: some View {
        TabView {
            ForEach(ResponsivePreviewDevice.allCases) { device in
                SampleHomePreview()
                    .devicePreview(device)
            }
        }
    }
}

// MARK: - Previews

#Preview("Home - iPhone SE") {
    SampleHomePreview()
        .previewDevice(SwiftUI.PreviewDevice(rawValue: "iPhone SE (3rd generation)"))
}

#Preview("Home - iPhone 15") {
    SampleHomePreview()
        .previewDevice(SwiftUI.PreviewDevice(rawValue: "iPhone 15"))
}

#Preview("Home - iPhone 15 Pro Max") {
    SampleHomePreview()
        .previewDevice(SwiftUI.PreviewDevice(rawValue: "iPhone 15 Pro Max"))
}

#Preview("Stats - iPhone SE") {
    SampleStatsPreview()
        .previewDevice(SwiftUI.PreviewDevice(rawValue: "iPhone SE (3rd generation)"))
}

#Preview("Dynamic Type - Large") {
    SampleHomePreview()
        .dynamicTypeSize(.large)
}

#Preview("Dynamic Type - Accessibility 1") {
    SampleHomePreview()
        .dynamicTypeSize(.accessibility1)
}

#endif
