import CoreLocation
import MapKit
import WeatherKit

/// Reads a crag's weather from Apple Weather. It looks the place up by name, so it needs no location permission.
/// It works once WeatherKit is turned on for the app in Xcode and in the developer account.
struct AppleCragWeather: CragWeatherSource {
    func conditions(at place: String, on date: Date) async throws -> CragConditions {
        do {
            let (name, location) = try await find(place)
            async let forecast = WeatherService.shared.weather(for: location, including: .hourly(startDate: date.addingTimeInterval(-86_400 - 3_600), endDate: date.addingTimeInterval(3_600)))
            async let attribution = WeatherService.shared.attribution
            let hours = try await forecast.map {
                CragHour(date: $0.date, celsius: $0.temperature.converted(to: .celsius).value, humidity: $0.humidity * 100,
                         windKph: $0.wind.speed.converted(to: .kilometersPerHour).value, rainMm: $0.precipitationAmount.converted(to: .millimeters).value)
            }
            let credit = try await WeatherCredit(name: attribution.serviceName, legalPage: attribution.legalPageURL,
                                                 markForLight: attribution.combinedMarkLightURL, markForDark: attribution.combinedMarkDarkURL)
            guard let conditions = CragConditions(place: place, found: name, date: date, hours: hours, credit: credit) else { throw Problem.unreadable }
            return conditions
        } catch { throw Self.problem(error) }
    }

    @MainActor private func find(_ place: String) async throws -> (String?, CLLocation) {
        let request = MKLocalSearch.Request()
        request.naturalLanguageQuery = place
        request.resultTypes = [.pointOfInterest, .physicalFeature, .address]
        guard let item = try await MKLocalSearch(request: request).start().mapItems.first else { throw Problem.unreadable }
        return (item.name, item.location)
    }

    static func problem(_ error: any Error) -> any Error {
        if case WeatherError.permissionDenied = error { return Problem.needsSetup("Apple Weather") }
        // Without the capability, WeatherKit fails while it signs the request.
        if (error as NSError).domain.contains("WDSJWTAuthenticator") { return Problem.needsSetup("Apple Weather") }
        guard let error = error as? MKError else { return error }
        return switch error.code {
        case .placemarkNotFound: Problem.unreadable
        case .serverFailure, .loadingThrottled: Problem.tryLater
        default: error
        }
    }
}
