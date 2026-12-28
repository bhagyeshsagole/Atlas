import SwiftUI
import Photos

// MARK: - NutritionSnapshotPreviewSheet
// Shows the card itself. The picture is made only when someone saves or shares it.

struct NutritionSnapshotPreviewSheet: View {

    // All parameters needed to build the snapshot card
    let dateLabel: String
    let dateSubtitle: String?           // nil for a day
    let calories: Int
    let calorieGoal: Int?
    let protein: Double
    let carbs: Double
    let fat: Double
    let fiber: Double
    let sugar: Double
    let sodium: Double
    let scoreValue: Int?
    let scoreLabel: String?
    let scoreColor: Color?
    let statusPhrases: [(String, Color)]

    @Environment(\.dismiss) private var dismiss

    @State private var showSystemShare = false
    @State private var systemShareImage: UIImage? = nil
    @State private var saveStatus: SaveStatus = .idle
    @State private var isPreparingShare = false

    enum SaveStatus {
        case idle, saving, saved, failed(String)
    }

    private var card: NutritionSnapshotCard {
        NutritionSnapshotCard(
            dateLabel: dateLabel,
            dateSubtitle: dateSubtitle,
            calories: calories,
            calorieGoal: calorieGoal,
            protein: protein,
            carbs: carbs,
            fat: fat,
            fiber: fiber,
            sugar: sugar,
            sodium: sodium,
            scoreValue: scoreValue,
            scoreLabel: scoreLabel,
            scoreColor: scoreColor,
            statusPhrases: statusPhrases
        )
    }

    // MARK: - Body

    var body: some View {
        NavigationStack {
            GeometryReader { proxy in
                let scale = max(0.1, min(1, (proxy.size.width - 48) / 400, (proxy.size.height - 24) / 560))
                card.scaleEffect(scale).frame(width: 400 * scale, height: 560 * scale).frame(maxWidth: .infinity, maxHeight: .infinity)
            }
            .safeAreaInset(edge: .bottom) {
                VStack(spacing: 12) {
                    if case .failed(let message) = saveStatus { Text(message).font(.subheadline).foregroundStyle(AtlasDesign.Ink.warning).multilineTextAlignment(.center) }
                    Button(saveLabel) { Task { await saveToPhotos() } }.buttonStyle(AtlasActionStyle(emphasis: .primary, showsProgress: isSaving)).disabled(isSaving)
                    Button(isPreparingShare ? "Preparing" : "Share") { Task { await prepareAndShare() } }.buttonStyle(AtlasActionStyle(emphasis: .secondary, showsProgress: isPreparingShare)).disabled(isPreparingShare)
                }
                .padding(.horizontal, AtlasDesign.Space.gutter).padding(.bottom, 12)
                .animation(.smooth(duration: 0.25), value: statusKey)
            }
            .atlasRoom(calm: true)
            .navigationTitle("Share your food").navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .cancellationAction) { Button("Close") { dismiss() } } }
            .sheet(isPresented: $showSystemShare) { if let img = systemShareImage { ActivityShareSheet(items: [img]) } }
        }
        .tint(AtlasDesign.Ink.primary)
    }

    // MARK: - Helpers

    private var saveLabel: String {
        switch saveStatus {
        case .idle, .failed: return "Save to Photos"
        case .saving:        return "Saving"
        case .saved:         return "Saved to Photos"
        }
    }

    private var isSaving: Bool {
        if case .saving = saveStatus { return true }
        return false
    }

    private var statusKey: String {
        switch saveStatus {
        case .idle:          return "idle"
        case .saving:        return "saving"
        case .saved:         return "saved"
        case .failed(let m): return "failed-\(m)"
        }
    }

    // MARK: - Render card to UIImage (only called on user action)

    @MainActor
    private func renderCard() -> UIImage? {
        let renderer = ImageRenderer(content: card.asPicture())
        renderer.scale = 3.0
        return renderer.uiImage
    }

    // MARK: - Save to Photos

    @MainActor
    private func saveToPhotos() async {
        saveStatus = .saving
        guard let image = renderCard() else {
            saveStatus = .failed("Couldn’t make the picture. Try again.")
            return
        }
        let auth = await PHPhotoLibrary.requestAuthorization(for: .addOnly)
        guard auth == .authorized || auth == .limited else {
            saveStatus = .failed("Allow Photos for Atlas in the Settings app, then try again.")
            return
        }
        do {
            try await PHPhotoLibrary.shared().performChanges {
                PHAssetChangeRequest.creationRequestForAsset(from: image)
            }
            saveStatus = .saved
            try? await Task.sleep(for: .seconds(2.5))
            if case .saved = saveStatus { saveStatus = .idle }
        } catch {
            saveStatus = .failed("Couldn’t save the picture. Try again.")
        }
    }

    // MARK: - Share via system sheet

    @MainActor
    private func prepareAndShare() async {
        isPreparingShare = true
        defer { isPreparingShare = false }
        guard let image = renderCard() else { return }
        systemShareImage = image
        showSystemShare = true
    }
}
