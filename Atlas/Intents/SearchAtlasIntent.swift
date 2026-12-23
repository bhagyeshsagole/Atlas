import AppIntents

@available(iOS 27, *)
@AppIntent(schema: .system.searchInApp)
struct SearchAtlasIntent: ShowInAppSearchResultsIntent {
    static var searchScopes: [StringSearchScope] { [.general] }

    var criteria: StringSearchCriteria

    @MainActor
    func perform() async throws -> some IntentResult {
        AppDeepLinkRouter.shared.pendingAction = .search(term: criteria.term)
        return .result()
    }
}
