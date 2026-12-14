import Foundation
import CoreLocation
import Observation
import PiksCore

public struct ResolvedPlaceInfo: Codable, Equatable, Sendable {
    public let label: String
    public let establishment: String?
    public let addressLine: String?

    public init(label: String, establishment: String? = nil, addressLine: String? = nil) {
        self.label = label
        self.establishment = establishment
        self.addressLine = addressLine
    }
}

/// Caches structured reverse-geocoded place details (establishment name + street/city/country
/// addressLine) via Piks server's `/api/media/place-name` endpoint, persisted in UserDefaults
/// with a CLGeocoder fallback when offline.
@Observable
public final class PlaceNameResolver: @unchecked Sendable {
    private static let storageKey = "piks_place_names_v3"

    @ObservationIgnored private let api: PiksApiClient
    @ObservationIgnored private let lock = NSLock()
    @ObservationIgnored private var cache: [String: ResolvedPlaceInfo] = [:]
    @ObservationIgnored private var inflight = Set<String>()

    public private(set) var version: Int64 = 0

    public init(api: PiksApiClient) {
        self.api = api
        if let data = UserDefaults.standard.data(forKey: Self.storageKey),
           let decoded = try? JSONDecoder().decode([String: ResolvedPlaceInfo].self, from: data) {
            self.cache = decoded
        }
    }

    private func coordKey(lat: Double, lng: Double, detail: String = "poi") -> String {
        if detail == "area" {
            return String(format: "area3:%.2f,%.2f", lat, lng)
        }
        return String(format: "poi3:%.4f,%.4f", lat, lng)
    }

    public func cachedDetails(lat: Double?, lng: Double?, detail: String = "poi") -> ResolvedPlaceInfo? {
        guard let lat, let lng, PlaceClusterer.isValidCoordinate(lat: lat, lng: lng) else { return nil }
        let key = coordKey(lat: lat, lng: lng, detail: detail)
        return lock.withLock { cache[key] }
    }

    public func cachedLabel(lat: Double?, lng: Double?, detail: String = "poi") -> String? {
        cachedDetails(lat: lat, lng: lng, detail: detail)?.label
    }

    public func resolveDetails(lat: Double, lng: Double, detail: String = "poi") async -> ResolvedPlaceInfo? {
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

        var resolved: ResolvedPlaceInfo? = nil
        do {
            let resp = try await api.getPlaceName(lat: lat, lng: lng, detail: detail)
            let label = resp.label?.trimmingCharacters(in: .whitespacesAndNewlines)
            if let label, !label.isEmpty {
                let est = resp.establishment?.trimmingCharacters(in: .whitespacesAndNewlines)
                let addr = resp.addressLine?.trimmingCharacters(in: .whitespacesAndNewlines)
                resolved = ResolvedPlaceInfo(
                    label: label,
                    establishment: (est?.isEmpty == false) ? est : nil,
                    addressLine: (addr?.isEmpty == false) ? addr : nil
                )
            }
        } catch {
            // Fall through to on-device CLGeocoder
        }

        if resolved == nil {
            resolved = await fallbackCLGeocoder(lat: lat, lng: lng, detail: detail)
        }

        if let info = resolved {
            let snapshot: [String: ResolvedPlaceInfo] = lock.withLock {
                cache[key] = info
                if cache.count > 400 {
                    let dropKeys = Array(cache.keys.prefix(cache.count - 400))
                    for k in dropKeys { cache.removeValue(forKey: k) }
                }
                return cache
            }
            if let encoded = try? JSONEncoder().encode(snapshot) {
                UserDefaults.standard.set(encoded, forKey: Self.storageKey)
            }
            await MainActor.run { self.version += 1 }
            return info
        }
        return nil
    }

    public func resolve(lat: Double, lng: Double, detail: String = "poi") async -> String? {
        await resolveDetails(lat: lat, lng: lng, detail: detail)?.label
    }

    private func fallbackCLGeocoder(lat: Double, lng: Double, detail: String) async -> ResolvedPlaceInfo? {
        let geocoder = CLGeocoder()
        let location = CLLocation(latitude: lat, longitude: lng)
        guard let placemark = try? await geocoder.reverseGeocodeLocation(location).first else {
            return nil
        }
        let road = placemark.thoroughfare?.trimmingCharacters(in: .whitespacesAndNewlines)
        let city = placemark.locality ?? placemark.subAdministrativeArea
        let region = placemark.administrativeArea
        let country = placemark.country
        let rawVenue = detail == "poi" ? placemark.areasOfInterest?.first?.trimmingCharacters(in: .whitespacesAndNewlines) : nil
        let venue = (rawVenue?.isEmpty == false) ? rawVenue : nil

        func appendUnique(_ list: inout [String], _ value: String?) {
            guard let v = value?.trimmingCharacters(in: .whitespacesAndNewlines), !v.isEmpty else { return }
            if !list.contains(where: { $0.caseInsensitiveCompare(v) == .orderedSame }) {
                list.append(v)
            }
        }

        var addrParts: [String] = []
        if detail == "poi", let road, !road.isEmpty {
            appendUnique(&addrParts, road)
            appendUnique(&addrParts, city ?? region)
            appendUnique(&addrParts, country)
        } else {
            appendUnique(&addrParts, city)
            appendUnique(&addrParts, region)
            appendUnique(&addrParts, country)
        }
        let addressLine = addrParts.isEmpty ? nil : addrParts.joined(separator: ", ")

        var labelParts: [String] = []
        if let venue {
            appendUnique(&labelParts, venue)
            appendUnique(&labelParts, city ?? region)
            appendUnique(&labelParts, country)
        } else if let addressLine {
            labelParts.append(addressLine)
        }
        let label = labelParts.joined(separator: ", ")
        guard !label.isEmpty else { return nil }
        return ResolvedPlaceInfo(label: label, establishment: venue, addressLine: addressLine)
    }
}
