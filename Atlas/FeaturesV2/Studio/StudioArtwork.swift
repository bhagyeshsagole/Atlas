import SwiftUI
import CoreTransferable
import UniformTypeIdentifiers

struct StudioPicture: Transferable {
    let bytes: Data
    static var transferRepresentation: some TransferRepresentation {
        DataRepresentation(exportedContentType: .png) { $0.bytes }.suggestedFileName("Atlas.png")
    }
}

extension StoryTemplate {
    /// Reserve space for the largest label even on a square canvas.
    var spacedForPrint: StoryTemplate {
        var marks = layers
        var index = 0
        for i in marks.indices {
            switch marks[i].content {
            case .stat:
                marks[i].y = index == 0 ? 0.54 : 0.70 + 0.12 * Double((index - 1) / 2)
                index += 1
            case .pyramid, .gearCard:
                marks[i].y = 0.33
                marks[i].scale = 1
            default: break
            }
        }
        return StoryTemplate(id: id, name: name, kind: kind, layers: marks, needs: needs)
    }
}

struct StudioArtwork {
    let values: [StudioStat: String]
    let grades: [(String, Int)]
    @MainActor init(stores: AthleteStores, workout: UUID?) {
        guard let id = workout else { values = [:]; grades = []; return }
        let miles = UserPreferences.shared.distanceUnit == "mi"
        var result: [StudioStat: String] = [:]
        for (stat, number) in stores.studio.values(for: id) {
            switch stat {
            case .duration: result[stat] = Units.clock(number)
            case .topSet, .oneRepMax, .bodyweight, .volume: result[stat] = stores.strength.displayMass(number)
            case .swimDistance, .elevation: result[stat] = "\(number.trainingNumber) m"
            case .distance: result[stat] = miles ? "\(Units.miles(km: number / 1000).trainingNumber) mi" : "\((number / 1000).trainingNumber) km"
            case .pace: result[stat] = miles ? Units.clock(Units.pacePerMile(perKm: number)) + " /mi" : Units.clock(number) + " /km"
            case .swimPace: result[stat] = Units.clock(number) + " /100 m"
            case .sleep: result[stat] = "\(number.trainingNumber) h"
            case .restingHeartRate: result[stat] = "\(number.trainingNumber) bpm"
            case .highPoint: result[stat] = "\(number.trainingNumber)%"
            case .streak: result[stat] = "\(number.trainingNumber) days"
            default: result[stat] = number.trainingNumber
            }
        }
        let history = stores.history.current
        if let day = history.facts.first(where: { $0.id == id })?.date {
            result[.date] = day.formatted(date: .abbreviated, time: .omitted)
        }
        let extras = history.extras[id]
        if stores.highlights.on.contains(.songs) { result[.song] = extras?.song }
        result[.shoes] = stores.endurance.shoes.first { $0.id == extras?.shoeId }?.name
        result[.hardestSend] = stores.studio.hardestSend(in: id)
        let sends = history.climbs.filter { $0.session == id && $0.outcome.isSend }
        if let scale = sends.first?.scale {
            let groups = Dictionary(grouping: sends.filter { $0.scale == scale }, by: \.grade)
            grades = groups.map { ($0.key, $0.value.count) }.sorted { (scale.level(of: $0.0) ?? 0) > (scale.level(of: $1.0) ?? 0) }
        } else { grades = [] }
        values = result
    }

    func title(_ content: OverlayLayer.Content) -> String {
        switch content {
        case .atlasRing: "Atlas"
        case .text(let string): string
        case .stat(let stat): stat == .oneRepMax ? "Estimated max" : stat.rawValue.athleteTitle
        case .pyramid: "Grade pyramid"
        case .gearCard: "Equipment"
        case .image: "Photo"
        case .splitChart: "Splits"
        case .routeShape: "Route"
        }
    }

    func drawable(_ layer: OverlayLayer) -> Bool {
        switch layer.content {
        case .routeShape, .splitChart, .image: false
        case .gearCard: values[.shoes] != nil
        case .pyramid: !grades.isEmpty
        default: true
        }
    }

    @MainActor func export(_ project: StudioProject, photo: Data?, cutout: Data?, transparent: Bool) async throws -> StudioPicture {
        let renderer = StudioRenderer()
        let layers = project.visible(values: values).filter(drawable)
        let format = project.format
        func surface(_ depth: OverlayLayer.Depth) -> CGImage? {
            renderer.layers(format) {
                StudioSurface(art: self, layers: layers.filter { $0.depth == depth }, darkInk: false)
            }
        }
        let behind = surface(.behindSubject)
        let front = surface(.front)
        let bytes = try await renderer.compose(photo: transparent ? nil : photo, cutout: transparent || !project.usesCutout ? nil : cutout,
                                               behind: behind, front: front, format: format, isTransparent: transparent)
        return StudioPicture(bytes: bytes)
    }
}

struct StudioSurface: View {
    let art: StudioArtwork
    let layers: [OverlayLayer]
    let darkInk: Bool
    var motion: StudioMotion?
    var time: Double = 0
    var selected: UUID?
    var select: ((UUID) -> Void)?

    var body: some View {
        GeometryReader { geometry in
            let size = geometry.size
            ForEach(layers) { layer in
                let progress = motion?.progress(layer.id, at: time) ?? 1
                let width = size.width
                mark(layer, width: width)
                    .foregroundStyle(layer.style == "ink" || darkInk ? Color.black : .white)
                    .padding(width * 0.006)
                    .overlay {
                        if selected == layer.id {
                            RoundedRectangle(cornerRadius: 4).stroke(.teal, lineWidth: 1.5)
                        }
                    }
                    .contentShape(Rectangle())
                    .scaleEffect(layer.scale)
                    .rotationEffect(.degrees(layer.degrees))
                    .opacity(progress)
                    .position(x: layer.x * size.width, y: layer.y * size.height)
                    .onTapGesture { select?(layer.id) }
            }
        }
        .environment(\.colorScheme, .dark)
        .dynamicTypeSize(.large)
    }

    @ViewBuilder private func mark(_ layer: OverlayLayer, width: CGFloat) -> some View {
        switch layer.content {
        case .stat(let stat):
            if let text = art.values[stat] {
                VStack(spacing: width * 0.004) {
                    Text(text).font(.system(size: width * 0.052, weight: .bold, design: .rounded)).monospacedDigit()
                        .minimumScaleFactor(0.42).lineLimit(1)
                    Text(art.title(layer.content)).font(.system(size: width * 0.027, weight: .medium))
                }.frame(width: width * 0.42)
            }
        case .text(let text):
            Text(text).font(.system(size: width * 0.066, weight: .bold, design: .serif))
                .multilineTextAlignment(.center).frame(maxWidth: width * 0.68)
        case .atlasRing:
            AtlasRing(diameter: width * 0.17, color: Tone.ink.color).environment(\.colorScheme, layer.style == "ink" ? .light : .dark)
        case .gearCard: Image(systemName: "shoe.2").font(.system(size: width * 0.1))
        case .pyramid:
            let highest = CGFloat(art.grades.map(\.1).max() ?? 1)
            VStack(alignment: .leading, spacing: width * 0.01) {
                ForEach(art.grades.prefix(6), id: \.0) { grade, count in
                    HStack {
                        Text(grade)
                        Capsule().frame(width: width * 0.19 * CGFloat(count) / highest, height: width * 0.012)
                        Text(String(count))
                    }
                }
            }.font(.system(size: width * 0.024, weight: .medium)).monospacedDigit()
        default: EmptyView()
        }
    }
}
