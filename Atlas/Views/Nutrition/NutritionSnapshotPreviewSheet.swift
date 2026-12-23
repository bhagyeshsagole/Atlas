import SwiftUI
import Photos

// MARK: - NutritionSnapshotPreviewSheet
// Opens instantly — displays the NutritionSnapshotCard as a live SwiftUI view
// (no rendering delay). ImageRenderer only runs when the user taps Save or Share.

struct NutritionSnapshotPreviewSheet: View {

    // All parameters needed to build the snapshot card
    let dateLabel: String
    let dateSubtitle: String?           // nil = day view; "Avg/day" = monthly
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

    // MARK: - Card view (shown live — zero render cost)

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
        GeometryReader { proxy in
            let previewScale = max(0.1, min(1.0, (proxy.size.width - 48) / 400))

            ZStack {
            Color.black.ignoresSafeArea()
            LinearGradient(
                colors: [Color(hex: "1A2A4A"), Color(hex: "050E18").opacity(0.9), Color.black],
                startPoint: .top, endPoint: .bottom
            )
            .ignoresSafeArea()

            VStack(spacing: 0) {

                // ── Top bar ────────────────────────────────────────────────
                HStack {
                    Button { dismiss() } label: {
                        Image(systemName: "xmark")
                            .font(.system(size: 14, weight: .semibold))
                            .foregroundStyle(.white)
                            .frame(width: 38, height: 38)
                            .contentShape(Circle())
                            .glassEffect(.regular.interactive(), in: Circle())
                    }
                    .buttonStyle(.plain)
                    Spacer()
                    Text("Your Snapshot")
                        .font(Theme.Font.rounded(15, weight: .semibold))
                        .foregroundStyle(.white.opacity(0.75))
                    Spacer()
                    Color.clear.frame(width: 38, height: 38)
                }
                .padding(.horizontal, 20)
                .padding(.top, 10)
                .padding(.bottom, 20)

                Spacer()

                // ── Live preview (no ImageRenderer) ───────────────────────
                card
                    .frame(width: 400, height: 560)
                    .scaleEffect(previewScale, anchor: .center)
                    // Override layout size so the parent doesn't see 400×560
                    .frame(width: 400 * previewScale, height: 560 * previewScale)
                    .shadow(color: Color(hex: "2563EB").opacity(0.38), radius: 28, y: 14)

                Spacer()

                // ── Status feedback ────────────────────────────────────────
                Group {
                    if case .saved = saveStatus {
                        HStack(spacing: 7) {
                            Image(systemName: "checkmark.circle.fill")
                                .foregroundStyle(Theme.readinessGreen)
                            Text("Saved to Photos!")
                                .font(Theme.Font.rounded(14, weight: .semibold))
                                .foregroundStyle(.white)
                        }
                        .padding(.bottom, 10)
                        .transition(.opacity.combined(with: .move(edge: .bottom)))
                    } else if case .failed(let msg) = saveStatus {
                        Text(msg)
                            .font(Theme.Font.micro)
                            .foregroundStyle(Theme.readinessRed)
                            .multilineTextAlignment(.center)
                            .padding(.horizontal, 32)
                            .padding(.bottom, 10)
                            .transition(.opacity)
                    }
                }
                .animation(.snappy, value: statusKey)

                // ── Action buttons ─────────────────────────────────────────
                VStack(spacing: 12) {

                    // Primary: Save to Photos
                    Button {
                        Task { await saveToPhotos() }
                    } label: {
                        HStack(spacing: 10) {
                            if case .saving = saveStatus {
                                ProgressView().tint(.black).scaleEffect(0.8)
                            } else if case .saved = saveStatus {
                                Image(systemName: "checkmark.circle.fill")
                                    .font(.system(size: 18, weight: .semibold))
                            } else {
                                Image(systemName: "photo.badge.arrow.down.fill")
                                    .font(.system(size: 18, weight: .semibold))
                            }
                            Text(saveLabel)
                                .font(Theme.Font.rounded(16, weight: .bold))
                        }
                        .foregroundStyle(.black)
                        .frame(maxWidth: .infinity)
                        .frame(height: 56)
                        .background(.white, in: Capsule())
                    }
                    .buttonStyle(.plain)
                    .disabled(isSaving)

                    // Secondary: Share via system sheet
                    Button {
                        Task { await prepareAndShare() }
                    } label: {
                        HStack(spacing: 10) {
                            if isPreparingShare {
                                ProgressView().tint(.white).scaleEffect(0.8)
                            } else {
                                Image(systemName: "square.and.arrow.up")
                                    .font(.system(size: 16, weight: .semibold))
                            }
                            Text(isPreparingShare ? "Preparing…" : "Share to…")
                                .font(Theme.Font.rounded(16, weight: .semibold))
                        }
                        .foregroundStyle(.white)
                        .frame(maxWidth: .infinity)
                        .frame(height: 56)
                        .glassEffect(.regular.interactive(), in: Capsule())
                    }
                    .buttonStyle(.plain)
                    .disabled(isPreparingShare)
                }
                .padding(.horizontal, 24)
                .padding(.bottom, 40)
            }
        }
        .sheet(isPresented: $showSystemShare) {
            if let img = systemShareImage {
                ActivityShareSheet(items: [img])
            }
        }
        }
    }

    // MARK: - Helpers

    private var saveLabel: String {
        switch saveStatus {
        case .idle, .failed: return "Save to Photos"
        case .saving:        return "Saving…"
        case .saved:         return "Saved!"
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
        let renderer = ImageRenderer(content: card)
        renderer.scale = 3.0
        return renderer.uiImage
    }

    // MARK: - Save to Photos

    @MainActor
    private func saveToPhotos() async {
        saveStatus = .saving
        guard let image = renderCard() else {
            saveStatus = .failed("Could not generate image. Please try again.")
            return
        }
        let auth = await PHPhotoLibrary.requestAuthorization(for: .addOnly)
        guard auth == .authorized || auth == .limited else {
            saveStatus = .failed("Enable Photos access in Settings → Atlas → Photos.")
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
            saveStatus = .failed("Could not save. Try again or check Settings.")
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
