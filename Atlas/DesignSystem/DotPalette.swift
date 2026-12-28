import SwiftUI

/// What a dot stands for. Cool roles are what the person did, warm ones how the body answered.
enum DotRole: Int, CaseIterable, Hashable, Sendable {
    case sleep, energy, protein, training, goalStep, hrv, breathing, pulse
    var isBody: Bool { rawValue >= DotRole.hrv.rawValue }
    /// How dark a lit dot is without color. Neighbors alternate, so the parts of a pentagon stay apart.
    var gray: Double { [0.2, 0.42, 0.22, 0.42, 0.3, 0.12, 0.34, 0.2][rawValue] }
}

/// One color as numbers, so tones can be mixed before anything is drawn.
struct Tone: Equatable, Sendable {
    var red, green, blue: Double

    init(_ red: Double, _ green: Double, _ blue: Double) { (self.red, self.green, self.blue) = (red, green, blue) }
    init(_ hex: Int) { self.init(Double(hex >> 16 & 255) / 255, Double(hex >> 8 & 255) / 255, Double(hex & 255) / 255) }

    static let white = Tone(1, 1, 1)
    static let ink = Tone(0x15212A)

    var color: Color { Color(.sRGB, red: red, green: green, blue: blue) }

    func mixed(with other: Tone, _ share: Double) -> Tone {
        Tone(red + (other.red - red) * share, green + (other.green - green) * share, blue + (other.blue - blue) * share)
    }

    /// The gray that a phone in grayscale shows for this color.
    var gray: Double { 0.3 * red + 0.59 * green + 0.11 * blue }
    func darkened(to gray: Double) -> Tone {
        let share = min(1, gray / max(self.gray, 0.001))
        return Tone(red * share, green * share, blue * share)
    }

    /// Relative luminance after WCAG, for contrast checks.
    var luminance: Double {
        func linear(_ part: Double) -> Double { part <= 0.04045 ? part / 12.92 : pow((part + 0.055) / 1.055, 2.4) }
        return 0.2126 * linear(red) + 0.7152 * linear(green) + 0.0722 * linear(blue)
    }

    func contrast(with other: Tone) -> Double {
        let (a, b) = (luminance, other.luminance)
        return (max(a, b) + 0.05) / (min(a, b) + 0.05)
    }
}

/// The two sets the owner approved on December 26, 2026. Each role runs from deep over middle to light in one hue.
struct DotPalette: Equatable, Sendable {
    let colors: ColorSet

    private static let ocean: [(Int, Int, Int)] = [
        (0x283374, 0x7B85E3, 0xC5CAF4), (0x1B4C7F, 0x5DA7EB, 0xC9E5FF), (0x1A6683, 0x5BC9E0, 0xD4FAFF), (0x015052, 0x3BB0A3, 0xBDE5D9),
        (0x003450, 0x228FB9, 0xA1C8D8), (0x862B3B, 0xFA7D6F, 0xFEE0D8), (0x98552D, 0xFFB164, 0xFFEFDC), (0x660035, 0xE14C6B, 0xF6B4B2),
    ]
    private static let dusk: [(Int, Int, Int)] = [
        (0x2B1E66, 0x7970D5, 0xB9B9E5), (0x4E2969, 0xB574C9, 0xE5C5E7), (0x6F3968, 0xE086B8, 0xFEDEE9), (0x742A45, 0xE57885, 0xFED2CF),
        (0x503E76, 0xAF90DD, 0xE9DAFC), (0x9C672D, 0xFCC86C, 0xFFF1CF), (0x987F53, 0xF3E1A0, 0xF6F3D8), (0x8A4010, 0xF29A43, 0xFFEFDD),
    ]

    /// 0 is the deepest tone, 0.5 the one that names the role, 1 the lightest.
    func tone(_ role: DotRole, _ position: Double = 0.5) -> Tone {
        let ramp = (colors == .oceanCoral ? Self.ocean : Self.dusk)[role.rawValue], place = min(max(position, 0), 1)
        return place < 0.5 ? Tone(ramp.0).mixed(with: Tone(ramp.1), place * 2) : Tone(ramp.1).mixed(with: Tone(ramp.2), place * 2 - 1)
    }

    /// Dark enough for words and thin lines anywhere on the background: 4.5 to 1 against its darkest corner.
    func text(_ role: DotRole) -> Tone {
        var tone = tone(role, 0.3)
        while tone.contrast(with: room.shade) < 4.5 { tone = tone.mixed(with: .ink, 0.12) }
        return tone
    }

    /// The background: a base and three large, soft lights.
    var room: (base: Tone, light: Tone, shade: Tone, cool: Tone) {
        colors == .oceanCoral ? (Tone(0xBCC9D3), Tone(0xE3EDF4), Tone(0x92A8B9), Tone(0xB1D2D5)) : (Tone(0xC7C5D4), Tone(0xEBEAF5), Tone(0xA5A1B9), Tone(0xBCCCE2))
    }

    static let grayRoom = (base: Tone(0xDCDCDC), light: Tone(0xF7F7F7), shade: Tone(0xC9C9C9), cool: Tone(0xE2E2E2))
}
