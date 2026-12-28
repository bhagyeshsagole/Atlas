import OSLog
import Foundation
import Supabase
import UIKit

// MARK: - NutritionService

@MainActor
@Observable
final class NutritionService {

    static let shared = NutritionService()

    private let supabase: SupabaseClient
    /// Gets a copy of each meal. Nil keeps meals in Atlas only.
    private let health: HealthKitService?

    init(supabase: SupabaseClient = SupabaseService.shared.client, health: HealthKitService? = .shared, claudeProxy: ClaudeProxyClient = .shared) {
        self.supabase = supabase
        self.health = health
        self.claudeProxy = claudeProxy
    }
    private let claudeProxy: ClaudeProxyClient

    private nonisolated static let allowedMealTypes: Set<String> = [
        "breakfast", "lunch", "dinner", "snack", "pre_workout", "post_workout"
    ]

    nonisolated static func normalizedMealType(_ raw: String) -> String {
        let normalized = raw
            .trimmingCharacters(in: .whitespacesAndNewlines)
            .lowercased()
            .replacingOccurrences(of: "-", with: "_")
            .replacingOccurrences(of: " ", with: "_")

        switch normalized {
        case "preworkout": return "pre_workout"
        case "postworkout": return "post_workout"
        case "overall", "all", "any": return "snack"
        default:
            return allowedMealTypes.contains(normalized) ? normalized : "snack"
        }
    }

    // MARK: - State

    var todaySummary: DailyNutritionSummary = .empty
    var goals: NutritionGoals? = nil
    var isLoading: Bool = false
    var isEstimating: Bool = false
    var lastEstimateError: String? = nil
    private var loadedTodayKey: String?
    /// The day that `todaySummary` is about.
    private var summaryDay: String?

    enum Part { case meals, goals }
    private(set) var failed = LoadFailures<Part>()

    func forget() {
        todaySummary = .empty
        goals = nil
        lastEstimateError = nil
        loadedTodayKey = nil
        summaryDay = nil
        failed = LoadFailures()
    }

    // MARK: - Load Today

    func loadTodayIfNeeded(userId: UUID) async {
        let key = Self.dayKey(Date())
        guard loadedTodayKey != key else { return }
        await loadToday(userId: userId)
    }

    func loadToday(userId: UUID) async {
        isLoading = true
        defer {
            // After a failure the next visit tries again.
            loadedTodayKey = supabase.isSignedIn(as: userId) && failed.isEmpty ? Self.dayKey(Date()) : nil
            isLoading = false
        }

        async let goalsTask: () = fetchGoals(userId: userId)
        async let logsTask: () = fetchTodayLogs(userId: userId)
        _ = await (goalsTask, logsTask)
    }

    private static func dayKey(_ date: Date) -> String {
        DateFormatter.cached("yyyy-MM-dd", timeZone: .current).string(from: date)
    }

    // MARK: - Fetch Goals

    private func fetchGoals(userId: UUID) async {
        let userIdValue = userId.atlasId
        SupabaseService.shared.logUserScopedQuery(table: "nutrition_goals", userId: userIdValue)
        do {
            let active = try await activeGoals(userId: userId)
            guard supabase.isSignedIn(as: userId) else { return }
            goals = active
            failed.record(.goals)
        } catch {
            AppLogger.nutrition.error("[Nutrition] fetchGoals failed: \(error)")
            ErrorMonitoring.capture(error, feature: "nutrition", operation: "fetch_goals")
            if supabase.isSignedIn(as: userId) { failed.record(.goals, error) }
        }
    }

    private func activeGoals(userId: UUID) async throws -> NutritionGoals? {
        let rows: [NutritionGoals] = try await supabase
            .from("nutrition_goals")
            .select()
            .eq("user_id", value: userId.atlasId)
            .eq("is_active", value: true)
            .order("created_at", ascending: false)
            .limit(1)
            .execute()
            .value
        return rows.first
    }

    // MARK: - Fetch Today's Logs

    private func fetchTodayLogs(userId: UUID) async {
        let now = Date()
        // Yesterday's meals must not stay on screen as today's while this loads, or after it fails.
        if summaryDay != Self.dayKey(now) { todaySummary = .empty }
        do {
            let logs = try await logs(on: now, userId: userId)
            guard supabase.isSignedIn(as: userId) else { return }
            todaySummary = DailyNutritionSummary(logs)
            summaryDay = Self.dayKey(now)
            failed.record(.meals)
        } catch {
            AppLogger.nutrition.error("[Nutrition] fetchTodayLogs failed (FULL): \(error)")
            ErrorMonitoring.capture(error, feature: "nutrition", operation: "fetch_today_logs")
            if supabase.isSignedIn(as: userId) { failed.record(.meals, error) }
        }
    }

    // MARK: - Log Meal

    /// A save whose answer hasn't arrived. Saving the same meal again soon after uses the same ID,
    /// so a lost answer can't leave the meal in the log twice.
    private var unsettled: (meal: String, id: UUID, at: Date)?

    /// One row of `food_logs`.
    private struct Entry: Encodable {
        let id: String
        let user_id: String
        var meal_type: String
        let description: String
        let calories: Int?
        let protein_g: Double?
        let carbs_g: Double?
        let fat_g: Double?
        let fiber_g: Double?
        let sugar_g: Double?
        let sodium_mg: Double?
        let saturated_fat_g: Double?
        let logged_at: String
        let ai_analysis: String?
    }

    /// `id` is for a meal that already has one, such as an accepted share. Saving it twice keeps one meal.
    func logMeal(
        id: UUID? = nil,
        userId: UUID,
        mealType: String,
        description: String,
        calories: Int?,
        proteinG: Double?,
        carbsG: Double?,
        fatG: Double?,
        fiberG: Double?,
        sugarG: Double? = nil,
        sodiumMg: Double? = nil,
        saturatedFatG: Double? = nil,
        aiAnalysis: String?,
        loggedAt: Date? = nil
    ) async throws {
        let type = Self.normalizedMealType(mealType)
        let meal = "\(userId.atlasId)|\(type)|\(description)|\(calories ?? -1)|\(proteinG ?? -1)|\(carbsG ?? -1)|\(fatG ?? -1)"
        let retry = unsettled.flatMap { $0.meal == meal && Date().timeIntervalSince($0.at) < 15 * 60 ? $0.id : nil }
        let entryID = id ?? retry ?? UUID()
        unsettled = (meal, entryID, Date())
        let date = loggedAt ?? Date()
        try await save([Entry(
            id: entryID.atlasId, user_id: userId.atlasId, meal_type: type, description: description, calories: calories,
            protein_g: proteinG, carbs_g: carbsG, fat_g: fatG, fiber_g: fiberG, sugar_g: sugarG, sodium_mg: sodiumMg,
            saturated_fat_g: saturatedFatG, logged_at: Self.timestamp(date), ai_analysis: aiAnalysis
        )], for: userId, at: date)
        unsettled = nil
    }

    /// Saves every food of the meal or none of them. The draft keeps its IDs, so trying again can't add a food twice.
    func log(_ draft: MealDraft, for account: UUID, now: Date = .now) async throws {
        let date = draft.date(now: now)
        try await save(draft.entries.map { entry in
            let item = entry.item
            return Entry(
                id: entry.id.atlasId, user_id: account.atlasId, meal_type: Self.normalizedMealType(draft.mealType),
                description: entry.name, calories: item?.calories ?? draft.macros.calories,
                protein_g: item?.protein_g ?? draft.macros.proteinG, carbs_g: item?.carbs_g ?? draft.macros.carbsG,
                fat_g: item?.fat_g ?? draft.macros.fatG, fiber_g: item?.fiber_g ?? draft.macros.fiberG, sugar_g: item?.sugar_g,
                sodium_mg: item?.sodium_mg, saturated_fat_g: item?.saturated_fat_g, logged_at: Self.timestamp(date),
                ai_analysis: item == nil && !draft.note.isEmpty ? draft.note : nil
            )
        }, for: account, at: date)
    }

    private static func timestamp(_ date: Date) -> String {
        date.formatted(Date.ISO8601FormatStyle(includingFractionalSeconds: true))
    }

    private func save(_ entries: [Entry], for account: UUID, at date: Date) async throws {
        guard !entries.isEmpty else { return }
        ErrorMonitoring.breadcrumb(feature: "nutrition", operation: "meal_log_started")
        do {
            try await supabase.from("food_logs").upsert(entries, onConflict: "id").execute()
        } catch where String(describing: error).lowercased().contains("food_logs_meal_type_check") && entries.contains(where: { $0.meal_type != "snack" }) {
            // An older database accepts fewer meal types.
            let snacks = entries.map { entry in
                var entry = entry
                entry.meal_type = "snack"
                return entry
            }
            try await supabase.from("food_logs").upsert(snacks, onConflict: "id").execute()
            AppLogger.nutrition.warning("[Nutrition] Saved meal with fallback type 'snack'")
        } catch {
            AppLogger.nutrition.error("[Nutrition] Save error (FULL): \(error)")
            ErrorMonitoring.capture(error, feature: "nutrition", operation: "log_meal")
            throw error
        }

        // Cancel before slower HealthKit/widget work so a concurrently scheduling
        // evening reminder cannot survive a successful database insert.
        NotificationService.shared.recordMealLogged(at: date)

        do {
            try await health?.requestNutritionWriteAuthorization()
            for entry in entries {
                guard let id = UUID(uuidString: entry.id) else { continue }
                try await health?.writeNutrition(
                    foodLogId: id, loggedAt: date, calories: entry.calories, proteinG: entry.protein_g, carbsG: entry.carbs_g,
                    fatG: entry.fat_g, fiberG: entry.fiber_g, sugarG: entry.sugar_g, sodiumMg: entry.sodium_mg
                )
            }
        } catch {
            AppLogger.nutrition.error("[Nutrition] HealthKit write skipped/failed: \(error)")
            ErrorMonitoring.capture(error, feature: "nutrition", operation: "write_meal_to_healthkit")
        }

        // Refresh today's summary so TodayNutritionCard updates immediately
        await fetchTodayLogs(userId: account)
        await WidgetSnapshotBuilder.shared.refresh(userId: account)
        for entry in entries {
            if let id = UUID(uuidString: entry.id) { await AtlasSpotlightIndexer.shared.indexMeal(id: id) }
        }
        ErrorMonitoring.breadcrumb(feature: "nutrition", operation: "meal_log_completed")
    }

    // MARK: - AI Estimate (text)

    private static let textEstimateSystemPrompt = """
    You are a careful sports nutrition analyst. The user will describe what they ate in casual language — \
    abbreviations, brand names, restaurant items, missing quantities, or multiple foods run together. \
    Estimate nutrition using typical cooked edible serving sizes and common label values. \
    Split the meal into real food components, including oils, sauces, drinks, toppings, and sides when implied. \
    Prefer conservative estimates for vague quantities: "small"=0.75 serving, unqualified=1 serving, "large/big"=1.5 servings. \
    If protein powder, bars, packaged foods, or restaurant brands are mentioned, use typical commercial values. \
    The brief_note must tell the user what to do next nutritionally, not just describe the meal. \
    CRITICAL: Respond ONLY with a single valid JSON object. No markdown, no code fences, \
    no extra text before or after. \
    Required format: \
    {"items":[{"name":"Chicken breast","quantity":"200g cooked","grams":200,"calories":330,"protein_g":62,"carbs_g":0,"fat_g":7,"fiber_g":0,"sugar_g":0,"sodium_mg":90,"saturated_fat_g":2,"confidence":"high"}], \
    "total":{"calories":330,"protein_g":62,"carbs_g":0,"fat_g":7,"fiber_g":0,"sugar_g":0,"sodium_mg":90,"saturated_fat_g":2}, \
    "brief_note":"Next meal: add a high-fiber carb and vegetables."} \
    All numeric values must be plain numbers (not strings). \
    Every item MUST include "confidence": "high" when both the food and the amount are clear, "medium" when one is a guess, "low" when both are. \
    Every item MUST include "grams": the estimated total edible weight of that item in grams (a plain number), \
    consistent with the calories and macros you give it, so the amount can be rescaled later. \
    Quantities must be concrete enough to audit later, such as "2 large eggs", "1.5 cups cooked", "30g scoop", or "1 medium". \
    Totals must equal the sum of item values within normal rounding. \
    If the user gives a rough description like "big bowl of pasta" or "2 eggs and toast", \
    make a reasonable estimate — do not refuse or ask for clarification.
    """

    func estimateNutrition(description: String) async -> NutritionEstimate? {
        lastEstimateError = nil
        isEstimating = true
        defer { isEstimating = false }

        let request = ClaudeProxyTextRequest(
            model: ClaudeModel.quick,
            max_tokens: 2_400,
            system: Self.textEstimateSystemPrompt,
            messages: [ClaudeProxyMessage(role: "user", content: description)]
        )

        do {
            let data = try await claudeProxy.invoke(request)
            return decodeEstimate(from: data)
        } catch {
            AppLogger.nutrition.error("[Nutrition] estimateNutrition error: \(ClaudeProxyError.summary(of: error), privacy: .public)")
            ErrorMonitoring.capture(error, feature: "nutrition", operation: "estimate_meal_text")
            setNetworkError(error)
            return nil
        }
    }

    // MARK: - AI Estimate (photo)

    private static let photoEstimateSystemPrompt = """
    You are a careful sports nutrition analyst working from a single photo of a meal. \
    Identify every distinct food on the plate — across ALL cuisines (South Asian, East Asian, \
    Middle Eastern, Latin, African, European, American, etc.). Recognise regional dishes by sight \
    (for example dal, roti, biryani, pho, injera, tacos, tagine) and treat unfamiliar dishes by their \
    visible components rather than guessing a random label. \
    Estimate the portion of each item from visual cues: plate/bowl size, utensils, hands, and how full \
    the container is. When unsure, prefer a typical restaurant/home serving over an extreme value. \
    Split the meal into real food components, including rice, bread, oils, sauces, and drinks when visible. \
    If the user text gives extra detail (dish names, portions, brands, or "this is X"), TRUST IT over the image. \
    The brief_note must tell the user what to do next nutritionally, not just describe the meal. \
    CRITICAL: Respond ONLY with a single valid JSON object. No markdown, no code fences, \
    no extra text before or after. \
    Required format: \
    {"items":[{"name":"Grilled chicken thigh","quantity":"about 150 g","grams":150,"calories":250,"protein_g":30,"carbs_g":0,"fat_g":14,"fiber_g":0,"sugar_g":0,"sodium_mg":95,"saturated_fat_g":4,"confidence":"medium"}], \
    "total":{"calories":250,"protein_g":30,"carbs_g":0,"fat_g":14,"fiber_g":0,"sugar_g":0,"sodium_mg":95,"saturated_fat_g":4}, \
    "brief_note":"Solid protein — add a fist of veg to round it out."} \
    All numeric values must be plain numbers (not strings). \
    Every item MUST include "confidence": "high" when both the food and the amount are clear, "medium" when one is a guess, "low" when both are. \
    Every item MUST include "grams": the estimated total edible weight of that item in grams (a plain number), \
    consistent with the calories and macros, so the user can correct the amount afterwards and have it rescale. \
    Totals must equal the sum of item values within normal rounding. \
    Always return your best estimate — never refuse or ask for a clearer photo.
    """

    /// Vision path: sends the meal photo (plus any optional details the user typed
    /// before uploading) to Claude and returns the same per-item estimate the text
    /// path produces. The image is downscaled and JPEG-compressed off the main
    /// actor first, so the UI stays responsive while it's prepared.
    func estimateNutrition(imageData: Data, details: String) async -> NutritionEstimate? {
        lastEstimateError = nil
        isEstimating = true
        defer { isEstimating = false }

        guard let encoded = await Task.detached(priority: .userInitiated, operation: {
            Self.encodeImageForVision(imageData)
        }).value else {
            lastEstimateError = "Couldn't read that photo. Try taking it again."
            return nil
        }

        let trimmedDetails = details.trimmingCharacters(in: .whitespacesAndNewlines)
        let instruction = trimmedDetails.isEmpty
            ? "Analyze this meal photo and estimate its nutrition."
            : "Analyze this meal photo and estimate its nutrition. Extra details from me: \(trimmedDetails)"

        let request = ClaudeProxyVisionRequest(
            model: ClaudeModel.quick,
            max_tokens: 2_700,
            system: Self.photoEstimateSystemPrompt,
            messages: [ClaudeProxyVisionMessage(role: "user", content: [
                ClaudeProxyVisionContentBlock(
                    type: "image",
                    text: nil,
                    source: ClaudeProxyImageSource(type: "base64", media_type: encoded.mediaType, data: encoded.base64)
                ),
                ClaudeProxyVisionContentBlock(type: "text", text: instruction, source: nil)
            ])]
        )

        do {
            let data = try await claudeProxy.invoke(request)
            return decodeEstimate(from: data)
        } catch {
            AppLogger.nutrition.error("[Nutrition] estimateNutrition(image) error: \(ClaudeProxyError.summary(of: error), privacy: .public)")
            ErrorMonitoring.capture(error, feature: "nutrition", operation: "estimate_meal_photo")
            setNetworkError(error)
            return nil
        }
    }

    private func setNetworkError(_ error: Error) {
        if let urlErr = error as? URLError, urlErr.code == .notConnectedToInternet {
            lastEstimateError = "No internet connection. Check your network and try again."
        } else if ClaudeProxyError.isDailyLimit(error) {
            lastEstimateError = "You used all AI requests for today. Estimates work again tomorrow."
        } else {
            lastEstimateError = "The estimate didn’t arrive. Try again."
        }
    }

    // MARK: - Shared estimate decode

    /// Decodes a Claude proxy response into a `NutritionEstimate`. Shared by the
    /// text and photo paths — both return the same JSON shape. Sets
    /// `lastEstimateError` and returns nil on any parse failure.
    func decodeEstimate(from data: Data) -> NutritionEstimate? {
        guard let response = try? JSONDecoder().decode(ClaudeProxyResponse.self, from: data) else {
            lastEstimateError = "Couldn't read the AI response. Please try again."
            return nil
        }

        guard let parsed = AssistantReply.object(in: response.answer) else {
            lastEstimateError = "Couldn't read the AI response. Please try again."
            return nil
        }

        // Parse items — tolerates alternate key names and numeric strings
        let rawItems = parsed["items"] as? [[String: Any]] ?? []
        let items: [NutritionEstimateItem] = rawItems
            .map(nutritionItem(from:))
            .filter { $0.calories > 0 || $0.protein_g > 0 || $0.carbs_g > 0 || $0.fat_g > 0 }

        // Prefer "total" block; fall back to summing items; fall back to flat response
        var totalCal:   Int
        var totalPro:   Double
        var totalCarbs: Double
        var totalFat:   Double
        var totalFiber: Double
        var totalSugar: Double
        var totalSodium: Double
        var totalSatFat: Double

        if let total = parsed["total"] as? [String: Any] {
            totalCal   = numInt(total,    keys: ["calories"])
            totalPro   = numDouble(total, keys: ["protein_g", "protein"])
            totalCarbs = numDouble(total, keys: ["carbs_g", "carbs", "carbohydrates_g", "carbohydrates"])
            totalFat   = numDouble(total, keys: ["fat_g", "fat"])
            totalFiber = numDouble(total, keys: ["fiber_g", "fiber"])
            totalSugar = numDouble(total, keys: ["sugar_g", "sugar"])
            totalSodium = numDouble(total, keys: ["sodium_mg", "sodium"])
            totalSatFat = numDouble(total, keys: ["saturated_fat_g", "saturated_fat", "sat_fat_g", "satFat"])
        } else if !items.isEmpty {
            let itemTotals = totals(from: items)
            totalCal = itemTotals.calories
            totalPro = itemTotals.protein
            totalCarbs = itemTotals.carbs
            totalFat = itemTotals.fat
            totalFiber = itemTotals.fiber
            totalSugar = itemTotals.sugar
            totalSodium = itemTotals.sodium
            totalSatFat = itemTotals.saturatedFat
        } else {
            // Flat response fallback — AI returned top-level fields directly
            totalCal   = numInt(parsed,    keys: ["calories"])
            totalPro   = numDouble(parsed, keys: ["protein_g", "protein"])
            totalCarbs = numDouble(parsed, keys: ["carbs_g", "carbs", "carbohydrates_g", "carbohydrates"])
            totalFat   = numDouble(parsed, keys: ["fat_g", "fat"])
            totalFiber = numDouble(parsed, keys: ["fiber_g", "fiber"])
            totalSugar = numDouble(parsed, keys: ["sugar_g", "sugar"])
            totalSodium = numDouble(parsed, keys: ["sodium_mg", "sodium"])
            totalSatFat = numDouble(parsed, keys: ["saturated_fat_g", "saturated_fat", "sat_fat_g", "satFat"])
        }

        if !items.isEmpty {
            let itemTotals = totals(from: items)
            if shouldPreferItemTotals(totalCalories: totalCal, itemCalories: itemTotals.calories) {
                totalCal = itemTotals.calories
                totalPro = itemTotals.protein
                totalCarbs = itemTotals.carbs
                totalFat = itemTotals.fat
                totalFiber = itemTotals.fiber
                totalSugar = itemTotals.sugar
                totalSodium = itemTotals.sodium
                totalSatFat = itemTotals.saturatedFat
            }
        }

        guard totalCal > 0 else {
            lastEstimateError = "The AI couldn't estimate nutrition for that meal. Add a detail or try again."
            return nil
        }

        let modelNote = parsed["brief_note"] as? String
            ?? parsed["note"] as? String
            ?? parsed["analysis"] as? String
        let briefNote = cleanBriefNote(modelNote) ?? estimateNote(
            calories: totalCal,
            protein: totalPro,
            carbs: totalCarbs,
            fat: totalFat,
            fiber: totalFiber,
            sugar: totalSugar,
            sodium: totalSodium,
            saturatedFat: totalSatFat
        )

        return NutritionEstimate(
            calories:   totalCal,
            protein_g:  totalPro,
            carbs_g:    totalCarbs,
            fat_g:      totalFat,
            fiber_g:    totalFiber,
            sugar_g:    totalSugar,
            sodium_mg:  totalSodium,
            saturated_fat_g: totalSatFat,
            brief_note: briefNote,
            items:      items
        )
    }

    /// Downscales and JPEG-compresses the photo, then base64-encodes it for the
    /// Claude vision request. Keeps images near ~1024px on the long edge so the
    /// upload stays small and cheap (image tokens ≈ width × height ÷ 750).
    /// `nonisolated` so it can run off the main actor.
    nonisolated private static func encodeImageForVision(_ data: Data) -> (base64: String, mediaType: String)? {
        smallPhoto(data).map { ($0.base64EncodedString(), "image/jpeg") }
    }

    /// The photo as a small JPEG, without the place and the time that a camera writes into it.
    nonisolated static func smallPhoto(_ data: Data, maxDimension: CGFloat = 1024, quality: CGFloat = 0.7) -> Data? {
        guard let image = UIImage(data: data) else { return nil }
        let size = image.size
        guard size.width > 0, size.height > 0 else { return nil }

        let longest = max(size.width, size.height)
        let scale = longest > maxDimension ? maxDimension / longest : 1
        let newSize = CGSize(width: size.width * scale, height: size.height * scale)

        let format = UIGraphicsImageRendererFormat.default()
        format.scale = 1
        format.opaque = true
        let renderer = UIGraphicsImageRenderer(size: newSize, format: format)
        let resized = renderer.image { _ in
            image.draw(in: CGRect(origin: .zero, size: newSize))
        }

        return resized.jpegData(compressionQuality: quality)
    }

    // MARK: - JSON parsing helpers

    private func nutritionItem(from item: [String: Any]) -> NutritionEstimateItem {
        // Prefer an explicit numeric grams field; otherwise try to read a leading
        // number out of the quantity string ("200g cooked" → 200) so photo/text
        // items are still rescalable. Falls back to 0 (row stays read-only).
        let quantityString = cleanQuantity(item["quantity"] as? String)
        var grams = max(0, numDouble(item, keys: ["grams", "grams_g", "weight_g", "weight_grams", "grams_estimate"]))
        if grams == 0 { grams = gramsFromQuantity(quantityString) }

        return NutritionEstimateItem(
            name: cleanFoodName(item["name"] as? String),
            quantity: quantityString,
            grams: grams,
            calories: max(0, numInt(item, keys: ["calories", "kcal"])),
            protein_g: max(0, numDouble(item, keys: ["protein_g", "protein", "proteinGrams"])),
            carbs_g: max(0, numDouble(item, keys: ["carbs_g", "carbs", "carbsGrams", "carbohydrates_g", "carbohydrates"])),
            fat_g: max(0, numDouble(item, keys: ["fat_g", "fat", "fatGrams"])),
            fiber_g: max(0, numDouble(item, keys: ["fiber_g", "fiber"])),
            sugar_g: max(0, numDouble(item, keys: ["sugar_g", "sugar"])),
            saturated_fat_g: max(0, numDouble(item, keys: ["saturated_fat_g", "saturated_fat", "sat_fat_g", "satFat"])),
            sodium_mg: max(0, numDouble(item, keys: ["sodium_mg", "sodium"])),
            confidence: (item["confidence"] as? String).flatMap { Confidence(rawValue: $0.lowercased()) }
        )
    }

    /// Reads a gram weight out of a free-text quantity like "200g cooked" or
    /// "1.5 cups (about 240 g)". Returns 0 when no gram figure is present.
    private func gramsFromQuantity(_ quantity: String) -> Double {
        guard let match = quantity.range(
            of: #"(\d+(?:\.\d+)?)\s*(?:g|grams?)\b"#,
            options: [.regularExpression, .caseInsensitive]
        ) else { return 0 }
        let numberPart = quantity[match].prefix { $0.isNumber || $0 == "." }
        return Double(numberPart) ?? 0
    }

    private func totals(from items: [NutritionEstimateItem]) -> (
        calories: Int,
        protein: Double,
        carbs: Double,
        fat: Double,
        fiber: Double,
        sugar: Double,
        sodium: Double,
        saturatedFat: Double
    ) {
        (
            calories: items.reduce(0) { $0 + $1.calories },
            protein: items.reduce(0) { $0 + $1.protein_g },
            carbs: items.reduce(0) { $0 + $1.carbs_g },
            fat: items.reduce(0) { $0 + $1.fat_g },
            fiber: items.reduce(0) { $0 + $1.fiber_g },
            sugar: items.reduce(0) { $0 + $1.sugar_g },
            sodium: items.reduce(0) { $0 + $1.sodium_mg },
            saturatedFat: items.reduce(0) { $0 + $1.saturated_fat_g }
        )
    }

    private func shouldPreferItemTotals(totalCalories: Int, itemCalories: Int) -> Bool {
        guard itemCalories > 0 else { return false }
        guard totalCalories > 0 else { return true }
        let gap = abs(totalCalories - itemCalories)
        return gap > max(80, Int(Double(itemCalories) * 0.20))
    }

    private func cleanFoodName(_ raw: String?) -> String {
        let cleaned = (raw ?? "Unknown")
            .trimmingCharacters(in: .whitespacesAndNewlines)
            .replacingOccurrences(of: "\n", with: " ")
        return cleaned.isEmpty ? "Unknown" : String(cleaned.prefix(60))
    }

    private func cleanQuantity(_ raw: String?) -> String {
        let cleaned = (raw ?? "")
            .trimmingCharacters(in: .whitespacesAndNewlines)
            .replacingOccurrences(of: "\n", with: " ")
        return String(cleaned.prefix(40))
    }

    private func cleanBriefNote(_ raw: String?) -> String? {
        guard let raw else { return nil }
        let cleaned = raw
            .replacingOccurrences(of: "\n", with: " ")
            .trimmingCharacters(in: .whitespacesAndNewlines)
        guard !cleaned.isEmpty else { return nil }
        return String(cleaned.prefix(150))
    }

    private func estimateNote(
        calories: Int,
        protein: Double,
        carbs: Double,
        fat: Double,
        fiber: Double,
        sugar: Double,
        sodium: Double,
        saturatedFat: Double
    ) -> String {
        let proteinDensity = protein / max(Double(calories), 1) * 100
        if proteinDensity < 5 {
            return "Next meal: anchor it with 30-40g lean protein."
        }
        if fiber < 6, carbs > 35 {
            return "Next meal: choose a higher-fiber carb and add vegetables."
        }
        if sodium > 1200 {
            return "Next meal: keep sodium low with whole foods and water."
        }
        if sugar > 25 {
            return "Next meal: skip sweet drinks and add protein or fruit."
        }
        if saturatedFat > 12 {
            return "Next meal: go leaner on fats and add plants."
        }
        return "Next meal: keep protein steady and add color from produce."
    }

    private func numDouble(_ dict: [String: Any], keys: [String]) -> Double {
        for key in keys {
            if let v = dict[key] {
                if let d = v as? Double { return d }
                if let i = v as? Int { return Double(i) }
                if let s = v as? String, let d = Double(s) { return d }
            }
        }
        return 0
    }

    private func numInt(_ dict: [String: Any], keys: [String]) -> Int {
        for key in keys {
            if let v = dict[key] {
                if let i = v as? Int { return i }
                if let d = v as? Double { return Int(d) }
                if let s = v as? String, let i = Int(s) { return i }
                if let s = v as? String, let d = Double(s) { return Int(d) }
            }
        }
        return 0
    }

    // MARK: - Save / Update Goals

    func saveGoals(
        userId: UUID,
        calorieTarget: Int,
        proteinTargetG: Int,
        fiberTargetG: Int?
    ) async throws {
        let userIdValue = userId.atlasId
        SupabaseService.shared.logUserScopedQuery(table: "nutrition_goals", userId: userIdValue)
        struct GoalPatch: Encodable {
            let daily_calorie_target: Int
            let daily_protein_target_g: Int
            let daily_fiber_target_g: OrNull<Int>?
        }

        // The goals can be missing here because they never loaded. A second active row would hide the first.
        var saved = goals
        if saved == nil { saved = try await activeGoals(userId: userId) }
        if let activeGoal = saved {
            try await supabase
                .from("nutrition_goals")
                .update(GoalPatch(
                    daily_calorie_target: calorieTarget,
                    daily_protein_target_g: proteinTargetG,
                    daily_fiber_target_g: OrNull(fiberTargetG, shown: goals != nil)
                ))
                .eq("id", value: activeGoal.id.uuidString.lowercased())
                .eq("user_id", value: userIdValue)
                .execute()
            await fetchGoals(userId: userId)
            return
        }

        struct GoalInsert: Encodable {
            let id: String
            let user_id: String
            let daily_calorie_target: Int
            let daily_protein_target_g: Int
            let daily_fiber_target_g: Int?
            let is_active: Bool
        }

        let row = GoalInsert(
            id: UUID().uuidString.lowercased(),
            user_id: userIdValue,
            daily_calorie_target: calorieTarget,
            daily_protein_target_g: proteinTargetG,
            daily_fiber_target_g: fiberTargetG,
            is_active: true
        )

        try await supabase
            .from("nutrition_goals")
            .insert(row)
            .execute()

        await fetchGoals(userId: userId)
    }

    // MARK: - Delete Meal

    func deleteMeal(id: UUID, userId: UUID) async {
        do {
            try await removeMeal(id, userId: userId)
        } catch {
            AppLogger.nutrition.error("[Nutrition] deleteMeal error: \(error)")
            ErrorMonitoring.capture(error, feature: "nutrition", operation: "delete_meal")
        }
    }

    /// Removes the meal everywhere. Throws when it is still in the log.
    func removeMeal(_ id: UUID, userId: UUID) async throws {
        try await supabase
            .from("food_logs")
            .delete()
            .eq("id", value: id)
            .eq("user_id", value: userId.atlasId)
            .execute()
        try? await health?.deleteNutrition(foodLogId: id)
        await AtlasSpotlightIndexer.shared.deleteMeal(id: id)
        await fetchTodayLogs(userId: userId)
        await WidgetSnapshotBuilder.shared.refresh(userId: userId)
    }

    // MARK: - Update Meal

    func updateMeal(
        id: UUID,
        userId: UUID,
        mealType: String,
        description: String,
        calories: Int?,
        proteinG: Double?,
        carbsG: Double?,
        fatG: Double?,
        fiberG: Double?,
        sugarG: Double? = nil,
        sodiumMg: Double? = nil,
        saturatedFatG: Double? = nil,
        aiAnalysis: String? = nil,
        loggedAt: Date
    ) async throws {
        struct MealPatch: Encodable {
            let meal_type: String
            let description: String
            let calories: OrNull<Int>
            let protein_g: OrNull<Double>
            let carbs_g: OrNull<Double>
            let fat_g: OrNull<Double>
            let fiber_g: OrNull<Double>
            let sugar_g: OrNull<Double>
            let sodium_mg: OrNull<Double>
            let saturated_fat_g: OrNull<Double>
            let ai_analysis: OrNull<String>
            let logged_at: String
        }
        let patch = MealPatch(
            meal_type: Self.normalizedMealType(mealType),
            description: description,
            calories: OrNull(calories),
            protein_g: OrNull(proteinG),
            carbs_g: OrNull(carbsG),
            fat_g: OrNull(fatG),
            fiber_g: OrNull(fiberG),
            sugar_g: OrNull(sugarG),
            sodium_mg: OrNull(sodiumMg),
            saturated_fat_g: OrNull(saturatedFatG),
            ai_analysis: OrNull(aiAnalysis),
            logged_at: Timestamp.text(loggedAt)
        )
        try await supabase
            .from("food_logs")
            .update(patch)
            .eq("id", value: id.uuidString.lowercased())
            .eq("user_id", value: userId.atlasId)
            .execute()
        do {
            try await health?.deleteNutrition(foodLogId: id)
            try await health?.requestNutritionWriteAuthorization()
            try await health?.writeNutrition(
                foodLogId: id, loggedAt: loggedAt, calories: calories, proteinG: proteinG,
                carbsG: carbsG, fatG: fatG, fiberG: fiberG, sugarG: sugarG, sodiumMg: sodiumMg
            )
        } catch {
            AppLogger.nutrition.error("[Nutrition] HealthKit update skipped/failed: \(error)")
            ErrorMonitoring.capture(error, feature: "nutrition", operation: "update_healthkit_meal")
        }
        await fetchTodayLogs(userId: userId)
        await WidgetSnapshotBuilder.shared.refresh(userId: userId)
        await AtlasSpotlightIndexer.shared.indexMeal(id: id)
        AppLogger.nutrition.info("[Nutrition] Updated meal \(id.uuidString, privacy: .private(mask: .hash)) → \(mealType, privacy: .private), \(calories ?? 0, privacy: .private) kcal")
    }

    // MARK: - Fetch logs for a specific date

    func fetchLogs(for date: Date, userId: UUID) async -> [FoodLog] {
        do {
            return try await logs(on: date, userId: userId)
        } catch {
            ErrorMonitoring.capture(error, feature: "nutrition", operation: "fetch_logs_for_date")
            return []
        }
    }

    /// The meals of one local day, in order. Throws when the request fails, which is different from no meals.
    func logs(on date: Date, userId: UUID) async throws -> [FoodLog] {
        try await logsByDay(from: date, to: date, userId: userId).values.first ?? []
    }

    // MARK: - Fetch logs for a date range (week strip / cross-month)

    func fetchLogsForRange(from startDate: Date, to endDate: Date, userId: UUID) async -> [Date: [FoodLog]] {
        do {
            return try await logsByDay(from: startDate, to: endDate, userId: userId)
        } catch {
            ErrorMonitoring.capture(error, feature: "nutrition", operation: "fetch_logs_for_range")
            return [:]
        }
    }

    /// Throws when the request fails, which is different from days without meals.
    func logsByDay(from startDate: Date, to endDate: Date, userId: UUID) async throws -> [Date: [FoodLog]] {
        let calendar = Calendar.current
        let start = calendar.startOfDay(for: startDate)
        let end = calendar.date(byAdding: .day, value: 1, to: calendar.startOfDay(for: endDate)) ?? endDate
        let logs: [FoodLog] = try await Pages.all(of: 1_000) { first, last in
            try await supabase
                .from("food_logs")
                .select()
                .eq("user_id", value: userId.atlasId)
                .gte("logged_at", value: start.formatted(.iso8601))
                .lt("logged_at", value: end.formatted(.iso8601))
                .order("logged_at", ascending: true).order("id")
                .range(from: first, to: last)
                .execute()
                .value
        }
        return Dictionary(grouping: logs.filter { $0.loggedAtDate != nil }) {
            calendar.startOfDay(for: $0.loggedAtDate ?? start)
        }
    }

    // MARK: - Fetch logs for a month (for nutrition calendar)

    func fetchLogsForMonth(_ month: Date, userId: UUID) async -> [Date: [FoodLog]] {
        let calendar = Calendar.current
        guard let month = calendar.dateInterval(of: .month, for: month),
              let last = calendar.date(byAdding: .day, value: -1, to: month.end) else { return [:] }
        do {
            return try await logsByDay(from: month.start, to: last, userId: userId)
        } catch {
            ErrorMonitoring.capture(error, feature: "nutrition", operation: "fetch_logs_for_month")
            return [:]
        }
    }

    // MARK: - Nutrition Score Calculation

    /// Weighted score 1–10 for a given day's logs against goals.
    /// Calorie precision 40%, protein 40%, meal consistency 20%.
    func nutritionScore(logs: [FoodLog], goals: NutritionGoals?) -> (score: Double, details: [String]) {
        guard !logs.isEmpty, let goals else { return (0, []) }

        let totalCal = Double(logs.compactMap(\.calories).reduce(0, +))
        let totalPro = logs.compactMap(\.protein_g).reduce(0, +)
        let mealCount = Set(logs.map { NutritionService.normalizedMealType($0.meal_type) }).count

        let calTarget = Double(goals.daily_calorie_target)
        let calFloor  = Double(goals.calorieFloor)
        let proTarget = Double(goals.daily_protein_target_g)

        // Calorie precision (40%) — best at target, degrades above/below
        let calScore: Double
        if totalCal >= calFloor && totalCal <= calTarget + 200 {
            calScore = 10
        } else if totalCal < calFloor {
            let shortfall = calFloor - totalCal
            calScore = max(1, 10 - (shortfall / calFloor) * 10)
        } else {
            let excess = totalCal - (calTarget + 200)
            calScore = max(1, 10 - (excess / calTarget) * 10)
        }

        // Protein precision (40%) — scaled to target
        let proScore: Double = min(10, (totalPro / proTarget) * 10)

        // Meal consistency (20%) — reward logging 3+ distinct meal windows
        let mealScore: Double = min(10, Double(mealCount) * 3.33)

        let weighted = calScore * 0.4 + proScore * 0.4 + mealScore * 0.2
        let rounded = (weighted * 2).rounded() / 2

        let details: [String] = [
            String(format: "Calories: %.1f / 10 (%.0f kcal vs %.0f target)", calScore, totalCal, calTarget),
            String(format: "Protein: %.1f / 10 (%.0fg vs %.0fg target)", proScore, totalPro, proTarget),
            String(format: "Meals: %.1f / 10 (%d distinct windows logged)", mealScore, mealCount)
        ]
        return (rounded, details)
    }

    // MARK: - Fetch logs for a date range (for AI insight)

    func fetchLogsForToday(userId: UUID) async -> [FoodLog] {
        let calendar = Calendar.current
        let startOfDay = calendar.startOfDay(for: Date())
        let endOfDay = calendar.date(byAdding: .day, value: 1, to: startOfDay) ?? startOfDay

        let userIdValue = userId.atlasId
        SupabaseService.shared.logUserScopedQuery(table: "food_logs", userId: userIdValue)

        do {
            let logs: [FoodLog] = try await supabase
                .from("food_logs")
                .select()
                .eq("user_id", value: userIdValue)
                .gte("logged_at", value: Timestamp.text(startOfDay))
                .lt("logged_at", value: Timestamp.text(endOfDay))
                .order("logged_at", ascending: true)
                .execute()
                .value
            return logs
        } catch {
            ErrorMonitoring.capture(error, feature: "nutrition", operation: "fetch_logs_for_today")
            return []
        }
    }
}
