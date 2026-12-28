import Foundation
import Observation

/// One conversation as the page shows it. What the assistant thought or read isn't in it.
struct AskThread: Codable, Equatable, Identifiable, Sendable {
    let id: UUID
    var changed: Date
    var turns: [AskAnswer]
    /// It can hold numbers from WHOOP, which have to go when the connection ends.
    var readsStrap: Bool

    /// The first question names it.
    var title: String { turns.first?.question ?? "" }
}

/// Past conversations. They stay on this phone, outside its backup, until the person deletes them.
@MainActor @Observable
final class AskHistory {
    /// The newest first.
    private(set) var threads: [AskThread] = []
    /// False keeps new conversations only while they are open.
    private(set) var isOn: Bool

    static let most = 40, turns = 40

    @ObservationIgnored private let context: AthleteContext
    @ObservationIgnored private let cache: DiskCache<[AskThread]>
    @ObservationIgnored private var opening: Task<Void, Never>?
    @ObservationIgnored private var writing: Task<Void, Never>?

    init(_ context: AthleteContext) {
        self.context = context
        cache = DiskCache("conversations", context)
        isOn = context.setting("askKeepsHistory", true)
    }

    /// Reads the file once. A conversation from this start stays in front of its older copy.
    func load() async {
        if opening == nil {
            opening = Task {
                guard let saved = await cache.read() else { return }
                let here = Set(threads.map(\.id))
                threads = (threads + saved.value.filter { !here.contains($0.id) }).sorted { $0.changed > $1.changed }
            }
        }
        await opening?.value
    }

    func turn(on: Bool) {
        isOn = on
        context.set(on, "askKeepsHistory")
    }

    func keep(_ thread: AskThread) {
        guard isOn, !thread.turns.isEmpty else { return }
        var thread = thread
        thread.turns = thread.turns.suffix(Self.turns)
        threads = Array(([thread] + threads.filter { $0.id != thread.id }).prefix(Self.most))
        write()
    }

    func remove(_ id: UUID) {
        threads.removeAll { $0.id == id }
        write()
    }

    func removeAll(where isGone: (AskThread) -> Bool = { _ in true }) {
        threads.removeAll(where: isGone)
        write()
    }

    /// One after the other, so an older state can't land on a newer one. The file is read first, or its conversations would be lost.
    private func write() {
        let before = writing
        writing = Task {
            await before?.value
            await load()
            await cache.write(threads, at: context.now())
        }
    }

    /// For tests.
    func settle() async { await writing?.value }
}
