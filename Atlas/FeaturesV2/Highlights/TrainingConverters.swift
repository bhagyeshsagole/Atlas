import SwiftUI

struct TrainingConverters: View {
    let stores: AthleteStores
    @State private var unit = Pair.mass
    @State private var left = ""
    @State private var right = ""
    @State private var input = ""
    @State private var scale = GradeScale.vScale
    @State private var course = Course.scy
    @State private var time = ""
    @State private var maximum = ""
    private enum Pair: String, CaseIterable {
        case mass, distance, height, volume, pool, air, pace
        var names: (String, String) {
            switch self {
            case .mass: ("kg", "lb")
            case .distance: ("km", "mi")
            case .height: ("m", "ft")
            case .volume: ("ml", "US fl oz")
            case .pool: ("m", "yd")
            case .air: ("°C", "°F")
            case .pace: ("min/km", "min/mi")
            }
        }
        func convert(_ text: String, forward: Bool) -> String {
            if self == .pace {
                guard let value = text.trainingSeconds else { return "" }
                return Units.clock(forward ? Units.pacePerMile(perKm: value) : Units.pacePerKm(perMile: value))
            }
            guard let number = TypedNumber.value(text), abs(number) < 1e10 else { return "" }
            let result = switch self {
            case .mass: forward ? Units.pounds(kg: number) : Units.kg(pounds: number)
            case .distance: forward ? Units.miles(km: number) : Units.km(miles: number)
            case .height: forward ? Units.feet(meters: number) : number * Units.metersPerFoot
            case .volume: forward ? Units.fluidOunces(milliliters: number) : Units.milliliters(fluidOunces: number)
            case .pool: forward ? Units.yards(meters: number) : Units.meters(yards: number)
            case .air: forward ? Units.fahrenheit(celsius: number) : Units.celsius(fahrenheit: number)
            case .pace: number
            }
            return result.formatted(.number.grouping(.never).precision(.fractionLength(0...4)))
        }
    }
    var body: some View {
        AtlasForm {
            Section("Convert units") {
                Picker("Measurement", selection: $unit) {
                    ForEach(Pair.allCases, id: \.self) { Text($0.rawValue.athleteTitle) }
                }.onChange(of: unit) { left = ""; right = "" }
                TrainingField(unit.names.0, Binding(get: { left }, set: { left = $0; right = unit.convert($0, forward: true) }), time: unit == .pace, signed: unit == .air)
                TrainingField(unit.names.1, Binding(get: { right }, set: { right = $0; left = unit.convert($0, forward: false) }), time: unit == .pace, signed: unit == .air)
            }
            Section("Estimated weights") {
                TrainingField("One rep max in \(stores.strength.unit.rawValue)", $maximum)
                if let max = maximum.trainingValue {
                    Text("Estimated with \(stores.strength.formula.rawValue.capitalized). Higher rep counts are less reliable.")
                    ForEach(OneRepMax.usable, id: \.self) { reps in
                        if let value = stores.strength.formula.weight(max: max, reps: reps) {
                            LabeledContent(reps == 1 ? "1 rep" : "\(reps) reps",
                                           value: "\(value.trainingNumber) \(stores.strength.unit.rawValue), \((value / max).formatted(.percent))")
                        }
                    }
                }
            }
            Section("Approximate climbing grades") {
                Picker("Scale", selection: $scale) { ForEach(GradeScale.allCases) { Text($0.label).tag($0) } }
                TextField("Grade", text: $input).autocorrectionDisabled()
                if !input.isEmpty {
                    if scale.level(of: input) == nil { Text("Check the grade and scale.") }
                    ForEach(GradeScale.allCases.filter { $0 != scale && $0.isBouldering == scale.isBouldering }) { other in
                        let choices = scale.convert(input, to: other)
                        if !choices.isEmpty { LabeledContent(other.label, value: choices.joined(separator: ", ")) }
                    }
                }
            }
            Section("Estimated swim time") {
                Picker("Pool", selection: $course) { ForEach(Course.allCases) { Text($0.poolName).tag($0) } }
                TrainingField("Swim time", $time, time: true)
                if let seconds = time.trainingSeconds {
                    ForEach(Course.allCases.filter { $0 != course }) { other in
                        if case .estimated(let result, let estimate) = course.convert(seconds, to: other) {
                            LabeledContent(other.poolName, value: Units.clock(result))
                            Text(estimate.method).font(.footnote).foregroundStyle(AtlasDesign.Ink.secondary)
                        }
                    }
                }
            }
        }
        .navigationTitle("Training tools").navigationBarTitleDisplayMode(.inline)
    }
}
