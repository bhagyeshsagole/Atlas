import SwiftUI
import Synchronization
import UIKit

/// The colors, the background and the forms in use. One for the whole app, so the older pages follow it without passing anything along.
final class Look: Observable, Sendable {
    static let shared = Look()
    private static let colorsKey = "look.colors", backgroundKey = "look.background"

    private struct State {
        var colors: ColorSet
        var background: Backdrop?
        var isGray = false
        var tokens: Tokens

        init(colors: ColorSet, background: Backdrop?) {
            (self.colors, self.background) = (colors, background)
            tokens = Tokens(DotPalette(colors: colors), on: (background ?? .usual(for: colors)).tones)
        }
    }

    private let registrar = ObservationRegistrar()
    private let state: Mutex<State>

    /// The dots of the signed-in account.
    var colors: ColorSet { read(\.colors, \.colors) }
    /// What the person picked. Nil while they haven't.
    var background: Backdrop? { read(\.background, \.background) }
    /// The background that shows.
    var backdrop: Backdrop { background ?? .usual(for: colors) }
    /// The phone removes every color, so form has to carry the meaning.
    var isGray: Bool { read(\.isGray, \.isGray) }
    var tokens: Tokens { read(\.tokens, \.tokens) }
    var palette: DotPalette { DotPalette(colors: colors) }
    /// The background as it is drawn now.
    var room: RoomTones { isGray ? tokens.room.withoutColor : tokens.room }

    private func read<Value: Sendable>(_ name: KeyPath<Look, Value>, _ path: KeyPath<State, Value> & Sendable) -> Value {
        registrar.access(self, keyPath: name)
        return state.withLock { $0[keyPath: path] }
    }

    private init() {
        let saved = UserDefaults.standard
        state = Mutex(State(colors: saved.string(forKey: Self.colorsKey).flatMap(ColorSet.init) ?? .oceanCoral,
                            background: saved.string(forKey: Self.backgroundKey).flatMap(Backdrop.init)))
    }

    /// Changes the whole app at once. Kept on the phone, so the first frame of the next start already has it.
    @MainActor
    func wear(_ colors: ColorSet, on background: Backdrop?) {
        guard colors != self.colors || background != self.background else { return }
        registrar.withMutation(of: self, keyPath: \.tokens) {
            registrar.withMutation(of: self, keyPath: \.colors) {
                registrar.withMutation(of: self, keyPath: \.background) {
                    state.withLock {
                        let isGray = $0.isGray
                        $0 = State(colors: colors, background: background)
                        $0.isGray = isGray
                    }
                }
            }
        }
        UserDefaults.standard.set(colors.rawValue, forKey: Self.colorsKey)
        UserDefaults.standard.set(background?.rawValue, forKey: Self.backgroundKey)
        for scene in UIApplication.shared.connectedScenes { (scene as? UIWindowScene)?.windows.forEach(match) }
    }

    /// The app is set to Light. A dark background turns its windows dark, and with them everything the system draws: the status bar, the tab bar, the keyboard, menus, alerts and sheets.
    @MainActor
    private func match(_ window: UIWindow) {
        let style: UIUserInterfaceStyle = backdrop.isDark ? .dark : .unspecified
        if window.overrideUserInterfaceStyle != style { window.overrideUserInterfaceStyle = style }
    }

    /// Reads the display setting now and whenever it changes, and dresses new windows. Called once when the app starts.
    @MainActor
    func followDisplay() {
        readDisplay()
        NotificationCenter.default.addObserver(forName: UIAccessibility.grayscaleStatusDidChangeNotification, object: nil, queue: .main) { _ in
            MainActor.assumeIsolated { self.readDisplay() }
        }
        // Early enough for the first frame, and later for windows of alerts and players.
        NotificationCenter.default.addObserver(forName: UIWindow.didBecomeVisibleNotification, object: nil, queue: .main) { note in
            // The window may cross to the main actor, the note around it may not.
            let window = note.object as? UIWindow
            MainActor.assumeIsolated { if let window { self.match(window) } }
        }
    }

    @MainActor
    private func readDisplay() {
        var isGray = UIAccessibility.isGrayscaleEnabled
        #if DEBUG
        if ProcessInfo.processInfo.environment["ATLAS_GRAY"] == "1" { isGray = true }
        #endif
        guard isGray != self.isGray else { return }
        registrar.withMutation(of: self, keyPath: \.isGray) { state.withLock { $0.isGray = isGray } }
    }

    /// Worked out once for each look, because every page reads them on every draw.
    final class Tokens: Sendable {
        let room: RoomTones
        let isDark: Bool
        let words: [DotRole: Color], fills: [DotRole: Color]
        let base, solid: Color
        let ink, soft, onInk, recessed, rule, warning, success, caution, track: Color

        init(_ palette: DotPalette, on room: RoomTones) {
            self.room = room
            let isDark = room.isDark
            self.isDark = isDark
            words = Dictionary(uniqueKeysWithValues: DotRole.allCases.map { ($0, palette.text($0, on: room).color) })
            fills = Dictionary(uniqueKeysWithValues: DotRole.allCases.map { ($0, palette.tone($0).color) })
            base = room.base.color
            solid = isDark ? room.base.mixed(with: .white, 0.15).color : .white
            ink = isDark ? .white : Tone.ink.color
            soft = isDark ? .white.opacity(0.92) : Tone(0x273640).color
            onInk = isDark ? Tone.ink.color : .white
            recessed = .white.opacity(isDark ? 0.14 : 0.42)
            rule = isDark ? .white.opacity(0.2) : Tone.ink.color.opacity(0.14)
            warning = room.readable(Tone(isDark ? 0xFF9AA2 : 0x8E1B2F)).color
            success = room.readable(Tone(isDark ? 0x7FE3C4 : 0x0B4F46)).color
            caution = room.readable(Tone(isDark ? 0xFFCF7A : 0x6B3F12)).color
            // The knob of a switch is white, so its track can't be.
            track = isDark ? palette.tone(.goalStep, 0.36).color : Tone.ink.color
        }
    }
}

extension DotRole {
    /// For areas and dots.
    var fill: Color { Look.shared.tokens.fills[self] ?? .primary }
    /// For words, icons and thin lines.
    var ink: Color { Look.shared.tokens.words[self] ?? .primary }
}

extension DisplayUse {
    static func now(_ differentiate: Bool) -> DisplayUse { Look.shared.isGray ? .gray : differentiate ? .formAndColor : .color }
}

extension DotPicture {
    /// A drawing that never moves, for the background that shows.
    static func still(_ picture: DotPicture, use: DisplayUse = .now(false)) -> Still { Still(picture: picture, use: use, isOnDark: Look.shared.tokens.isDark) }
}
