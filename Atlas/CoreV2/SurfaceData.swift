import CoreSpotlight
import Foundation

// What widgets, the Lock Screen, Spotlight and quick actions read from the stores.

extension QuickAction {
    /// The link that does this. Nil for a sport that has no start screen yet.
    var url: URL? {
        switch self {
        case .resume: URL(string: "atlas://workout/resume")
        case .start(let discipline):
            switch discipline {
            case .lifting: URL(string: "atlas://workout/start?type=lift")
            case .bouldering, .ropeClimbing: URL(string: "atlas://workout/start?type=climb")
            case .running: URL(string: "atlas://workout/start?type=run")
            default: nil
            }
        case .logMeal: URL(string: "atlas://nutrition/log")
        case .logWater: Route.Feature.log(.water).url
        case .logCaffeine: Route.Feature.log(.caffeine).url
        case .logWeight: Route.Feature.logWeight.url
        case .journal: Route.Feature.journal.url
        case .checklist(let id): Route.Feature.checklist(id).url
        case .hangTimer: Route.Feature.hangboard.url
        }
    }
}

extension IntervalClock {
    /// The current hang or rest for the Lock Screen. Nil when the plan is over.
    func timer(at now: Date) -> SessionTimer? {
        moment(at: now).map { moment in
            let kind: SessionTimer.Kind = switch moment.phase.kind {
            case .prepare: .prepare
            case .work: .work
            case .rest, .setRest: .rest
            }
            return SessionTimer(kind: kind, startedAt: moment.endsAt.addingTimeInterval(-Double(moment.phase.seconds)), endsAt: moment.endsAt,
                                set: moment.phase.set, sets: plan.sets, paused: moment.isPaused ? moment.remaining : nil)
        }
    }
}

extension AthleteStores {
    /// The day in a few numbers. Nil until something has loaded, so a widget keeps what it had.
    func glance(inSession: Bool = false, at now: Date = .now) -> AthleteGlance? {
        guard recovery.lastLoaded != nil || fuel.lastLoaded != nil else { return nil }
        var glance = AthleteGlance(asOf: now)
        if let shape = days.today.value, Calendar.current.isDate(shape.day, inSameDayAs: now) {
            let response = days.body.value
            glance.day = .init(corners: shape.corners.map { .init(name: $0.kind.rawValue, share: $0.value, isDone: $0.isDone, isOver: $0.isOver) },
                               signs: response.map { $0.isSick ? [] : $0.parts.map { .init(name: $0.sign.rawValue, share: $0.position) } } ?? [], isComplete: shape.isComplete)
        }
        glance.recovery = recovery.score.value.map { .init(score: $0.score, band: $0.band.rawValue, confidence: $0.confidence.rawValue) }
        if case .insufficientData(let days, let required) = recovery.score { glance.recoveryDaysToGo = max(1, required - days) }
        glance.sleepDebtHours = recovery.sleep.value?.debtHours
        glance.bedtime = today.bedtime
        glance.load = history.load.value?.change.rawValue
        glance.race = endurance.nextRace.map { .init(id: $0.race.id, name: $0.race.name, day: $0.race.day, priority: $0.race.priority.rawValue) }
        let hasDrink = fuel.drinks.contains { Calendar.current.isDate($0.date, inSameDayAs: now) }
        glance.waterMl = hasDrink ? fuel.total(.water) : nil
        glance.caffeineMg = fuel.caffeine(at: now)?.mg
        // Gym and rock grades stay apart, so this is the hardest where the athlete climbed last.
        if let last = history.current.climbs.filter(\.outcome.isSend).max(by: { $0.date < $1.date }) {
            glance.hardestClimb = climbing.pyramid(last.scale.isBouldering ? climbing.boulderScale : climbing.ropeScale, place: last.place).value?.hardest
            glance.climbPlace = last.place?.rawValue
        }
        glance.streakWeeks = history.current.workouts.isEmpty ? nil : recovery.streak
        glance.muscles = (strength.muscles.value ?? []).sorted { $0.sets > $1.sets }.prefix(6).map { .init(name: $0.muscle, sets: $0.sets, rested: $0.rested) }
        glance.actions = today.quickActions(inSession: inSession).compactMap(\.url)
        glance.colors = preferences.colors.rawValue
        glance.background = preferences.background?.rawValue
        return glance
    }

    /// Climbing projects and races for Spotlight. The ID of each item is its link in Atlas.
    var searchItems: [CSSearchableItem] {
        func item(_ place: Route.Feature, _ title: String, _ detail: String?) -> CSSearchableItem {
            let attributes = CSSearchableItemAttributeSet(contentType: .content)
            attributes.title = title
            attributes.contentDescription = detail
            return CSSearchableItem(uniqueIdentifier: place.url.absoluteString, domainIdentifier: "athlete", attributeSet: attributes)
        }
        let projects = climbing.projects.filter { !$0.project.archived }.map { item(.project($0.project.id), $0.project.name, [$0.project.grade, $0.project.location].compactMap(\.self).joined(separator: ", ")) }
        let races = endurance.races.map { item(.race($0.id), $0.name, [$0.day.formatted(date: .long, time: .omitted), $0.place].compactMap(\.self).joined(separator: ", ")) }
        return projects + races
    }
}
