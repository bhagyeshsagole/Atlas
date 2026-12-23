import SwiftUI

enum WidgetTheme {
    // Fixed luminance values are intentional. Semantic `.primary` resolves to
    // black in some full-colour Home Screen widget contexts, which produced
    // black text on a black container. iOS still converts these colours into
    // the user's selected tint when the widget is rendered in tinted mode.
    static let cream = Color(hex: "F7F4EC")
    static let warmGray = Color(hex: "B9B5AA")
    static let green = Color(hex: "59D98E")
    static let blue = Color(hex: "64A8FF")
    static let sleepCyan = Color(hex: "67D9EA")
    static let hrvPurple = Color(hex: "B891FF")
    static let rhrPink = Color(hex: "FF7FA6")
    static let amber = Color(hex: "F4BE5B")
    static let nutritionOrange = Color(hex: "FF9B62")
    static let climbingTan = Color(hex: "D9B783")
    static let macroFat = Color(hex: "FF7F91")
    static let nutritionGlow = Color(hex: "FF7A45")

    struct WorkoutMeta {
        let label: String
        let icon: String
        let color: Color
    }

    static func workoutMeta(for type: String?) -> WorkoutMeta {
        switch type {
        case "run":
            WorkoutMeta(label: "Run", icon: "figure.run", color: blue)
        case "lift":
            WorkoutMeta(label: "Weights", icon: "dumbbell.fill", color: rhrPink)
        case "climb":
            WorkoutMeta(label: "Climbing", icon: "figure.climbing", color: climbingTan)
        case "swim":
            WorkoutMeta(label: "Swim", icon: "figure.pool.swim", color: sleepCyan)
        case "cycle":
            WorkoutMeta(label: "Cycle", icon: "figure.outdoor.cycle", color: green)
        case "stretch":
            WorkoutMeta(label: "Stretch", icon: "figure.flexibility", color: hrvPurple)
        case "walk":
            WorkoutMeta(label: "Walk", icon: "figure.walk", color: amber)
        default:
            WorkoutMeta(label: "Workout", icon: "figure.mixed.cardio", color: blue)
        }
    }

    static func nutritionStatusColor(_ status: String) -> Color {
        switch status {
        case "green": return green
        case "yellow", "inProgress": return amber
        case "red": return rhrPink
        default: return cream.opacity(0.12)
        }
    }

    static func activityDateLabel(for date: Date, relativeTo now: Date = Date()) -> String {
        let calendar = Calendar.autoupdatingCurrent
        if calendar.isDate(date, inSameDayAs: now) {
            return "Today"
        }
        if let yesterday = calendar.date(byAdding: .day, value: -1, to: now),
           calendar.isDate(date, inSameDayAs: yesterday) {
            return "Yesterday"
        }

        return date.formatted(
            Date.FormatStyle()
                .day()
                .month(.wide)
                .locale(Locale(identifier: "en_GB"))
        )
    }

    static var statsBackdrop: some View {
        LinearGradient(
            colors: [Color(hex: "172236"), Color(hex: "0D1422")],
            startPoint: .topLeading,
            endPoint: .bottomTrailing
        )
    }

    static var nutritionBackdrop: some View {
        LinearGradient(
            colors: [Color(hex: "2B1B21"), Color(hex: "17131C")],
            startPoint: .topLeading,
            endPoint: .bottomTrailing
        )
    }
}

extension Color {
    init(hex: String) {
        let scanner = Scanner(string: hex)
        _ = scanner.scanString("#")
        var rgb: UInt64 = 0
        scanner.scanHexInt64(&rgb)
        self.init(
            red: Double((rgb >> 16) & 0xff) / 255,
            green: Double((rgb >> 8) & 0xff) / 255,
            blue: Double(rgb & 0xff) / 255
        )
    }
}
