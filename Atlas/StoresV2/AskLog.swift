import Foundation

/// One message to Atlas: words, a photo, or both.
struct AskMessage: Equatable, Sendable {
    var text: String
    /// The kind the person picked before writing.
    var kind: LogKind?
    /// A small JPEG.
    var photo: Data?
    /// They want a session planned.
    var isRoutine = false
}

/// One request that turns a message into entries. It names no tool set, so the server only passes it on.
struct LogRequest: Encodable, Sendable {
    var model = ClaudeModel.quick
    /// With the thinking. A long workout needs about half of it.
    var maxTokens = 4_000
    var effort = "low"
    var system = LogReading.instructions
    let text: String
    var photo: Data?

    private enum CodingKeys: String, CodingKey { case model, maxTokens = "max_tokens", output = "output_config", system, messages }

    func encode(to encoder: any Encoder) throws {
        var values = encoder.container(keyedBy: CodingKeys.self)
        try values.encode(model, forKey: .model)
        try values.encode(maxTokens, forKey: .maxTokens)
        try values.encode(["effort": effort], forKey: .output)
        try values.encode(system, forKey: .system)
        var blocks: [JSONValue] = []
        if let photo { blocks.append(.object(["type": .string("image"), "source": .object(["type": .string("base64"), "media_type": .string("image/jpeg"), "data": .string(photo.base64EncodedString())])])) }
        blocks.append(.object(["type": .string("text"), "text": .string(text)]))
        try values.encode([JSONValue.object(["role": .string("user"), "content": .array(blocks)])], forKey: .messages)
    }
}

extension AskEntry {
    var kind: LogKind {
        switch what { case .food: .food; case .drink: .drink; case .weight: .weight; case .night: .sleep; case .tag: .journal; case .workout: .workout }
    }
}

extension AskWorkout {
    /// Nil while something is missing, or an exercise has no match.
    func session(id: UUID, end: Date) -> FinishedSession? {
        guard gap == nil, let seconds, lifts.allSatisfy({ $0.exercise != nil }) else { return nil }
        let start = end.addingTimeInterval(-Double(seconds))
        // The log has no field for the distance of a swim or a ride, so the title carries it.
        let needsDistance = [.swimming, .cycling].contains(discipline) && !title.contains(where: \.isNumber)
        let named = needsDistance ? meters.map { "\(title) \($0 < 5_000 ? "\(Int($0.rounded())) m" : "\(($0 / 100).rounded() / 10) km")" } ?? title : title
        var session = FinishedSession(id: id, discipline: discipline, title: named, start: start, end: end, seconds: seconds)
        session.meters = meters
        session.sets = lifts.flatMap { lift in
            lift.sets.map { set in
                .init(set: StrengthSet(id: set.id, workout: id, exercise: lift.exercise ?? id, date: start, kg: set.kg ?? 0, reps: set.reps ?? 0, rir: set.rir, load: set.kg == nil ? .bodyweight : .external, seconds: set.seconds))
            }
        }
        session.climbs = climbs.flatMap { climb in (0..<max(climb.count, 1)).map { _ in ClimbEntry(id: UUID(), session: id, date: end, scale: climb.scale, grade: climb.grade, outcome: climb.outcome, attempts: 1) } }
        return session
    }
}

extension AskStore {
    // MARK: - Writing to Atlas

    /// Takes everything that is typed or photographed. An entry that a rule understands stays on the phone. Other entries go to the reader, and questions to the assistant.
    func say(_ message: AskMessage) {
        var message = message
        message.text = String(message.text.trimmingCharacters(in: .whitespacesAndNewlines).prefix(2_000))
        guard !message.text.isEmpty || message.photo != nil || message.isRoutine, !isWorking else { return }
        pending = message
        moveOn()
        if let topic = AskCare(in: message.text) { state = .care(topic); return }
        if message.photo == nil, let entry = quick(message.text, message.kind) { finish(AskAnswer(question: message.text, pieces: [], facts: [], entries: [entry])); return }
        let current = message.isRoutine || RoutineReading.changes(message.text) ? openRoutine : nil
        let wantsRoutine = message.photo == nil && message.kind == nil && (message.isRoutine || current != nil || RoutineReading.wants(message.text))
        guard askingAllowed != nil else { state = .needsConsent; return }
        if wantsRoutine {
            (state, isLogging, isPlanning) = (.working(nil), false, true)
            running = Task { await plan(message, current: current) }
        } else if message.kind != nil || message.photo != nil || LogKind.isEntry(message.text) {
            (state, isLogging) = (.working(nil), true)
            running = Task { await log(message) }
        } else {
            begin(String(message.text.prefix(600)))
        }
    }

    /// Sends the last message again, after a failure or after the person agreed.
    func sayAgain() { if let pending { say(pending) } }

    /// Exercises by how often the person does them, then the rest.
    var exercises: [(id: UUID, name: String)] {
        let history = stores.history.current
        let done = history.log.points.map { ($0.0, $0.1.count) }.sorted { ($0.1, $1.0.uuidString) > ($1.1, $0.0.uuidString) }.compactMap { id, _ in history.exercises[id].map { (id: id, name: $0.name) } }
        let known = Set(done.map(\.id))
        return done + history.exercises.values.filter { !known.contains($0.id) }.sorted { $0.name < $1.name }.map { (id: $0.id, name: $0.name) }
    }

    private func quick(_ text: String, _ kind: LogKind?) -> AskEntry? {
        LogReading.quick(text, kind: kind, exercises: exercises, unit: stores.strength.unit, miles: miles(), now: context.now(), calendar: context.calendar)
    }

    // MARK: - Planning a session

    /// The session at the end of the conversation, while it can still change.
    private var openRoutine: RoutinePlan? { turns.last.flatMap { $0.template == nil ? $0.routine : nil } }

    /// Asks for a session, or for a change to the one on the page.
    func plan(_ message: AskMessage, current: RoutinePlan?) async {
        (state, isLogging, isPlanning) = (.working(nil), false, true)
        do {
            let plan = try await routine(message.text, current: current)
            guard !Task.isCancelled else { return }
            var answer = AskAnswer(question: message.text.isEmpty ? "A session for today" : message.text, pieces: [], facts: [])
            answer.routine = plan
            if answer.routine == nil { answer.missing = [.noRoutine] }
            finish(answer)
        } catch {
            guard !Task.isCancelled else { return }
            (state, isPlanning) = (.failed(error as? Failure ?? .unavailable), false)
        }
    }

    /// The request itself, for every page that plans a session. Nil when no session came back.
    func routine(_ text: String, current: RoutinePlan? = nil) async throws -> RoutinePlan? {
        let strength = stores.strength
        let context = RoutineReading.Context(exercises: exercises.prefix(25).map(\.name), week: strength.muscles.value ?? [], equipment: strength.gyms.isEmpty ? nil : strength.gym.equipment)
        let reply = try await read(LogRequest(model: ClaudeModel.coach, system: RoutineReading.instructions, text: RoutineReading.message(String(text.trimmed.prefix(2_000)), current: current, context: context)))
        return RoutineReading.plan(in: reply)
    }

    /// Exercises and sets from what someone says between two sets. The phone reads what it can. Nil when it needs the reader, which has to be allowed first.
    func liftsOnPhone(_ text: String) -> [AskWorkout.Lift]? {
        let lines = text.replacing(#/\s*(?:[;\n]|,(?!\d)|\.(?:\s|$)|\b(?:and then|then|and)\b)\s*/#.ignoresCase(), with: { _ in "\n" })
        let parts = lines.split(separator: "\n").map { String($0).trimmed }.filter { !$0.isEmpty }
        let own = exercises, unit = stores.strength.unit, found = parts.compactMap { LogReading.lift($0, exercises: own, unit: unit) }
        return found.isEmpty || found.count < parts.count ? nil : found
    }

    /// The same through the reader.
    func lifts(_ text: String) async throws -> [AskWorkout.Lift] {
        let data = AskData(now: context.now(), calendar: context.calendar)
        let message = LogReading.message(String(text.prefix(2_000)), kind: .workout, exercises: exercises.prefix(40).map(\.name), now: data.now, calendar: data.calendar, mass: stores.strength.unit, miles: miles())
        guard let reading = LogReading.entries(in: try await read(LogRequest(text: message)), data) else { throw Failure.unavailable }
        return reading.entries.flatMap { entry -> [AskWorkout.Lift] in
            guard case .workout(let workout) = entry.what else { return [] }
            return matched(workout).lifts
        }
    }

    /// Changes the session of an answer, for example one set more.
    func change(_ plan: RoutinePlan, in id: UUID) { edit { if $0.id == id { $0.routine = plan } } }

    /// Notes that the session was saved as a routine.
    func markSaved(_ template: UUID, in id: UUID) { edit { if $0.id == id { $0.template = template } } }

    /// Asks for entries and checks what comes back.
    func log(_ message: AskMessage) async {
        (state, isLogging) = (.working(nil), true)
        let data = AskData(now: context.now(), calendar: context.calendar)
        let text = LogReading.message(message.text, kind: message.kind, hasPhoto: message.photo != nil, exercises: exercises.prefix(40).map(\.name), now: data.now, calendar: data.calendar, mass: stores.strength.unit, miles: miles())
        do {
            let reply = try await read(LogRequest(text: text, photo: message.photo))
            guard !Task.isCancelled else { return }
            guard var reading = LogReading.entries(in: reply, data) else { throw Failure.unavailable }
            // Without a kind the sentence may have been a question after all.
            if reading.entries.isEmpty, message.kind == nil, message.photo == nil, !message.text.isEmpty { begin(String(message.text.prefix(600))); return }
            for index in reading.entries.indices { if case .workout(let workout) = reading.entries[index].what { reading.entries[index].what = .workout(matched(workout)) } }
            var answer = AskAnswer(question: message.text, pieces: [], facts: [], entries: reading.entries)
            if reading.entries.isEmpty { answer.missing = [.nothingToLog(message.kind)] }
            else if reading.dropped > 0 { answer.missing = [.partOfLog] }
            if let photo = message.photo { photos[answer.id] = photo }
            finish(answer)
        } catch {
            guard !Task.isCancelled else { return }
            (state, isLogging) = (.failed(error as? Failure ?? .unavailable), false)
        }
    }

    // MARK: - Checking and saving

    /// Gives every lift the exercise that has its name on this phone.
    func matched(_ workout: AskWorkout) -> AskWorkout {
        guard workout.lifts.contains(where: { $0.exercise == nil }) else { return workout }
        var workout = workout
        let known = Dictionary(exercises.map { (ExerciseName.key($0.name), $0.id) }, uniquingKeysWith: { first, _ in first })
        for index in workout.lifts.indices where workout.lifts[index].exercise == nil { workout.lifts[index].exercise = known[ExerciseName.key(workout.lifts[index].name)] }
        return workout
    }

    /// Saves entries, and first finds or makes the exercises that this phone doesn't know. Only that needs a connection.
    func confirm(_ entries: [AskEntry]) async throws {
        var entries = entries, hasNew = false
        for index in entries.indices where !saved.contains(entries[index].id) {
            guard case .workout(let found) = entries[index].what else { continue }
            var workout = matched(found)
            let open = workout.lifts.indices.filter { workout.lifts[$0].exercise == nil }
            if !open.isEmpty {
                let ids = try await findExercises(open.map { (workout.lifts[$0].name, workout.lifts[$0].muscle) })
                guard ids.count == open.count else { throw Failure.unavailable }
                for (place, id) in zip(open, ids) { workout.lifts[place].exercise = id }
                hasNew = true
            }
            entries[index].what = .workout(workout)
            change(entries[index])
        }
        save(entries)
        guard entries.allSatisfy({ saved.contains($0.id) || $0.isOpen }) else { throw Failure.unavailable }
        // The names of new exercises come with the next answer of the server.
        if hasNew { await stores.history.load(force: true) }
    }

    /// Replaces an entry that isn't saved yet.
    func change(_ entry: AskEntry) { edit { answer in answer.entries = answer.entries.map { $0.id == entry.id && !saved.contains($0.id) ? entry : $0 } } }

    /// Takes an entry off the page. A message whose last entry is gone goes with it.
    func drop(_ id: UUID) {
        edit { answer in answer.entries.removeAll { $0.id == id && !saved.contains(id) } }
        let count = turns.count
        earlier.removeAll(where: \.isBlank)
        if case .answered(let answer) = state, answer.isBlank { state = earlier.popLast().map(State.answered) ?? .idle }
        guard turns.count != count else { return }
        pending = nil
        if turns.isEmpty { past.remove(thread) } else { keep() }
    }

    /// An entry from a button, such as a glass of water. The tap was the confirmation, so it is saved at once.
    func add(_ what: AskEntry.What, named name: String, meal: String? = nil) {
        guard !isWorking else { return }
        var entry = AskEntry(what: what, day: context.calendar.startOfDay(for: context.now()))
        entry.meal = meal
        pending = nil
        finish(AskAnswer(question: name, pieces: [], facts: [], entries: [entry]))
        save([entry])
    }

    /// Meals the person eats often at this time of day, then the rest. One with a missing number can't be logged again without making it up.
    func usualMeals(_ limit: Int) -> [MealMemory.Item] {
        let now = context.now(), memory = stores.fuel.memory
        let here = memory.frequent(for: Self.mealType(at: now, calendar: context.calendar), now: now, limit: limit), known = Set(here.map { $0.item.name.lowercased() })
        return (here + memory.frequent(now: now, limit: limit + here.count).filter { !known.contains($0.item.name.lowercased()) }).map(\.item).filter { $0.proteinG != nil && $0.carbsG != nil && $0.fatG != nil }.prefix(limit).map(\.self)
    }

    /// The same meal again, with its own numbers.
    func repeatMeal(_ meal: MealMemory.Item) {
        guard let kcal = meal.kcal, let protein = meal.proteinG, let carbs = meal.carbsG, let fat = meal.fatG else { return }
        add(.food(name: meal.name, kcal: Double(kcal), proteinG: protein, carbsG: carbs, fatG: fat), named: meal.name)
    }

    /// Notes in the answers what was saved, so that the history shows it later.
    func mark() {
        edit { answer in
            let done = Set(answer.entries.map(\.id).filter(saved.contains))
            answer.saved = done.isEmpty ? nil : done
        }
    }

    /// Takes a saved entry out of the log again. A weigh-in has replaced the older one of its day, so it can only be corrected.
    func undo(_ entry: AskEntry) async throws {
        do {
            switch entry.what {
            case .food:
                try await stores.fuel.remove(meal: entry.id)
                await forgetMeal(entry.id)
            case .drink: if let drink = stores.fuel.drinks.first(where: { $0.id == entry.id }) { try await stores.fuel.remove(drink) }
            case .night: stores.recovery.removeNight(on: entry.day)
            case .tag(let tag): try await stores.journal.remove(tag, on: entry.day)
            case .workout: try await removeWorkout(entry.id)
            case .weight: return
            }
        } catch { throw Failure(error) }
        saved.remove(entry.id)
        mark()
    }

    /// Every time the page opens it starts with the log tiles. A question that is running and entries that wait for a tap keep their place.
    func startFreshIfDone() {
        guard case .answered(let answer) = state, answer.entries.allSatisfy({ saved.contains($0.id) }) else { return }
        startOver()
    }

    private func edit(_ change: (inout AskAnswer) -> Void) {
        let before = turns
        for index in earlier.indices { change(&earlier[index]) }
        if case .answered(var answer) = state { change(&answer); state = .answered(answer) }
        if turns != before { keep() }
    }

    // MARK: - WHOOP

    /// Ends the conversation and deletes the ones that can hold numbers from WHOOP.
    func forgetStrap() {
        startOver()
        Task {
            await past.load()
            past.removeAll { $0.readsStrap }
        }
    }
}

private extension AskAnswer {
    var isBlank: Bool { entries.isEmpty && pieces.isEmpty && facts.isEmpty && missing.isEmpty && routine == nil }
}

extension AskEntry {
    /// Something has to be answered before it can be saved.
    var isOpen: Bool {
        switch what { case .night(nil): true; case .workout(let workout): workout.gap != nil; default: false }
    }
}
