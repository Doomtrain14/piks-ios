import SwiftUI
import UIKit
import CoreLocation
import MapLibre
import PiksCore

private let openFreeMapLightStyleURL = URL(string: "https://tiles.openfreemap.org/styles/liberty")!
private let openFreeMapDarkStyleURL = URL(string: "https://tiles.openfreemap.org/styles/fiord")!
private let placesMinZoom: Double = 1.5
private let placesMaxZoom: Double = 19.0

private enum PlacesMapCommand: Equatable {
    case zoomIn(UUID)
    case zoomOut(UUID)
    case fitAll(UUID)
    case zoomToCluster(id: UUID, lat: Double, lng: Double, nextZoom: Double)
}

/// Interactive Places map powered by MapLibre Native + OpenFreeMap vector tiles:
/// - `liberty` style for light mode and `fiord` style for dark mode (backed by OpenStreetMap, zero API key)
/// - Top floating photo/place summary pill + Refresh button
/// - Bottom-right Light/Dark theme and zoom (+, -, Fit All) controls
/// - Bottom-left attribution pill & centered Unlock Vault CTA when encrypted items are locked
/// - Cluster sheet with reverse-geocoded place name, coordinates subtitle, Zoom In button, and video duration pills
public struct PlacesScreen: View {
    @Environment(\.piksColors) private var c
    @Bindable var vm: PiksViewModel

    @State private var zoomLevel: Double = 3.5
    @State private var selectedCluster: PlaceCluster? = nil
    @State private var clusterPlaceInfo: ResolvedPlaceInfo? = nil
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
            PiksMapLibreView(
                clusters: clusters,
                geotaggedPoints: geotagged,
                useDarkTiles: useDarkTiles,
                vaultUnlocked: vaultUnlocked,
                prefetcher: vm.container.prefetcher,
                accentColor: UIColor(c.accent),
                accentKey: vm.settings.accentColorHex,
                command: mapCommand,
                onZoomChanged: { z in zoomLevel = z },
                onSelectCluster: { cluster in
                    PiksHaptics.tap()
                    selectedCluster = cluster
                    let detail = PlaceClusterer.isColocated(cluster) ? "poi" : "area"
                    let anchor = PlaceClusterer.representativeCoordinate(cluster)
                    let cached = vm.container.placeNameResolver.cachedDetails(
                        lat: anchor.latitude,
                        lng: anchor.longitude,
                        detail: detail
                    )
                    let fallback = cluster.items.compactMap(\.item.placeName).first
                    clusterPlaceInfo = cached ?? fallback.map {
                        ResolvedPlaceInfo(label: $0, establishment: nil, addressLine: $0)
                    }
                    if cached == nil {
                        let targetId = cluster.id
                        Task {
                            if let fresh = await vm.container.placeNameResolver.resolveDetails(
                                lat: anchor.latitude,
                                lng: anchor.longitude,
                                detail: detail
                            ), selectedCluster?.id == targetId {
                                clusterPlaceInfo = fresh
                            }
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

            // Bottom-left attribution pill + Bottom-right Light/Dark & zoom controls
            VStack {
                Spacer()
                HStack(alignment: .bottom) {
                    Text("© OpenFreeMap · © OpenStreetMap")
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
                        // Theme card: Light (liberty) / Dark (dark)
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
                        HStack(alignment: .top, spacing: 10) {
                            VStack(alignment: .leading, spacing: 2) {
                                Text(
                                    clusterPlaceInfo?.establishment
                                        ?? clusterPlaceInfo?.addressLine
                                        ?? clusterPlaceInfo?.label
                                        ?? "\(cluster.count) \(cluster.count == 1 ? "Memory" : "Memories") Here"
                                )
                                .font(.piks(18, weight: .bold))
                                .foregroundStyle(c.ink)
                                .lineLimit(2)

                                if clusterPlaceInfo?.establishment != nil,
                                   let genericLocation = clusterPlaceInfo?.addressLine,
                                   !genericLocation.isEmpty {
                                    Text(genericLocation)
                                        .font(.piks(13, weight: .medium))
                                        .foregroundStyle(c.muted)
                                        .lineLimit(2)
                                }

                                Text(clusterCoordsSubtitle(cluster))
                                    .font(.piks(11.5))
                                    .foregroundStyle(c.subtle)
                            }
                            Spacer()
                            if cluster.count > 1 && zoomLevel < placesMaxZoom - 1.0 {
                                Button {
                                    PiksHaptics.tap()
                                    let target = cluster
                                    let nextZ = min(placesMaxZoom, zoomLevel + 2.5)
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
        return "\(cluster.count) \(itemWord) · " + String(format: "%.4f°, %.4f°", cluster.latitude, cluster.longitude)
    }
}

private final class ClusterAnnotation: MLNPointAnnotation {
    let cluster: PlaceCluster

    init(cluster: PlaceCluster) {
        self.cluster = cluster
        super.init()
        self.coordinate = CLLocationCoordinate2D(latitude: cluster.latitude, longitude: cluster.longitude)
        self.title = "\(cluster.count) item\(cluster.count == 1 ? "" : "s")"
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }
}

private final class ClusterPinAnnotationView: MLNAnnotationView {
    private let imageView = UIImageView()

    override init(annotation: (any MLNAnnotation)?, reuseIdentifier: String?) {
        super.init(annotation: annotation, reuseIdentifier: reuseIdentifier)
        isOpaque = false
        backgroundColor = .clear
        imageView.contentMode = .scaleAspectFit
        addSubview(imageView)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    func setPinImage(_ image: UIImage, bottomAnchored: Bool) {
        bounds = CGRect(origin: .zero, size: image.size)
        imageView.frame = bounds
        imageView.image = image
        centerOffset = bottomAnchored
            ? CGVector(dx: 0, dy: -(image.size.height / 2.0 - 2.0))
            : .zero
    }
}

private struct PiksMapLibreView: UIViewRepresentable {
    let clusters: [PlaceCluster]
    let geotaggedPoints: [GeotaggedMedia]
    let useDarkTiles: Bool
    let vaultUnlocked: Bool
    let prefetcher: MediaPrefetcher
    let accentColor: UIColor
    let accentKey: String
    let command: PlacesMapCommand?
    let onZoomChanged: (Double) -> Void
    let onSelectCluster: (PlaceCluster) -> Void

    func makeCoordinator() -> Coordinator {
        Coordinator(parent: self)
    }

    func makeUIView(context: Context) -> MLNMapView {
        let initialURL = useDarkTiles ? openFreeMapDarkStyleURL : openFreeMapLightStyleURL
        let map = MLNMapView(frame: .zero, styleURL: initialURL)
        map.delegate = context.coordinator
        map.minimumZoomLevel = placesMinZoom
        map.maximumZoomLevel = placesMaxZoom
        map.isRotateEnabled = false
        map.isPitchEnabled = false
        map.showsUserLocation = false
        map.logoView.isHidden = true
        map.attributionButton.isHidden = true
        map.setCenter(CLLocationCoordinate2D(latitude: 20.0, longitude: 0.0), zoomLevel: 3.5, animated: false)
        context.coordinator.lastDark = useDarkTiles
        return map
    }

    func updateUIView(_ map: MLNMapView, context: Context) {
        context.coordinator.parent = self
        if context.coordinator.lastDark != useDarkTiles {
            context.coordinator.lastDark = useDarkTiles
            map.styleURL = useDarkTiles ? openFreeMapDarkStyleURL : openFreeMapLightStyleURL
        }

        // Diff annotations incrementally (never wipes unchanged pins -> zero marker flicker!)
        let accentChanged = context.coordinator.lastAccentKey != accentKey
        let vaultChanged = context.coordinator.lastVaultUnlocked != vaultUnlocked
        if accentChanged || vaultChanged {
            context.coordinator.lastAccentKey = accentKey
            context.coordinator.lastVaultUnlocked = vaultUnlocked
            context.coordinator.pinImageCache.removeAll()
        }

        let newIds = clusters.map(\.id)
        if context.coordinator.lastClusterIds != newIds || accentChanged || vaultChanged {
            context.coordinator.lastClusterIds = newIds
            let desiredById = Dictionary(uniqueKeysWithValues: clusters.map { ($0.id, $0) })

            var toRemove: [ClusterAnnotation] = []
            for (id, ann) in context.coordinator.activeAnnotations {
                if desiredById[id] == nil {
                    toRemove.append(ann)
                    context.coordinator.activeAnnotations.removeValue(forKey: id)
                } else if (accentChanged || vaultChanged),
                          let pinView = map.view(for: ann) as? ClusterPinAnnotationView {
                    context.coordinator.configurePinView(pinView, for: ann, in: map)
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
                framePoints(on: map, coordinator: context.coordinator, initial: true, animated: false)
            }
        }

        // Execute imperative map toolbar commands (+, -, Fit All, Cluster Zoom In)
        if let cmd = command, context.coordinator.lastCommand != cmd {
            context.coordinator.lastCommand = cmd
            switch cmd {
            case .zoomIn:
                map.setZoomLevel(min(placesMaxZoom, map.zoomLevel + 1.0), animated: true)
            case .zoomOut:
                map.setZoomLevel(max(placesMinZoom, map.zoomLevel - 1.0), animated: true)
            case .fitAll:
                framePoints(on: map, coordinator: context.coordinator, initial: false, animated: true)
            case .zoomToCluster(_, let lat, let lng, let nextZoom):
                map.setCenter(
                    CLLocationCoordinate2D(latitude: lat, longitude: lng),
                    zoomLevel: min(placesMaxZoom, nextZoom),
                    animated: true
                )
            }
        }
    }

    private func framePoints(on map: MLNMapView, coordinator: Coordinator, initial: Bool, animated: Bool) {
        guard !geotaggedPoints.isEmpty else { return }
        let widthPt = map.bounds.width > 0 ? Double(map.bounds.width) : 390.0
        let heightPt = map.bounds.height > 0 ? Double(map.bounds.height) : 640.0
        guard let target = PlaceClusterer.computeCameraTarget(
            points: geotaggedPoints,
            viewWidthPt: widthPt,
            viewHeightPt: heightPt,
            initial: initial
        ) else { return }
        coordinator.lastEmittedZoom = target.zoom
        map.setCenter(
            CLLocationCoordinate2D(latitude: target.latitude, longitude: target.longitude),
            zoomLevel: target.zoom,
            animated: animated
        )
        let emit = onZoomChanged
        DispatchQueue.main.async {
            emit(target.zoom)
        }
    }

    final class Coordinator: NSObject, MLNMapViewDelegate {
        var parent: PiksMapLibreView
        var lastDark = false
        var lastAccentKey = ""
        var lastVaultUnlocked = false
        var lastClusterIds: [String] = []
        var activeAnnotations: [String: ClusterAnnotation] = [:]
        var lastEmittedZoom: Double = 3.5
        var lastCommand: PlacesMapCommand? = nil
        var didFitInitialRegion = false
        var pinImageCache: [String: UIImage] = [:]
        /// Photos whose pin already popped in; regrouping on zoom or panning back reuses them without animating
        var poppedPinKeys = Set<String>()

        init(parent: PiksMapLibreView) {
            self.parent = parent
            self.lastVaultUnlocked = parent.vaultUnlocked
        }

        func mapView(_ mapView: MLNMapView, regionDidChangeAnimated animated: Bool) {
            let zoom = mapView.zoomLevel
            if abs(zoom - lastEmittedZoom) >= 0.6 {
                lastEmittedZoom = zoom
                parent.onZoomChanged(zoom)
            }
        }

        func mapView(_ mapView: MLNMapView, viewFor annotation: MLNAnnotation) -> MLNAnnotationView? {
            guard let clusterAnn = annotation as? ClusterAnnotation else { return nil }
            let reuseId = "PiksClusterPin"
            let view = (mapView.dequeueReusableAnnotationView(withIdentifier: reuseId) as? ClusterPinAnnotationView)
                ?? ClusterPinAnnotationView(annotation: clusterAnn, reuseIdentifier: reuseId)
            view.annotation = clusterAnn
            configurePinView(view, for: clusterAnn, in: mapView)
            return view
        }

        func configurePinView(_ view: ClusterPinAnnotationView, for clusterAnn: ClusterAnnotation, in mapView: MLNMapView) {
            let cluster = clusterAnn.cluster
            let coverItem = cluster.items.first?.item
            let canShowThumb = coverItem != nil && (!coverItem!.isEncrypted || parent.vaultUnlocked)

            if canShowThumb, let item = coverItem,
               let cachedThumb = parent.prefetcher.cachedThumbnail(mediaId: item.id, isEncrypted: item.isEncrypted) {
                let img = photoClusterPinImage(
                    mediaId: item.id,
                    thumb: cachedThumb,
                    count: cluster.count,
                    accentColor: parent.accentColor
                )
                view.setPinImage(img, bottomAnchored: true)
                return
            }

            let fallback = clusterPinImage(count: cluster.count, accentColor: parent.accentColor)
            view.setPinImage(fallback, bottomAnchored: false)

            if canShowThumb, let item = coverItem {
                let targetClusterId = cluster.id
                let count = cluster.count
                let accent = parent.accentColor
                let prefetcher = parent.prefetcher
                Task { [weak self, weak mapView, weak clusterAnn] in
                    guard let loaded = await prefetcher.loadThumbnail(for: item, maxPixelSize: 144) else { return }
                    await MainActor.run {
                        guard let self, let mapView, let clusterAnn else { return }
                        guard self.activeAnnotations[targetClusterId] === clusterAnn else { return }
                        if let currentView = mapView.view(for: clusterAnn) as? ClusterPinAnnotationView {
                            let img = self.photoClusterPinImage(
                                mediaId: item.id,
                                thumb: loaded,
                                count: count,
                                accentColor: accent
                            )
                            currentView.setPinImage(img, bottomAnchored: true)
                        }
                    }
                }
            }
        }

        func mapView(_ mapView: MLNMapView, didSelect annotation: MLNAnnotation) {
            if let ann = annotation as? ClusterAnnotation {
                parent.onSelectCluster(ann.cluster)
                mapView.deselectAnnotation(ann, animated: false)
            }
        }

        /// Pins grow out of their location point with a springy pop the first time their photo appears.
        func mapView(_ mapView: MLNMapView, didAdd annotationViews: [MLNAnnotationView]) {
            var index = 0
            for view in annotationViews {
                guard let ann = view.annotation as? ClusterAnnotation else { continue }
                let popKey = ann.cluster.items.first?.item.id ?? ann.cluster.id
                guard poppedPinKeys.insert(popKey).inserted else { continue }
                let lift = view.bounds.height * 0.5
                let start: CGFloat = 0.2
                view.transform = CGAffineTransform(translationX: 0, y: lift * (1 - start)).scaledBy(x: start, y: start)
                view.alpha = 0
                UIView.animate(
                    withDuration: 0.5,
                    delay: min(0.3, Double(index) * 0.028),
                    usingSpringWithDamping: 0.58,
                    initialSpringVelocity: 0.6,
                    options: [.allowUserInteraction, .beginFromCurrentState]
                ) {
                    view.transform = .identity
                    view.alpha = 1
                }
                index += 1
            }
        }

        /// Renders a rounded-square photo thumbnail map pin with crisp white border, bottom pointer tail,
        /// soft shadow, and a top-right accent count badge (e.g. 2, 14, 99+) for multi-photo clusters.
        func photoClusterPinImage(mediaId: String, thumb: UIImage, count: Int, accentColor: UIColor) -> UIImage {
            let label = count > 1 ? (count > 99 ? "99+" : "\(count)") : "1"
            let cacheKey = "photo_\(mediaId)_\(label)"
            if let cached = pinImageCache[cacheKey] {
                return cached
            }

            let cardSize: CGFloat = 48
            let padTop: CGFloat = 10
            let padSide: CGFloat = 10
            let tailH: CGFloat = 7
            let padBottom: CGFloat = 4
            let totalSize = CGSize(width: cardSize + padSide * 2, height: padTop + cardSize + tailH + padBottom)

            let format = UIGraphicsImageRendererFormat.default()
            format.opaque = false
            let renderer = UIGraphicsImageRenderer(size: totalSize, format: format)
            let image = renderer.image { ctx in
                let cg = ctx.cgContext
                let cardRect = CGRect(x: padSide, y: padTop, width: cardSize, height: cardSize)
                let cornerR: CGFloat = 10
                let borderW: CGFloat = 2.5

                // White frame with soft drop shadow
                cg.saveGState()
                cg.setShadow(
                    offset: CGSize(width: 0, height: 1.5),
                    blur: 4.5,
                    color: UIColor.black.withAlphaComponent(0.36).cgColor
                )
                let framePath = UIBezierPath(roundedRect: cardRect, cornerRadius: cornerR)
                UIColor.white.setFill()
                framePath.fill()
                cg.restoreGState()

                // Bottom pointer triangle
                let cx = cardRect.midX
                let tail = UIBezierPath()
                tail.move(to: CGPoint(x: cx - 5.5, y: cardRect.maxY - 1))
                tail.addLine(to: CGPoint(x: cx + 5.5, y: cardRect.maxY - 1))
                tail.addLine(to: CGPoint(x: cx, y: cardRect.maxY + tailH))
                tail.close()
                UIColor.white.setFill()
                tail.fill()

                // Center-cropped thumbnail inside rounded inner clip
                let innerRect = cardRect.insetBy(dx: borderW, dy: borderW)
                cg.saveGState()
                UIBezierPath(roundedRect: innerRect, cornerRadius: cornerR - borderW * 0.6).addClip()
                let imgSize = thumb.size
                if imgSize.width > 0 && imgSize.height > 0 {
                    let scale = max(innerRect.width / imgSize.width, innerRect.height / imgSize.height)
                    let drawW = imgSize.width * scale
                    let drawH = imgSize.height * scale
                    let drawRect = CGRect(
                        x: innerRect.midX - drawW / 2,
                        y: innerRect.midY - drawH / 2,
                        width: drawW,
                        height: drawH
                    )
                    thumb.draw(in: drawRect)
                }
                cg.restoreGState()

                // Crisp outer accent hairline
                accentColor.withAlphaComponent(0.52).setStroke()
                framePath.lineWidth = 1.0
                framePath.stroke()

                // Top-right count pill badge for multi-photo clusters
                if count > 1 {
                    let badgeText = count > 99 ? "99+" : "\(count)"
                    let attrs: [NSAttributedString.Key: Any] = [
                        .font: UIFont.systemFont(ofSize: 10.5, weight: .bold),
                        .foregroundColor: UIColor.white,
                    ]
                    let nsStr = NSString(string: badgeText)
                    let textSize = nsStr.size(withAttributes: attrs)
                    let badgeH: CGFloat = 19
                    let badgeW = max(badgeH, textSize.width + 10)
                    let badgeRight = min(totalSize.width - 2, cardRect.maxX + 6)
                    let badgeTop = max(2, cardRect.minY - 6)
                    let badgeRect = CGRect(x: badgeRight - badgeW, y: badgeTop, width: badgeW, height: badgeH)

                    let badgePath = UIBezierPath(roundedRect: badgeRect, cornerRadius: badgeH / 2)
                    accentColor.setFill()
                    badgePath.fill()
                    UIColor.white.setStroke()
                    badgePath.lineWidth = 1.8
                    badgePath.stroke()

                    let textRect = CGRect(
                        x: badgeRect.midX - textSize.width / 2,
                        y: badgeRect.midY - textSize.height / 2,
                        width: textSize.width,
                        height: textSize.height
                    )
                    nsStr.draw(in: textRect, withAttributes: attrs)
                }
            }
            pinImageCache[cacheKey] = image
            return image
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
