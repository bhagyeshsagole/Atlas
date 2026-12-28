import Foundation

extension DayShape {
    /// How much of each corner these entries would fill, as a share of its target. A corner without a target stays out.
    func added(by entries: [AskEntry]) -> [Kind: Double] {
        var amounts: [Kind: Double] = [:]
        for entry in entries {
            switch entry.what {
            case .food(_, let kcal, let protein, _, _):
                amounts[.energy, default: 0] += kcal
                amounts[.protein, default: 0] += protein
            case .night(let hours): if let hours { amounts[.sleep] = hours }
            case .workout: amounts[.training, default: 0] += 1
            case .drink, .weight, .tag: break
            }
        }
        return amounts.reduce(into: [:]) { shares, item in
            if let target = self[item.key]?.target, target > 0, item.value > 0 { shares[item.key] = item.value / target } else if item.key == .training { shares[.training] = 1 }
        }
    }
}

/// What the introduction still has to ask. Someone who answered in Settings or on another phone isn't asked again.
enum AskIntroStep: String, CaseIterable, Sendable {
    case sports, aim, about, sending

    static func needed(hasSports: Bool, hasGoal: Bool, knowsPerson: Bool) -> [AskIntroStep] {
        allCases.filter { step in
            switch step { case .sports: !hasSports; case .aim: !hasGoal; case .about: !knowsPerson; case .sending: true }
        }
    }
}
