import Foundation

/// One queue instance per account. Consumers submit the same mutation ID on every retry.
/// Account removal, destructive operations and permission changes are never queued.
actor MutationQueue {
    enum Kind: String, Codable, Sendable { case saveSession, saveMeal, saveTemplate, saveRow }
    enum Failure: Error { case wrongAccount, conflictingID, invalidReceipt, corruptFile }
    struct Item: Codable, Sendable, Equatable, Identifiable {
        let id: UUID
        let owner: UUID
        let kind: Kind
        let payload: Data
        var attempts = 0
        var nextAttempt: Date
        var requiresReview = false
        /// Names the row this item writes. A newer copy takes the place of one that is still waiting.
        var key: String?
        /// The key of an item that has to arrive first, such as the workout a set belongs to.
        var needs: String?
    }

    private let owner: UUID
    private let url: URL
    private var items: [Item]
    private var inProgress: UUID?

    init(owner: UUID, directory: URL = .applicationSupportDirectory) throws {
        self.owner = owner
        var root = directory.appending(path: "AtlasPendingWrites", directoryHint: .isDirectory)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        var attributes = URLResourceValues()
        attributes.isExcludedFromBackup = true
        try root.setResourceValues(attributes)
        let location = root.appending(path: owner.uuidString + ".json")
        url = location
        do {
            let data = try Data(contentsOf: location)
            let stored = try JSONDecoder().decode([Item].self, from: data)
            guard stored.allSatisfy({ $0.owner == owner }),
                  Set(stored.map(\.id)).count == stored.count else { throw Failure.corruptFile }
            items = stored
        } catch CocoaError.fileReadNoSuchFile {
            items = []
        }
    }

    func enqueue(_ item: Item) throws {
        guard item.owner == owner else { throw Failure.wrongAccount }
        if let previous = items.first(where: { $0.id == item.id }) {
            guard previous.kind == item.kind, previous.payload == item.payload else { throw Failure.conflictingID }
            return
        }
        var next = items
        if let key = item.key, let index = next.firstIndex(where: { $0.key == key && $0.id != inProgress }) {
            next[index] = item
        } else {
            next.append(item)
        }
        try persist(next)
    }

    /// Only issue one delivery at a time. Do not leapfrog a prerequisite awaiting retry.
    /// Rows with a key are independent, so one that has to wait doesn't hold up the others.
    func claim(for account: UUID, at now: Date, skipping: Set<UUID> = []) throws -> Item? {
        guard owner == account else { throw Failure.wrongAccount }
        guard inProgress == nil else { return nil }
        for (index, item) in items.enumerated() where !item.requiresReview && item.nextAttempt <= now && !skipping.contains(item.id) {
            let earlier = items[..<index]
            if item.key == nil, earlier.contains(where: { $0.key == nil }) { continue }
            if let needs = item.needs, earlier.contains(where: { $0.key == needs }) { continue }
            inProgress = item.id
            return item
        }
        return nil
    }

    func complete(_ id: UUID) throws {
        guard id == inProgress, items.contains(where: { $0.id == id }) else { throw Failure.invalidReceipt }
        defer { inProgress = nil }
        try persist(items.filter { $0.id != id })
    }

    func failed(_ id: UUID, transient: Bool, at now: Date) throws {
        guard id == inProgress, let index = items.firstIndex(where: { $0.id == id }) else { throw Failure.invalidReceipt }
        defer { inProgress = nil }
        var next = items
        next[index].attempts += 1
        next[index].requiresReview = !transient || next[index].attempts >= 6
        let delay = min(300, 5 * pow(2, Double(next[index].attempts - 1)))
        next[index].nextAttempt = now.addingTimeInterval(delay)
        try persist(next)
    }

    /// Nothing was wrong with the item, such as without a connection. It doesn't count as an attempt.
    func postpone(_ id: UUID, until date: Date) throws {
        guard id == inProgress, let index = items.firstIndex(where: { $0.id == id }) else { throw Failure.invalidReceipt }
        defer { inProgress = nil }
        var next = items
        next[index].nextAttempt = date
        try persist(next)
    }

    func retry(_ id: UUID, for account: UUID, at now: Date) throws {
        guard account == owner else { throw Failure.wrongAccount }
        guard inProgress == nil, let index = items.firstIndex(where: { $0.id == id }) else { throw Failure.invalidReceipt }
        var next = items
        next[index].requiresReview = false
        next[index].attempts = 0
        next[index].nextAttempt = now
        try persist(next)
    }

    /// Takes a row out before it was sent. False when it is on its way or already gone.
    func withdraw(_ key: String) throws -> Bool {
        guard let index = items.firstIndex(where: { $0.key == key && $0.id != inProgress }) else { return false }
        var next = items
        next.remove(at: index)
        try persist(next)
        return true
    }

    /// Takes out a row that wasn't sent together with every row that waits for it, so none of them arrives without it.
    func withdrawAll(_ key: String) throws {
        let next = items.filter { $0.id == inProgress || ($0.key != key && $0.needs != key) }
        if next.count != items.count { try persist(next) }
    }

    /// Gives up on a row that the server turned down. A row that can still arrive stays.
    func discard(_ id: UUID) throws {
        guard let item = items.first(where: { $0.id == id }), item.requiresReview, id != inProgress else { throw Failure.invalidReceipt }
        try persist(items.filter { $0.id != id })
    }

    func pending(for account: UUID) throws -> [Item] {
        guard account == owner else { throw Failure.wrongAccount }
        return items
    }

    private func persist(_ next: [Item]) throws {
        let data = try JSONEncoder().encode(next)
        try data.write(to: url, options: [.atomic, .completeFileProtection])
        items = next
    }
}
