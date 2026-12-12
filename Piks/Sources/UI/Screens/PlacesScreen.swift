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
                    Image(systemName: "mappin.slash")
                        .font(.system(size: 32))
                        .foregroundStyle(c.muted)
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

        // Refresh annotations only when cluster IDs change
        let newIds = clusters.map(\.id)
        if context.coordinator.lastClusterIds != newIds {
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
        var lastClusterIds: [String] = []
        var didFitInitialRegion = false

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
            let view = mapView.dequeueReusableAnnotationView(withIdentifier: reuseId) as? MKMarkerAnnotationView
                ?? MKMarkerAnnotationView(annotation: clusterAnn, reuseIdentifier: reuseId)
            view.annotation = clusterAnn
            view.markerTintColor = parent.accentColor
            view.glyphText = "\(clusterAnn.cluster.count)"
            view.canShowCallout = false
            return view
        }

        func mapView(_ mapView: MKMapView, didSelect view: MKAnnotationView) {
            if let ann = view.annotation as? ClusterAnnotation {
                parent.onSelectCluster(ann.cluster)
                mapView.deselectAnnotation(ann, animated: false)
            }
        }
    }
}
