import SwiftUI
import Testing
import UIKit
@testable import Atlas

@MainActor
@Suite("Backgrounds")
struct BackdropTests {
    @Test("Atlas opens white with a black ring, on dark backgrounds too", arguments: [nil, Backdrop.obsidian, .sakura])
    @MainActor
    func opening(_ background: Backdrop?) throws {
        let before = (Look.shared.colors, Look.shared.background)
        Look.shared.wear(.oceanCoral, on: background)
        defer { Look.shared.wear(before.0, on: before.1) }
        let ground = try #require(UIColor(named: "LaunchWhite"))
        for style in [UIUserInterfaceStyle.light, .dark] {
            var (red, green, blue, alpha) = (CGFloat(0), CGFloat(0), CGFloat(0), CGFloat(0))
            ground.resolvedColor(with: UITraitCollection(userInterfaceStyle: style)).getRed(&red, green: &green, blue: &blue, alpha: &alpha)
            #expect([red, green, blue, alpha] == [1, 1, 1, 1])
        }

        for scheme in [ColorScheme.light, .dark] {
            let renderer = ImageRenderer(content: LaunchMark().frame(width: 200, height: 300).environment(\.colorScheme, scheme))
            let picture = try #require(renderer.cgImage)
            var pixels = [UInt8](repeating: 0, count: 200 * 300 * 4)
            let context = try #require(CGContext(data: &pixels, width: 200, height: 300, bitsPerComponent: 8, bytesPerRow: 800, space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue))
            context.draw(picture, in: CGRect(x: 0, y: 0, width: 200, height: 300))
            func pixel(_ x: Int, _ y: Int) -> [UInt8] { Array(pixels[(y * 200 + x) * 4 ..< (y * 200 + x) * 4 + 4]) }
            // The ring is 160 wide with a line of 21, so 30 from the left is inside the line.
            #expect(pixel(3, 3) == [255, 255, 255, 255] && pixel(100, 150) == [255, 255, 255, 255], "The ground is white")
            #expect(pixel(30, 150) == [0, 0, 0, 255], "The ring is black")
        }
    }

    private func parts(_ color: Color) -> (tone: Tone, alpha: Double) {
        var r: CGFloat = 0, g: CGFloat = 0, b: CGFloat = 0, a: CGFloat = 0
        UIColor(color).getRed(&r, green: &g, blue: &b, alpha: &a)
        return (Tone(r, g, b), a)
    }

    /// What a color looks like on another one.
    private func laid(_ color: Color, on ground: Tone) -> Tone {
        let (tone, alpha) = parts(color)
        return ground.mixed(with: tone, alpha)
    }

    @Test("Every word reaches 4.5 to 1 in every corner of every background, bare and on a box, with both sets of dots and in gray")
    func contrast() {
        for backdrop in Backdrop.allCases {
            for colors in ColorSet.allCases {
                let tokens = Look.Tokens(DotPalette(colors: colors), on: backdrop.tones)
                for room in [backdrop.tones, backdrop.tones.withoutColor] {
                    for corner in room.corners {
                        // The white of a box, a row, a card and a chip, as strong as it gets on each kind of background.
                        let whites = room.isDark ? [0, RoomTones.box, 0.11] : [0, 0.62, 0.42, 0.34]
                        let grounds = whites.map { corner.mixed(with: .white, $0) } + [parts(tokens.solid).tone, corner.mixed(with: room.isDark ? Tone(0) : .white, 0.2)]
                        for ground in grounds {
                            let plain = [("ink", tokens.ink), ("soft", tokens.soft), ("warning", tokens.warning), ("success", tokens.success), ("caution", tokens.caution)]
                            for (name, word) in plain + DotRole.allCases.map({ ("\($0)", tokens.words[$0] ?? .clear) }) {
                                #expect(laid(word, on: ground).contrast(with: ground) >= 4.5, "\(name) on \(backdrop) with \(colors)")
                            }
                        }
                    }
                }
                #expect(parts(tokens.onInk).tone.contrast(with: parts(tokens.ink).tone) >= 4.5)
                for role in DotRole.allCases { #expect(parts(tokens.onInk).tone.contrast(with: parts(tokens.words[role] ?? .clear).tone) >= 4.5, "Words on a button in \(role) on \(backdrop)") }
                #expect(parts(tokens.track).tone.contrast(with: .white) >= 3, "The knob of a switch on \(backdrop)")
            }
        }
        // Signs on a badge stay dark, because its colors are light on every background.
        for colors in ColorSet.allCases { for role in DotRole.allCases { for place in [0.5, 0.78] { #expect(Tone.ink.contrast(with: DotPalette(colors: colors).tone(role, place)) >= 3, "\(role)") } } }
    }

    @Test("There are 12 light and 12 dark ones with four tones each, and dark ones are dark")
    func list() {
        let all = Backdrop.allCases.filter { $0 != .dusk }
        #expect(all.count == 24 && all.prefix(12).allSatisfy { !$0.isDark } && all.suffix(12).allSatisfy(\.isDark))
        #expect(Set(Backdrop.allCases.map(\.tones)).count == 25 && Set(Backdrop.allCases.map(\.name)).count == 25)
        for backdrop in Backdrop.allCases { #expect(backdrop.tones.isDark == backdrop.isDark && backdrop.tones.corners.allSatisfy { ($0.luminance < 0.18) == backdrop.isDark }, "\(backdrop)") }
    }

    @Test("Everyone gets the 24, and only people who had Dusk find it in front")
    func choices() {
        #expect(Backdrop.choices(for: .oceanCoral, chosen: nil).count == 24 && !Backdrop.choices(for: .oceanCoral, chosen: .rust).contains(.dusk))
        #expect(Backdrop.choices(for: .duskGold, chosen: nil).first == .dusk && Backdrop.choices(for: .duskGold, chosen: .rust).count == 25)
        #expect(Backdrop.choices(for: .oceanCoral, chosen: .dusk).first == .dusk, "Picked before the dots changed")
    }

    @Test("Someone who never picked keeps the look they had")
    func usual() {
        let blue = Backdrop.usual(for: .oceanCoral).tones, lavender = Backdrop.usual(for: .duskGold).tones
        #expect(blue.corners == [0xCAD8E3, 0xF0F7FC, 0xA2BACC, 0xBDE1E6].map { Tone($0) })
        #expect(lavender.corners == [0xD5D2E4, 0xF5F3FD, 0xB4AECB, 0xC8D8F0].map { Tone($0) })
        for (colors, room) in [(ColorSet.oceanCoral, blue), (.duskGold, lavender)] {
            let palette = DotPalette(colors: colors), tokens = Look.Tokens(palette, on: room)
            #expect(tokens.ink == Tone.ink.color && tokens.soft == Tone(0x273640).color && tokens.onInk == .white && tokens.track == Tone.ink.color && tokens.solid == .white)
            #expect(tokens.recessed == .white.opacity(0.42) && tokens.rule == Tone.ink.color.opacity(0.14))
            for role in DotRole.allCases {
                var before = palette.tone(role, 0.3)
                while before.contrast(with: room.shade) < 4.5 { before = before.mixed(with: .ink, 0.12) }
                #expect(palette.text(role, on: room) == before, "\(role)")
            }
        }
    }

    @Test("A new choice changes the words, the background and the windows at once, and signing out takes it back")
    func wear() throws {
        let look = Look.shared, before = (look.colors, look.background)
        defer { look.wear(before.0, on: before.1) }
        look.wear(.oceanCoral, on: nil)
        let window = try #require(UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.flatMap(\.windows).first)
        #expect(look.backdrop == .mist && !look.room.isDark && window.overrideUserInterfaceStyle == .unspecified)

        look.wear(.oceanCoral, on: .obsidian)
        #expect(look.room == Backdrop.obsidian.tones && AtlasDesign.Ink.primary == .white && Theme.textPrimary == .white && AtlasDesign.Ink.onPrimary == Tone.ink.color)
        #expect(window.overrideUserInterfaceStyle == .dark && window.traitCollection.userInterfaceStyle == .dark)
        #expect(UserDefaults.standard.string(forKey: "look.background") == "obsidian")
        let late = UIWindow(windowScene: try #require(window.windowScene))
        late.isHidden = false
        #expect(late.overrideUserInterfaceStyle == .dark, "A window that opens later")
        late.isHidden = true

        look.wear(.duskGold, on: .rust)
        #expect(look.palette.colors == .duskGold && look.room == Backdrop.rust.tones)
        look.wear(.duskGold, on: nil)
        #expect(look.backdrop == .dusk && AtlasDesign.Ink.primary == Tone.ink.color && window.traitCollection.userInterfaceStyle == .light)
        #expect(UserDefaults.standard.string(forKey: "look.background") == nil)
    }

    @Test("Each background has its own picture, and grayscale gets a light or a dark one")
    func pictures() {
        let pictures = Backdrop.allCases.map { RoomPicture.of($0.tones) }
        #expect(Set(pictures.map { $0.pngData() }).count == pictures.count)
        #expect(RoomPicture.of(Backdrop.mist.tones) === pictures[0])
        #expect(Backdrop.sakura.tones.withoutColor == .gray && Backdrop.rust.tones.withoutColor == .darkGray)
    }
}
