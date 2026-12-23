import Foundation

/// Weather at a crag, either read from a provider or noted by hand.
struct CragConditions: Codable, Equatable, Sendable {
    enum Friction: String, Codable, CaseIterable, Sendable { case poor, fair, good, great }
    var date: Date
    var place: String
    var celsius: Double?
    /// In percent.
    var humidity: Double?
    var windKph: Double?
    var rainedWithinADay: Bool?
    var friction: Friction?
    var isManual = true
    /// The place the map found for the name. Show it, so a wrong match is easy to see.
    var found: String?
    /// Has to be on screen wherever a provider's numbers are.
    var credit: WeatherCredit?

    /// What Atlas may keep. Apple allows its weather on screen and forbids storing it, so a note from a reading holds only what the athlete added.
    var note: CragConditions { isManual ? self : CragConditions(date: date, place: place, friction: friction) }
}

extension CragConditions {
    /// The hour that holds the date, and rain from the 24 hours before. Nil when no hour covers the date.
    init?(place: String, found: String?, date: Date, hours: [CragHour], credit: WeatherCredit?) {
        guard let hour = hours.last(where: { $0.date <= date && date < $0.date.addingTimeInterval(3_600) }) else { return nil }
        let day = hours.filter { $0.date > date.addingTimeInterval(-86_400 - 3_600) && $0.date <= date }
        self.init(date: date, place: place, celsius: hour.celsius, humidity: hour.humidity, windKph: hour.windKph,
                  // Below 0.2 mm in an hour is a trace. With missing hours, dry is unknown.
                  rainedWithinADay: day.contains { $0.rainMm >= 0.2 } ? true : day.count >= 24 ? false : nil,
                  isManual: false, found: found, credit: credit)
    }
}

struct CragHour: Equatable, Sendable {
    let date: Date
    let celsius: Double
    let humidity: Double
    let windKph: Double
    let rainMm: Double
}

/// The mark and the legal link a weather provider asks for.
struct WeatherCredit: Codable, Equatable, Sendable {
    let name: String
    let legalPage: URL
    let markForLight: URL
    let markForDark: URL
}

protocol CragWeatherSource: Sendable {
    /// Throws `unreadable` when the map has no such place, and `needsSetup` until the owner turns the provider on.
    func conditions(at place: String, on date: Date) async throws -> CragConditions
}

struct NoCragWeather: CragWeatherSource {
    func conditions(at place: String, on date: Date) async throws -> CragConditions { throw Problem.needsSetup("Weather provider") }
}
