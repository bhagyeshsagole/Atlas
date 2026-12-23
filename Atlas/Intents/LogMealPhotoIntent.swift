import AppIntents
import UniformTypeIdentifiers
import UIKit

// MARK: - LogMealPhotoIntent
// Shortcut / Siri entry point for photo meal logging. It accepts an image
// (e.g. from a "Take Photo" action chained before it), stashes it, and opens
// Atlas straight into the editable meal-log pop-up with the photo attached and
// ready to analyze — so the user always reviews and adjusts before saving.

struct LogMealPhotoIntent: AppIntent {
    static let title: LocalizedStringResource = "Log Meal Photo"
    static let description = IntentDescription(
        "Opens Atlas with a meal photo attached so you can analyze it and log the food."
    )

    // Running this intent brings Atlas to the foreground and shows the pop-up.
    static let openAppWhenRun = true

    @Parameter(
        title: "Photo",
        description: "Optional meal photo. If omitted, Atlas opens the camera.",
        supportedContentTypes: [.image],
        inputConnectionBehavior: .connectToPreviousIntentResult
    )
    var photo: IntentFile?

    static var parameterSummary: some ParameterSummary {
        Summary("Log a meal from \(\.$photo)")
    }

    init() {}

    init(photo: IntentFile) {
        self.photo = photo
    }

    @MainActor
    func perform() async throws -> some IntentResult {
        let router = AppDeepLinkRouter.shared
        guard let photo else {
            router.pendingMealPhoto = nil
            router.pendingMealCameraCapture = true
            router.pendingAction = .logMealPhoto
            return .result()
        }

        let rawData = photo.data
        guard let image = UIImage(data: rawData) else {
            throw needsToContinueInForegroundError("That file isn't a photo Atlas can read. Try a different image.")
        }

        // Normalize to JPEG so the in-app decode path is reliable regardless of
        // the source format (HEIC, PNG, …).
        let jpeg = image.jpegData(compressionQuality: 0.9) ?? rawData

        router.pendingMealPhoto = jpeg
        router.pendingMealCameraCapture = false
        router.pendingAction = .logMealPhoto

        return .result()
    }
}
