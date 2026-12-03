import Foundation
import Observation

@MainActor
@Observable
final class RecentHistory {
    private static let searchKey = "recentSearches"
    private static let locationKey = "recentLocations"
    private static let limit = 20

    private let preferences: UserDefaults
    @ObservationIgnored private(set) var clearGeneration = 0
    private(set) var searches: [String]
    private(set) var locations: [String]

    init(preferences: UserDefaults) {
        self.preferences = preferences
        searches = preferences.stringArray(forKey: Self.searchKey) ?? []
        locations = preferences.stringArray(forKey: Self.locationKey) ?? []
    }

    func recordSearch(_ query: String) {
        guard !query.isEmpty else { return }
        searches = Self.promoting(query, in: searches)
        preferences.set(searches, forKey: Self.searchKey)
    }

    func recordLocation(_ url: URL, after generation: Int) {
        guard generation == clearGeneration else { return }
        locations = Self.promoting(url.path, in: locations)
        preferences.set(locations, forKey: Self.locationKey)
    }

    func clear() {
        clearGeneration += 1
        searches = []
        locations = []
        preferences.removeObject(forKey: Self.searchKey)
        preferences.removeObject(forKey: Self.locationKey)
    }

    private static func promoting(_ entry: String, in entries: [String]) -> [String] {
        [entry] + entries.lazy.filter { $0 != entry }.prefix(limit - 1)
    }
}
