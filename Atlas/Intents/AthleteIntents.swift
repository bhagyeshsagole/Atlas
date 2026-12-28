import AppIntents
import Foundation

/// Logs a drink of water without opening Atlas. It works without a connection.
struct LogWaterIntent: AppIntent {
    static let title: LocalizedStringResource = "Log water"
    static let description = IntentDescription("Records water in today’s log.")

    @Parameter(title: "Amount", requestValueDialog: "How much water?")
    var amount: Measurement<UnitVolume>

    static var parameterSummary: some ParameterSummary { Summary("Log \(\.$amount) of water") }

    init() {}

    @MainActor
    func perform() async throws -> some IntentResult & ProvidesDialog {
        let milliliters = amount.converted(to: .milliliters).value
        guard (1...5_000).contains(milliliters) else { throw $amount.needsValueError("Enter between 1 milliliter and 5 liters.") }
        guard let stores = AthleteSession.shared.stores else { return .result(dialog: "Sign in to Atlas first.") }
        stores.fuel.log(.water, amount: milliliters)
        return .result(dialog: IntentDialog(stringLiteral: "Logged \(amount.formatted(.measurement(width: .abbreviated, usage: .asProvided))) of water."))
    }
}

/// Logs caffeine without opening Atlas.
struct LogCaffeineIntent: AppIntent {
    static let title: LocalizedStringResource = "Log caffeine"
    static let description = IntentDescription("Records caffeine in today’s log.")

    @Parameter(title: "Milligrams", inclusiveRange: (1, 1_000), requestValueDialog: "How many milligrams of caffeine?")
    var milligrams: Int

    static var parameterSummary: some ParameterSummary { Summary("Log \(\.$milligrams) mg of caffeine") }

    init() {}

    @MainActor
    func perform() async throws -> some IntentResult & ProvidesDialog {
        guard let stores = AthleteSession.shared.stores else { return .result(dialog: "Sign in to Atlas first.") }
        stores.fuel.log(.caffeine, amount: Double(milligrams))
        return .result(dialog: "Logged \(milligrams) mg of caffeine.")
    }
}

/// Reads today's recovery aloud, with the reason when there is none.
struct RecoveryTodayIntent: AppIntent {
    static let title: LocalizedStringResource = "Check recovery"
    static let description = IntentDescription("Reads today's recovery estimate from Atlas.")

    init() {}

    @MainActor
    func perform() async throws -> some IntentResult & ProvidesDialog {
        guard let stores = AthleteSession.shared.stores else { return .result(dialog: "Sign in to Atlas first.") }
        await stores.recovery.load()
        return .result(dialog: IntentDialog(stringLiteral: Self.answer(stores.recovery.score)))
    }

    static func answer(_ state: ViewState<RecoveryScore>) -> String {
        switch state {
        case .stale, .offline: return "I couldn’t refresh your recovery. Open Atlas to check the last reading."
        case .failed: return "I couldn’t load your recovery. Try again in Atlas."
        default: break
        }
        if let result = state.value {
            guard let score = result.score else { return "You marked yourself as sick, so there's no recovery score today." }
            let day = switch result.band {
            case .ready: "Your readings are in your higher range."
            case .steady: "Your readings are close to your usual range."
            case .easy: "Consider an easier session."
            case .rest: "Consider a rest day."
            }
            return "Your recovery is about \(score) out of 100. \(day) Atlas estimates recovery from sleep and heart data."
        }
        return switch state {
        case .insufficientData(let days, let required):
            "I need \(max(1, required - days)) more day\(required - days > 1 ? "s" : "") of sleep and heart data first."
        case .permissionDenied: "Check your sleep and heart data in Apple Health."
        default: "I couldn't find sleep or heart data for today."
        }
    }
}
