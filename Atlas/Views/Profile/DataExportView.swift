import SwiftUI

/// A copy of everything Atlas has about the person.
struct DataExportView: View {
    let userId: UUID

    private enum Phase {
        case idle, preparing
        case ready(DataExportService.ExportResult)
        case failed(String)
    }

    @State private var phase: Phase = .idle

    var body: some View {
        AtlasPage {
            Text("One archive with JSON files, and CSV files that open in a spreadsheet.").font(.title3).fixedSize(horizontal: false, vertical: true)
            AtlasSection("What is in it") {
                VStack(spacing: 0) {
                    AtlasRow("Workouts, sets and runs")
                    AtlasRow("Logged meals and nutrition goals")
                    AtlasRow("Daily health readings")
                    AtlasRow("Profile and preferences")
                }
            }
            VStack(alignment: .leading, spacing: AtlasDesign.Space.related) {
                switch phase {
                case .idle: Button("Prepare export", action: start).buttonStyle(AtlasActionStyle(emphasis: .primary))
                case .preparing: ProgressView("Gathering your data").frame(maxWidth: .infinity)
                case .ready(let result):
                    Label("Ready with \(TrendWords.count(result.totalRows, "record", "records"))", systemImage: "checkmark")
                    ShareLink("Share export", item: result.fileURL).buttonStyle(AtlasActionStyle(emphasis: .primary))
                    Button("Prepare again", action: start).buttonStyle(AtlasActionStyle(emphasis: .secondary))
                case .failed(let message):
                    Label(message, systemImage: "exclamationmark.triangle").font(.footnote)
                    Button("Try again", action: start).buttonStyle(AtlasActionStyle(emphasis: .primary))
                }
                Text("Your phone builds the export. It goes only where you share it, and Atlas uploads it nowhere.").font(.footnote).foregroundStyle(AtlasDesign.Ink.secondary)
            }
        }
        .navigationTitle("Export my data").navigationBarTitleDisplayMode(.inline)
    }

    private func start() {
        phase = .preparing
        Task {
            do {
                phase = .ready(try await DataExportService.shared.exportAllUserData(userId: userId))
                HapticPlayer.shared.play(.confirm)
            } catch { phase = .failed(error.localizedDescription) }
        }
    }
}
