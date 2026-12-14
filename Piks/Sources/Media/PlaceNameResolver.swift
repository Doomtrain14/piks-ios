import Foundation
import CoreLocation
import Observation
import PiksCore

/// Caches reverse-geocoded place names (including establishment/POI names when available)
/// via Piks server's `/api/media/place-name` endpoint, persisted in UserDefaults with a
/// CLGeocoder fallback when offline.
@Observable
public final class PlaceNameResolver: @unchecked Sendable {
    private static let storageKey = "piks_place_names_v2"

    @ObservationIgnored private let api: PiksApiClient
    @ObservationIgnored private let lock = NSLock()
    @ObservationIgnored private var cache: [String: String] = [:]
    @ObservationIgnored private var inflight = Set<String>()

    public private(set) var version: Int64 = 0

    public init(api: PiksApiClient) {
        self.api = api
        if let saved = UserDefaults.standard.dictionary(forKey: Self.storageKey) as? [String: String] {
            self.cache = saved
        }
    }

    private func coordKey(lat: Double, lng: Double, detail: String = "poi") -> String {
        if detail == "area" {
            return String(format: "area:%.2f,%.2f", lat, lng)
        }
        return String(format: "poi:%.4f,%.4f", lat, lng)
    }

    public func cachedLabel(lat: Double?, lng: Double?, detail: String = "poi") -> String? {
        guard let lat, let lng, PlaceClusterer.isValidCoordinate(lat: lat, lng: lng) else { return nil }
        let key = coordKey(lat: lat, lng: lng, detail: detail)
        return lock.withLock { cache[key] }
    }

    public func resolve(lat: Double, lng: Double, detail: String = "poi") async -> String? {
        guard PlaceClusterer.isValidCoordinate(lat: lat, lng: lng) else { return nil }
        let key = coordKey(lat: lat, lng: lng, detail: detail)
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

        var resolvedLabel: String? = nil
        do {
            let resp = try await api.getPlaceName(lat: lat, lng: lng, detail: detail)
            let label = resp.label?.trimmingCharacters(in: .whitespacesAndNewlines)
            if let label, !label.isEmpty {
                resolvedLabel = label
            }
        } catch {
            // Fall through to on-device CLGeocoder
        }

        if resolvedLabel == nil {
            resolvedLabel = await fallbackCLGeocoder(lat: lat, lng: lng, detail: detail)
        }

        if let label = resolvedLabel, !label.isEmpty {
            let snapshot: [String: String] = lock.withLock {
                cache[key] = label
                if cache.count > 400 {
                    let dropKeys = Array(cache.keys.prefix(cache.count - 400))
                    for k in dropKeys { cache.removeValue(forKey: k) }
                }
                return cache
            }
            UserDefaults.standard.set(snapshot, forKey: Self.storageKey)
            await MainActor.run { self.version += 1 }
            return label
        }
        return nil
    }

    private func fallbackCLGeocoder(lat: Double, lng: Double, detail: String) async -> String? {
        let geocoder = CLGeocoder()
        let location = CLLocation(latitude: lat, longitude: lng)
        guard let placemark = try? await geocoder.reverseGeocodeLocation(location).first else {
            return nil
        }
        let city = placemark.locality ?? placemark.subAdministrativeArea
        let region = placemark.administrativeArea
        let country = placemark.country
        let venue: String? = detail == "poi" ? placemark.areasOfInterest?.first?.trimmingCharacters(in: .whitespacesAndNewlines) : nil

        var parts: [String] = []
        func appendUnique(_ value: String?) {
            guard let v = value?.trimmingCharacters(in: .whitespacesAndNewlines), !v.isEmpty else { return }
            if !parts.contains(where: { $0.caseInsensitiveCompare(v) == .orderedSame }) {
                parts.append(v)
            }
        }
        if let venue, !venue.isEmpty {
            appendUnique(venue)
            appendUnique(city ?? region)
            appendUnique(country)
        } else {
            appendUnique(city)
            appendUnique(region)
            appendUnique(country)
        }
        return parts.isEmpty ? nil : parts.joined(separator: ", ")
    }
}
