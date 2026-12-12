import Foundation
import Observation
import PiksCore

/// Caches reverse-geocoded place names via Piks server's `/api/media/place-name` endpoint.
@Observable
public final class PlaceNameResolver: @unchecked Sendable {
    @ObservationIgnored private let api: PiksApiClient
    @ObservationIgnored private let lock = NSLock()
    @ObservationIgnored private var cache: [String: String] = [:]
    @ObservationIgnored private var inflight = Set<String>()

    public private(set) var version: Int64 = 0

    public init(api: PiksApiClient) {
        self.api = api
    }

    private func coordKey(lat: Double, lng: Double) -> String {
        String(format: "%.3f,%.3f", lat, lng)
    }

    public func cachedLabel(lat: Double?, lng: Double?) -> String? {
        guard let lat, let lng, PlaceClusterer.isValidCoordinate(lat: lat, lng: lng) else { return nil }
        let key = coordKey(lat: lat, lng: lng)
        return lock.withLock { cache[key] }
    }

    public func resolve(lat: Double, lng: Double) async -> String? {
        guard PlaceClusterer.isValidCoordinate(lat: lat, lng: lng) else { return nil }
        let key = coordKey(lat: lat, lng: lng)
        if let existing = lock.withLock({ cache[key] }) {
            return existing
        }
        let shouldFetch: Bool = lock.withLock {
            if inflight.contains(key) { return false }
            inflight.insert(key)
            return true
        }
        guard shouldFetch else { return nil }
        defer {
            lock.withLock { _ = inflight.remove(key) }
        }

        do {
            let resp = try await api.getPlaceName(lat: lat, lng: lng)
            let label = resp.label?.trimmingCharacters(in: .whitespacesAndNewlines)
            if let label, !label.isEmpty {
                lock.withLock { cache[key] = label }
                await MainActor.run { self.version += 1 }
                return label
            }
        } catch {
            // Ignore transient geocoder failures
        }
        return nil
    }
}
