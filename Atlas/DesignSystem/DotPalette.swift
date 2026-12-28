import SwiftUI

/// What a dot stands for. Cool roles are what the person did, warm ones how the body answered.
enum DotRole: Int, CaseIterable, Hashable, Sendable {
    case sleep, energy, protein, training, goalStep, hrv, breathing, pulse
    var isBody: Bool { rawValue >= DotRole.hrv.rawValue }
    /// How dark a lit dot is without color. Neighbors alternate, so the parts of a pentagon stay apart.
    var gray: Double { [0.2, 0.42, 0.22, 0.42, 0.3, 0.12, 0.34, 0.2][rawValue] }
}

/// One color as numbers, so tones can be mixed before anything is drawn.
struct Tone: Hashable, Sendable {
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

/// The two sets the owner approved on December 26, 2026, with the stronger tones asked for on December 27. Each role runs from deep over middle to light in one hue.
struct DotPalette: Equatable, Sendable {
    let colors: ColorSet

    private static let ocean: [(Int, Int, Int)] = [
        (0x2A2F8F, 0x6A74F2, 0xBFC6FF), (0x0F4C93, 0x3C9BFA, 0xBDE0FF), (0x0B6A8C, 0x2CC6EC, 0xC6F6FF), (0x005A55, 0x14B8A2, 0xAEEBDD),
        (0x003C63, 0x0A8DCB, 0x93CFEC), (0x9A2436, 0xFF6B5A, 0xFFD9CF), (0xA6561C, 0xFFA63D, 0xFFEACB), (0x7A0038, 0xF03A66, 0xFFB0B4),
    ]
    private static let dusk: [(Int, Int, Int)] = [
        (0x2D1C7C, 0x6F5FEA, 0xB8B4F7), (0x5A2079, 0xBE5EDC, 0xEBC3F2), (0x7F2F70, 0xF070B6, 0xFFD6E8), (0x861F42, 0xF55F78, 0xFFCCCB),
        (0x523A8C, 0xA478EE, 0xE6D4FF), (0xA8661A, 0xFFC042, 0xFFEFC2), (0xA08038, 0xFBDF78, 0xFBF5CE), (0x974008, 0xFF8F28, 0xFFE9CF),
    ]

    /// 0 is the deepest tone, 0.5 the one that names the role, 1 the lightest.
    func tone(_ role: DotRole, _ position: Double = 0.5) -> Tone {
        let ramp = (colors == .oceanCoral ? Self.ocean : Self.dusk)[role.rawValue], place = min(max(position, 0), 1)
        return place < 0.5 ? Tone(ramp.0).mixed(with: Tone(ramp.1), place * 2) : Tone(ramp.1).mixed(with: Tone(ramp.2), place * 2 - 1)
    }

    /// For words and thin lines with a meaning: the color of the role, as deep or as light as this background needs.
    func text(_ role: DotRole, on room: RoomTones) -> Tone { room.readable(tone(role, room.isDark ? 0.6 : 0.3)) }
}

/// The tones of a background: a base and three large, soft lights.
struct RoomTones: Hashable, Sendable {
    let base, light, shade, cool: Tone
    var isDark = false

    /// What a phone in grayscale gets instead, one for each kind.
    static let gray = RoomTones(base: Tone(0xDCDCDC), light: Tone(0xF7F7F7), shade: Tone(0xC9C9C9), cool: Tone(0xE2E2E2))
    static let darkGray = RoomTones(base: Tone(0x2A2A2A), light: Tone(0x464646), shade: Tone(0x161616), cool: Tone(0x333333), isDark: true)
    var withoutColor: RoomTones { isDark ? .darkGray : .gray }

    var corners: [Tone] { [base, light, shade, cool] }

    /// The white of a box where it is strongest, on a dark background.
    static let box = 0.17

    /// The place where words are hardest to read. On a light background that is its darkest corner, on a dark one the lightest corner with a box on it.
    var hardest: Tone {
        let all = corners + withoutColor.corners
        let sorted = (isDark ? all.map { $0.mixed(with: .white, Self.box) } : all).sorted { $0.luminance < $1.luminance }
        return isDark ? sorted[sorted.count - 1] : sorted[0]
    }

    /// The same hue with 4.5 to 1 everywhere on this background. White reaches 5.2 at the worst place of all, so this always ends.
    func readable(_ tone: Tone) -> Tone {
        let hardest = hardest, end = isDark ? Tone.white : .ink
        var tone = tone
        for _ in 0..<40 where tone.contrast(with: hardest) < 4.5 { tone = tone.mixed(with: end, 0.12) }
        return tone
    }
}

extension Backdrop {
    var tones: RoomTones {
        func room(_ base: Int, _ light: Int, _ shade: Int, _ cool: Int) -> RoomTones { RoomTones(base: Tone(base), light: Tone(light), shade: Tone(shade), cool: Tone(cool), isDark: isDark) }
        return switch self {
        case .mist: room(0xCAD8E3, 0xF0F7FC, 0xA2BACC, 0xBDE1E6)
        case .mallow: room(0xE9D1E1, 0xFDF5FA, 0xD2ACC6, 0xF9D5C5)
        case .cloud: room(0xE9EDF1, 0xFCFDFF, 0xCBD3DF, 0xDEF0F8)
        case .glacier: room(0xD2EAFB, 0xFAFDFF, 0xB2D3F9, 0xE3E1FF)
        case .lagoon: room(0xE3EFF8, 0xFBFEFF, 0xADDAF3, 0xBAF0F3)
        case .mint: room(0xECF3F6, 0xFDFEFF, 0xCBDEEA, 0xB9F4DA)
        case .periwinkle: room(0xD6DAFB, 0xF9FAFF, 0xB1B9F4, 0xF9DAF1)
        case .lilac: room(0xEAD7F9, 0xFDFAFF, 0xD4B5F2, 0xCDE7FE)
        case .sakura: room(0xFED7E2, 0xFFFAFC, 0xF9B2C4, 0xEADAF8)
        case .peach: room(0xFCF0F0, 0xFFFEFD, 0xFFD2CB, 0xF6E2F6)
        case .daybreak: room(0xFFEAD9, 0xFFFDFA, 0xFFC5C6, 0xFFEED4)
        case .opal: room(0xF4F1F7, 0xFEFEFF, 0xF5D0E4, 0xCDEBFE)
        case .ember: room(0x250E0C, 0x66473A, 0x090201, 0x3E0828)
        case .peacock: room(0x003230, 0x005351, 0x001716, 0x412959)
        case .nightshade: room(0x261650, 0x413079, 0x0E0624, 0x581323)
        case .moss: room(0x273003, 0x424E17, 0x121602, 0x4C320A)
        case .peat: room(0x382009, 0x5C3D21, 0x190C03, 0x183A2F)
        case .obsidian: room(0x15181F, 0x333841, 0x030407, 0x2B1D36)
        case .oxblood: room(0x4E1019, 0x7F1F27, 0x2D070F, 0x5E1638)
        case .mulberry: room(0x5E1443, 0x7E225A, 0x380A2A, 0x6C1A30)
        case .aubergine: room(0x3A1533, 0x602852, 0x1F0A1E, 0x4C1A2E)
        case .malachite: room(0x08473A, 0x0F5943, 0x042A22, 0x265226)
        case .bronze: room(0x594409, 0x634C10, 0x352804, 0x494612)
        case .rust: room(0x74290F, 0x8C3616, 0x4A1708, 0x6A3A10)
        case .dusk: room(0xD5D2E4, 0xF5F3FD, 0xB4AECB, 0xC8D8F0)
        }
    }
}
