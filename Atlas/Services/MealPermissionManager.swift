import AVFoundation
import Speech
import UIKit

enum MealPermissionKind: String, Sendable {
    case camera
    case voiceDictation

    var title: String {
        switch self {
        case .camera: "Add meals with your camera"
        case .voiceDictation: "Describe meals by voice"
        }
    }

    var benefit: String {
        switch self {
        case .camera:
            "Atlas uses the camera only when you take a meal photo, so it can estimate foods and nutrition faster."
        case .voiceDictation:
            "Atlas uses speech recognition and the microphone only while you speak. It writes your words into the text, and you can change them."
        }
    }

    var symbol: String {
        switch self {
        case .camera: "camera.fill"
        case .voiceDictation: "waveform.and.mic"
        }
    }
}

enum MealPermissionStatus: Sendable {
    case notDetermined
    case authorized
    case denied
    case restricted
}

@MainActor
final class MealPermissionManager {
    static let shared = MealPermissionManager()

    private init() {}

    func status(for kind: MealPermissionKind) -> MealPermissionStatus {
        switch kind {
        case .camera:
            return mapCameraStatus(AVCaptureDevice.authorizationStatus(for: .video))
        case .voiceDictation:
            let speech = SFSpeechRecognizer.authorizationStatus()
            let microphone = AVAudioApplication.shared.recordPermission
            if speech == .denied || microphone == .denied { return .denied }
            if speech == .restricted { return .restricted }
            if speech == .authorized && microphone == .granted { return .authorized }
            return .notDetermined
        }
    }

    func request(_ kind: MealPermissionKind) async -> Bool {
        switch kind {
        case .camera:
            return await AVCaptureDevice.requestAccess(for: .video)
        case .voiceDictation:
            let speechAllowed = await withCheckedContinuation { continuation in
                SFSpeechRecognizer.requestAuthorization { status in
                    continuation.resume(returning: status == .authorized)
                }
            }
            guard speechAllowed else { return false }
            return await withCheckedContinuation { continuation in
                AVAudioApplication.requestRecordPermission { allowed in
                    continuation.resume(returning: allowed)
                }
            }
        }
    }

    func openSettings() {
        guard let url = URL(string: UIApplication.openSettingsURLString) else { return }
        UIApplication.shared.open(url)
    }

    private func mapCameraStatus(_ status: AVAuthorizationStatus) -> MealPermissionStatus {
        switch status {
        case .notDetermined: .notDetermined
        case .authorized: .authorized
        case .denied: .denied
        case .restricted: .restricted
        @unknown default: .restricted
        }
    }
}
