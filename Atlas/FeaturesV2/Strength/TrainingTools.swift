import SwiftUI
import CoreTransferable
import UniformTypeIdentifiers
import PDFKit

struct TrainingTools: View {
    let stores: AthleteStores
    var body: some View {
        Menu {
            if stores.sharing.scope.canEdit {
                open("Atlas Studio", "photo", .studio(workout: nil))
                open("Race season", "flag", .season)
                open("Swimming", "figure.pool.swim", .swimTest)
                open("Shoes", "shoe", .shoes)
                open("Gear care", "wrench", .gear)
            }
            open("Strength", "dumbbell", .strength)
            open("Projects", "figure.climbing", .projects)
            open("Grade pyramid", "chart.bar", .pyramid)
            if stores.sharing.scope.canEdit { open("Hang timer", "timer", .hangboard) }
            if stores.sharing.scope.canEdit { open("Sports you do", "figure.run", .sports) }
        } label: { Label("Training tools", systemImage: "list.bullet") }
    }

    private func open(_ title: String, _ symbol: String, _ route: Route.Feature) -> some View {
        Button(title, systemImage: symbol) { _ = AppDeepLinkRouter.shared.route(route.url) }
    }
}

struct WorkoutPaper: View {
    let stores: AthleteStores
    let workout: UUID
    let title: String

    var body: some View {
        AthleteState(state: stores.history.state, name: "workout", retry: {
            await stores.history.load(force: true)
        }) { history in
            let sets = history.sets.filter { $0.workout == workout }
            let grouped = Dictionary(grouping: sets, by: \.exercise)
            let ordered = NSOrderedSet(array: sets.map(\.exercise)).array.compactMap { $0 as? UUID }
            PrintPreview(sheet: stores.strength.printSheet(title, exercises: ordered.map { ($0, grouped[$0]?.count ?? 0) }))
        } empty: {
            Text("No saved sets to print.")
        }
        .task {
            if !stores.history.current.sets.contains(where: { $0.workout == workout }) {
                await stores.history.load(everything: true)
            }
        }
    }
}

struct PrintPreview: View {
    let sheet: PrintSheet
    private struct Document: Transferable {
        let data: Data
        static var transferRepresentation: some TransferRepresentation {
            DataRepresentation(exportedContentType: .pdf) { $0.data }.suggestedFileName("Atlas.pdf")
        }
    }
    private struct Page: UIViewRepresentable {
        let data: Data
        func makeUIView(context: Context) -> PDFView {
            let view = PDFView()
            view.autoScales = true
            view.backgroundColor = .clear
            view.document = PDFDocument(data: data)
            return view
        }
        func updateUIView(_ view: PDFView, context: Context) {}
    }

    var body: some View {
        Group {
            if sheet.isEmpty {
                AtlasPage { Text("There is nothing to print yet.").font(.title3) }
            } else {
                let pdf = PrintRenderer().pdf(sheet)
                Page(data: pdf).id(sheet.text)
                    .safeAreaInset(edge: .bottom) {
                        HStack(spacing: 12) {
                            ShareLink(item: Document(data: pdf), preview: SharePreview(sheet.title, image: Image(systemName: "doc"))) {
                                Label("Share PDF", systemImage: "printer")
                            }
                            ShareLink(item: sheet.text) { Label("Share text", systemImage: "square.and.arrow.up") }
                        }
                        .buttonStyle(AtlasActionStyle(emphasis: .secondary)).padding(.horizontal, 20).padding(.vertical, 8)
                        .simultaneousGesture(TapGesture().onEnded { HapticPlayer.shared.play(.confirm) })
                    }
            }
        }
        .atlasRoom(calm: true)
        .navigationTitle(sheet.title).navigationBarTitleDisplayMode(.inline)
    }
}
