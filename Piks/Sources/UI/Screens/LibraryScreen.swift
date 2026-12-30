import SwiftUI
import CoreLocation
import MapLibre
import Photos
import PiksCore

private let libOpenFreeMapLightURL = URL(string: "https://tiles.openfreemap.org/styles/liberty")!
private let libOpenFreeMapDarkURL = URL(string: "https://tiles.openfreemap.org/styles/fiord")!

@MainActor
private enum LibraryOpenFreeMapSnapshotCache {
    private static var cache: [String: UIImage] = [:]
    static func get(_ key: String) -> UIImage? { cache[key] }
    static func put(_ key: String, _ image: UIImage) {
        if cache.count > 6, let oldest = cache.keys.first {
            cache.removeValue(forKey: oldest)
        }
        cache[key] = image
    }
}

/// Dedicated Library tab featuring 2×2 quick button pills (Recently Uploaded, Favorites,
/// Device Folders, Trash), People (AI face folder collage) & Places (OpenFreeMap / OpenStreetMap
/// MLNMapSnapshotter map snapshot with pin indicator, zero API key), and Utilities.
public struct LibraryScreen: View {
    @Environment(\.piksColors) private var c
    @Bindable var vm: PiksViewModel

    private enum SubDestination: Hashable {
        case deviceFolders
        case people
        case duplicates
        case largeFiles
        case recent
        case favorites
        case trash
        case places
    }

    @State private var activeSub: SubDestination? = nil
    @State private var mapSnapshotImage: UIImage? = nil
    @State private var mapSnapshotKey: String = ""
    @State private var activeSnapshotter: MLNMapSnapshotter? = nil
    @State private var showFreeUpSpaceSheet = false
    @State private var confirmCleanup = false

    private var allKnownMedia: [MediaItem] {
        var seen = Set<String>()
        var merged: [MediaItem] = []
        for item in vm.items + vm.placesItems where (item.deletedAt ?? "").isEmpty {
            if seen.insert(item.id).inserted { merged.append(item) }
        }
        return merged
    }

    private var topClusterCoordinate: (coord: CLLocationCoordinate2D, count: Int)? {
        let unlocked = vm.vault.isUnlocked()
        _ = vm.vault.metaVersion
        var pts: [(Double, Double)] = []
        for item in vm.placesItems {
            let exif: MediaExifInfo? = item.isEncrypted
                ? (unlocked ? vm.vault.getCachedMetadata(mediaId: item.id)?.exif : nil)
                : item.exif
            if let lat = exif?.latitude, let lng = exif?.longitude,
               lat.isFinite, lng.isFinite, abs(lat) <= 90, abs(lng) <= 180,
               !(lat == 0 && lng == 0) {
                pts.append((lat, lng))
            }
        }
        guard !pts.isEmpty else { return nil }
        var buckets: [String: [(Double, Double)]] = [:]
        for p in pts {
            let key = "\(Int((p.0 * 10).rounded())),\(Int((p.1 * 10).rounded()))"
            buckets[key, default: []].append(p)
        }
        let best = buckets.values.max(by: { $0.count < $1.count }) ?? pts
        let avgLat = best.reduce(0.0) { $0 + $1.0 } / Double(best.count)
        let avgLng = best.reduce(0.0) { $0 + $1.1 } / Double(best.count)
        return (CLLocationCoordinate2D(latitude: avgLat, longitude: avgLng), pts.count)
    }

    public var body: some View {
        Group {
            if let deviceFolder = vm.selectedOnDeviceFolder {
                OnDeviceFolderDetailView(vm: vm, folder: deviceFolder)
            } else if let dest = activeSub {
                subViewContent(for: dest)
            } else {
                libraryHomeScroll
            }
        }
        .onAppear {
            if vm.placesItems.isEmpty {
                Task { await vm.loadPlaces() }
            }
            if !allKnownMedia.isEmpty {
                vm.container.faceClustering.scanLibrary(items: allKnownMedia, forceRescan: false)
            }
            Task { await vm.scanLocalCleanup(clearSummary: false) }
            refreshMapSnapshotIfNeeded()
        }
        .sheet(isPresented: $showFreeUpSpaceSheet, onDismiss: {
            if vm.localCleanupProgress == nil { vm.localCleanupSummary = nil }
        }) {
            libraryFreeUpSpaceSheet
        }
        .onChange(of: vm.placesItems.count) { _, _ in
            refreshMapSnapshotIfNeeded()
        }
        .onChange(of: c.isDark) { _, _ in
            refreshMapSnapshotIfNeeded()
        }
        .onChange(of: vm.section) { _, sec in
            if sec == .library && activeSub != nil && vm.selectedOnDeviceFolder == nil {
                activeSub = nil
            }
        }
    }

    // MARK: - Library Home

    private var libraryHomeScroll: some View {
        let cardRadius: CGFloat = vm.settings.roundedGridCorners ? 16 : 6
        let fc = vm.container.faceClustering
        let namedFirst = fc.people.filter { !$0.name.isEmpty } + fc.people.filter { $0.name.isEmpty }
        let uniqueFaces = Array(namedFirst.prefix(9))
        let gridDim = uniqueFaces.count >= 5 ? 3 : 2
        let placesInfo = topClusterCoordinate

        return ScrollView {
            VStack(alignment: .leading, spacing: 18) {
                // 2x2 Quick Library Button Pills
                VStack(spacing: 10) {
                    HStack(spacing: 10) {
                        libraryPillButton(title: "Recently Uploaded", icon: "clock", tint: c.accent) {
                            vm.navigate(to: .recent)
                            activeSub = .recent
                        }
                        libraryPillButton(title: "Favorites", icon: "heart.fill", tint: Color(hex: 0xF43F5E)) {
                            vm.navigate(to: .favorites)
                            activeSub = .favorites
                        }
                    }
                    HStack(spacing: 10) {
                        libraryPillButton(title: "Device Folders", icon: "iphone", tint: Color(hex: 0x0EA5E9)) {
                            activeSub = .deviceFolders
                        }
                        let trashCount = vm.user?.trashCount ?? 0
                        libraryPillButton(
                            title: "Trash",
                            icon: "trash",
                            tint: c.danger,
                            badge: trashCount > 0 ? "\(trashCount)" : nil
                        ) {
                            vm.navigate(to: .trash)
                            activeSub = .trash
                        }
                    }
                }

                // People & Places 2-column visual folder cards
                VStack(alignment: .leading, spacing: 10) {
                    Text("PEOPLE & PLACES")
                        .font(.piks(.caption2, weight: .bold))
                        .foregroundStyle(c.subtle)

                    HStack(spacing: 12) {
                        // People folder card (2x2 or 3x3 face collage)
                        Button {
                            PiksHaptics.tap()
                            activeSub = .people
                        } label: {
                            VStack(alignment: .leading, spacing: 0) {
                                ZStack(alignment: .topTrailing) {
                                    Color.clear
                                        .aspectRatio(1, contentMode: .fit)
                                        .background(c.surfaceSubtle)
                                        .overlay {
                                            VStack(spacing: 4) {
                                                ForEach(0..<gridDim, id: \.self) { row in
                                                    HStack(spacing: 4) {
                                                        ForEach(0..<gridDim, id: \.self) { col in
                                                            let idx = row * gridDim + col
                                                            let person = idx < uniqueFaces.count ? uniqueFaces[idx] : nil
                                                            ZStack {
                                                                c.surface
                                                                if let person, let uiImg = UIImage(contentsOfFile: person.cropPath) {
                                                                    Image(uiImage: uiImg)
                                                                        .resizable()
                                                                        .scaledToFill()
                                                                } else {
                                                                    Image(systemName: "face.smiling")
                                                                        .font(.piks(gridDim == 3 ? 13 : 18))
                                                                        .foregroundStyle(c.subtle.opacity(0.45))
                                                                }
                                                            }
                                                            .clipShape(RoundedRectangle(cornerRadius: gridDim == 3 ? 6 : 10))
                                                        }
                                                    }
                                                }
                                            }
                                            .padding(6)
                                        }
                                        .clipped()

                                    if fc.scanning {
                                        Text("Scanning…")
                                            .font(.piks(.caption2, weight: .semibold))
                                            .foregroundStyle(.white)
                                            .padding(.horizontal, 6)
                                            .padding(.vertical, 3)
                                            .background(Color.black.opacity(0.60))
                                            .clipShape(Capsule())
                                            .padding(6)
                                    }
                                }

                                VStack(alignment: .leading, spacing: 2) {
                                    Text("People")
                                        .font(.piks(.subheadline, weight: .bold))
                                        .foregroundStyle(c.ink)
                                    Text(
                                        !fc.people.isEmpty
                                            ? "\(fc.people.count) \(fc.people.count == 1 ? "person" : "people")"
                                            : (fc.scanning ? "Detecting faces…" : "Tap to scan faces")
                                    )
                                    .font(.piks(.caption))
                                    .foregroundStyle(c.muted)
                                    .lineLimit(1)
                                }
                                .padding(.horizontal, 12)
                                .padding(.vertical, 10)
                            }
                            .background(c.surface)
                            .clipShape(RoundedRectangle(cornerRadius: cardRadius))
                            .overlay(RoundedRectangle(cornerRadius: cardRadius).stroke(c.border, lineWidth: 1))
                            .piksBubbleReveal(
                                itemKey: "lib_card_people",
                                revealKey: "lib_home_\(fc.people.count)",
                                staggerIndex: 0
                            )
                        }
                        .buttonStyle(.plain)

                        // Places Map Snapshot Card (OpenFreeMap / OpenStreetMap MLNMapSnapshotter + pin indicator)
                        Button {
                            PiksHaptics.tap()
                            vm.navigate(to: .places)
                            activeSub = .places
                        } label: {
                            VStack(alignment: .leading, spacing: 0) {
                                ZStack {
                                    Color.clear
                                        .aspectRatio(1, contentMode: .fit)
                                        .overlay {
                                            if let snap = mapSnapshotImage {
                                                Image(uiImage: snap)
                                                    .resizable()
                                                    .scaledToFill()
                                            } else {
                                                LinearGradient(
                                                    colors: [
                                                        c.accent.opacity(c.isDark ? 0.24 : 0.14),
                                                        Color(hex: 0x10B981).opacity(c.isDark ? 0.18 : 0.12),
                                                    ],
                                                    startPoint: .topLeading,
                                                    endPoint: .bottomTrailing
                                                )
                                            }
                                        }
                                        .clipped()

                                    // Center map pin indicator
                                    ZStack {
                                        Circle()
                                            .fill(c.accent)
                                            .frame(width: 40, height: 40)
                                            .overlay(Circle().stroke(Color.white.opacity(0.9), lineWidth: 2.5))
                                            .shadow(color: .black.opacity(0.28), radius: 6, y: 3)
                                        Image(systemName: "mappin.and.ellipse")
                                            .font(.piks(18, weight: .bold))
                                            .foregroundStyle(.white)
                                    }

                                    if let info = placesInfo {
                                        VStack {
                                            HStack {
                                                Spacer()
                                                Text("\(info.count) pins")
                                                    .font(.piks(.caption2, weight: .semibold))
                                                    .foregroundStyle(.white)
                                                    .padding(.horizontal, 7)
                                                    .padding(.vertical, 3)
                                                    .background(Color.black.opacity(0.62))
                                                    .clipShape(Capsule())
                                            }
                                            Spacer()
                                        }
                                        .padding(7)
                                    }
                                }

                                VStack(alignment: .leading, spacing: 2) {
                                    Text("Places")
                                        .font(.piks(.subheadline, weight: .bold))
                                        .foregroundStyle(c.ink)
                                    Text(placesInfo != nil ? "\(placesInfo!.count) geotagged" : "Open photo map")
                                        .font(.piks(.caption))
                                        .foregroundStyle(c.muted)
                                        .lineLimit(1)
                                }
                                .padding(.horizontal, 12)
                                .padding(.vertical, 10)
                            }
                            .background(c.surface)
                            .clipShape(RoundedRectangle(cornerRadius: cardRadius))
                            .overlay(RoundedRectangle(cornerRadius: cardRadius).stroke(c.border, lineWidth: 1))
                            .piksBubbleReveal(
                                itemKey: "lib_card_places",
                                revealKey: "lib_home_\(placesInfo?.count ?? 0)",
                                staggerIndex: 1
                            )
                        }
                        .buttonStyle(.plain)
                    }
                }

                // Utilities Section (Duplicate Photo Detection + Large File Finder)
                VStack(alignment: .leading, spacing: 10) {
                    Text("UTILITIES")
                        .font(.piks(.caption2, weight: .bold))
                        .foregroundStyle(c.subtle)

                    VStack(spacing: 0) {
                        Button {
                            PiksHaptics.tap()
                            activeSub = .duplicates
                        } label: {
                            HStack(spacing: 12) {
                                Image(systemName: "square.on.square")
                                    .font(.piks(18, weight: .semibold))
                                    .foregroundStyle(c.accent)
                                    .frame(width: 40, height: 40)
                                    .background(c.accentSoft)
                                    .clipShape(RoundedRectangle(cornerRadius: 11))
                                VStack(alignment: .leading, spacing: 2) {
                                    Text("Duplicate Photo Detection")
                                        .font(.piks(.subheadline, weight: .semibold))
                                        .foregroundStyle(c.ink)
                                    Text("AI & exact match scan to clean up copies")
                                        .font(.piks(.caption))
                                        .foregroundStyle(c.muted)
                                }
                                Spacer()
                                Image(systemName: "chevron.right")
                                    .font(.piks(12, weight: .semibold))
                                    .foregroundStyle(c.subtle)
                            }
                            .padding(14)
                            .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)

                        Rectangle().fill(c.border).frame(height: 1).padding(.leading, 66)

                        Button {
                            PiksHaptics.tap()
                            activeSub = .largeFiles
                        } label: {
                            HStack(spacing: 12) {
                                Image(systemName: "externaldrive.fill")
                                    .font(.piks(18, weight: .semibold))
                                    .foregroundStyle(c.warning)
                                    .frame(width: 40, height: 40)
                                    .background(c.warningSoft)
                                    .clipShape(RoundedRectangle(cornerRadius: 11))
                                VStack(alignment: .leading, spacing: 2) {
                                    Text("Large File Finder")
                                        .font(.piks(.subheadline, weight: .semibold))
                                        .foregroundStyle(c.ink)
                                    Text("Top 20 largest files in descending order")
                                        .font(.piks(.caption))
                                        .foregroundStyle(c.muted)
                                }
                                Spacer()
                                Image(systemName: "chevron.right")
                                    .font(.piks(12, weight: .semibold))
                                    .foregroundStyle(c.subtle)
                            }
                            .padding(14)
                            .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)

                        Rectangle().fill(c.border).frame(height: 1).padding(.leading, 66)

                        Button {
                            PiksHaptics.tap()
                            Task { await vm.scanLocalCleanup(clearSummary: true) }
                            showFreeUpSpaceSheet = true
                        } label: {
                            HStack(spacing: 12) {
                                Image(systemName: "sparkles")
                                    .font(.piks(18, weight: .semibold))
                                    .foregroundStyle(c.success)
                                    .frame(width: 40, height: 40)
                                    .background(c.successSoft)
                                    .clipShape(RoundedRectangle(cornerRadius: 11))
                                VStack(alignment: .leading, spacing: 2) {
                                    Text("Free Up Device Space")
                                        .font(.piks(.subheadline, weight: .semibold))
                                        .foregroundStyle(c.ink)
                                    Text(
                                        vm.scanningLocalCleanup
                                            ? "Scanning backed-up media…"
                                            : (!vm.localCleanupScan.items.isEmpty
                                                ? "\(vm.localCleanupScan.items.count) backed-up items · \(FormatUtils.formatBytes(vm.localCleanupScan.totalReclaimableBytes)) reclaimable"
                                                : "Remove local copies of safely backed-up media")
                                    )
                                    .font(.piks(.caption))
                                    .foregroundStyle(c.muted)
                                    .lineLimit(1)
                                }
                                Spacer()
                                Image(systemName: "chevron.right")
                                    .font(.piks(12, weight: .semibold))
                                    .foregroundStyle(c.subtle)
                            }
                            .padding(14)
                            .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                    }
                    .background(c.surface)
                    .clipShape(RoundedRectangle(cornerRadius: 16))
                    .overlay(RoundedRectangle(cornerRadius: 16).stroke(c.border, lineWidth: 1))
                }
            }
            .padding(14)
        }
        .background(c.canvas)
    }

    private func libraryPillButton(
        title: String,
        icon: String,
        tint: Color,
        badge: String? = nil,
        action: @escaping () -> Void
    ) -> some View {
        Button {
            PiksHaptics.tap()
            action()
        } label: {
            HStack(spacing: 9) {
                Image(systemName: icon)
                    .font(.piks(15, weight: .semibold))
                    .foregroundStyle(tint)
                    .frame(width: 32, height: 32)
                    .background(tint.opacity(0.14))
                    .clipShape(Circle())
                Text(title)
                    .font(.piks(13.5, weight: .semibold))
                    .foregroundStyle(c.ink)
                    .lineLimit(1)
                    .minimumScaleFactor(0.82)
                Spacer(minLength: 0)
                if let badge {
                    Text(badge)
                        .font(.piks(11.5, weight: .bold))
                        .foregroundStyle(c.subtle)
                        .monospacedDigit()
                }
            }
            .padding(.horizontal, 12)
            .frame(height: 54)
            .frame(maxWidth: .infinity)
            .background(c.surface)
            .clipShape(Capsule())
            .overlay(Capsule().stroke(c.border, lineWidth: 1))
        }
        .buttonStyle(.plain)
    }

    private func refreshMapSnapshotIfNeeded() {
        guard let info = topClusterCoordinate else { return }
        let key = "\(String(format: "%.3f,%.3f", info.coord.latitude, info.coord.longitude))_\(c.isDark)"
        if let cached = LibraryOpenFreeMapSnapshotCache.get(key) {
            mapSnapshotKey = key
            mapSnapshotImage = cached
            return
        }
        if key == mapSnapshotKey && activeSnapshotter != nil { return }
        mapSnapshotKey = key
        activeSnapshotter?.cancel()

        // Native OpenFreeMap vector snapshot via MapLibre (backed by OpenStreetMap, zero API key)
        let styleURL = c.isDark ? libOpenFreeMapDarkURL : libOpenFreeMapLightURL
        let camera = MLNMapCamera(
            lookingAtCenter: info.coord,
            altitude: 10000,
            pitch: 0,
            heading: 0
        )
        let opts = MLNMapSnapshotOptions(
            styleURL: styleURL,
            camera: camera,
            size: CGSize(width: 240, height: 240)
        )
        opts.zoomLevel = 11
        opts.showsLogo = false
        opts.showsAttribution = false

        let snapshotter = MLNMapSnapshotter(options: opts)
        activeSnapshotter = snapshotter
        let coordCopy = info.coord
        snapshotter.start { snap, _ in
            if let img = snap?.image {
                LibraryOpenFreeMapSnapshotCache.put(key, img)
                self.mapSnapshotImage = img
                self.activeSnapshotter = nil
                return
            }
            self.activeSnapshotter = nil
            // Graceful OpenStreetMap raster tile fallback if vector style fetch failed
            let z = 11
            let n = Double(1 << z)
            let x = max(0, min((1 << z) - 1, Int(floor((coordCopy.longitude + 180.0) / 360.0 * n))))
            let latRad = coordCopy.latitude * .pi / 180.0
            let y = max(0, min((1 << z) - 1, Int(floor((1.0 - log(tan(latRad) + 1.0 / cos(latRad)) / .pi) / 2.0 * n))))
            if let tileURL = URL(string: "https://tile.openstreetmap.org/\(z)/\(x)/\(y).png") {
                Task {
                    var req = URLRequest(url: tileURL)
                    req.setValue("Piks/1.0 (iOS)", forHTTPHeaderField: "User-Agent")
                    if let (data, _) = try? await URLSession.shared.data(for: req),
                       let tileImg = UIImage(data: data) {
                        await MainActor.run {
                            LibraryOpenFreeMapSnapshotCache.put(key, tileImg)
                            if self.mapSnapshotKey == key {
                                self.mapSnapshotImage = tileImg
                            }
                        }
                    }
                }
            }
        }
    }

    // MARK: - Sub-Views

    @ViewBuilder
    private func subViewContent(for dest: SubDestination) -> some View {
        switch dest {
        case .recent, .favorites, .trash:
            VStack(spacing: 0) {
                subHeader(
                    title: dest == .recent ? "Recently Uploaded" : (dest == .favorites ? "Favorites" : "Trash")
                ) {
                    activeSub = nil
                    vm.navigate(to: .library)
                }
                GalleryScreen(vm: vm)
            }
        case .places:
            VStack(spacing: 0) {
                subHeader(title: "Places") {
                    activeSub = nil
                    vm.navigate(to: .library)
                }
                PlacesScreen(vm: vm)
            }
        case .deviceFolders:
            LibraryDeviceFoldersSubView(vm: vm) { activeSub = nil }
        case .people:
            LibraryPeopleSubView(vm: vm, knownMedia: allKnownMedia) { activeSub = nil }
        case .duplicates:
            LibraryDuplicatesSubView(vm: vm, knownMedia: allKnownMedia) { activeSub = nil }
        case .largeFiles:
            LibraryLargeFilesSubView(vm: vm) { activeSub = nil }
        }
    }

    private func subHeader(title: String, onBack: @escaping () -> Void) -> some View {
        HStack(spacing: 8) {
            Button {
                PiksHaptics.tap()
                onBack()
            } label: {
                HStack(spacing: 4) {
                    Image(systemName: "chevron.left").font(.piks(14, weight: .semibold))
                    Text("Library").font(.piks(14, weight: .medium))
                }
                .foregroundStyle(c.accent)
            }
            .buttonStyle(.plain)
            Spacer()
            Text(title)
                .font(.piks(.subheadline, weight: .bold))
                .foregroundStyle(c.ink)
            Spacer()
            Color.clear.frame(width: 60, height: 1)
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 10)
        .background(c.surface)
        .overlay(alignment: .bottom) { Rectangle().fill(c.border).frame(height: 1) }
    }

    private var libraryFreeUpSpaceSheet: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 14) {
                    Text("Removes local copies from your iPhone for photos and videos already safely backed up to Piks. Your cloud copies remain untouched.")
                        .font(.piks(13))
                        .foregroundStyle(c.muted)

                    if let prog = vm.localCleanupProgress {
                        VStack(alignment: .leading, spacing: 8) {
                            Text("Removing local copies (\(prog.processed)/\(prog.total)) · \(FormatUtils.formatBytes(prog.freedBytes)) freed")
                                .font(.piks(13, weight: .semibold))
                                .foregroundStyle(c.ink)
                            if prog.total > 0 {
                                ProgressView(value: Double(prog.processed), total: Double(prog.total))
                                    .tint(c.accent)
                            } else {
                                ProgressView().tint(c.accent)
                            }
                        }
                        .padding(14)
                        .background(c.surfaceSubtle)
                        .clipShape(RoundedRectangle(cornerRadius: 10))
                    }

                    if let summary = vm.localCleanupSummary {
                        HStack(spacing: 10) {
                            Image(systemName: "checkmark.circle.fill")
                                .font(.piks(20))
                                .foregroundStyle(c.success)
                            VStack(alignment: .leading, spacing: 2) {
                                Text("Freed \(FormatUtils.formatBytes(summary.freedBytes))")
                                    .font(.piks(15, weight: .bold))
                                    .foregroundStyle(c.ink)
                                Text("\(summary.deletedCount) local \(summary.deletedCount == 1 ? "item" : "items") removed from this iPhone.")
                                    .font(.piks(12.5))
                                    .foregroundStyle(c.muted)
                            }
                        }
                        .padding(14)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .background(c.successSoft)
                        .clipShape(RoundedRectangle(cornerRadius: 10))
                    }

                    if vm.localCleanupProgress == nil {
                        if vm.scanningLocalCleanup {
                            HStack {
                                Spacer()
                                ProgressView("Scanning device library…").tint(c.accent)
                                Spacer()
                            }
                            .padding(.vertical, 24)
                        } else if vm.localCleanupScan.items.isEmpty {
                            if vm.localCleanupSummary == nil {
                                VStack(alignment: .leading, spacing: 4) {
                                    Text("All clean!")
                                        .font(.piks(14, weight: .semibold))
                                        .foregroundStyle(c.ink)
                                    Text("No backed-up local files remaining on this iPhone to remove.")
                                        .font(.piks(12.5))
                                        .foregroundStyle(c.muted)
                                }
                                .padding(14)
                                .frame(maxWidth: .infinity, alignment: .leading)
                                .background(c.surfaceSubtle)
                                .clipShape(RoundedRectangle(cornerRadius: 10))
                            }
                            PiksPrimaryButton(title: "Done") {
                                vm.localCleanupSummary = nil
                                showFreeUpSpaceSheet = false
                            }
                        } else {
                            VStack(alignment: .leading, spacing: 4) {
                                Text(FormatUtils.formatBytes(vm.localCleanupScan.totalReclaimableBytes))
                                    .font(.piks(22, weight: .bold))
                                    .foregroundStyle(c.ink)
                                Text("\(vm.localCleanupScan.items.count) backed-up \(vm.localCleanupScan.items.count == 1 ? "item" : "items") ready to remove")
                                    .font(.piks(12.5))
                                    .foregroundStyle(c.muted)
                            }
                            .padding(14)
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .background(c.surfaceSubtle)
                            .clipShape(RoundedRectangle(cornerRadius: 10))

                            PiksPrimaryButton(
                                title: "Free Up \(FormatUtils.formatBytes(vm.localCleanupScan.totalReclaimableBytes))",
                                icon: "trash"
                            ) {
                                confirmCleanup = true
                            }

                            PiksSecondaryButton(title: "Rescan Device", icon: "magnifyingglass") {
                                Task { await vm.scanLocalCleanup(clearSummary: true) }
                            }
                        }
                    }
                }
                .padding(18)
            }
            .background(c.surface)
            .navigationTitle("Free Up Device Space")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("Close") {
                        vm.localCleanupSummary = nil
                        showFreeUpSpaceSheet = false
                    }
                    .disabled(vm.localCleanupProgress != nil)
                }
            }
            .alert("Remove local copies?", isPresented: $confirmCleanup) {
                Button("Cancel", role: .cancel) {}
                Button("Free Up Space", role: .destructive) {
                    Task { await vm.runLocalCleanup() }
                }
            } message: {
                Text("Delete \(vm.localCleanupScan.items.count) backed-up local items (\(FormatUtils.formatBytes(vm.localCleanupScan.totalReclaimableBytes))) from this iPhone? Your cloud copies on Piks remain safe.")
            }
        }
        .presentationDetents([.medium, .large])
    }
}

// MARK: - People Sub-View

private struct LibraryPeopleSubView: View {
    @Environment(\.piksColors) private var c
    @Bindable var vm: PiksViewModel
    let knownMedia: [MediaItem]
    let onBack: () -> Void

    @State private var selectedPerson: PersonCluster? = nil
    @State private var renamingPerson: PersonCluster? = nil
    @State private var renameText: String = ""
    @State private var coverPickerPerson: PersonCluster? = nil
    @State private var updatingCover = false
    @State private var fixMode = false
    @State private var fixingMediaItem: MediaItem? = nil
    @State private var fixNewName: String = ""
    @State private var fixingBusy = false
    @State private var peopleCols: Int = 3
    @State private var gridWidth: CGFloat = 0
    @State private var lastPinchScale: CGFloat = 1.0

    private var personPhotoCols: Int {
        PiksAdaptiveGrid.columns(base: vm.settings.gridDensity.columns, width: gridWidth)
    }

    private func cyclePersonPhotoDensity() {
        let densities: [GridDensity] = [.comfortable, .compact, .condensed, .dense, .large]
        let cur = densities.firstIndex(of: vm.settings.gridDensity) ?? 0
        let next = densities[(cur + 1) % densities.count]
        PiksHaptics.tick()
        withAnimation(.spring(response: 0.34, dampingFraction: 0.90)) {
            vm.settings.setGridDensity(next)
        }
        Task { await vm.syncProfilePreferences() }
    }

    private func stepPersonPhotoDensity(zoomIn: Bool) {
        let cols = vm.settings.gridDensity.columns
        let nextCols = zoomIn ? max(2, cols - 1) : min(6, cols + 1)
        guard nextCols != cols else { return }
        PiksHaptics.tick()
        withAnimation(.spring(response: 0.34, dampingFraction: 0.90)) {
            vm.settings.setGridDensity(GridDensity.fromColumns(nextCols))
        }
    }

    var body: some View {
        let fc = vm.container.faceClustering
        // Always reflect live cluster updates (rename / custom cover) even while viewing a person
        let activePerson: PersonCluster? = selectedPerson.flatMap { sel in
            fc.people.first(where: { $0.id == sel.id }) ?? sel
        }
        let peopleColIcon: String = {
            switch peopleCols {
            case 4: return "square.grid.3x3.fill"
            case 3: return "square.grid.3x2.fill"
            default: return "square.grid.2x2.fill"
            }
        }()

        VStack(spacing: 0) {
            HStack(spacing: 8) {
                Button {
                    PiksHaptics.tap()
                    if activePerson != nil {
                        fixMode = false
                        withAnimation(.spring(response: 0.34, dampingFraction: 0.88)) {
                            selectedPerson = nil
                        }
                    } else {
                        onBack()
                    }
                } label: {
                    HStack(spacing: 4) {
                        Image(systemName: "chevron.left").font(.piks(14, weight: .semibold))
                        Text(activePerson != nil ? "People" : "Library").font(.piks(14, weight: .medium))
                    }
                    .foregroundStyle(c.accent)
                }
                .buttonStyle(.plain)

                Spacer()

                Text(activePerson.map { $0.name.isEmpty ? "Unnamed Person" : $0.name } ?? "People")
                    .font(.piks(.subheadline, weight: .bold))
                    .foregroundStyle(c.ink)
                    .lineLimit(1)

                Spacer()

                if let p = activePerson {
                    HStack(spacing: 6) {
                        Button {
                            cyclePersonPhotoDensity()
                        } label: {
                            HStack(spacing: 3) {
                                Image(systemName: "square.grid.3x3").font(.piks(11.5))
                                Text("\(personPhotoCols)").font(.piks(11.5, weight: .semibold)).monospacedDigit()
                            }
                            .foregroundStyle(c.ink)
                            .padding(.horizontal, 8)
                            .padding(.vertical, 5)
                            .background(c.surfaceSubtle)
                            .clipShape(RoundedRectangle(cornerRadius: 7))
                            .overlay(RoundedRectangle(cornerRadius: 7).stroke(c.border, lineWidth: 1))
                        }
                        .buttonStyle(.plain)

                        Button {
                            PiksHaptics.tap()
                            coverPickerPerson = p
                        } label: {
                            Image(systemName: "person.crop.rectangle")
                                .font(.piks(15, weight: .semibold))
                                .foregroundStyle(c.accent)
                                .frame(width: 30, height: 30)
                        }
                        .buttonStyle(.plain)
                        .accessibilityLabel("Choose cover photo")

                        Button {
                            PiksHaptics.tap()
                            renamingPerson = p
                            renameText = p.name
                        } label: {
                            Image(systemName: "pencil")
                                .font(.piks(15, weight: .semibold))
                                .foregroundStyle(c.accent)
                                .frame(width: 30, height: 30)
                        }
                        .buttonStyle(.plain)
                        .accessibilityLabel("Rename person")
                    }
                } else {
                    HStack(spacing: 6) {
                        Button {
                            PiksHaptics.tick()
                            let order = [3, 4, 2]
                            let idx = order.firstIndex(of: peopleCols) ?? 0
                            withAnimation(.spring(response: 0.34, dampingFraction: 0.90)) {
                                peopleCols = order[(idx + 1) % order.count]
                            }
                        } label: {
                            HStack(spacing: 3) {
                                Image(systemName: peopleColIcon).font(.piks(11.5))
                                Text("\(peopleCols)").font(.piks(11.5, weight: .semibold)).monospacedDigit()
                            }
                            .foregroundStyle(c.ink)
                            .padding(.horizontal, 8)
                            .padding(.vertical, 5)
                            .background(c.surfaceSubtle)
                            .clipShape(RoundedRectangle(cornerRadius: 7))
                            .overlay(RoundedRectangle(cornerRadius: 7).stroke(c.border, lineWidth: 1))
                        }
                        .buttonStyle(.plain)

                        Button {
                            PiksHaptics.tap()
                            vm.requestOpenPeopleGroupingSettings()
                        } label: {
                            Image(systemName: "slider.horizontal.3")
                                .font(.piks(15, weight: .semibold))
                                .foregroundStyle(c.accent)
                                .frame(width: 30, height: 30)
                        }
                        .buttonStyle(.plain)
                        .accessibilityLabel("People grouping settings")

                        Button {
                            PiksHaptics.tap()
                            fc.scanLibrary(items: knownMedia, forceRescan: true)
                        } label: {
                            Image(systemName: "arrow.clockwise")
                                .font(.piks(15, weight: .semibold))
                                .foregroundStyle(c.accent)
                                .frame(width: 30, height: 30)
                        }
                        .buttonStyle(.plain)
                        .disabled(fc.scanning)
                    }
                }
            }
            .padding(.horizontal, 14)
            .padding(.vertical, 10)
            .background(c.surface)
            .overlay(alignment: .bottom) { Rectangle().fill(c.border).frame(height: 1) }

            ZStack {
                if let person = activePerson {
                    let idSet = Set(person.mediaIds)
                    let personPhotos = knownMedia.filter { idSet.contains($0.id) }
                    let cornerR: CGFloat = vm.settings.roundedGridCorners ? 8 : 0
                    let gap: CGFloat = personPhotoCols >= 5 ? 2 : 4

                    ScrollView {
                        VStack(alignment: .leading, spacing: 12) {
                            // Person cover portrait header with quick "Change Photo" & "Rename" actions
                            HStack(spacing: 12) {
                                if let img = UIImage(contentsOfFile: person.cropPath) {
                                    Image(uiImage: img)
                                        .resizable()
                                        .scaledToFill()
                                        .frame(width: 58, height: 58)
                                        .clipShape(Circle())
                                        .overlay(Circle().stroke(c.accent.opacity(0.65), lineWidth: 2))
                                }
                                VStack(alignment: .leading, spacing: 2) {
                                    Text(person.name.isEmpty ? "Unnamed Person" : person.name)
                                        .font(.piks(16, weight: .bold))
                                        .foregroundStyle(c.ink)
                                    Text("\(personPhotos.count) \(personPhotos.count == 1 ? "item" : "items")")
                                        .font(.piks(12.5))
                                        .foregroundStyle(c.muted)
                                }
                                Spacer()
                                HStack(spacing: 6) {
                                    Button {
                                        PiksHaptics.tap()
                                        fixMode.toggle()
                                    } label: {
                                        Text(fixMode ? "Done" : "Fix Face")
                                            .font(.piks(11.5, weight: .semibold))
                                            .foregroundStyle(fixMode ? .white : c.ink)
                                            .padding(.horizontal, 10)
                                            .padding(.vertical, 6)
                                            .background(fixMode ? c.accent : c.surfaceSubtle)
                                            .clipShape(Capsule())
                                            .overlay(Capsule().stroke(fixMode ? c.accent : c.border, lineWidth: 1))
                                    }
                                    .buttonStyle(.plain)

                                    Button {
                                        PiksHaptics.tap()
                                        coverPickerPerson = person
                                    } label: {
                                        HStack(spacing: 4) {
                                            Image(systemName: "person.crop.rectangle").font(.piks(12, weight: .semibold))
                                            Text("Cover").font(.piks(11.5, weight: .semibold))
                                        }
                                        .foregroundStyle(c.accentInk)
                                        .padding(.horizontal, 10)
                                        .padding(.vertical, 6)
                                        .background(c.accentSoft)
                                        .clipShape(Capsule())
                                    }
                                    .buttonStyle(.plain)
                                }
                            }
                            .padding(12)
                            .background(c.surface)
                            .clipShape(RoundedRectangle(cornerRadius: 14))
                            .overlay(RoundedRectangle(cornerRadius: 14).stroke(c.border, lineWidth: 1))

                            if fixMode {
                                Text("Tap any photo or video to move it to the right person or remove it from \(person.name.isEmpty ? "this group" : person.name).")
                                    .font(.piks(12, weight: .medium))
                                    .foregroundStyle(c.accent)
                            }

                            // "Probably <Name>? · XX%" suggestion banner inside an unnamed person's detail view
                            if person.name.isEmpty, let suggestion = fc.suggestionsByUnnamedId[person.id] {
                                HStack(spacing: 10) {
                                    if let img = UIImage(contentsOfFile: suggestion.cropPath) {
                                        Image(uiImage: img)
                                            .resizable()
                                            .scaledToFill()
                                            .frame(width: 38, height: 38)
                                            .clipShape(Circle())
                                            .overlay(Circle().stroke(c.accent, lineWidth: 1.5))
                                    }
                                    VStack(alignment: .leading, spacing: 1) {
                                        Text("Probably \(suggestion.name)?")
                                            .font(.piks(13.5, weight: .bold))
                                            .foregroundStyle(c.ink)
                                            .lineLimit(1)
                                        Text("\(suggestion.similarityPct)% similarity")
                                            .font(.piks(11.5, weight: .semibold))
                                            .foregroundStyle(c.accentInk)
                                    }
                                    Spacer()
                                    Button {
                                        PiksHaptics.success()
                                        let merged = fc.renamePerson(
                                            id: person.id,
                                            name: suggestion.name,
                                            knownLibraryItems: knownMedia
                                        )
                                        if let merged {
                                            selectedPerson = merged
                                            vm.showToast("Confirmed as \(merged.name)")
                                        }
                                    } label: {
                                        Text("Accept")
                                            .font(.piks(12, weight: .bold))
                                            .foregroundStyle(.white)
                                            .padding(.horizontal, 12)
                                            .padding(.vertical, 6)
                                            .background(c.accent)
                                            .clipShape(Capsule())
                                    }
                                    .buttonStyle(.plain)

                                    Button {
                                        PiksHaptics.tap()
                                        fc.dismissSuggestion(
                                            unnamedId: person.id,
                                            rejectedNamedId: suggestion.targetPersonId
                                        )
                                    } label: {
                                        Text("No")
                                            .font(.piks(12, weight: .semibold))
                                            .foregroundStyle(c.muted)
                                            .padding(.horizontal, 10)
                                            .padding(.vertical, 6)
                                            .background(c.surface)
                                            .clipShape(Capsule())
                                            .overlay(Capsule().stroke(c.border, lineWidth: 1))
                                    }
                                    .buttonStyle(.plain)
                                }
                                .padding(.horizontal, 12)
                                .padding(.vertical, 10)
                                .background(c.accentSoft)
                                .clipShape(RoundedRectangle(cornerRadius: 12))
                                .overlay(RoundedRectangle(cornerRadius: 12).stroke(c.accent.opacity(0.35), lineWidth: 1))
                            }

                            LazyVGrid(
                                columns: Array(repeating: GridItem(.flexible(), spacing: gap), count: max(2, personPhotoCols)),
                                spacing: gap
                            ) {
                                ForEach(Array(personPhotos.enumerated()), id: \.element.id) { idx, item in
                                    ZStack(alignment: .bottomTrailing) {
                                        PiksMediaThumbView(
                                            item: item,
                                            prefetcher: vm.container.prefetcher,
                                            vaultUnlocked: vm.vault.isUnlocked(),
                                            maxPixelSize: 360
                                        )
                                        .aspectRatio(1, contentMode: .fill)
                                        .clipped()

                                        if fixMode {
                                            VStack {
                                                HStack {
                                                    Spacer()
                                                    Text("Fix")
                                                        .font(.piks(10, weight: .bold))
                                                        .foregroundStyle(.white)
                                                        .padding(.horizontal, 6)
                                                        .padding(.vertical, 2)
                                                        .background(c.accent)
                                                        .clipShape(Capsule())
                                                }
                                                Spacer()
                                            }
                                            .padding(4)
                                        }

                                        if item.isVideo {
                                            HStack(spacing: 2) {
                                                Image(systemName: "play.fill").font(.piks(8, weight: .bold))
                                                Text(FormatUtils.formatDuration(item.durationSec))
                                                    .font(.piks(10, weight: .semibold))
                                            }
                                            .foregroundStyle(.white)
                                            .padding(.horizontal, 5)
                                            .padding(.vertical, 2)
                                            .background(Color.black.opacity(0.65))
                                            .clipShape(RoundedRectangle(cornerRadius: 4))
                                            .padding(4)
                                        }
                                    }
                                    .clipShape(RoundedRectangle(cornerRadius: cornerR))
                                    .piksBubbleReveal(
                                        itemKey: "person_\(person.id)_\(item.id)",
                                        revealKey: "person_\(person.id)_cols_\(personPhotoCols)",
                                        staggerIndex: idx < 18 ? idx : 0
                                    )
                                    .onTapGesture {
                                        PiksHaptics.tap()
                                        if fixMode {
                                            fixNewName = ""
                                            fixingMediaItem = item
                                        } else {
                                            vm.customLightboxItems = personPhotos
                                            vm.lightboxIndex = idx
                                        }
                                    }
                                    .onLongPressGesture {
                                        PiksHaptics.tap()
                                        fixNewName = ""
                                        fixingMediaItem = item
                                    }
                                }
                            }
                        }
                        .padding(12)
                    }
                    .background(c.canvas)
                    .simultaneousGesture(
                        MagnificationGesture()
                            .onChanged { scale in
                                if scale > lastPinchScale * 1.28 {
                                    lastPinchScale = scale
                                    stepPersonPhotoDensity(zoomIn: true)
                                } else if scale < lastPinchScale * 0.78 {
                                    lastPinchScale = scale
                                    stepPersonPhotoDensity(zoomIn: false)
                                }
                            }
                            .onEnded { _ in lastPinchScale = 1.0 }
                    )
                    .transition(
                        .asymmetric(
                            insertion: .move(edge: .trailing).combined(with: .opacity),
                            removal: .move(edge: .trailing).combined(with: .opacity)
                        )
                    )
                } else {
                    ScrollView {
                        VStack(alignment: .leading, spacing: 14) {
                            if fc.scanning {
                                HStack(spacing: 8) {
                                    ProgressView().tint(c.accent)
                                    Text("Scanning faces on device (\(fc.scannedCount)/\(fc.totalToScan))…")
                                        .font(.piks(.caption))
                                        .foregroundStyle(c.muted)
                                }
                            }
                            if fc.people.isEmpty && !fc.scanning {
                                VStack(spacing: 10) {
                                    Image(systemName: "face.smiling")
                                        .font(.piks(38, weight: .light))
                                        .foregroundStyle(c.subtle)
                                    Text("No faces detected yet")
                                        .font(.piks(.headline, weight: .semibold))
                                        .foregroundStyle(c.ink)
                                    Text("Face detection runs 100% locally on your iPhone using Apple Vision.")
                                        .font(.piks(.caption))
                                        .foregroundStyle(c.muted)
                                        .multilineTextAlignment(.center)
                                    PiksPrimaryButton(title: "Scan Photos") {
                                        fc.scanLibrary(items: knownMedia, forceRescan: true)
                                    }
                                }
                                .frame(maxWidth: .infinity)
                                .padding(.vertical, 44)
                            } else {
                                let namedPeople = fc.people.filter { !$0.name.isEmpty }
                                let unnamedPeople = fc.people.filter { $0.name.isEmpty }
                                let cols = Array(repeating: GridItem(.flexible(), spacing: peopleCols >= 4 ? 10 : 14), count: peopleCols)
                                let rowSpacing: CGFloat = peopleCols >= 4 ? 12 : 16

                                if !namedPeople.isEmpty {
                                    Text("PEOPLE · \(namedPeople.count)")
                                        .font(.piks(.caption2, weight: .bold))
                                        .foregroundStyle(c.subtle)

                                    LazyVGrid(columns: cols, spacing: rowSpacing) {
                                        ForEach(Array(namedPeople.enumerated()), id: \.element.id) { idx, person in
                                            Button {
                                                PiksHaptics.tap()
                                                withAnimation(.spring(response: 0.34, dampingFraction: 0.86)) {
                                                    selectedPerson = person
                                                }
                                            } label: {
                                                VStack(spacing: 6) {
                                                    if let img = UIImage(contentsOfFile: person.cropPath) {
                                                        Image(uiImage: img)
                                                            .resizable()
                                                            .scaledToFill()
                                                            .aspectRatio(1, contentMode: .fit)
                                                            .clipShape(Circle())
                                                            .overlay(Circle().stroke(c.accent.opacity(0.55), lineWidth: 1.5))
                                                    }
                                                    Text(person.name)
                                                        .font(.piks(.caption, weight: .semibold))
                                                        .foregroundStyle(c.ink)
                                                        .lineLimit(1)
                                                    Text("\(person.photoCount) \(person.photoCount == 1 ? "photo" : "photos")")
                                                        .font(.piks(.caption2))
                                                        .foregroundStyle(c.subtle)
                                                }
                                                .piksBubbleReveal(
                                                    itemKey: "people_named_\(person.id)",
                                                    revealKey: "people_cols_\(peopleCols)",
                                                    staggerIndex: idx < 15 ? idx : 0
                                                )
                                            }
                                            .buttonStyle(.plain)
                                        }
                                    }
                                }

                                if !unnamedPeople.isEmpty {
                                    if !namedPeople.isEmpty {
                                        Rectangle()
                                            .fill(c.border)
                                            .frame(height: 1)
                                            .padding(.vertical, 4)
                                    }
                                    VStack(alignment: .leading, spacing: 3) {
                                        Text("UNNAMED · \(unnamedPeople.count)")
                                            .font(.piks(.caption2, weight: .bold))
                                            .foregroundStyle(c.subtle)
                                        Text("Tap a person to name them and help improve future grouping.")
                                            .font(.piks(.caption2))
                                            .foregroundStyle(c.muted)
                                    }

                                    LazyVGrid(columns: cols, spacing: rowSpacing) {
                                        ForEach(Array(unnamedPeople.enumerated()), id: \.element.id) { idx, person in
                                            let suggestion = fc.suggestionsByUnnamedId[person.id]
                                            VStack(spacing: 5) {
                                                Button {
                                                    PiksHaptics.tap()
                                                    withAnimation(.spring(response: 0.34, dampingFraction: 0.86)) {
                                                        selectedPerson = person
                                                    }
                                                } label: {
                                                    VStack(spacing: 5) {
                                                        if let img = UIImage(contentsOfFile: person.cropPath) {
                                                            Image(uiImage: img)
                                                                .resizable()
                                                                .scaledToFill()
                                                                .aspectRatio(1, contentMode: .fit)
                                                                .clipShape(Circle())
                                                                .overlay(
                                                                    Circle().stroke(
                                                                        suggestion != nil ? c.accent.opacity(0.65) : c.borderStrong,
                                                                        lineWidth: 1.5
                                                                    )
                                                                )
                                                        }
                                                        if let suggestion {
                                                            Text("Probably \(suggestion.name)?")
                                                                .font(.piks(11.5, weight: .bold))
                                                                .foregroundStyle(c.accent)
                                                                .lineLimit(1)
                                                            Text("\(suggestion.similarityPct)% · \(person.photoCount) \(person.photoCount == 1 ? "item" : "items")")
                                                                .font(.piks(.caption2))
                                                                .foregroundStyle(c.muted)
                                                                .lineLimit(1)
                                                        } else {
                                                            Text("Add name")
                                                                .font(.piks(.caption, weight: .medium))
                                                                .foregroundStyle(c.muted)
                                                                .lineLimit(1)
                                                            Text("\(person.photoCount) \(person.photoCount == 1 ? "item" : "items")")
                                                                .font(.piks(.caption2))
                                                                .foregroundStyle(c.subtle)
                                                        }
                                                    }
                                                }
                                                .buttonStyle(.plain)

                                                if let suggestion {
                                                    Button {
                                                        PiksHaptics.success()
                                                        let merged = fc.renamePerson(
                                                            id: person.id,
                                                            name: suggestion.name,
                                                            knownLibraryItems: knownMedia
                                                        )
                                                        if let merged {
                                                            vm.showToast("Confirmed as \(merged.name)")
                                                        }
                                                    } label: {
                                                        Text("Accept")
                                                            .font(.piks(11, weight: .bold))
                                                            .foregroundStyle(c.accentInk)
                                                            .padding(.horizontal, 10)
                                                            .padding(.vertical, 3)
                                                            .background(c.accentSoft)
                                                            .clipShape(Capsule())
                                                            .overlay(Capsule().stroke(c.accent.opacity(0.35), lineWidth: 1))
                                                    }
                                                    .buttonStyle(.plain)
                                                }
                                            }
                                            .piksBubbleReveal(
                                                itemKey: "people_unnamed_\(person.id)",
                                                revealKey: "people_cols_\(peopleCols)",
                                                staggerIndex: idx < 15 ? idx : 0
                                            )
                                        }
                                    }
                                }
                            }
                        }
                        .padding(14)
                    }
                    .background(c.canvas)
                    .transition(
                        .asymmetric(
                            insertion: .move(edge: .leading).combined(with: .opacity),
                            removal: .move(edge: .leading).combined(with: .opacity)
                        )
                    )
                }
            }
            .animation(.spring(response: 0.34, dampingFraction: 0.86), value: activePerson?.id)
        }
        .onGeometryChange(for: CGFloat.self) { $0.size.width } action: { gridWidth = $0 }
        .sheet(item: $fixingMediaItem) { item in
            let source = activePerson
            let otherNamed = vm.container.faceClustering.people.filter { p in
                !p.name.isEmpty && p.id != source?.id
            }
            NavigationStack {
                ScrollView {
                    VStack(alignment: .leading, spacing: 14) {
                        HStack(spacing: 12) {
                            PiksMediaThumbView(
                                item: item,
                                prefetcher: vm.container.prefetcher,
                                vaultUnlocked: vm.vault.isUnlocked(),
                                maxPixelSize: 220
                            )
                            .frame(width: 56, height: 56)
                            .clipped()
                            .clipShape(RoundedRectangle(cornerRadius: 10))
                            .overlay(RoundedRectangle(cornerRadius: 10).stroke(c.border, lineWidth: 1))

                            Text("Move this item to the right person or remove it from \(source.map { $0.name.isEmpty ? "this group" : $0.name } ?? "this group").")
                                .font(.piks(12.5))
                                .foregroundStyle(c.muted)
                        }

                        VStack(alignment: .leading, spacing: 8) {
                            Text("ASSIGN TO A NEW NAME")
                                .font(.piks(.caption2, weight: .bold))
                                .foregroundStyle(c.subtle)
                            TextField("Type person's name", text: $fixNewName)
                                .font(.piks(.body))
                                .padding(.horizontal, 12)
                                .padding(.vertical, 10)
                                .background(c.surfaceSubtle)
                                .clipShape(RoundedRectangle(cornerRadius: 10))
                                .overlay(RoundedRectangle(cornerRadius: 10).stroke(c.borderStrong, lineWidth: 1))

                            let trimmedNew = fixNewName.trimmingCharacters(in: .whitespacesAndNewlines)
                            if !trimmedNew.isEmpty, let src = source {
                                PiksPrimaryButton(title: fixingBusy ? "Moving…" : "Assign to \"\(trimmedNew)\"", loading: fixingBusy) {
                                    guard !fixingBusy else { return }
                                    fixingBusy = true
                                    Task {
                                        let updated = await vm.container.faceClustering.reassignMediaFromPerson(
                                            fromPersonId: src.id,
                                            item: item,
                                            targetPersonId: nil,
                                            newPersonName: trimmedNew
                                        )
                                        await MainActor.run {
                                            fixingBusy = false
                                            if selectedPerson?.id == src.id { selectedPerson = updated }
                                            vm.showToast("Assigned to \(trimmedNew)")
                                            fixingMediaItem = nil
                                        }
                                    }
                                }
                            }
                        }

                        if !otherNamed.isEmpty, let src = source {
                            Text("OR MOVE TO EXISTING PERSON")
                                .font(.piks(.caption2, weight: .bold))
                                .foregroundStyle(c.subtle)

                            VStack(spacing: 0) {
                                ForEach(Array(otherNamed.enumerated()), id: \.element.id) { idx, target in
                                    if idx > 0 {
                                        Rectangle().fill(c.border).frame(height: 1).padding(.leading, 56)
                                    }
                                    Button {
                                        guard !fixingBusy else { return }
                                        PiksHaptics.tap()
                                        fixingBusy = true
                                        Task {
                                            let updated = await vm.container.faceClustering.reassignMediaFromPerson(
                                                fromPersonId: src.id,
                                                item: item,
                                                targetPersonId: target.id,
                                                newPersonName: nil
                                            )
                                            await MainActor.run {
                                                fixingBusy = false
                                                if selectedPerson?.id == src.id { selectedPerson = updated }
                                                vm.showToast("Moved to \(target.name)")
                                                fixingMediaItem = nil
                                            }
                                        }
                                    } label: {
                                        HStack(spacing: 10) {
                                            if let img = UIImage(contentsOfFile: target.cropPath) {
                                                Image(uiImage: img)
                                                    .resizable()
                                                    .scaledToFill()
                                                    .frame(width: 36, height: 36)
                                                    .clipShape(Circle())
                                                    .overlay(Circle().stroke(c.borderStrong, lineWidth: 1))
                                            }
                                            Text(target.name)
                                                .font(.piks(.subheadline, weight: .semibold))
                                                .foregroundStyle(c.ink)
                                                .lineLimit(1)
                                            Spacer()
                                            Text("Move")
                                                .font(.piks(.caption2, weight: .bold))
                                                .foregroundStyle(c.accentInk)
                                                .padding(.horizontal, 9)
                                                .padding(.vertical, 4)
                                                .background(c.accentSoft)
                                                .clipShape(Capsule())
                                        }
                                        .padding(.horizontal, 12)
                                        .padding(.vertical, 9)
                                        .contentShape(Rectangle())
                                    }
                                    .buttonStyle(.plain)
                                    .disabled(fixingBusy)
                                }
                            }
                            .background(c.surfaceRaised)
                            .clipShape(RoundedRectangle(cornerRadius: 12))
                            .overlay(RoundedRectangle(cornerRadius: 12).stroke(c.border, lineWidth: 1))
                        }

                        if let src = source {
                            Rectangle().fill(c.border).frame(height: 1)
                            PiksPrimaryButton(
                                title: "Not \(src.name.isEmpty ? "this person" : src.name) (Remove)",
                                icon: "person.badge.minus",
                                danger: true
                            ) {
                                guard !fixingBusy else { return }
                                fixingBusy = true
                                Task {
                                    let updated = await vm.container.faceClustering.reassignMediaFromPerson(
                                        fromPersonId: src.id,
                                        item: item,
                                        targetPersonId: nil,
                                        newPersonName: nil
                                    )
                                    await MainActor.run {
                                        fixingBusy = false
                                        if selectedPerson?.id == src.id { selectedPerson = updated }
                                        vm.showToast("Removed from \(src.name.isEmpty ? "group" : src.name)")
                                        fixingMediaItem = nil
                                    }
                                }
                            }
                            .disabled(fixingBusy)
                        }
                    }
                    .padding(16)
                }
                .background(c.surface)
                .navigationTitle("Fix Person Assignment")
                .navigationBarTitleDisplayMode(.inline)
                .toolbar {
                    ToolbarItem(placement: .cancellationAction) {
                        Button("Cancel") { fixingMediaItem = nil }
                    }
                }
            }
            .presentationDetents([.medium, .large])
        }
        .sheet(item: $coverPickerPerson) { target in
            let idSet = Set(target.mediaIds)
            let choices = knownMedia.filter { idSet.contains($0.id) }
            NavigationStack {
                ScrollView {
                    VStack(alignment: .leading, spacing: 12) {
                        Text("Tap any photo to set it as the cover portrait for \(target.name.isEmpty ? "this person" : target.name). This photo will appear on the People card and in Search.")
                            .font(.piks(12.5))
                            .foregroundStyle(c.muted)

                        if updatingCover {
                            HStack(spacing: 8) {
                                ProgressView().tint(c.accent)
                                Text("Updating cover portrait…")
                                    .font(.piks(12.5))
                                    .foregroundStyle(c.muted)
                            }
                        }

                        LazyVGrid(
                            columns: Array(repeating: GridItem(.flexible(), spacing: 6), count: 3),
                            spacing: 6
                        ) {
                            ForEach(choices) { choice in
                                Button {
                                    guard !updatingCover else { return }
                                    PiksHaptics.tap()
                                    updatingCover = true
                                    Task {
                                        let updated = await vm.container.faceClustering.setPersonCoverFromMedia(
                                            personId: target.id,
                                            item: choice
                                        )
                                        await MainActor.run {
                                            updatingCover = false
                                            if let updated {
                                                if selectedPerson?.id == target.id {
                                                    selectedPerson = updated
                                                }
                                                vm.showToast("Updated cover photo")
                                            }
                                            coverPickerPerson = nil
                                        }
                                    }
                                } label: {
                                    PiksMediaThumbView(
                                        item: choice,
                                        prefetcher: vm.container.prefetcher,
                                        vaultUnlocked: vm.vault.isUnlocked(),
                                        maxPixelSize: 320
                                    )
                                    .aspectRatio(1, contentMode: .fill)
                                    .clipped()
                                    .clipShape(RoundedRectangle(cornerRadius: 10))
                                    .overlay(RoundedRectangle(cornerRadius: 10).stroke(c.border, lineWidth: 1))
                                }
                                .buttonStyle(.plain)
                                .disabled(updatingCover)
                            }
                        }
                    }
                    .padding(16)
                }
                .background(c.surface)
                .navigationTitle("Choose Cover Photo")
                .navigationBarTitleDisplayMode(.inline)
                .toolbar {
                    ToolbarItem(placement: .cancellationAction) {
                        Button("Cancel") { coverPickerPerson = nil }
                    }
                }
            }
            .presentationDetents([.medium, .large])
        }
        .sheet(item: $renamingPerson) { target in
            let trimmed = renameText.trimmingCharacters(in: .whitespacesAndNewlines)
            let existingNamed = vm.container.faceClustering.people
                .filter { $0.id != target.id && !$0.name.isEmpty }
                .filter { trimmed.isEmpty || $0.name.localizedCaseInsensitiveContains(trimmed) }
            let willMerge = existingNamed.contains { $0.name.caseInsensitiveCompare(trimmed) == .orderedSame }

            NavigationStack {
                ScrollView {
                    VStack(alignment: .leading, spacing: 14) {
                        HStack(spacing: 12) {
                            if let img = UIImage(contentsOfFile: target.cropPath) {
                                Image(uiImage: img)
                                    .resizable()
                                    .scaledToFill()
                                    .frame(width: 48, height: 48)
                                    .clipShape(Circle())
                                    .overlay(Circle().stroke(c.borderStrong, lineWidth: 1))
                            }
                            TextField("Type a name or pick below to merge", text: $renameText)
                                .font(.piks(.body))
                                .padding(.horizontal, 12)
                                .padding(.vertical, 10)
                                .background(c.surfaceSubtle)
                                .clipShape(RoundedRectangle(cornerRadius: 10))
                                .overlay(RoundedRectangle(cornerRadius: 10).stroke(c.borderStrong, lineWidth: 1))
                        }

                        if willMerge {
                            Text("Matches an existing person — saving will merge their photos together.")
                                .font(.piks(.caption, weight: .medium))
                                .foregroundStyle(c.accent)
                        }

                        if !existingNamed.isEmpty {
                            Text("EXISTING PEOPLE (TAP TO MERGE)")
                                .font(.piks(.caption2, weight: .bold))
                                .foregroundStyle(c.subtle)

                            VStack(spacing: 0) {
                                ForEach(Array(existingNamed.enumerated()), id: \.element.id) { idx, suggestion in
                                    if idx > 0 {
                                        Rectangle().fill(c.border).frame(height: 1).padding(.leading, 56)
                                    }
                                    Button {
                                        PiksHaptics.tap()
                                        let beforeCount = vm.container.faceClustering.people.count
                                        let merged = vm.container.faceClustering.renamePerson(id: target.id, name: suggestion.name, knownLibraryItems: knownMedia)
                                        if let merged {
                                            if selectedPerson?.id == target.id { selectedPerson = merged }
                                            if vm.container.faceClustering.people.count < beforeCount {
                                                vm.showToast("Merged into \(merged.name) (\(merged.photoCount) photos)")
                                            }
                                        }
                                        renamingPerson = nil
                                    } label: {
                                        HStack(spacing: 10) {
                                            if let img = UIImage(contentsOfFile: suggestion.cropPath) {
                                                Image(uiImage: img)
                                                    .resizable()
                                                    .scaledToFill()
                                                    .frame(width: 38, height: 38)
                                                    .clipShape(Circle())
                                                    .overlay(Circle().stroke(c.borderStrong, lineWidth: 1))
                                            }
                                            VStack(alignment: .leading, spacing: 1) {
                                                Text(suggestion.name)
                                                    .font(.piks(.subheadline, weight: .semibold))
                                                    .foregroundStyle(c.ink)
                                                    .lineLimit(1)
                                                Text("\(suggestion.photoCount) \(suggestion.photoCount == 1 ? "photo" : "photos")")
                                                    .font(.piks(.caption2))
                                                    .foregroundStyle(c.muted)
                                            }
                                            Spacer()
                                            Text("Merge")
                                                .font(.piks(.caption2, weight: .bold))
                                                .foregroundStyle(c.accentInk)
                                                .padding(.horizontal, 9)
                                                .padding(.vertical, 4)
                                                .background(c.accentSoft)
                                                .clipShape(Capsule())
                                        }
                                        .padding(.horizontal, 12)
                                        .padding(.vertical, 9)
                                        .contentShape(Rectangle())
                                    }
                                    .buttonStyle(.plain)
                                }
                            }
                            .background(c.surfaceRaised)
                            .clipShape(RoundedRectangle(cornerRadius: 12))
                            .overlay(RoundedRectangle(cornerRadius: 12).stroke(c.border, lineWidth: 1))
                        }

                        PiksPrimaryButton(title: willMerge ? "Merge & Save" : "Save") {
                            let beforeCount = vm.container.faceClustering.people.count
                            let updated = vm.container.faceClustering.renamePerson(id: target.id, name: renameText, knownLibraryItems: knownMedia)
                            if let updated {
                                if selectedPerson?.id == target.id { selectedPerson = updated }
                                if !updated.name.isEmpty && vm.container.faceClustering.people.count < beforeCount {
                                    vm.showToast("Merged into \(updated.name) (\(updated.photoCount) photos)")
                                }
                            }
                            renamingPerson = nil
                        }
                    }
                    .padding(16)
                }
                .background(c.surface)
                .navigationTitle("Name Person")
                .navigationBarTitleDisplayMode(.inline)
                .toolbar {
                    ToolbarItem(placement: .cancellationAction) {
                        Button("Cancel") { renamingPerson = nil }
                    }
                }
            }
            .presentationDetents([.medium, .large])
        }
    }
}

// MARK: - Duplicate Photo Detection Sub-View

private struct LibraryDuplicatesSubView: View {
    @Environment(\.piksColors) private var c
    @Bindable var vm: PiksViewModel
    let knownMedia: [MediaItem]
    let onBack: () -> Void

    @State private var loading = true
    @State private var groups: [DuplicateGroupUI] = []
    @State private var selectedIds = Set<String>()
    @State private var trashing = false

    private var selectedBytes: Int64 {
        groups.flatMap(\.items).filter { selectedIds.contains($0.id) }.reduce(0) { $0 + $1.effectiveSizeBytes }
    }

    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: 8) {
                Button {
                    PiksHaptics.tap()
                    onBack()
                } label: {
                    HStack(spacing: 4) {
                        Image(systemName: "chevron.left").font(.piks(14, weight: .semibold))
                        Text("Library").font(.piks(14, weight: .medium))
                    }
                    .foregroundStyle(c.accent)
                }
                .buttonStyle(.plain)
                Spacer()
                Text("Duplicates")
                    .font(.piks(.subheadline, weight: .bold))
                    .foregroundStyle(c.ink)
                Spacer()
                if !selectedIds.isEmpty {
                    Button {
                        Task {
                            trashing = true
                            if await vm.trashMediaIdsFromLibrary(Array(selectedIds)) {
                                await rescan()
                            }
                            trashing = false
                        }
                    } label: {
                        Text("Trash \(selectedIds.count)")
                            .font(.piks(12, weight: .bold))
                            .foregroundStyle(.white)
                            .padding(.horizontal, 10)
                            .padding(.vertical, 5)
                            .background(c.danger)
                            .clipShape(Capsule())
                    }
                    .buttonStyle(.plain)
                    .disabled(trashing)
                } else {
                    Color.clear.frame(width: 56, height: 1)
                }
            }
            .padding(.horizontal, 14)
            .padding(.vertical, 10)
            .background(c.surface)
            .overlay(alignment: .bottom) { Rectangle().fill(c.border).frame(height: 1) }

            ScrollView {
                VStack(alignment: .leading, spacing: 14) {
                    if !selectedIds.isEmpty {
                        Text("Selected \(selectedIds.count) duplicates · Reclaim \(FormatUtils.formatBytes(selectedBytes))")
                            .font(.piks(.caption, weight: .semibold))
                            .foregroundStyle(c.muted)
                    }
                    if loading {
                        HStack(spacing: 10) {
                            ProgressView().tint(c.accent)
                            Text("Scanning with ML for duplicate photos…")
                                .font(.piks(.subheadline))
                                .foregroundStyle(c.muted)
                        }
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 48)
                    } else if groups.isEmpty {
                        VStack(spacing: 10) {
                            Image(systemName: "sparkles")
                                .font(.piks(34, weight: .light))
                                .foregroundStyle(c.accent)
                            Text("No duplicates found")
                                .font(.piks(.headline, weight: .bold))
                                .foregroundStyle(c.ink)
                            Text("Your library looks clean with no duplicate copies detected.")
                                .font(.piks(.caption))
                                .foregroundStyle(c.muted)
                                .multilineTextAlignment(.center)
                        }
                        .frame(maxWidth: .infinity)
                        .padding(28)
                        .background(c.surface)
                        .clipShape(RoundedRectangle(cornerRadius: 16))
                        .overlay(RoundedRectangle(cornerRadius: 16).stroke(c.border, lineWidth: 1))
                    } else {
                        ForEach(groups) { group in
                            VStack(alignment: .leading, spacing: 10) {
                                HStack {
                                    Text("\(group.items.count) similar items")
                                        .font(.piks(.footnote, weight: .bold))
                                        .foregroundStyle(c.ink)
                                    Spacer()
                                    Text(group.reason == "exact" ? "Exact match" : "\(Int((group.similarity * 100).rounded()))% AI match")
                                        .font(.piks(.caption2, weight: .semibold))
                                        .foregroundStyle(c.accentInk)
                                        .padding(.horizontal, 8)
                                        .padding(.vertical, 3)
                                        .background(c.accentSoft)
                                        .clipShape(Capsule())
                                }
                                HStack(spacing: 8) {
                                    ForEach(Array(group.items.prefix(3).enumerated()), id: \.element.id) { idx, item in
                                        let isSel = selectedIds.contains(item.id)
                                        VStack(alignment: .leading, spacing: 4) {
                                            ZStack {
                                                PiksMediaThumbView(
                                                    item: item,
                                                    prefetcher: vm.container.prefetcher,
                                                    vaultUnlocked: vm.vault.isUnlocked(),
                                                    maxPixelSize: 320
                                                )
                                                .aspectRatio(1, contentMode: .fill)
                                                .clipped()
                                                .clipShape(RoundedRectangle(cornerRadius: 10))
                                                .overlay(
                                                    RoundedRectangle(cornerRadius: 10)
                                                        .stroke(isSel ? c.danger : c.border, lineWidth: isSel ? 2 : 1)
                                                )

                                                VStack {
                                                    HStack {
                                                        Text(idx == 0 ? "Best" : (isSel ? "Trash" : "Keep"))
                                                            .font(.piks(10, weight: .bold))
                                                            .foregroundStyle(.white)
                                                            .padding(.horizontal, 5)
                                                            .padding(.vertical, 2)
                                                            .background(idx == 0 ? c.success : (isSel ? c.danger : Color.black.opacity(0.6)))
                                                            .clipShape(RoundedRectangle(cornerRadius: 5))
                                                        Spacer()
                                                        Image(systemName: isSel ? "checkmark.circle.fill" : "circle")
                                                            .font(.piks(17))
                                                            .foregroundStyle(isSel ? c.danger : .white)
                                                    }
                                                    Spacer()
                                                }
                                                .padding(5)
                                            }
                                            .onTapGesture {
                                                PiksHaptics.tick()
                                                if isSel { selectedIds.remove(item.id) } else { selectedIds.insert(item.id) }
                                            }

                                            Text(FormatUtils.formatBytes(item.effectiveSizeBytes))
                                                .font(.piks(.caption2))
                                                .foregroundStyle(c.muted)
                                                .onTapGesture {
                                                    vm.customLightboxItems = group.items
                                                    vm.lightboxIndex = idx
                                                }
                                        }
                                    }
                                }
                            }
                            .padding(12)
                            .background(c.surface)
                            .clipShape(RoundedRectangle(cornerRadius: 14))
                            .overlay(RoundedRectangle(cornerRadius: 14).stroke(c.border, lineWidth: 1))
                        }
                    }
                }
                .padding(14)
            }
            .background(c.canvas)
        }
        .task { await rescan() }
    }

    private func rescan() async {
        loading = true
        let found = await vm.container.faceClustering.scanDuplicates(knownItems: knownMedia)
        groups = found
        selectedIds = Set(found.flatMap { $0.items.dropFirst().map(\.id) })
        loading = false
    }
}

// MARK: - Large File Finder (Top 20 Largest Files Descending)

private struct LibraryLargeFilesSubView: View {
    @Environment(\.piksColors) private var c
    @Bindable var vm: PiksViewModel
    let onBack: () -> Void

    @State private var loading = true
    @State private var files: [MediaItem] = []
    @State private var trashingId: String? = nil

    var body: some View {
        let total = files.reduce(Int64(0)) { $0 + $1.effectiveSizeBytes }
        VStack(spacing: 0) {
            HStack(spacing: 8) {
                Button {
                    PiksHaptics.tap()
                    onBack()
                } label: {
                    HStack(spacing: 4) {
                        Image(systemName: "chevron.left").font(.piks(14, weight: .semibold))
                        Text("Library").font(.piks(14, weight: .medium))
                    }
                    .foregroundStyle(c.accent)
                }
                .buttonStyle(.plain)
                Spacer()
                Text("Large File Finder")
                    .font(.piks(.subheadline, weight: .bold))
                    .foregroundStyle(c.ink)
                Spacer()
                Color.clear.frame(width: 56, height: 1)
            }
            .padding(.horizontal, 14)
            .padding(.vertical, 10)
            .background(c.surface)
            .overlay(alignment: .bottom) { Rectangle().fill(c.border).frame(height: 1) }

            ScrollView {
                VStack(alignment: .leading, spacing: 10) {
                    if !loading && !files.isEmpty {
                        Text("Top \(files.count) largest files · \(FormatUtils.formatBytes(total)) total")
                            .font(.piks(.caption, weight: .semibold))
                            .foregroundStyle(c.muted)
                    }

                    if loading {
                        HStack(spacing: 10) {
                            ProgressView().tint(c.accent)
                            Text("Finding your 20 largest files…")
                                .font(.piks(.subheadline))
                                .foregroundStyle(c.muted)
                        }
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 48)
                    } else if files.isEmpty {
                        Text("No files in your library yet.")
                            .font(.piks(.subheadline))
                            .foregroundStyle(c.muted)
                            .frame(maxWidth: .infinity)
                            .padding(.vertical, 48)
                    } else {
                        ForEach(Array(files.enumerated()), id: \.element.id) { idx, item in
                            let resolvedName: String = {
                                if item.isEncrypted && vm.vault.isUnlocked(),
                                   let meta = vm.vault.getCachedMetadata(mediaId: item.id),
                                   !meta.filename.isEmpty {
                                    return meta.filename
                                }
                                return item.filename?.isEmpty == false ? item.filename! : (item.isVideo ? "Video" : "Photo")
                            }()
                            HStack(spacing: 10) {
                                Text("#\(idx + 1)")
                                    .font(.piks(.caption, weight: .bold))
                                    .foregroundStyle(c.subtle)
                                    .frame(width: 26)
                                    .monospacedDigit()

                                ZStack(alignment: .bottomTrailing) {
                                    PiksMediaThumbView(
                                        item: item,
                                        prefetcher: vm.container.prefetcher,
                                        vaultUnlocked: vm.vault.isUnlocked(),
                                        maxPixelSize: 200
                                    )
                                    .frame(width: 48, height: 48)
                                    .clipped()
                                    .clipShape(RoundedRectangle(cornerRadius: 8))

                                    if item.isVideo {
                                        Image(systemName: "play.fill")
                                            .font(.piks(8, weight: .bold))
                                            .foregroundStyle(.white)
                                            .padding(4)
                                            .background(Color.black.opacity(0.65))
                                            .clipShape(Circle())
                                            .padding(3)
                                    }
                                }

                                VStack(alignment: .leading, spacing: 2) {
                                    Text(resolvedName)
                                        .font(.piks(.subheadline, weight: .semibold))
                                        .foregroundStyle(c.ink)
                                        .lineLimit(1)
                                    Text(
                                        (item.isVideo ? "Video" : "Photo") +
                                        (item.width != nil && item.height != nil ? " · \(item.width!)×\(item.height!)" : "")
                                    )
                                    .font(.piks(.caption))
                                    .foregroundStyle(c.muted)
                                }
                                Spacer(minLength: 4)

                                Text(FormatUtils.formatBytes(item.effectiveSizeBytes))
                                    .font(.piks(.caption2, weight: .bold))
                                    .foregroundStyle(c.accentInk)
                                    .padding(.horizontal, 9)
                                    .padding(.vertical, 4)
                                    .background(c.accentSoft)
                                    .clipShape(Capsule())
                                    .monospacedDigit()

                                Button {
                                    Task {
                                        trashingId = item.id
                                        if await vm.trashMediaIdsFromLibrary([item.id]) {
                                            files.removeAll { $0.id == item.id }
                                        }
                                        trashingId = nil
                                    }
                                } label: {
                                    Image(systemName: "trash")
                                        .font(.piks(14))
                                        .foregroundStyle(c.subtle)
                                        .frame(width: 30, height: 30)
                                }
                                .buttonStyle(.plain)
                                .disabled(trashingId != nil)
                            }
                            .padding(.horizontal, 10)
                            .padding(.vertical, 9)
                            .background(c.surface)
                            .clipShape(RoundedRectangle(cornerRadius: 12))
                            .overlay(RoundedRectangle(cornerRadius: 12).stroke(c.border, lineWidth: 1))
                            .contentShape(Rectangle())
                            .onTapGesture {
                                vm.customLightboxItems = files
                                vm.lightboxIndex = idx
                            }
                        }
                    }
                }
                .padding(14)
            }
            .background(c.canvas)
        }
        .task {
            loading = true
            files = await vm.loadLargestFiles()
            loading = false
        }
    }
}

// MARK: - Device Folders Sub-View

private struct LibraryDeviceFoldersSubView: View {
    @Environment(\.piksColors) private var c
    @Bindable var vm: PiksViewModel
    let onBack: () -> Void

    @State private var photoAuthStatus: PHAuthorizationStatus = PHPhotoLibrary.authorizationStatus(for: .readWrite)
    @State private var contentWidth: CGFloat = 0

    private var hasPhotoPermission: Bool {
        photoAuthStatus == .authorized || photoAuthStatus == .limited
    }

    private var enabledBucketIds: Set<String> {
        Set(vm.savedBackupFolders.filter(\.enabled).map(\.bucketId))
    }

    private var currentBaseCols: Int {
        min(4, max(1, vm.settings.albumGridColumns))
    }

    private var effectiveCols: Int {
        PiksAdaptiveGrid.columns(base: currentBaseCols, width: contentWidth)
    }

    private var gridGap: CGFloat {
        currentBaseCols >= 3 ? 8 : 10
    }

    private var folderColumns: [GridItem] {
        Array(repeating: GridItem(.flexible(), spacing: gridGap), count: max(1, effectiveCols))
    }

    /// Strictly sorted: Auto-Synced (0) -> Synced (1) -> Partial (2) -> Not Synced (3)
    private var sortedDeviceFolders: [DeviceMediaFolder] {
        let enabled = enabledBucketIds
        let backed = vm.backedUpLocalIds
        let idMap = vm.onDeviceFolderAssetIds
        func tier(for f: DeviceMediaFolder) -> Int {
            let auto = enabled.contains(f.bucketId)
            let synced = (idMap[f.bucketId] ?? []).intersection(backed).count
            let all = f.itemCount > 0 && synced >= f.itemCount
            let partial = synced > 0 && !all
            if all && auto { return 0 }
            if all { return 1 }
            if partial { return 2 }
            return 3
        }
        return vm.deviceFolders.sorted { a, b in
            let ta = tier(for: a)
            let tb = tier(for: b)
            if ta != tb { return ta < tb }
            let autoA = enabled.contains(a.bucketId)
            let autoB = enabled.contains(b.bucketId)
            if autoA != autoB { return autoA && !autoB }
            if a.itemCount != b.itemCount { return a.itemCount > b.itemCount }
            return a.displayName.localizedCaseInsensitiveCompare(b.displayName) == .orderedAscending
        }
    }

    var body: some View {
        let cardRadius: CGFloat = vm.settings.roundedGridCorners ? 10 : 0
        let colIconName: String = {
            switch currentBaseCols {
            case 4: return "square.grid.3x3.fill"
            case 3: return "square.grid.3x2.fill"
            case 2: return "square.grid.2x2.fill"
            default: return "rectangle.grid.1x2.fill"
            }
        }()
        VStack(spacing: 0) {
            HStack(spacing: 8) {
                Button {
                    PiksHaptics.tap()
                    onBack()
                } label: {
                    HStack(spacing: 4) {
                        Image(systemName: "chevron.left").font(.piks(14, weight: .semibold))
                        Text("Library").font(.piks(14, weight: .medium))
                    }
                    .foregroundStyle(c.accent)
                }
                .buttonStyle(.plain)
                Spacer()
                Text("Device Folders")
                    .font(.piks(.subheadline, weight: .bold))
                    .foregroundStyle(c.ink)
                Spacer()
                Button {
                    let order = [4, 3, 2, 1]
                    let idx = order.firstIndex(of: currentBaseCols) ?? 2
                    let next = order[(idx + 1) % order.count]
                    PiksHaptics.tick()
                    withAnimation(.spring(response: 0.34, dampingFraction: 0.92)) {
                        vm.settings.setAlbumGridColumns(next)
                    }
                    Task { await vm.syncProfilePreferences() }
                } label: {
                    HStack(spacing: 4) {
                        Image(systemName: colIconName).font(.piks(12))
                        Text("\(effectiveCols)").font(.piks(12, weight: .semibold)).monospacedDigit()
                    }
                    .foregroundStyle(c.ink)
                    .padding(.horizontal, 9)
                    .padding(.vertical, 6)
                    .background(c.surfaceSubtle)
                    .clipShape(RoundedRectangle(cornerRadius: 8))
                    .overlay(RoundedRectangle(cornerRadius: 8).stroke(c.border, lineWidth: 1))
                }
                .buttonStyle(.plain)
            }
            .padding(.horizontal, 14)
            .padding(.vertical, 10)
            .background(c.surface)
            .overlay(alignment: .bottom) { Rectangle().fill(c.border).frame(height: 1) }

            ScrollView {
                VStack(alignment: .leading, spacing: 12) {
                    // 4-state sync color-coding legend
                    HStack(spacing: 12) {
                        syncLegendDot(Color(hex: 0x10B981), "Auto-synced")
                        syncLegendDot(Color(hex: 0x0EA5E9), "Synced")
                        syncLegendDot(Color(hex: 0xF59E0B), "Partial")
                        syncLegendDot(Color(hex: 0x64748B), "Not synced")
                    }

                    if !hasPhotoPermission {
                        HStack(spacing: 12) {
                            Image(systemName: "photo.on.rectangle")
                                .font(.piks(.title3))
                                .foregroundStyle(c.accent)
                            VStack(alignment: .leading, spacing: 2) {
                                Text("Allow photo access")
                                    .font(.piks(.subheadline, weight: .semibold))
                                    .foregroundStyle(c.ink)
                                Text("Browse local folders & sync them to Piks.")
                                    .font(.piks(.caption))
                                    .foregroundStyle(c.muted)
                            }
                            Spacer()
                            Button("Allow") {
                                Task {
                                    vm.container.appLockManager.suppressNextLockOnce()
                                    let next = await PHPhotoLibrary.requestAuthorization(for: .readWrite)
                                    photoAuthStatus = next
                                    if next == .authorized || next == .limited {
                                        await vm.loadDeviceFolders()
                                    }
                                }
                            }
                            .font(.piks(.footnote, weight: .semibold))
                            .foregroundStyle(.white)
                            .padding(.horizontal, 14)
                            .padding(.vertical, 8)
                            .background(c.accent)
                            .clipShape(RoundedRectangle(cornerRadius: 8))
                            .buttonStyle(.plain)
                        }
                        .padding(14)
                        .background(c.surface)
                        .clipShape(RoundedRectangle(cornerRadius: 12))
                        .overlay(RoundedRectangle(cornerRadius: 12).stroke(c.border, lineWidth: 1))
                    } else {
                        LazyVGrid(columns: folderColumns, spacing: gridGap) {
                            ForEach(Array(sortedDeviceFolders.enumerated()), id: \.element.id) { idx, folder in
                                let isAutoSynced = enabledBucketIds.contains(folder.bucketId)
                                let folderIds = vm.onDeviceFolderAssetIds[folder.bucketId] ?? []
                                let syncedCount = folderIds.intersection(vm.backedUpLocalIds).count
                                let allSynced = folder.itemCount > 0 && syncedCount >= folder.itemCount
                                let partial = syncedCount > 0 && !allSynced

                                let badgeColor: Color = {
                                    if allSynced && isAutoSynced { return Color(hex: 0x10B981) }
                                    if allSynced { return Color(hex: 0x0EA5E9) }
                                    if partial { return Color(hex: 0xF59E0B) }
                                    return Color(hex: 0x64748B)
                                }()
                                let badgeIcon = allSynced ? "checkmark.icloud.fill" : (partial ? "icloud.and.arrow.up.fill" : "icloud.slash")

                                VStack(alignment: .leading, spacing: 0) {
                                    Button {
                                        PiksHaptics.tap()
                                        Task { await vm.openOnDeviceFolder(folder) }
                                    } label: {
                                        ZStack(alignment: .topLeading) {
                                            Color.clear
                                                .aspectRatio(4.0 / 3.0, contentMode: .fit)
                                                .overlay {
                                                    LocalPhotoAssetThumb(localIdentifier: folder.coverAssetLocalId, size: CGSize(width: 320, height: 240))
                                                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                                                }
                                                .clipped()

                                            Image(systemName: badgeIcon)
                                                .font(.piks(11.5, weight: .semibold))
                                                .foregroundStyle(.white)
                                                .frame(width: 24, height: 24)
                                                .background(badgeColor.opacity(0.92))
                                                .clipShape(RoundedRectangle(cornerRadius: 6))
                                                .overlay(
                                                    RoundedRectangle(cornerRadius: 6)
                                                        .stroke(isAutoSynced ? Color.white.opacity(0.85) : Color.clear, lineWidth: 1.25)
                                                )
                                                .padding(6)
                                        }
                                    }
                                    .buttonStyle(.plain)

                                    HStack {
                                        VStack(alignment: .leading, spacing: 2) {
                                            Text(folder.displayName)
                                                .font(.piks(.footnote, weight: .semibold))
                                                .foregroundStyle(c.ink)
                                                .lineLimit(1)
                                            Text(
                                                folder.itemCount == 0
                                                    ? "0 items"
                                                    : (allSynced && isAutoSynced
                                                        ? "\(folder.itemCount) · Auto-synced"
                                                        : (allSynced
                                                            ? "\(folder.itemCount) · Synced"
                                                            : (partial
                                                                ? "\(syncedCount)/\(folder.itemCount) synced"
                                                                : "\(folder.itemCount) · Not synced")))
                                            )
                                            .font(.piks(.caption2))
                                            .foregroundStyle(badgeColor)
                                            .lineLimit(1)
                                        }
                                        Spacer()
                                        Menu {
                                            Button {
                                                vm.syncOnDeviceFolderToPiks(folder)
                                            } label: {
                                                Label("Sync to Piks now", systemImage: "icloud.and.arrow.up")
                                            }
                                            Button {
                                                vm.setOnDeviceFolderAutoSync(folder, enabled: !isAutoSynced)
                                            } label: {
                                                Label(isAutoSynced ? "Turn off Auto-sync" : "Turn on Auto-sync", systemImage: isAutoSynced ? "icloud.slash" : "checkmark.icloud")
                                            }
                                        } label: {
                                            Image(systemName: "ellipsis")
                                                .font(.piks(14, weight: .semibold))
                                                .foregroundStyle(c.muted)
                                                .frame(width: 28, height: 28)
                                        }
                                    }
                                    .padding(.horizontal, 10)
                                    .padding(.vertical, 8)
                                }
                                .background(c.surface)
                                .clipShape(RoundedRectangle(cornerRadius: cardRadius))
                                .overlay(RoundedRectangle(cornerRadius: cardRadius).stroke(c.border, lineWidth: 1))
                                .piksBubbleReveal(
                                    itemKey: "lib_dev_\(folder.bucketId)",
                                    revealKey: "lib_dev_cols_\(currentBaseCols)",
                                    staggerIndex: idx < 12 ? idx : 0
                                )
                            }
                        }
                    }
                }
                .padding(14)
            }
            .background(c.canvas)
            .refreshable { await vm.loadDeviceFolders() }
            .onGeometryChange(for: CGFloat.self) { $0.size.width } action: { contentWidth = $0 }
        }
        .onAppear {
            photoAuthStatus = PHPhotoLibrary.authorizationStatus(for: .readWrite)
            if hasPhotoPermission && vm.deviceFolders.isEmpty && !vm.loadingFolders {
                Task { await vm.loadDeviceFolders() }
            }
        }
    }

    private func syncLegendDot(_ color: Color, _ label: String) -> some View {
        HStack(spacing: 4) {
            Circle().fill(color).frame(width: 7, height: 7)
            Text(label).font(.piks(.caption2)).foregroundStyle(c.muted).lineLimit(1)
        }
    }
}
