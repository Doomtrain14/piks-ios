import SwiftUI
import MapKit
import PiksCore

/// Interactive Places map matching Android's PlacesScreen 1:1:
/// - Minimalist Esri World Gray Canvas (Light & Dark synced with mapTheme) + detailed OpenStreetMap tile toggle
/// - Zoom-aware PlaceClusterer pins with photo counts
/// - Cluster sheet with reverse-geocoded place name opening Lightbox
public struct PlacesScreen: View {
    @Environment(\.piksColors) private var c
    @Bindable var vm: PiksViewModel

    @State private var detailedOsm = false
    @State private var zoomLevel: Double = 3.0
    @State private var selectedCluster: PlaceCluster? = nil
    @State private var clusterPlaceName: String? = nil

    private var useDarkTiles: Bool {
        switch vm.settings.mapTheme {
        case .dark: return true
        case .light: return false
        case .system: return c.isDark
        }
    }

    private var geotagged: [GeotaggedMedia] {
        vm.resolvedGeotaggedMedia()
    }

    private var clusters: [PlaceCluster] {
        PlaceClusterer.cluster(points: geotagged, zoomLevel: zoomLevel)
    }

    public var body: some View {
        ZStack(alignment: .topTrailing) {
            PiksTileMapView(
                clusters: clusters,
                useDarkTiles: useDarkTiles,
                detailedOsm: detailedOsm,
                accentColor: UIColor(c.accent),
                accentKey: vm.settings.accentColorHex,
                onZoomChanged: { z in zoomLevel = z },
                onSelectCluster: { cluster in
                    selectedCluster = cluster
                    clusterPlaceName = vm.container.placeNameResolver.cachedLabel(
                        lat: cluster.latitude,
                        lng: cluster.longitude
                    )
                    Task {
                        clusterPlaceName = await vm.container.placeNameResolver.resolve(
                            lat: cluster.latitude,
                            lng: cluster.longitude
                        )
                    }
                }
            )
            .ignoresSafeArea(edges: .bottom)

            // Floating map controls
            VStack(spacing: 8) {
                Button {
                    detailedOsm.toggle()
                } label: {
                    Label(detailedOsm ? "OSM" : "Minimal", systemImage: detailedOsm ? "map.fill" : "map")
                        .font(.piks(12, weight: .bold))
                        .foregroundStyle(c.ink)
                        .padding(.horizontal, 12)
                        .padding(.vertical, 8)
                        .background(c.surface.opacity(0.95))
                        .clipShape(Capsule())
                        .overlay(Capsule().stroke(c.borderStrong, lineWidth: 1))
                        .shadow(radius: 4)
                }
                .buttonStyle(.plain)

                Button {
                    let next: ThemeMode = useDarkTiles ? .light : .dark
                    vm.settings.setMapTheme(next)
                    Task { await vm.syncProfilePreferences() }
                } label: {
                    Image(systemName: useDarkTiles ? "sun.max.fill" : "moon.fill")
                        .font(.system(size: 14, weight: .semibold))
                        .foregroundStyle(c.ink)
                        .frame(width: 36, height: 36)
                        .background(c.surface.opacity(0.95))
                        .clipShape(Circle())
                        .overlay(Circle().stroke(c.borderStrong, lineWidth: 1))
                        .shadow(radius: 4)
                }
                .buttonStyle(.plain)
            }
            .padding(12)

            if vm.placesLoading && geotagged.isEmpty {
                ProgressView("Loading places...")
                    .padding(14)
                    .background(c.surface.opacity(0.92))
                    .clipShape(RoundedRectangle(cornerRadius: 10))
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else if geotagged.isEmpty {
                VStack(spacing: 8) {
                    PiksIconPlaces(active: false, size: 32, inactiveTint: c.muted)
                    Text("No geotagged photos yet")
                        .font(.piks(14, weight: .bold))
                        .foregroundStyle(c.ink)
                }
                .padding(16)
                .background(c.surface.opacity(0.92))
                .clipShape(RoundedRectangle(cornerRadius: 12))
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            }
        }
        .sheet(item: $selectedCluster) { cluster in
            NavigationStack {
                ScrollView {
                    LazyVGrid(columns: [GridItem(.adaptive(minimum: 104), spacing: 6)], spacing: 6) {
                        ForEach(Array(cluster.items.enumerated()), id: \.element.item.id) { idx, geo in
                            Button {
                                selectedCluster = nil
                                vm.customLightboxItems = cluster.items.map(\.item)
                                vm.lightboxIndex = idx
                            } label: {
                                PiksMediaThumbView(
                                    item: geo.item,
                                    prefetcher: vm.container.prefetcher,
                                    vaultUnlocked: vm.vault.isUnlocked()
                                )
                                .aspectRatio(1, contentMode: .fit)
                                .clipShape(RoundedRectangle(cornerRadius: 8))
                            }
                            .buttonStyle(.plain)
                        }
                    }
                    .padding(12)
                }
                .background(c.canvas)
                .navigationTitle(clusterPlaceName ?? "\(cluster.count) Photo\(cluster.count == 1 ? "" : "s")")
                .navigationBarTitleDisplayMode(.inline)
                .toolbar {
                    ToolbarItem(placement: .confirmationAction) {
                        Button("Done") { selectedCluster = nil }
                    }
                }
            }
            .presentationDetents([.medium, .large])
        }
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

private struct PiksTileMapView: UIViewRepresentable {
    let clusters: [PlaceCluster]
    let useDarkTiles: Bool
    let detailedOsm: Bool
    let accentColor: UIColor
    let accentKey: String
    let onZoomChanged: (Double) -> Void
    let onSelectCluster: (PlaceCluster) -> Void

    func makeCoordinator() -> Coordinator {
        Coordinator(parent: self)
    }

    func makeUIView(context: Context) -> MKMapView {
        let map = MKMapView()
        map.delegate = context.coordinator
        map.showsCompass = true
        map.showsUserLocation = false
        applyOverlay(to: map, coordinator: context.coordinator)
        return map
    }

    func updateUIView(_ map: MKMapView, context: Context) {
        context.coordinator.parent = self
        let styleKey = "\(detailedOsm)_\(useDarkTiles)"
        if context.coordinator.lastStyleKey != styleKey {
            applyOverlay(to: map, coordinator: context.coordinator)
            context.coordinator.lastStyleKey = styleKey
        }

        // Refresh annotations when cluster IDs or accent color change
        let newIds = clusters.map(\.id)
        let accentChanged = context.coordinator.lastAccentKey != accentKey
        if accentChanged {
            context.coordinator.lastAccentKey = accentKey
            context.coordinator.pinImageCache.removeAll()
        }
        if context.coordinator.lastClusterIds != newIds || accentChanged {
            context.coordinator.lastClusterIds = newIds
            map.removeAnnotations(map.annotations)
            map.addAnnotations(clusters.map(ClusterAnnotation.init))

            if !context.coordinator.didFitInitialRegion && !clusters.isEmpty {
                context.coordinator.didFitInitialRegion = true
                if clusters.count == 1 {
                    let r = MKCoordinateRegion(
                        center: CLLocationCoordinate2D(latitude: clusters[0].latitude, longitude: clusters[0].longitude),
                        span: MKCoordinateSpan(latitudeDelta: 0.2, longitudeDelta: 0.2)
                    )
                    map.setRegion(r, animated: false)
                } else {
                    map.showAnnotations(map.annotations, animated: false)
                }
            }
        }
    }

    private func applyOverlay(to map: MKMapView, coordinator: Coordinator) {
        map.removeOverlays(map.overlays)
        let template: String
        if detailedOsm {
            template = "https://tile.openstreetmap.org/{z}/{x}/{y}.png"
        } else if useDarkTiles {
            template = "https://services.arcgisonline.com/arcgis/rest/services/Canvas/World_Dark_Gray_Base/MapServer/tile/{z}/{y}/{x}"
        } else {
            template = "https://services.arcgisonline.com/arcgis/rest/services/Canvas/World_Light_Gray_Base/MapServer/tile/{z}/{y}/{x}"
        }
        let overlay = MKTileOverlay(urlTemplate: template)
        overlay.canReplaceMapContent = true
        overlay.minimumZ = 0
        // Esri World Gray Canvas tiles only exist up to zoom 16; clamping prevents "Map data not yet available" tiles.
        overlay.maximumZ = detailedOsm ? 19 : 16
        map.addOverlay(overlay, level: .aboveLabels)
    }

    final class Coordinator: NSObject, MKMapViewDelegate {
        var parent: PiksTileMapView
        var lastStyleKey = ""
        var lastAccentKey = ""
        var lastClusterIds: [String] = []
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
            parent.onZoomChanged(zoom)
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
        private func clusterPinImage(count: Int, accentColor: UIColor) -> UIImage {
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
