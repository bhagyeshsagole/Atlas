import AppIntents
import Foundation

/// Logs a drink of water without opening Atlas. It works without a connection.
struct LogWaterIntent: AppIntent {
    static let title: LocalizedStringResource = "Log Water"
    static let description = IntentDescription("Adds water to today in Atlas.")

    @Parameter(title: "Amount", requestValueDialog: "How much water?")
    var amount: Measurement<UnitVolume>

    static var parameterSummary: some ParameterSummary { Summary("Log \(\.$amount) of water") }

    init() {}

    @MainActor
    func perform() async throws -> some IntentResult & ProvidesDialog {
        let milliliters = amount.converted(to: .milliliters).value
        guard (1...5_000).contains(milliliters) else { throw $amount.needsValueError("Give an amount up to 5 liters.") }
        guard let stores = AthleteSession.shared.stores else { return .result(dialog: "Open Atlas to sign in first.") }
        stores.fuel.log(.water, amount: milliliters)
        return .result(dialog: IntentDialog(stringLiteral: "Logged \(amount.formatted(.measurement(width: .abbreviated, usage: .asProvided))) of water."))
    }
}

/// Logs caffeine without opening Atlas.
struct LogCaffeineIntent: AppIntent {
    static let title: LocalizedStringResource = "Log Caffeine"
    static let description = IntentDescription("Adds caffeine to today in Atlas.")

    @Parameter(title: "Milligrams", inclusiveRange: (1, 1_000), requestValueDialog: "How many milligrams?")
    var milligrams: Int

    static var parameterSummary: some ParameterSummary { Summary("Log \(\.$milligrams) mg of caffeine") }

    init() {}

    @MainActor
    func perform() async throws -> some IntentResult & ProvidesDialog {
        guard let stores = AthleteSession.shared.stores else { return .result(dialog: "Open Atlas to sign in first.") }
        stores.fuel.log(.caffeine, amount: Double(milligrams))
        return .result(dialog: "Logged \(milligrams) mg of caffeine.")
    }
}

/// Reads today's recovery aloud, with the reason when there is none.
struct RecoveryTodayIntent: AppIntent {
    static let title: LocalizedStringResource = "Recovery Today"
    static let description = IntentDescription("Reads today's recovery estimate from Atlas.")

    init() {}

    @MainActor
    func perform() async throws -> some IntentResult & ProvidesDialog {
        guard let stores = AthleteSession.shared.stores else { return .result(dialog: "Open Atlas to sign in first.") }
        await stores.recovery.load()
        return .result(dialog: IntentDialog(stringLiteral: Self.answer(stores.recovery.score)))
    }

    static func answer(_ state: ViewState<RecoveryScore>) -> String {
        if let result = state.value {
            guard let score = result.score else { return "You marked yourself as sick, so there's no recovery score today." }
            let day = switch result.band {
            case .ready: "You look ready for a hard session."
            case .steady: "A normal session fits."
            case .easy: "An easier session fits."
            case .rest: "Rest fits today."
            }
            return "Your recovery is about \(score) out of 100. \(day) This is a fitness estimate from your own sleep and heart data."
        }
        return switch state {
        case .insufficientData(let days, let required):
            "I need \(max(1, required - days)) more day\(required - days > 1 ? "s" : "") of sleep and heart data first."
        case .permissionDenied: "Allow Atlas to read sleep and heart data in Health first."
        default: "I couldn't find sleep or heart data for today."
        }
    }
}
