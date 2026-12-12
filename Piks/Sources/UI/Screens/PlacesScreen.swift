import SwiftUI
import MapKit
import CoreImage
import PiksCore

private enum PlacesMapCommand: Equatable {
    case zoomIn(UUID)
    case zoomOut(UUID)
    case fitAll(UUID)
    case zoomToCluster(id: UUID, lat: Double, lng: Double, nextZoom: Double)
}

/// Interactive Places map matching Android's PlacesScreen 1:1:
/// - Minimalist Esri World Gray Canvas (Base + Reference city/country labels, Light & Dark) + detailed OpenStreetMap with Dark Mode color filter
/// - Top floating photo/place summary pill + Refresh button
/// - Bottom-right style (Dark/Light, Simple/Detailed) and zoom (+, -, Fit All) controls
/// - Bottom-left attribution pill & centered Unlock Vault CTA when encrypted items are locked
/// - Cluster sheet with reverse-geocoded place name, coordinates subtitle, Zoom In button, and video duration pills
public struct PlacesScreen: View {
    @Environment(\.piksColors) private var c
    @Bindable var vm: PiksViewModel

    @State private var detailedOsm = false
    @State private var zoomLevel: Double = 3.5
    @State private var selectedCluster: PlaceCluster? = nil
    @State private var clusterPlaceName: String? = nil
    @State private var mapCommand: PlacesMapCommand? = nil

    private var useDarkTiles: Bool {
        switch vm.settings.mapTheme {
        case .dark: return true
        case .light: return false
        case .system: return c.isDark
        }
    }

    private var vaultUnlocked: Bool {
        vm.vault.isUnlocked()
    }

    private var geotagged: [GeotaggedMedia] {
        vm.resolvedGeotaggedMedia()
    }

    private var lockedEncryptedCount: Int {
        guard !vaultUnlocked else { return 0 }
        let source = vm.placesItems.isEmpty ? vm.items : vm.placesItems
        return source.filter(\.isEncrypted).count
    }

    private var clusters: [PlaceCluster] {
        PlaceClusterer.cluster(points: geotagged, zoomLevel: zoomLevel)
    }

    public var body: some View {
        ZStack {
            PiksTileMapView(
                clusters: clusters,
                geotaggedPoints: geotagged,
                useDarkTiles: useDarkTiles,
                detailedOsm: detailedOsm,
                accentColor: UIColor(c.accent),
                accentKey: vm.settings.accentColorHex,
                command: mapCommand,
                onZoomChanged: { z in zoomLevel = z },
                onSelectCluster: { cluster in
                    PiksHaptics.tap()
                    selectedCluster = cluster
                    clusterPlaceName = cluster.items.compactMap(\.item.placeName).first
                        ?? vm.container.placeNameResolver.cachedLabel(
                            lat: cluster.latitude,
                            lng: cluster.longitude
                        )
                    Task {
                        if clusterPlaceName == nil || clusterPlaceName?.isEmpty == true {
                            clusterPlaceName = await vm.container.placeNameResolver.resolve(
                                lat: cluster.latitude,
                                lng: cluster.longitude
                            )
                        }
                    }
                }
            )
            .ignoresSafeArea(edges: .bottom)

            // Top-center floating summary pill + Refresh button
            VStack {
                HStack(spacing: 8) {
                    PiksIconPlaces(active: true, size: 16)
                    Text(summaryPillText)
                        .font(.piks(12.5, weight: .semibold))
                        .foregroundStyle(c.ink)
                        .lineLimit(1)
                    if vm.placesLoading {
                        ProgressView()
                            .tint(c.accent)
                            .scaleEffect(0.75)
                            .frame(width: 24, height: 24)
                    } else {
                        Button {
                            PiksHaptics.tap()
                            Task { await vm.loadPlaces() }
                        } label: {
                            Image(systemName: "arrow.clockwise")
                                .font(.system(size: 13, weight: .semibold))
                                .foregroundStyle(c.muted)
                                .frame(width: 26, height: 26)
                                .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                        .accessibilityLabel("Refresh places")
                    }
                }
                .padding(.leading, 14)
                .padding(.trailing, 8)
                .padding(.vertical, 6)
                .background(c.surface.opacity(0.93))
                .clipShape(Capsule())
                .overlay(Capsule().stroke(c.border, lineWidth: 1))
                .shadow(color: .black.opacity(0.14), radius: 6, y: 2)
                .padding(.top, 10)
                .padding(.horizontal, 12)

                Spacer()
            }

            // Bottom-left attribution pill + Bottom-right style & zoom controls
            VStack {
                Spacer()
                HStack(alignment: .bottom) {
                    Text(detailedOsm ? "© OpenStreetMap · Detailed" : "© Esri · Clean")
                        .font(.piks(10.5, weight: .medium))
                        .foregroundStyle(c.subtle)
                        .padding(.horizontal, 7)
                        .padding(.vertical, 3)
                        .background(c.surface.opacity(0.80))
                        .clipShape(RoundedRectangle(cornerRadius: 6))
                        .padding(.leading, 10)
                        .padding(.bottom, 10)

                    Spacer()

                    VStack(spacing: 8) {
                        // Style card: Light/Dark + Minimal/Detailed
                        VStack(spacing: 0) {
                            Button {
                                PiksHaptics.tap()
                                let next: ThemeMode = useDarkTiles ? .light : .dark
                                vm.settings.setMapTheme(next)
                                Task { await vm.syncProfilePreferences() }
                            } label: {
                                Image(systemName: useDarkTiles ? "sun.max" : "moon")
                                    .font(.system(size: 16, weight: .semibold))
                                    .foregroundStyle(c.accent)
                                    .frame(width: 40, height: 40)
                                    .contentShape(Rectangle())
                            }
                            .buttonStyle(.plain)
                            .accessibilityLabel(useDarkTiles ? "Switch map to light style" : "Switch map to dark style")

                            Rectangle().fill(c.border).frame(width: 24, height: 1)

                            Button {
                                PiksHaptics.tap()
                                detailedOsm.toggle()
                            } label: {
                                Image(systemName: detailedOsm ? "map" : "square.3.layers.3d")
                                    .font(.system(size: 16, weight: .semibold))
                                    .foregroundStyle(detailedOsm ? c.ink : c.accent)
                                    .frame(width: 40, height: 40)
                                    .contentShape(Rectangle())
                            }
                            .buttonStyle(.plain)
                            .accessibilityLabel(detailedOsm ? "Switch to clean minimalist map" : "Switch to detailed OpenStreetMap")
                        }
                        .background(c.surface.opacity(0.93))
                        .clipShape(RoundedRectangle(cornerRadius: 12))
                        .overlay(RoundedRectangle(cornerRadius: 12).stroke(c.border, lineWidth: 1))
                        .shadow(color: .black.opacity(0.14), radius: 5, y: 2)

                        // Zoom card: +, -, Fit All
                        VStack(spacing: 0) {
                            Button {
                                PiksHaptics.tick()
                                mapCommand = .zoomIn(UUID())
                            } label: {
                                Image(systemName: "plus")
                                    .font(.system(size: 16, weight: .semibold))
                                    .foregroundStyle(c.ink)
                                    .frame(width: 40, height: 40)
                                    .contentShape(Rectangle())
                            }
                            .buttonStyle(.plain)
                            .accessibilityLabel("Zoom in")

                            Rectangle().fill(c.border).frame(width: 24, height: 1)

                            Button {
                                PiksHaptics.tick()
                                mapCommand = .zoomOut(UUID())
                            } label: {
                                Image(systemName: "minus")
                                    .font(.system(size: 16, weight: .semibold))
                                    .foregroundStyle(c.ink)
                                    .frame(width: 40, height: 40)
                                    .contentShape(Rectangle())
                            }
                            .buttonStyle(.plain)
                            .accessibilityLabel("Zoom out")

                            if !geotagged.isEmpty {
                                Rectangle().fill(c.border).frame(width: 24, height: 1)

                                Button {
                                    PiksHaptics.tap()
                                    mapCommand = .fitAll(UUID())
                                } label: {
                                    Image(systemName: "viewfinder")
                                        .font(.system(size: 16, weight: .semibold))
                                        .foregroundStyle(c.accent)
                                        .frame(width: 40, height: 40)
                                        .contentShape(Rectangle())
                                }
                                .buttonStyle(.plain)
                                .accessibilityLabel("Fit all places")
                            }
                        }
                        .background(c.surface.opacity(0.93))
                        .clipShape(RoundedRectangle(cornerRadius: 12))
                        .overlay(RoundedRectangle(cornerRadius: 12).stroke(c.border, lineWidth: 1))
                        .shadow(color: .black.opacity(0.14), radius: 5, y: 2)
                    }
                    .padding(.trailing, 12)
                    .padding(.bottom, 16)
                }
            }

            // Centered prompt when empty (or when Vault is locked and encrypted items may hold GPS EXIF)
            if !vm.placesLoading && geotagged.isEmpty {
                VStack(spacing: 8) {
                    Image(systemName: lockedEncryptedCount > 0 ? "lock" : "location.circle")
                        .font(.system(size: 28, weight: .medium))
                        .foregroundStyle(c.accent)
                    Text(lockedEncryptedCount > 0 ? "Unlock Vault to map encrypted photos" : "No location data found")
                        .font(.piks(15.5, weight: .bold))
                        .foregroundStyle(c.ink)
                        .multilineTextAlignment(.center)
                    Text(
                        lockedEncryptedCount > 0
                            ? "\(lockedEncryptedCount) encrypted \(lockedEncryptedCount == 1 ? "item" : "items") may contain private GPS EXIF coordinates."
                            : "Photos and videos uploaded with GPS EXIF metadata appear here privately via OpenStreetMap."
                    )
                    .font(.piks(12.5))
                    .foregroundStyle(c.muted)
                    .multilineTextAlignment(.center)

                    if lockedEncryptedCount > 0 {
                        PiksPrimaryButton(title: "Unlock Vault", icon: "lock.open.fill") {
                            PiksHaptics.tap()
                            vm.showVaultUnlock = true
                        }
                        .frame(maxWidth: 190)
                        .padding(.top, 4)
                    }
                }
                .padding(.horizontal, 20)
                .padding(.vertical, 18)
                .background(c.surface.opacity(0.95))
                .clipShape(RoundedRectangle(cornerRadius: 14))
                .overlay(RoundedRectangle(cornerRadius: 14).stroke(c.border, lineWidth: 1))
                .shadow(color: .black.opacity(0.16), radius: 10, y: 4)
                .padding(.horizontal, 28)
            }
        }
        .sheet(item: $selectedCluster) { cluster in
            NavigationStack {
                ScrollView {
                    VStack(alignment: .leading, spacing: 12) {
                        HStack(alignment: .center, spacing: 10) {
                            VStack(alignment: .leading, spacing: 2) {
                                Text(clusterPlaceName ?? "\(cluster.count) \(cluster.count == 1 ? "Memory" : "Memories") Here")
                                    .font(.piks(18, weight: .bold))
                                    .foregroundStyle(c.ink)
                                    .lineLimit(2)
                                Text(clusterCoordsSubtitle(cluster))
                                    .font(.piks(12))
                                    .foregroundStyle(c.muted)
                            }
                            Spacer()
                            if cluster.count > 1 && zoomLevel < 16.0 {
                                Button {
                                    PiksHaptics.tap()
                                    let target = cluster
                                    let nextZ = min(detailedOsm ? 17.0 : 16.0, zoomLevel + 2.5)
                                    selectedCluster = nil
                                    mapCommand = .zoomToCluster(id: UUID(), lat: target.latitude, lng: target.longitude, nextZoom: nextZ)
                                } label: {
                                    HStack(spacing: 4) {
                                        Image(systemName: "plus").font(.system(size: 11, weight: .bold))
                                        Text("Zoom in").font(.piks(12, weight: .semibold))
                                    }
                                    .foregroundStyle(c.accentInk)
                                    .padding(.horizontal, 10)
                                    .padding(.vertical, 6)
                                    .background(c.accentSoft)
                                    .clipShape(RoundedRectangle(cornerRadius: 8))
                                }
                                .buttonStyle(.plain)
                            }
                        }

                        LazyVGrid(columns: [GridItem(.flexible(), spacing: 4), GridItem(.flexible(), spacing: 4), GridItem(.flexible(), spacing: 4)], spacing: 4) {
                            ForEach(Array(cluster.items.enumerated()), id: \.element.item.id) { idx, geo in
                                Button {
                                    PiksHaptics.tap()
                                    selectedCluster = nil
                                    vm.customLightboxItems = cluster.items.map(\.item)
                                    vm.lightboxIndex = idx
                                } label: {
                                    Color.clear
                                        .aspectRatio(1, contentMode: .fit)
                                        .overlay {
                                            ZStack(alignment: .bottomTrailing) {
                                                PiksMediaThumbView(
                                                    item: geo.item,
                                                    prefetcher: vm.container.prefetcher,
                                                    vaultUnlocked: vaultUnlocked,
                                                    shareKeyVersion: vm.vault.shareKeyVersion
                                                )
                                                if geo.item.isVideo {
                                                    HStack(spacing: 2) {
                                                        Image(systemName: "play.fill").font(.system(size: 8))
                                                        Text(FormatUtils.formatDuration(geo.item.durationSec))
                                                            .font(.piks(9.5, weight: .semibold))
                                                    }
                                                    .foregroundStyle(.white)
                                                    .padding(.horizontal, 5)
                                                    .padding(.vertical, 2)
                                                    .background(.black.opacity(0.60))
                                                    .clipShape(RoundedRectangle(cornerRadius: 4))
                                                    .padding(4)
                                                }
                                            }
                                        }
                                        .clipShape(RoundedRectangle(cornerRadius: 6))
                                }
                                .buttonStyle(.plain)
                            }
                        }
                    }
                    .padding(14)
                }
                .background(c.surface)
                .toolbar {
                    ToolbarItem(placement: .confirmationAction) {
                        Button("Done") { selectedCluster = nil }
                    }
                }
            }
            .presentationDetents([.medium, .large])
        }
    }

    private var summaryPillText: String {
        if vm.placesLoading && geotagged.isEmpty { return "Loading places…" }
        if geotagged.isEmpty { return "No geotagged photos yet" }
        let p = geotagged.count == 1 ? "photo" : "photos"
        let pl = clusters.count == 1 ? "place" : "places"
        return "\(geotagged.count) \(p) · \(clusters.count) \(pl)"
    }

    private func clusterCoordsSubtitle(_ cluster: PlaceCluster) -> String {
        let itemWord = cluster.count == 1 ? "item" : "items"
        if clusterPlaceName != nil {
            return "\(cluster.count) \(itemWord) · " + String(format: "%.3f°, %.3f°", cluster.latitude, cluster.longitude)
        }
        return String(format: "%.4f°, %.4f°", cluster.latitude, cluster.longitude)
    }
}

private final class ClusterAnnotation: NSObject, MKAnnotation {
    let cluster: PlaceCluster
    var coordinate: CLLocationCoordinate2D {
        CLLocationCoordinate2D(latitude: cluster.latitude, longitude: cluster.longitude)
    }
    var title: String? { "\(cluster.count) item\(cluster.count == 1 ? "" : "s")" }

    init(cluster: PlaceCluster) {
        self.cluster = cluster
    }
}

/// High-speed RAM + Disk cached MKTileOverlay for both Esri Canvas and OpenStreetMap (with optional dark color matrix).
/// Eliminates redundant network fetches & dark-mode re-filtering during panning/zooming for flicker-free rendering.
private final class CachedPiksTileOverlay: MKTileOverlay {
    private static let ciContext = CIContext(options: [.useSoftwareRenderer: false])
    private static let ramCache: NSCache<NSString, NSData> = {
        let c = NSCache<NSString, NSData>()
        c.countLimit = 220
        c.totalCostLimit = 28 * 1024 * 1024
        return c
    }()
    private static let tileSession: URLSession = {
        let cachesDir = FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask).first
            ?? FileManager.default.temporaryDirectory
        let diskUrl = cachesDir.appendingPathComponent("piks_map_tiles", isDirectory: true)
        let cache = URLCache(memoryCapacity: 24 * 1024 * 1024, diskCapacity: 80 * 1024 * 1024, directory: diskUrl)
        let cfg = URLSessionConfiguration.default
        cfg.urlCache = cache
        cfg.requestCachePolicy = .returnCacheDataElseLoad
        cfg.httpMaximumConnectionsPerHost = 8
        cfg.httpAdditionalHeaders = ["User-Agent": "PiksIOS/1.0 (Self-Hosted Photo Library)"]
        return URLSession(configuration: cfg)
    }()

    private let cacheNamespace: String
    private let applyDarkOsmFilter: Bool

    init(urlTemplate: String, cacheNamespace: String, applyDarkOsmFilter: Bool = false) {
        self.cacheNamespace = cacheNamespace
        self.applyDarkOsmFilter = applyDarkOsmFilter
        super.init(urlTemplate: urlTemplate)
        self.tileSize = CGSize(width: 256, height: 256)
    }

    override func loadTile(at path: MKTileOverlayPath, result: @escaping (Data?, Error?) -> Void) {
        let memKey = "\(cacheNamespace)_\(path.z)_\(path.x)_\(path.y)" as NSString
        if let hit = Self.ramCache.object(forKey: memKey) {
            result(hit as Data, nil)
            return
        }

        let url = self.url(forTilePath: path)
        var req = URLRequest(url: url, cachePolicy: .returnCacheDataElseLoad, timeoutInterval: 15)
        req.setValue("PiksIOS/1.0 (Self-Hosted Photo Library)", forHTTPHeaderField: "User-Agent")

        Self.tileSession.dataTask(with: req) { [applyDarkOsmFilter] data, _, error in
            guard let data, error == nil else {
                result(data, error)
                return
            }

            let finalData: Data
            if applyDarkOsmFilter, let ciImg = CIImage(data: data) {
                let bias: CGFloat = 240.0 / 255.0
                let filter = CIFilter(name: "CIColorMatrix")
                filter?.setValue(ciImg, forKey: kCIInputImageKey)
                filter?.setValue(CIVector(x: 0.5166, y: -1.2870, z: -0.1296, w: 0), forKey: "inputRVector")
                filter?.setValue(CIVector(x: -0.3834, y: -0.3870, z: -0.1296, w: 0), forKey: "inputGVector")
                filter?.setValue(CIVector(x: -0.3834, y: -1.2870, z: 0.7704, w: 0), forKey: "inputBVector")
                filter?.setValue(CIVector(x: 0, y: 0, z: 0, w: 1), forKey: "inputAVector")
                filter?.setValue(CIVector(x: bias, y: bias, z: bias, w: 0), forKey: "inputBiasVector")
                if let out = filter?.outputImage,
                   let cg = Self.ciContext.createCGImage(out, from: ciImg.extent),
                   let png = UIImage(cgImage: cg).pngData() {
                    finalData = png
                } else {
                    finalData = data
                }
            } else {
                finalData = data
            }

            Self.ramCache.setObject(finalData as NSData, forKey: memKey, cost: finalData.count)
            result(finalData, nil)
        }.resume()
    }
}

private struct PiksTileMapView: UIViewRepresentable {
    let clusters: [PlaceCluster]
    let geotaggedPoints: [GeotaggedMedia]
    let useDarkTiles: Bool
    let detailedOsm: Bool
    let accentColor: UIColor
    let accentKey: String
    let command: PlacesMapCommand?
    let onZoomChanged: (Double) -> Void
    let onSelectCluster: (PlaceCluster) -> Void

    func makeCoordinator() -> Coordinator {
        Coordinator(parent: self)
    }

    func makeUIView(context: Context) -> MKMapView {
        let map = MKMapView()
        map.delegate = context.coordinator
        map.mapType = .mutedStandard
        map.overrideUserInterfaceStyle = useDarkTiles ? .dark : .light
        map.backgroundColor = useDarkTiles
            ? UIColor(red: 34/255, green: 38/255, blue: 44/255, alpha: 1)
            : UIColor(red: 238/255, green: 240/255, blue: 244/255, alpha: 1)
        map.showsCompass = true
        map.showsUserLocation = false
        map.isRotateEnabled = false
        let initialStyleKey = "\(detailedOsm)_\(useDarkTiles)"
        context.coordinator.lastStyleKey = initialStyleKey
        applyOverlay(to: map, coordinator: context.coordinator)
        return map
    }

    func updateUIView(_ map: MKMapView, context: Context) {
        context.coordinator.parent = self
        let styleKey = "\(detailedOsm)_\(useDarkTiles)"
        if context.coordinator.lastStyleKey != styleKey {
            context.coordinator.lastStyleKey = styleKey
            map.overrideUserInterfaceStyle = useDarkTiles ? .dark : .light
            map.backgroundColor = useDarkTiles
                ? UIColor(red: 34/255, green: 38/255, blue: 44/255, alpha: 1)
                : UIColor(red: 238/255, green: 240/255, blue: 244/255, alpha: 1)
            applyOverlay(to: map, coordinator: context.coordinator)
        }

        // Diff annotations incrementally (never wipes unchanged pins -> zero marker flicker!)
        let accentChanged = context.coordinator.lastAccentKey != accentKey
        if accentChanged {
            context.coordinator.lastAccentKey = accentKey
            context.coordinator.pinImageCache.removeAll()
        }

        let newIds = clusters.map(\.id)
        if context.coordinator.lastClusterIds != newIds || accentChanged {
            context.coordinator.lastClusterIds = newIds
            let desiredById = Dictionary(uniqueKeysWithValues: clusters.map { ($0.id, $0) })

            var toRemove: [ClusterAnnotation] = []
            for (id, ann) in context.coordinator.activeAnnotations {
                if desiredById[id] == nil {
                    toRemove.append(ann)
                    context.coordinator.activeAnnotations.removeValue(forKey: id)
                } else if accentChanged, let view = map.view(for: ann) {
                    view.image = context.coordinator.clusterPinImage(
                        count: ann.cluster.count,
                        accentColor: accentColor
                    )
                }
            }
            if !toRemove.isEmpty {
                map.removeAnnotations(toRemove)
            }

            var toAdd: [ClusterAnnotation] = []
            for cluster in clusters where context.coordinator.activeAnnotations[cluster.id] == nil {
                let ann = ClusterAnnotation(cluster: cluster)
                context.coordinator.activeAnnotations[cluster.id] = ann
                toAdd.append(ann)
            }
            if !toAdd.isEmpty {
                map.addAnnotations(toAdd)
            }

            if !context.coordinator.didFitInitialRegion && !geotaggedPoints.isEmpty {
                context.coordinator.didFitInitialRegion = true
                fitAllPoints(on: map, animated: false)
            }
        }

        // Execute imperative map toolbar commands (+, -, Fit All, Cluster Zoom In)
        if let cmd = command, context.coordinator.lastCommand != cmd {
            context.coordinator.lastCommand = cmd
            switch cmd {
            case .zoomIn:
                let span = map.region.span
                let nextSpan = MKCoordinateSpan(
                    latitudeDelta: max(0.002, span.latitudeDelta * 0.5),
                    longitudeDelta: max(0.002, span.longitudeDelta * 0.5)
                )
                map.setRegion(MKCoordinateRegion(center: map.region.center, span: nextSpan), animated: true)
            case .zoomOut:
                let span = map.region.span
                let nextSpan = MKCoordinateSpan(
                    latitudeDelta: min(140.0, span.latitudeDelta * 2.0),
                    longitudeDelta: min(170.0, span.longitudeDelta * 2.0)
                )
                map.setRegion(MKCoordinateRegion(center: map.region.center, span: nextSpan), animated: true)
            case .fitAll:
                fitAllPoints(on: map, animated: true)
            case .zoomToCluster(_, let lat, let lng, let nextZoom):
                let lngDelta = max(0.002, 360.0 / pow(2.0, nextZoom))
                let latDelta = min(140.0, lngDelta * 0.8)
                let region = MKCoordinateRegion(
                    center: CLLocationCoordinate2D(latitude: lat, longitude: lng),
                    span: MKCoordinateSpan(latitudeDelta: latDelta, longitudeDelta: lngDelta)
                )
                map.setRegion(region, animated: true)
            }
        }
    }

    private func fitAllPoints(on map: MKMapView, animated: Bool) {
        guard !geotaggedPoints.isEmpty else { return }
        if geotaggedPoints.count == 1 {
            let pt = geotaggedPoints[0]
            let r = MKCoordinateRegion(
                center: CLLocationCoordinate2D(latitude: pt.latitude, longitude: pt.longitude),
                span: MKCoordinateSpan(latitudeDelta: 0.08, longitudeDelta: 0.08)
            )
            map.setRegion(r, animated: animated)
            return
        }
        var minLat = Double.greatestFiniteMagnitude
        var maxLat = -Double.greatestFiniteMagnitude
        var minLng = Double.greatestFiniteMagnitude
        var maxLng = -Double.greatestFiniteMagnitude
        for p in geotaggedPoints {
            minLat = min(minLat, p.latitude)
            maxLat = max(maxLat, p.latitude)
            minLng = min(minLng, p.longitude)
            maxLng = max(maxLng, p.longitude)
        }
        let latSpan = min(150.0, max(0.04, (maxLat - minLat) * 1.36))
        let lngSpan = min(175.0, max(0.04, (maxLng - minLng) * 1.36))
        let center = CLLocationCoordinate2D(latitude: (minLat + maxLat) / 2.0, longitude: (minLng + maxLng) / 2.0)
        map.setRegion(MKCoordinateRegion(center: center, span: MKCoordinateSpan(latitudeDelta: latSpan, longitudeDelta: lngSpan)), animated: animated)
    }

    private func applyOverlay(to map: MKMapView, coordinator: Coordinator) {
        map.removeOverlays(map.overlays)
        if detailedOsm {
            let osmTemplate = "https://tile.openstreetmap.org/{z}/{x}/{y}.png"
            let overlay = CachedPiksTileOverlay(
                urlTemplate: osmTemplate,
                cacheNamespace: useDarkTiles ? "osm_dark" : "osm_light",
                applyDarkOsmFilter: useDarkTiles
            )
            overlay.canReplaceMapContent = true
            overlay.minimumZ = 0
            overlay.maximumZ = 19
            map.addOverlay(overlay, level: .aboveLabels)
        } else {
            let baseService = useDarkTiles ? "World_Dark_Gray_Base" : "World_Light_Gray_Base"
            let refService = useDarkTiles ? "World_Dark_Gray_Reference" : "World_Light_Gray_Reference"

            let baseOverlay = CachedPiksTileOverlay(
                urlTemplate: "https://services.arcgisonline.com/arcgis/rest/services/Canvas/\(baseService)/MapServer/tile/{z}/{y}/{x}",
                cacheNamespace: useDarkTiles ? "esri_dark_base" : "esri_light_base"
            )
            baseOverlay.canReplaceMapContent = true
            baseOverlay.minimumZ = 0
            baseOverlay.maximumZ = 16
            map.addOverlay(baseOverlay, level: .aboveLabels)

            // Esri World Gray Reference overlay provides crisp city/country labels cleanly on top of base tiles
            let refOverlay = CachedPiksTileOverlay(
                urlTemplate: "https://services.arcgisonline.com/arcgis/rest/services/Canvas/\(refService)/MapServer/tile/{z}/{y}/{x}",
                cacheNamespace: useDarkTiles ? "esri_dark_ref" : "esri_light_ref"
            )
            refOverlay.canReplaceMapContent = false
            refOverlay.minimumZ = 0
            refOverlay.maximumZ = 16
            map.addOverlay(refOverlay, level: .aboveLabels)
        }
    }

    final class Coordinator: NSObject, MKMapViewDelegate {
        var parent: PiksTileMapView
        var lastStyleKey = ""
        var lastAccentKey = ""
        var lastClusterIds: [String] = []
        var activeAnnotations: [String: ClusterAnnotation] = [:]
        var lastEmittedZoom: Double = 3.5
        var lastCommand: PlacesMapCommand? = nil
        var didFitInitialRegion = false
        var pinImageCache: [String: UIImage] = [:]

        init(parent: PiksTileMapView) {
            self.parent = parent
        }

        func mapView(_ mapView: MKMapView, rendererFor overlay: MKOverlay) -> MKOverlayRenderer {
            if let tile = overlay as? MKTileOverlay {
                return MKTileOverlayRenderer(tileOverlay: tile)
            }
            return MKOverlayRenderer(overlay: overlay)
        }

        func mapView(_ mapView: MKMapView, regionDidChangeAnimated animated: Bool) {
            let lngDelta = max(0.0001, mapView.region.span.longitudeDelta)
            let zoom = log2(360.0 / lngDelta)
            if abs(zoom - lastEmittedZoom) >= 0.6 {
                lastEmittedZoom = zoom
                parent.onZoomChanged(zoom)
            }
        }

        func mapView(_ mapView: MKMapView, viewFor annotation: MKAnnotation) -> MKAnnotationView? {
            guard let clusterAnn = annotation as? ClusterAnnotation else { return nil }
            let reuseId = "PiksClusterPin"
            let view = mapView.dequeueReusableAnnotationView(withIdentifier: reuseId)
                ?? MKAnnotationView(annotation: clusterAnn, reuseIdentifier: reuseId)
            view.annotation = clusterAnn
            view.image = clusterPinImage(count: clusterAnn.cluster.count, accentColor: parent.accentColor)
            view.centerOffset = .zero
            view.canShowCallout = false
            return view
        }

        func mapView(_ mapView: MKMapView, didSelect view: MKAnnotationView) {
            if let ann = view.annotation as? ClusterAnnotation {
                parent.onSelectCluster(ann.cluster)
                mapView.deselectAnnotation(ann, animated: false)
            }
        }

        /// Renders a circular canvas cluster pin matching Android's createClusterPinDrawable 1:1:
        /// soft outer halo, filled accent circle, 2.2pt white border ring, centered white dot (single) or bold count (99+).
        func clusterPinImage(count: Int, accentColor: UIColor) -> UIImage {
            let sizePt: CGFloat
            if count >= 50 {
                sizePt = 44
            } else if count >= 10 {
                sizePt = 40
            } else if count > 1 {
                sizePt = 36
            } else {
                sizePt = 28
            }
            let label = count > 1 ? (count > 99 ? "99+" : "\(count)") : "dot"
            let cacheKey = "\(Int(sizePt))_\(label)"
            if let cached = pinImageCache[cacheKey] {
                return cached
            }

            let format = UIGraphicsImageRendererFormat.default()
            format.opaque = false
            let renderer = UIGraphicsImageRenderer(size: CGSize(width: sizePt, height: sizePt), format: format)
            let image = renderer.image { ctx in
                let cg = ctx.cgContext
                let center = CGPoint(x: sizePt / 2, y: sizePt / 2)
                let outerR = sizePt / 2 - 2.0

                // Soft outer halo (alpha 0x44 / 255)
                let haloR = outerR + 1.5
                cg.setFillColor(accentColor.withAlphaComponent(CGFloat(0x44) / 255.0).cgColor)
                cg.fillEllipse(in: CGRect(
                    x: center.x - haloR,
                    y: center.y - haloR,
                    width: haloR * 2,
                    height: haloR * 2
                ))

                // Crisp accent circle
                let innerR = outerR - 1.5
                let innerRect = CGRect(
                    x: center.x - innerR,
                    y: center.y - innerR,
                    width: innerR * 2,
                    height: innerR * 2
                )
                cg.setFillColor(accentColor.cgColor)
                cg.fillEllipse(in: innerRect)

                // White border ring (2.2pt)
                cg.setStrokeColor(UIColor.white.cgColor)
                cg.setLineWidth(2.2)
                cg.strokeEllipse(in: innerRect)

                if count > 1 {
                    let fontSize: CGFloat = label.count >= 3 ? 11 : 13
                    let attrs: [NSAttributedString.Key: Any] = [
                        .font: UIFont.systemFont(ofSize: fontSize, weight: .bold),
                        .foregroundColor: UIColor.white,
                    ]
                    let str = NSString(string: label)
                    let textSize = str.size(withAttributes: attrs)
                    let textRect = CGRect(
                        x: center.x - textSize.width / 2,
                        y: center.y - textSize.height / 2,
                        width: textSize.width,
                        height: textSize.height
                    )
                    str.draw(in: textRect, withAttributes: attrs)
                } else {
                    // Clean inner white dot for single-photo pin (4pt radius)
                    let dotR: CGFloat = 4.0
                    cg.setFillColor(UIColor.white.cgColor)
                    cg.fillEllipse(in: CGRect(
                        x: center.x - dotR,
                        y: center.y - dotR,
                        width: dotR * 2,
                        height: dotR * 2
                    ))
                }
            }
            pinImageCache[cacheKey] = image
            return image
        }
    }
}
