import Foundation

enum BalanceTag {
    case push
    case pull
    case quad
    case hinge
    case carry
}

struct MuscleInfo {
    let primary: MuscleGroup
    let secondary: [MuscleGroup]
    let balance: Set<BalanceTag>
}

enum StatsMuscleMapper {
    static func info(for exerciseName: String) -> MuscleInfo {
        let lower = exerciseName.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        let primary = ExerciseClassifier.classify(exerciseName)
        var balance: Set<BalanceTag> = []

        if primary == .chest || primary == .triceps || primary == .shoulders || lower.contains("press") || lower.contains("pushdown") {
            balance.insert(.push)
        }
        if primary == .back || primary == .biceps || lower.contains("row") || lower.contains("pull") || lower.contains("chin") {
            balance.insert(.pull)
        }
        if primary == .legs && (lower.contains("squat") || lower.contains("leg") || lower.contains("press") || lower.contains("quad")) {
            balance.insert(.quad)
        }
        if primary == .legs && (lower.contains("hinge") || lower.contains("deadlift") || lower.contains("rdl") || lower.contains("hip thrust") || lower.contains("glute")) {
            balance.insert(.hinge)
        }
        if lower.contains("carry") || lower.contains("farmer") {
            balance.insert(.carry)
        }

        return MuscleInfo(primary: primary, secondary: [], balance: balance)
    }
}
