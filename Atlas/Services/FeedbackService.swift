import Foundation
import Supabase
import UIKit

enum FeedbackCategory: String, CaseIterable, Identifiable, Sendable {
    case bug
    case featureRequest = "feature_request"
    case general
    case praise
    case other

    var id: String { rawValue }

    var title: String {
        switch self {
        case .bug: "Bug Report"
        case .featureRequest: "Feature Request"
        case .general: "General Feedback"
        case .praise: "Praise"
        case .other: "Other"
        }
    }

    var symbol: String {
        switch self {
        case .bug: "ladybug.fill"
        case .featureRequest: "lightbulb.fill"
        case .general: "text.bubble.fill"
        case .praise: "heart.fill"
        case .other: "ellipsis.circle.fill"
        }
    }
}

struct FeedbackDraft: Sendable {
    let category: FeedbackCategory
    let rating: Int
    let message: String

    var trimmedMessage: String {
        message.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    var isValid: Bool {
        (1...5).contains(rating) && (5...4000).contains(trimmedMessage.count)
    }

    var suggestsReview: Bool { rating >= 4 }
    var suggestsSupportFollowUp: Bool { rating <= 2 }
}

actor FeedbackService {
    static let shared = FeedbackService()

    private let client: SupabaseClient

    init(client: SupabaseClient = SupabaseService.shared.client) {
        self.client = client
    }

    func submit(_ draft: FeedbackDraft, userId: UUID) async throws {
        guard draft.isValid else { throw FeedbackSubmissionError.invalidMessage }
        guard client.auth.currentUser?.id == userId else { throw FeedbackSubmissionError.notAuthenticated }

        let deviceContext = await MainActor.run {
            (
                osVersion: UIDevice.current.systemName + " " + UIDevice.current.systemVersion,
                deviceModel: UIDevice.current.model
            )
        }

        let payload = FeedbackInsert(
            user_id: userId,
            category: draft.category.rawValue,
            rating: draft.rating,
            message: draft.trimmedMessage,
            app_version: Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "unknown",
            build_number: Bundle.main.object(forInfoDictionaryKey: "CFBundleVersion") as? String ?? "unknown",
            os_version: deviceContext.osVersion,
            device_model: deviceContext.deviceModel
        )

        try await client.from("feedback").insert(payload).execute()
    }
}

enum FeedbackSubmissionError: LocalizedError {
    case invalidMessage
    case notAuthenticated

    var errorDescription: String? {
        switch self {
        case .invalidMessage: "Please enter at least 5 characters."
        case .notAuthenticated: "Your session has expired. Sign in again to send feedback."
        }
    }
}

private struct FeedbackInsert: Encodable, Sendable {
    let user_id: UUID
    let category: String
    let rating: Int
    let message: String
    let app_version: String
    let build_number: String
    let os_version: String
    let device_model: String
}
