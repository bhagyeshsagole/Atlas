import SwiftUI

/// What someone can pick in the chat with a slash, the plus or a tile.
enum ChatCommand: String, CaseIterable, Identifiable {
    case food, photo, workout, drink, sleep, weight, journal, routine, session, run, goal, ask
    var id: Self { self }

    init(_ kind: LogKind) { self = ChatCommand(rawValue: kind.rawValue) ?? .food }

    /// The kind of entry, for the commands that log something.
    var kind: LogKind? { LogKind(rawValue: rawValue) }

    var title: String {
        switch self {
        case .photo: "Photo"
        case .routine: "Plan a session"
        case .session: "Empty session"
        case .run: "Run"
        case .goal: "Goals"
        case .ask: "Question"
        default: kind?.title ?? ""
        }
    }

    var detail: String {
        switch self {
        case .food: "Log what you ate"
        case .photo: "Log a meal from a photo"
        case .workout: "Log a workout you did"
        case .drink: "Log water, coffee or a shake"
        case .sleep: "Log last night"
        case .weight: "Log your weight"
        case .journal: "Tag the day, such as stress or sauna"
        case .routine: "Atlas picks exercises, sets and reps"
        case .session: "Start now and add exercises as you train"
        case .run: "Start a run with a timer"
        case .goal: "Open your goals"
        case .ask: "Ask about your own numbers"
        }
    }

    var symbol: String {
        switch self {
        case .photo: "camera"
        case .routine: "list.bullet.clipboard"
        case .session: "dumbbell"
        case .run: "figure.run"
        case .goal: "flag"
        case .ask: "questionmark"
        case .workout: "checkmark.circle"
        default: kind?.symbol ?? "circle"
        }
    }

    var role: DotRole {
        switch self {
        case .photo: .energy
        case .routine, .session, .run: .training
        case .goal: .goalStep
        case .ask: .hrv
        default: kind?.role ?? .goalStep
        }
    }

    /// Other words people type for it.
    private var others: [String] {
        switch self {
        case .food: ["meal", "eat", "breakfast", "lunch", "dinner", "snack"]
        case .photo: ["camera", "picture"]
        case .workout: ["log", "training", "climb", "swim"]
        case .drink: ["water", "coffee", "caffeine"]
        case .sleep: ["night"]
        case .weight: ["weigh"]
        case .journal: ["tag", "note"]
        case .routine: ["plan", "build", "template"]
        case .session: ["start", "lift", "gym", "empty"]
        case .run: ["jog"]
        case .goal: ["target"]
        case .ask: ["question", "help"]
        }
    }

    /// The commands for a text that starts with a slash. Nil for any other text. The word itself comes before the other words for it.
    static func matches(_ text: String) -> [ChatCommand]? {
        guard text.hasPrefix("/") else { return nil }
        let typed = text.dropFirst().lowercased()
        guard !typed.contains(where: \.isWhitespace) else { return nil }
        return allCases.filter { $0.rawValue.hasPrefix(typed) } + allCases.filter { command in !command.rawValue.hasPrefix(typed) && command.others.contains { $0.hasPrefix(typed) } }
    }

    /// "/food two eggs" is a command with its text. Nil when the first word isn't one.
    static func split(_ text: String) -> (command: ChatCommand, rest: String)? {
        guard text.hasPrefix("/"), let gap = text.firstIndex(where: \.isWhitespace) else { return nil }
        let word = text[text.index(after: text.startIndex)..<gap].lowercased()
        guard let command = allCases.first(where: { $0.rawValue == word || $0.others.contains(word) }) else { return nil }
        return (command, text[gap...].trimmingCharacters(in: .whitespacesAndNewlines))
    }
}

/// The commands that fit what was typed so far, above the field.
struct CommandList: View {
    let commands: [ChatCommand]
    let pick: (ChatCommand) -> Void
    @ScaledMetric private var row = 52.0

    var body: some View {
        if commands.isEmpty {
            Text("No command starts like that. Try /food, /routine or /ask.").font(.subheadline).foregroundStyle(AtlasDesign.Ink.secondary).padding(.horizontal, AtlasDesign.Space.inset).padding(.top, AtlasDesign.Space.related)
        } else {
            ScrollView {
                VStack(spacing: 0) {
                    ForEach(commands) { command in
                        Button { pick(command) } label: {
                            HStack(spacing: AtlasDesign.Space.related) {
                                PartBadge(role: command.role, symbol: command.symbol, size: 32)
                                VStack(alignment: .leading, spacing: 0) {
                                    Text("/\(command.rawValue)").font(.body.weight(.medium))
                                    Text(command.detail).font(.footnote).foregroundStyle(AtlasDesign.Ink.secondary)
                                }
                                Spacer(minLength: 0)
                            }
                            .padding(.horizontal, AtlasDesign.Space.inset).frame(minHeight: row).contentShape(Rectangle())
                        }
                        .buttonStyle(PressStyle()).accessibilityElement(children: .combine).accessibilityIdentifier("ask.command.\(command.rawValue)")
                    }
                }
                .padding(.top, AtlasDesign.Space.tight)
            }
            .scrollBounceBehavior(.basedOnSize)
            // Half a row more shows that the list goes on.
            .frame(height: min(CGFloat(commands.count), 5.5) * row + AtlasDesign.Space.tight)
            .accessibilityIdentifier("ask.commands")
        }
    }
}
