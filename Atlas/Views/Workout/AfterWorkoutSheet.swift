import SwiftUI

/// Three questions after a workout, one tap each. Every tap is saved at once, and swiping the sheet away skips the rest for good.
struct AfterWorkoutSheet: View {
    let store: SessionStore
    @State var session: AfterSession
    @Environment(\.dismiss) private var dismiss

    private enum Question: Int { case effort = 1, feel, sore }
    private var question: Question? { session.effort == nil ? .effort : session.feel == nil ? .feel : session.sore == nil ? .sore : nil }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 20) {
                switch question {
                case .effort: effort
                case .feel: feel
                case .sore, nil: sore
                }
                Text("\(question?.rawValue ?? 3) of 3. Swipe down to skip.").font(.footnote).foregroundStyle(AtlasDesign.Ink.secondary)
            }
            .padding(24).padding(.top, 8)
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .scrollBounceBehavior(.basedOnSize)
        .foregroundStyle(AtlasDesign.Ink.primary)
        .presentationDetents([.height(380), .large]).presentationDragIndicator(.visible)
        .presentationBackground { AtlasRoom(isCalm: true) }
        .onDisappear { if !session.isAnswered { store.close(session) } }
    }

    private func answer(_ change: (inout AfterSession) -> Void) {
        withAnimation(.smooth(duration: 0.22)) { change(&session) }
        store.save(session)
        HapticPlayer.shared.play(session.isAnswered ? .confirm : .tick)
        if session.isAnswered { dismiss() }
    }

    private func title(_ text: String) -> some View { Text(text).font(AtlasDesign.TypeStyle.masthead).fixedSize(horizontal: false, vertical: true).accessibilityAddTraits(.isHeader) }

    /// Ten columns that rise. Each one is a button, and its number stands below it.
    private var effort: some View {
        VStack(alignment: .leading, spacing: 20) {
            title("How hard was it?")
            VStack(spacing: 4) {
                HStack(alignment: .bottom, spacing: 0) {
                    ForEach(1...10, id: \.self) { value in
                        Button { answer { $0.effort = value } } label: {
                            VStack(spacing: 8) {
                                DotPicture.Still(picture: .columns([.init(Double(value) / 10, .training)], rows: 10, thick: 2, palette: Look.shared.palette), use: DisplayUse.now(false)).frame(height: 130)
                                Text("\(value)").font(.body.monospacedDigit())
                            }
                            .frame(maxWidth: .infinity)
                        }
                        .buttonStyle(PressStyle()).accessibilityLabel("\(value) of 10")
                    }
                }
                HStack { Text("Easy"); Spacer(); Text("All you had") }.font(.footnote).foregroundStyle(AtlasDesign.Ink.secondary)
            }
        }
    }

    private var feel: some View {
        VStack(alignment: .leading, spacing: 20) {
            title("How did it feel?")
            VStack(spacing: 10) {
                ForEach(AfterSession.Feel.allCases, id: \.self) { feel in
                    Button(feel.rawValue.athleteTitle) { answer { $0.feel = feel } }.buttonStyle(AtlasActionStyle(emphasis: .secondary))
                }
            }
        }
    }

    private var sore: some View {
        VStack(alignment: .leading, spacing: 20) {
            title("Is anything sore?")
            Button("Nothing") { answer { $0.sore = [] } }.buttonStyle(AtlasActionStyle(emphasis: .secondary))
            LazyVGrid(columns: [GridItem(.adaptive(minimum: 104), spacing: 8, alignment: .leading)], alignment: .leading, spacing: 4) {
                ForEach(BodyRegion.allCases) { region in Button(region.rawValue.athleteTitle) { answer { $0.sore = [region] } }.buttonStyle(ChipStyle()) }
            }
        }
    }
}
