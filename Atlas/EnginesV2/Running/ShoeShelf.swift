import Foundation

/// A retired pair with what it did. Newest retirement first.
struct ShoeStory: Equatable, Identifiable, Sendable {
    let shoe: Shoe
    let km: Double
    let runs: Int
    let firstRun: Date?
    /// The best measured run in this pair by VDOT, because a fast mile and a fast marathon are both good runs.
    let bestRun: RunRecord?
    let pricePerKm: Double?
    var id: UUID { shoe.id }

    static func hallOfFame(_ shoes: [Shoe], runs: [RunRecord]) -> [ShoeStory] {
        shoes.filter { $0.retiredOn != nil }.map { shoe in
            let mine = runs.filter { $0.shoe == shoe.id }
            let km = shoe.startKm + mine.map(\.meters).reduce(0, +) / 1_000
            let best = mine.filter(\.isMeasured).compactMap { run in VDOT(meters: run.meters, seconds: run.seconds).map { (run, $0.value) } }.max { $0.1 < $1.1 }?.0
            return ShoeStory(shoe: shoe, km: km, runs: mine.count, firstRun: mine.map(\.date).min(), bestRun: best,
                             pricePerKm: shoe.price.flatMap { km > 0 ? $0 / km : nil })
        }.sorted { ($0.shoe.retiredOn ?? .distantPast) > ($1.shoe.retiredOn ?? .distantPast) }
    }
}
