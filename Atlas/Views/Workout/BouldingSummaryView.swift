import SwiftUI

/// A climbing session right after it was saved: the wall of tries, what was sent, and the way to the three questions.
struct BouldingSummaryView: View {
    let logger: ClimbingLoggerService
    let fields: [UUID: ClimbFields]
    let onDone: () -> Void

    @State private var showCopiedToast = false
    @State private var asking: AfterSession?
    private var stores: AthleteStores? { AthleteSession.shared.stores.flatMap { $0.sharing.scope.canEdit ? $0 : nil } }

    var body: some View {
        NavigationStack {
            AtlasPage {
                PageLead(picture: .climbs(logger.climbs.map { ($0.attempts, $0.result != .project) }, palette: Look.shared.palette), meaning: ClimbWords.total(logger),
                         figure: "\(logger.totalSends)", note: logger.totalSends == 1 ? "send" : "sends", sentence: "\(ClimbWords.total(logger)) It took \(Words.minutes(max(logger.elapsedSeconds / 60, 1))).")
                if !logger.climbs.isEmpty {
                    AtlasSection("Climbs") { VStack(spacing: 0) { ForEach(logger.climbs) { ClimbLine(climb: $0, fields: fields[$0.id]) } } }
                    Button("Copy as text", systemImage: "doc.on.doc", action: copyNotes).buttonStyle(ChipStyle())
                }
            }
            .safeAreaBar(edge: .bottom) { Button("Done", action: leave).buttonStyle(AtlasActionStyle(emphasis: .primary)).padding(.horizontal, 20).padding(.vertical, 8) }
            .overlay(alignment: .bottom) {
                if showCopiedToast { Text("Copied").font(.subheadline.weight(.medium)).padding(.horizontal, 16).frame(minHeight: 40).background(AtlasDesign.Paper.solid, in: Capsule()).padding(.bottom, 88).transition(.opacity).allowsHitTesting(false) }
            }
            .navigationTitle(logger.sessionName).pageSubtitle(WorkoutLook.when(logger.startedAt)).navigationBarTitleDisplayMode(.inline)
        }
        .tint(AtlasDesign.Ink.primary)
        .sheet(item: $asking, onDismiss: onDone) { session in if let stores { AfterWorkoutSheet(store: stores.sessions, session: session) } }
    }

    private func leave() {
        if let session = stores?.sessions.questions(after: logger.workoutId, title: logger.sessionName) { asking = session } else { onDone() }
    }

    private func copyNotes() {
        var lines = [logger.sessionName, "", ClimbWords.total(logger), "Date: \(logger.startedAt.formatted(date: .abbreviated, time: .omitted))", ""]
        for climb in logger.climbs {
            lines.append("\(fields[climb.id]?.grade ?? climb.grade): \(fields[climb.id]?.outcome.rawValue ?? climb.result.displayName.lowercased()), \(climb.attempts == 1 ? "1 try" : "\(climb.attempts) tries")")
        }
        Haptics.light()
        UIPasteboard.general.string = lines.joined(separator: "\n")
        withAnimation(.easeInOut(duration: 0.2)) { showCopiedToast = true }
        Task {
            try? await Task.sleep(for: .seconds(2))
            withAnimation(.easeInOut(duration: 0.3)) { showCopiedToast = false }
        }
    }
}
