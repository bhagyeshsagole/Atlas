import SwiftUI
import Synchronization
import UIKit

/// The colors and forms in use. One for the whole app, so the older pages follow it without passing anything along.
final class Look: Observable, Sendable {
    static let shared = Look()
    private static let key = "look.colors"

    private struct State {
        var colors: ColorSet
        var isGray: Bool
        var tokens: Tokens
    }

    private let registrar = ObservationRegistrar()
    private let state: Mutex<State>

    /// The set of the signed-in account. Kept on the phone, so the first frame already has it.
    var colors: ColorSet {
        get { read(\.colors, \.colors) }
        set {
            guard newValue != colors else { return }
            registrar.withMutation(of: self, keyPath: \.tokens) {
                registrar.withMutation(of: self, keyPath: \.colors) {
                    state.withLock { ($0.colors, $0.tokens) = (newValue, Tokens(DotPalette(colors: newValue))) }
                }
            }
            UserDefaults.standard.set(newValue.rawValue, forKey: Self.key)
        }
    }
    /// The phone removes every color, so form has to carry the meaning.
    var isGray: Bool { read(\.isGray, \.isGray) }
    var tokens: Tokens { read(\.tokens, \.tokens) }
    var palette: DotPalette { DotPalette(colors: colors) }

    private func read<Value: Sendable>(_ name: KeyPath<Look, Value>, _ path: KeyPath<State, Value> & Sendable) -> Value {
        registrar.access(self, keyPath: name)
        return state.withLock { $0[keyPath: path] }
    }

    private init() {
        let saved = UserDefaults.standard.string(forKey: Self.key).flatMap(ColorSet.init) ?? .oceanCoral
        state = Mutex(State(colors: saved, isGray: false, tokens: Tokens(DotPalette(colors: saved))))
    }

    /// Reads the display setting now and whenever it changes. Called once when the app starts.
    @MainActor
    func followDisplay() {
        readDisplay()
        NotificationCenter.default.addObserver(forName: UIAccessibility.grayscaleStatusDidChangeNotification, object: nil, queue: .main) { _ in
            MainActor.assumeIsolated { self.readDisplay() }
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

    /// Worked out once for each set, because the older pages read them on every draw.
    struct Tokens: Sendable {
        let words: [DotRole: Color]
        let fills: [DotRole: Color]
        let base: Color

        init(_ palette: DotPalette) {
            words = Dictionary(uniqueKeysWithValues: DotRole.allCases.map { ($0, palette.text($0).color) })
            fills = Dictionary(uniqueKeysWithValues: DotRole.allCases.map { ($0, palette.tone($0).color) })
            base = palette.room.base.color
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
