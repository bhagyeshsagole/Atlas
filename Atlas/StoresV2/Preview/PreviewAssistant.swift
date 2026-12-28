#if DEBUG
import Foundation

/// Answers a few questions without a server, so Ask can be built and looked at in a preview. The tools and the stores are the real ones.
///
/// - "Why am I tired this week?" gives sentences with numbers.
/// - "3 eggs, coffee, slept badly" gives entries to check. The night has no hours yet.
/// - "What is my VO2 max?" has no data. "Give me a number" gives facts without sentences.
/// - "Is my squat going up?", "How are my goals?", "What did I do yesterday?" and "How far did I run?" are answered with one tool each.
/// - "How should I warm up?" is answered from general knowledge.
/// - "I have chest pain" is answered on the phone, and "offline", "busy" and "limit" fail.
extension AskStore {
    func usePreviewAssistant(delay: Duration = .milliseconds(700)) {
        send = { request in
            try? await Task.sleep(for: delay)
            return try Self.previewReply(to: request)
        }
        read = { request in
            try? await Task.sleep(for: delay)
            return try Self.previewEntries(for: request)
        }
        findExercises = { $0.map { _ in UUID() } }
    }

    /// The same entries for the same words. A line with "bench" is a workout, a photo and everything else is food.
    private static func previewEntries(for request: LogRequest) throws -> String {
        let text = request.text.components(separatedBy: "They wrote:\n").dropFirst().joined().lowercased()
        if request.system == RoutineReading.instructions {
            if text.contains("offline") { throw Failure.offline }
            if text.contains("shorter") { return #"{"title": "Short push day", "exercises": [{"name": "Bench Press", "muscle": "chest", "sets": 3, "reps": 6, "rest": 120}, {"name": "Overhead Press", "muscle": "shoulders", "sets": 3, "reps": 8, "rest": 90}]}"# }
            return """
            {"title": "Push day", "exercises": [{"name": "Medicine Ball Chest Pass", "muscle": "chest", "sets": 3, "reps": 5, "rest": 60}, {"name": "Bench Press", "muscle": "chest", "sets": 4, "reps": 6, "rest": 150},
            {"name": "Overhead Press", "muscle": "shoulders", "sets": 3, "reps": 8, "rest": 120}, {"name": "Chest Dip", "muscle": "chest", "sets": 3, "reps": 10, "rest": 90},
            {"name": "Lateral Raise", "muscle": "shoulders", "sets": 3, "reps": 15, "rest": 60}, {"name": "Triceps Pushdown", "muscle": "triceps", "sets": 3, "reps": 12, "rest": 60}]}
            """
        }
        let today = request.text.components(separatedBy: ", ").dropFirst().first.map { String($0.prefix(10)) } ?? ""
        if text.contains("offline") { throw Failure.offline }
        if text.contains("limit") { throw Failure.dailyLimit }
        if text.contains("nothing") { return #"{"entries": []}"# }
        if text.contains("bench") {
            let time = text.contains("min") ? #""minutes": 55,"# : ""
            return """
            {"entries": [{"kind": "workout", "date": "\(today)", "title": "Push day", "sport": "lifting", \(time) "exercises": [
            {"name": "Bench Press", "muscle": "chest", "sets": [{"count": 3, "reps": 8, "weight": 60, "unit": "kg"}]},
            {"name": "Overhead Press", "muscle": "shoulders", "sets": [{"count": 3, "reps": 6, "weight": 40, "unit": "kg", "rir": 2}]}]}]}
            """
        }
        return """
        {"entries": [{"kind": "food", "date": "\(today)", "name": "2 eggs", "calories": 143, "protein_g": 12.6, "carbs_g": 0.7, "fat_g": 9.5},
        {"kind": "food", "date": "\(today)", "name": "2 slices of toast", "calories": 160, "protein_g": 6, "carbs_g": 30, "fat_g": 2},
        {"kind": "caffeine", "date": "\(today)", "amount": 95}]}
        """
    }

    private static func previewReply(to request: AskRequest) throws -> AskReply {
        let last = request.messages.last?["content"], asked = request.messages.compactMap { $0["content"]?.text }
        let question = (asked.last { $0.hasPrefix("Today is") } ?? "").components(separatedBy: "\n\n").dropFirst().joined(separator: " ").lowercased()
        func says(_ text: String) -> AskReply { AskReply(content: [.object(["type": .string("text"), "text": .string(text)])], stopReason: "end_turn") }
        func calls(_ name: String, _ input: [String: JSONValue]) -> AskReply {
            AskReply(content: [.object(["type": .string("tool_use"), "id": .string("toolu_\(request.messages.count)"), "name": .string(name), "input": .object(input)])], stopReason: "tool_use")
        }
        if question.contains("offline") { throw Failure.offline }
        if question.contains("busy") { throw Failure.busy }
        if question.contains("limit") { throw Failure.dailyLimit }
        if question.contains("warm up") { return says("{general}Start with a few minutes of easy movement. Then do lighter sets of the lift itself, and add weight in steps until you reach your working weight.") }
        if question.contains("vo2") { return says("Atlas doesn't have your VO2 max. A watch that estimates it from outdoor runs would help.") }

        // "Today is Monday, {2026-12-14}."
        let today = asked.last { $0.hasPrefix("Today is") }.flatMap { $0.split(separator: "{").last?.prefix(10) }.map(String.init) ?? ""
        let results = last?.list?.first?["content"]?.text.flatMap { try? JSONDecoder().decode(JSONValue.self, from: Data($0.utf8)) }
        guard last?.list != nil else {
            if question.contains("number") { return asked.last?.hasPrefix("Today is") == true && request.messages.count % 2 == 1 ? calls("day", ["date": .string(today)]) : says("It was 12.") }
            if question.contains("going up") { return calls("exercise", ["name": .string("Back Squat"), "from": .string(Self.day(today, -90)), "to": .string(today)]) }
            if question.contains("goals") { return calls("goals", [:]) }
            if question.contains("yesterday") { return calls("day", ["date": .string(Self.day(today, -1))]) }
            if question.contains("how far") { return calls("query", ["metric": .string("run_distance"), "from": .string(String(today.prefix(8)) + "01"), "to": .string(today), "by": .string("total")]) }
            guard question.contains("egg") else { return calls("explain_change", ["metric": .string("sleep_hours"), "from": .string(Self.day(today, -6)), "to": .string(today)]) }
            func entry(_ values: [String: JSONValue]) -> JSONValue { .object(values.merging(["date": .string(today)]) { $1 }) }
            return calls("propose_entries", ["entries": .array([
                entry(["kind": .string("food"), "name": .string("3 eggs"), "calories": .int(215), "protein_g": .int(19), "carbs_g": .int(1), "fat_g": .int(14)]),
                entry(["kind": .string("caffeine"), "amount": .int(95), "unit": .string("mg")]), entry(["kind": .string("sleep")]),
            ])])
        }
        if question.contains("egg") { return says("Check these entries. How long did you sleep?") }
        if question.contains("number") { return says("It was 12.") }
        let ids = results?["facts"]?.list?.compactMap { $0["id"]?.text } ?? []
        if let id = ids.first {
            if question.contains("going up") { return says("You did this lift in {\(id)} sessions. Your heaviest set was {\(ids.dropFirst().first ?? id)}.") }
            if question.contains("goals") { return says("These are your goals. The first one stands at {\(id)}.") }
            if question.contains("yesterday") { return says("Yesterday you slept {\(id)}.") }
            if question.contains("how far") { return says("You covered {\(id)} this month.") }
        }
        guard ids.count >= 3 else { return says("Atlas doesn't have enough nights to compare yet.") }
        return says("You slept {\(ids[0])} a night this week. In the weeks before it was {\(ids[1])}. Both moved in the same days as your training, which doesn't prove that one caused the other.")
    }

    private static func day(_ text: String, _ days: Int) -> String {
        guard let stamp = DayStamp(text: text), let date = stamp.date(calendar: .current), let moved = Calendar.current.date(byAdding: .day, value: days, to: date) else { return text }
        return DayStamp(moved, calendar: .current).text
    }
}
#endif
