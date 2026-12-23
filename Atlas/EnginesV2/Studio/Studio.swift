import Foundation

enum StudioFormat: String, Codable, CaseIterable, Identifiable, Sendable {
    case story, portrait, square
    var id: Self { self }
    /// Pixels.
    var size: (width: Int, height: Int) {
        switch self {
        case .story: (1_080, 1_920)
        case .portrait: (1_080, 1_350)
        case .square: (1_080, 1_080)
        }
    }

    /// Share of the height at the top and bottom that other apps cover with their own controls in a story.
    var safeInset: Double { self == .story ? 0.13 : 0.04 }
}

/// A number that can go on a picture. Each has one source in Atlas and a rule for who may see it.
enum StudioStat: String, Codable, CaseIterable, Identifiable, Sendable {
    case duration, volume, sets, topSet, oneRepMax, records
    case distance, pace, elevation, splits, averageHeartRate
    case sends, hardestSend, pyramid, tries, highPoint
    case swimDistance, swimPace, swolf, criticalSpeed
    case swimLeg, transitionOne, bikeLeg, transitionTwo, runLeg, raceTotal
    case bodyweight, restingHeartRate, sleep, recovery
    case place, song, shoes, gear, streak, comparison, date
    var id: Self { self }

    /// Health details are left out unless the athlete turns each one on.
    var privacy: PrivacyShield.Rule? {
        switch self {
        case .bodyweight: .bodyweight
        case .restingHeartRate, .sleep, .recovery, .averageHeartRate: .health
        case .place: .place
        default: nil
        }
    }
}

/// What must stay off a shared picture. Everything is hidden until the athlete changes it.
struct PrivacyShield: Codable, Equatable, Sendable {
    enum Rule: String, Codable, CaseIterable, Sendable { case routeEnds, bodyweight, health, place }

    var hidden: Set<Rule> = Set(Rule.allCases)
    /// Meters taken off each end of a route, and off anything near a private place.
    var radius: Double = 400

    func allows(_ stat: StudioStat) -> Bool { stat.privacy.map { !hidden.contains($0) } ?? true }

    /// Removes the start and the end of a route, and every stretch near a private place. A route that is mostly private
    /// gives nothing, because a short piece would point at the door.
    func route(_ points: [GeoPoint], home: [GeoPoint] = []) -> [[GeoPoint]] {
        let clean = points.filter(\.isValid)
        guard hidden.contains(.routeEnds) else { return clean.count > 1 ? [clean] : [] }
        guard let first = clean.first, let last = clean.last else { return [] }
        let secret = [first, last] + home
        var parts: [[GeoPoint]] = [[]]
        for point in clean {
            if secret.contains(where: { $0.distance(to: point) < radius }) {
                if parts.last?.isEmpty == false { parts.append([]) }
            } else {
                parts[parts.count - 1].append(point)
            }
        }
        let open = parts.filter { $0.count > 1 }
        return Double(open.map(\.count).reduce(0, +)) >= Double(clean.count) * 0.2 ? open : []
    }
}

struct GeoPoint: Codable, Equatable, Sendable {
    let latitude: Double
    let longitude: Double
    var isValid: Bool { abs(latitude) <= 90 && abs(longitude) <= 180 && !(latitude == 0 && longitude == 0) }

    /// Meters on a sphere.
    func distance(to other: GeoPoint) -> Double {
        let r = Double.pi / 180
        let a = pow(sin((other.latitude - latitude) * r / 2), 2) + cos(latitude * r) * cos(other.latitude * r) * pow(sin((other.longitude - longitude) * r / 2), 2)
        return 2 * 6_371_000 * asin(min(1, a.squareRoot()))
    }

    /// Points in a square from 0 to 1, with the shape kept and north at the top. No coordinates survive in the picture.
    static func shape(_ parts: [[GeoPoint]]) -> [[(x: Double, y: Double)]] {
        let all = parts.flatMap { $0 }
        guard let south = all.map(\.latitude).min(), let north = all.map(\.latitude).max(),
              let west = all.map(\.longitude).min(), let east = all.map(\.longitude).max() else { return [] }
        let squeeze = cos((south + north) / 2 * .pi / 180)
        let width = (east - west) * squeeze, height = north - south, side = max(width, height, 1e-9)
        return parts.map { $0.map { point in
            ((point.longitude - west) * squeeze / side + (1 - width / side) / 2, (north - point.latitude) / side + (1 - height / side) / 2)
        } }
    }
}

/// One thing on a picture. Positions are shares of the canvas, so a project works in every format.
struct OverlayLayer: Codable, Equatable, Identifiable, Sendable {
    enum Content: Codable, Equatable, Sendable {
        case stat(StudioStat)
        case text(String)
        case routeShape, splitChart, pyramid, gearCard, atlasRing
        /// A sticker or photo in the project's own folder.
        case image(String)
    }

    /// In front of the athlete or between the athlete and the background.
    enum Depth: String, Codable, Sendable { case behindSubject, front }

    var id = UUID()
    var content: Content
    var x = 0.5
    var y = 0.5
    var scale = 1.0
    var degrees = 0.0
    var depth = Depth.front
    var isHidden = false
    /// Names a style that the interface owns.
    var style = "plain"

    /// Keeps the center on the canvas and the size readable.
    func clamped() -> OverlayLayer {
        var layer = self
        layer.x = min(max(x, 0), 1)
        layer.y = min(max(y, 0), 1)
        layer.scale = min(max(scale, 0.2), 5)
        layer.degrees = degrees.truncatingRemainder(dividingBy: 360)
        return layer
    }
}

struct StoryTemplate: Codable, Equatable, Identifiable, Sendable {
    enum Kind: String, Codable, CaseIterable, Sendable { case strength, climbing, running, swimming, triathlon, gear, totals, wrapped, comparison }
    let id: String
    let name: String
    let kind: Kind
    let layers: [OverlayLayer]
    /// Without these the template would have holes, so it isn't offered.
    let needs: Set<StudioStat>

    static let all: [StoryTemplate] = [
        template("strength.top", "Top set", .strength, [.topSet, .volume, .duration], needs: [.topSet]),
        template("strength.record", "Record", .strength, [.oneRepMax, .topSet, .records], needs: [.oneRepMax]),
        template("climb.pyramid", "Pyramid", .climbing, [.hardestSend, .sends], needs: [.sends], extra: .pyramid),
        template("climb.project", "Project", .climbing, [.hardestSend, .tries, .highPoint], needs: [.tries]),
        template("run.route", "Route", .running, [.distance, .pace, .duration], needs: [.distance], extra: .routeShape),
        template("run.splits", "Splits", .running, [.distance, .pace, .elevation], needs: [.distance, .splits], extra: .splitChart),
        template("swim.session", "Swim", .swimming, [.swimDistance, .swimPace, .swolf], needs: [.swimDistance]),
        template("swim.test", "Swim test", .swimming, [.criticalSpeed, .swimDistance], needs: [.criticalSpeed]),
        template("tri.race", "Race splits", .triathlon, [.raceTotal, .swimLeg, .transitionOne, .bikeLeg, .transitionTwo, .runLeg], needs: [.raceTotal, .swimLeg, .bikeLeg, .runLeg]),
        template("gear.card", "Kit", .gear, [.shoes, .gear, .distance], needs: [.shoes], extra: .gearCard),
        template("totals.week", "Totals", .totals, [.duration, .volume, .distance, .sends], needs: [.duration]),
        template("wrapped.cover", "Look back", .wrapped, [.duration, .records, .streak, .song], needs: [.duration]),
        template("compare.landmark", "Comparison", .comparison, [.comparison], needs: [.comparison]),
    ]

    private static func template(_ id: String, _ name: String, _ kind: Kind, _ stats: [StudioStat], needs: Set<StudioStat>, extra: OverlayLayer.Content? = nil) -> StoryTemplate {
        // IDs come from the position, so opening a template twice gives the same layers.
        func layer(_ index: Int, _ content: OverlayLayer.Content, _ x: Double, _ y: Double, _ scale: Double = 1) -> OverlayLayer {
            OverlayLayer(id: UUID(uuid: (0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, UInt8(index))), content: content, x: x, y: y, scale: scale)
        }
        var layers = stats.enumerated().map { index, stat in
            layer(index, .stat(stat), index == 0 ? 0.5 : 0.25 + 0.5 * Double((index - 1) % 2), index == 0 ? 0.66 : 0.74 + 0.06 * Double((index - 1) / 2), index == 0 ? 1.8 : 1)
        }
        if let extra { layers.append(layer(100, extra, 0.5, 0.38, 1.5)) }
        layers.append(layer(200, .atlasRing, 0.5, 0.16, 0.6))
        return StoryTemplate(id: id, name: name, kind: kind, layers: layers, needs: needs)
    }

    /// Templates that have all their numbers after the privacy settings are applied.
    static func available(for stats: Set<StudioStat>, shield: PrivacyShield) -> [StoryTemplate] {
        let open = stats.filter(shield.allows)
        return all.filter { $0.needs.isSubset(of: open) }
    }
}

/// A picture in progress. Changes can be undone.
struct StudioProject: Codable, Equatable, Identifiable, Sendable {
    var id = UUID()
    var workout: UUID?
    var template: String?
    var format = StudioFormat.story
    private(set) var layers: [OverlayLayer]
    var shield = PrivacyShield()
    /// File name in the project's folder.
    var photo: String?
    var usesCutout = false
    var updatedAt: Date

    private var undoStack: [[OverlayLayer]] = []
    private var redoStack: [[OverlayLayer]] = []
    private enum CodingKeys: String, CodingKey { case id, workout, template, format, layers, shield, photo, usesCutout, updatedAt }

    init(template: StoryTemplate?, workout: UUID? = nil, at now: Date) {
        layers = template?.layers ?? []
        self.template = template?.id
        self.workout = workout
        updatedAt = now
    }

    private mutating func change(_ now: Date, _ edit: (inout [OverlayLayer]) -> Void) {
        var next = layers
        edit(&next)
        guard next != layers else { return }
        undoStack = Array((undoStack + [layers]).suffix(50))
        redoStack = []
        layers = next
        updatedAt = now
    }

    mutating func add(_ layer: OverlayLayer, at now: Date) { change(now) { $0.append(layer.clamped()) } }
    mutating func remove(_ id: UUID, at now: Date) { change(now) { $0.removeAll { $0.id == id } } }
    mutating func update(_ layer: OverlayLayer, at now: Date) { change(now) { all in all.firstIndex { $0.id == layer.id }.map { all[$0] = layer.clamped() } } }
    /// Last is on top.
    mutating func move(_ id: UUID, to index: Int, at now: Date) {
        change(now) { all in
            guard let from = all.firstIndex(where: { $0.id == id }) else { return }
            let layer = all.remove(at: from)
            all.insert(layer, at: min(max(index, 0), all.count))
        }
    }

    var canUndo: Bool { !undoStack.isEmpty }
    var canRedo: Bool { !redoStack.isEmpty }
    mutating func undo() { if let last = undoStack.popLast() { redoStack.append(layers); layers = last } }
    mutating func redo() { if let next = redoStack.popLast() { undoStack.append(layers); layers = next } }

    /// The layers to draw, back to front. Hidden numbers and numbers without a value are gone and leave no placeholder.
    func visible(values: [StudioStat: String]) -> [OverlayLayer] {
        let shown = layers.filter { layer in
            guard !layer.isHidden else { return false }
            guard case .stat(let stat) = layer.content else { return true }
            return shield.allows(stat) && values[stat]?.isEmpty == false
        }
        return shown.filter { $0.depth == .behindSubject } + shown.filter { $0.depth == .front }
    }
}

/// How a still turns into a short clip. The interface plays it, and the exporter asks for the state of each frame.
struct StudioMotion: Codable, Equatable, Sendable {
    enum Effect: String, Codable, CaseIterable, Sendable { case fade, rise, countUp, draw }
    struct Cue: Codable, Equatable, Sendable {
        let layer: UUID
        let effect: Effect
        let start: Double
        let length: Double
    }

    let seconds: Double
    let framesPerSecond: Int
    let cues: [Cue]
    var frames: Int { Int((seconds * Double(framesPerSecond)).rounded()) }

    /// Layers come in one after another and everything is still for the last second.
    static func make(for layers: [OverlayLayer], seconds: Double = 4, reduceMotion: Bool = false) -> StudioMotion {
        let step = min(0.25, max(0, seconds - 1.6) / Double(max(layers.count, 1)))
        return StudioMotion(seconds: seconds, framesPerSecond: 30, cues: layers.enumerated().map { index, layer in
            let effect: Effect = switch layer.content {
            case _ where reduceMotion: .fade
            case .stat: .countUp
            case .routeShape, .splitChart, .pyramid: .draw
            default: .rise
            }
            return Cue(layer: layer.id, effect: effect, start: Double(index) * step, length: 0.6)
        })
    }

    /// From 0 to 1 for a layer at a moment, slowing toward the end.
    func progress(_ layer: UUID, at time: Double) -> Double {
        guard let cue = cues.first(where: { $0.layer == layer }) else { return 1 }
        let raw = min(max((time - cue.start) / max(cue.length, 0.001), 0), 1)
        return 1 - pow(1 - raw, 3)
    }
}

/// Numbers over the camera during a session.
struct LiveCapture: Codable, Equatable, Sendable {
    let seconds: Int
    var meters: Double?
    var pace: Double?
    var heartRate: Int?
    var volumeKg: Double?
    var sends: Int?

    /// Without what the athlete keeps private.
    func shielded(_ shield: PrivacyShield) -> LiveCapture {
        var copy = self
        if shield.hidden.contains(.health) { copy.heartRate = nil }
        return copy
    }
}
