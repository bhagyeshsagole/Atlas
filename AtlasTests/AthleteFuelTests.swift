#if DEBUG
import XCTest
import SwiftUI
@testable import Atlas

@MainActor
final class AthleteFuelTests: XCTestCase {
    func testReviewDoesNotLogFood() async throws {
        let now = PreviewScene.noon
        let stores = await PreviewScene.food.stores()
        let first = await PreviewScene.dayOne.stores()
        defer { stores.close(); first.close() }
        let water = stores.fuel.drinks
        let meals = stores.fuel.templates
        for dark in [true, false] {
            try await render("athlete-food", dark: dark) { FoodInsights(stores: stores, now: now) }
            try await render("athlete-vital-weight", dark: dark) { WeightPage(stores: stores, now: now) }
            try await render("athlete-library", dark: dark) { MealLibrary(stores: stores, target: now, now: now) }
            try await render("athlete-water", dark: dark) { IntakeForm(stores: stores, kind: .water, now: now) }
            try await render("athlete-coffee", dark: dark) { IntakeForm(stores: stores, kind: .caffeine, now: now) }
        }
        try await render("athlete-food-first", dark: true) { FoodInsights(stores: first, now: now) }
        try await render("athlete-food-AX5", dark: true, size: .accessibility5) { FoodInsights(stores: stores, now: now) }
        try await render("athlete-library-XXXL", dark: false, size: .xxxLarge) { MealLibrary(stores: stores, target: now, now: now) }
        XCTAssertEqual(stores.fuel.drinks, water)
        XCTAssertEqual(stores.fuel.templates, meals)
    }
}
#endif
