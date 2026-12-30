import SwiftUI
import Photos
import UIKit
import PiksCore

private struct LocalDayGroup: Identifiable {
    let id: String
    let title: String
    let items: [ScannedDeviceAsset]
    let startFlatIndex: Int
}

/// Photos-tab-identical grid view for any On-Device folder opened from the Albums tab.
/// Reuses the user's exact GridDensity, GridSpacing, GridAspect, rounded corners,
/// Cloud Sync status badges, and a full-bleed swipeable local Lightbox.
public struct OnDeviceFolderDetailView: View {
    @Environment(\.piksColors) private var c
    @Bindable var vm: PiksViewModel
    let folder: DeviceMediaFolder

    @State private var gridWidth: CGFloat = 0
    @State private var lightboxStartIndex: Int? = nil

    private var enabledBucketIds: Set<String> {
        Set(vm.savedBackupFolders.filter(\.enabled).map(\.bucketId))
    }

    private var effectiveColumnCount: Int {
        PiksAdaptiveGrid.columns(base: vm.settings.gridDensity.columns, width: gridWidth)
    }

    private var columns: [GridItem] {
        Array(
            repeating: GridItem(.flexible(), spacing: vm.settings.gridSpacing.points),
            count: max(1, effectiveColumnCount)
        )
    }

    private var groupedByDay: [LocalDayGroup] {
        let cal = Calendar.current
        let today = cal.startOfDay(for: Date())
        let yesterday = cal.date(byAdding: .day, value: -1, to: today) ?? today
        var order: [Date] = []
        var map: [Date: [ScannedDeviceAsset]] = [:]

        for asset in vm.onDeviceFolderItems {
            let dt = asset.dateModifiedSec > 0
                ? Date(timeIntervalSince1970: TimeInterval(asset.dateModifiedSec))
                : Date()
            let day = cal.startOfDay(for: dt)
            if map[day] == nil {
                order.append(day)
                map[day] = []
            }
            map[day]?.append(asset)
        }

        let fmt = DateFormatter()
        fmt.dateFormat = "EEE, MMM d, yyyy"

        var out: [LocalDayGroup] = []
        var flatOffset = 0
        for day in order {
            guard let list = map[day] else { continue }
            let title: String
            if cal.isDate(day, inSameDayAs: today) {
                title = "Today"
            } else if cal.isDate(day, inSameDayAs: yesterday) {
                title = "Yesterday"
            } else {
                title = fmt.string(from: day)
            }
            out.append(LocalDayGroup(
                id: "\(day.timeIntervalSince1970)",
                title: title,
                items: list,
                startFlatIndex: flatOffset
            ))
            flatOffset += list.count
        }
        return out
    }

    public var body: some View {
        let items = vm.onDeviceFolderItems
        let syncedCount = items.filter { vm.backedUpLocalIds.contains($0.localIdentifier) }.count
        let unsyncedCount = max(0, items.count - syncedCount)
        let isAutoSynced = enabledBucketIds.contains(folder.bucketId)
        let spacing = vm.settings.gridSpacing.points
        let hPad: CGFloat = vm.settings.gridSpacing == .none ? 0 : spacing
        let aspectRatio: CGFloat = vm.settings.gridAspect == .portrait ? 0.75 : 1.0
        let colsCount = max(1, effectiveColumnCount)
        let availW = gridWidth > 0 ? gridWidth : 390
        let tileW = max(1, (availW - 2 * hPad - CGFloat(colsCount - 1) * spacing) / CGFloat(colsCount))
        let ultraCompact = tileW < 74
        let cornerRadius: CGFloat = vm.settings.roundedGridCorners ? (tileW < 58 ? 6 : 10) : 0

        ZStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 0) {
                    // Full-width edge-to-edge header matching GalleryScreen albumDetailHeader
                    VStack(alignment: .leading, spacing: 10) {
                        HStack(spacing: 10) {
                            Button {
                                PiksHaptics.tap()
                                vm.closeOnDeviceFolder()
                            } label: {
                                Image(systemName: "chevron.left")
                                    .font(.piks(.headline, weight: .semibold))
                                    .foregroundStyle(c.ink)
                                    .frame(width: 34, height: 34)
                                    .contentShape(Rectangle())
                            }
                            .buttonStyle(.plain)

                            if let coverId = folder.coverAssetLocalId {
                                let headerRadius: CGFloat = vm.settings.roundedGridCorners ? 8 : 0
                                LocalPhotoAssetThumb(localIdentifier: coverId, size: CGSize(width: 120, height: 120))
                                    .frame(width: 44, height: 44)
                                    .clipShape(RoundedRectangle(cornerRadius: headerRadius))
                                    .overlay(RoundedRectangle(cornerRadius: headerRadius).stroke(c.border, lineWidth: 1))
                            }

                            VStack(alignment: .leading, spacing: 1) {
                                Text(folder.displayName)
                                    .font(.piks(.title3, weight: .bold))
                                    .foregroundStyle(c.ink)
                                    .lineLimit(1)
                                Text("\(syncedCount) of \(items.count) synced to Piks")
                                    .font(.piks(.caption, weight: .medium))
                                    .foregroundStyle(unsyncedCount == 0 && !items.isEmpty ? c.success : c.muted)
                            }
                            Spacer()
                            // Grid size cycle button (matches GalleryScreen density toggle)
                            Button {
                                let order: [GridDensity] = [.dense, .condensed, .compact, .comfortable, .large]
                                let idx = order.firstIndex(of: vm.settings.gridDensity) ?? 1
                                let next = order[(idx + 1) % order.count]
                                PiksHaptics.tick()
                                withAnimation(.spring(response: 0.34, dampingFraction: 0.92)) {
                                    vm.settings.setGridDensity(next)
                                }
                                Task { await vm.syncProfilePreferences() }
                            } label: {
                                HStack(spacing: 4) {
                                    Image(systemName: "square.grid.3x3")
                                        .font(.piks(12, weight: .semibold))
                                    Text("\(colsCount)")
                                        .font(.piks(12, weight: .semibold))
                                        .monospacedDigit()
                                }
                                .foregroundStyle(c.ink)
                                .padding(.horizontal, 9)
                                .padding(.vertical, 6)
                                .background(c.surfaceSubtle)
                                .clipShape(RoundedRectangle(cornerRadius: 8))
                                .overlay(RoundedRectangle(cornerRadius: 8).stroke(c.border, lineWidth: 1))
                            }
                            .buttonStyle(.plain)

                            if unsyncedCount > 0 {
                                Button {
                                    PiksHaptics.tap()
                                    vm.syncOnDeviceFolderToPiks(folder)
                                } label: {
                                    HStack(spacing: 5) {
                                        Image(systemName: "icloud.and.arrow.up")
                                            .font(.piks(.caption, weight: .semibold))
                                        Text("Sync (\(unsyncedCount))")
                                            .font(.piks(.footnote, weight: .semibold))
                                    }
                                    .foregroundStyle(.white)
                                    .padding(.horizontal, 12)
                                    .padding(.vertical, 7)
                                    .background(c.accent)
                                    .clipShape(Capsule())
                                }
                                .buttonStyle(.plain)
                            }
                        }

                        HStack {
                            VStack(alignment: .leading, spacing: 2) {
                                Text("Auto-sync to Piks")
                                    .font(.piks(.subheadline, weight: .semibold))
                                    .foregroundStyle(c.ink)
                                Text(isAutoSynced ? "New items sync automatically" : "Automatically upload new items to Piks Cloud")
                                    .font(.piks(.caption))
                                    .foregroundStyle(c.muted)
                            }
                            Spacer()
                            Toggle("", isOn: Binding(
                                get: { isAutoSynced },
                                set: { enabled in vm.setOnDeviceFolderAutoSync(folder, enabled: enabled) }
                            ))
                            .labelsHidden()
                            .tint(c.accent)
                        }
                        .padding(.horizontal, 12)
                        .padding(.vertical, 8)
                        .background(c.surfaceSubtle)
                        .clipShape(RoundedRectangle(cornerRadius: 8))
                        .overlay(RoundedRectangle(cornerRadius: 8).stroke(c.border, lineWidth: 1))
                    }
                    .padding(.horizontal, 12)
                    .padding(.vertical, 10)
                    .background(c.surface)
                    .overlay(alignment: .bottom) {
                        Rectangle().fill(c.border).frame(height: 1)
                    }

                    if vm.loadingOnDeviceFolderItems && items.isEmpty {
                        HStack {
                            Spacer()
                            ProgressView().tint(c.accent)
                            Spacer()
                        }
                        .padding(.vertical, 64)
                    } else if items.isEmpty {
                        Text("This folder is empty.")
                            .font(.piks(.subheadline))
                            .foregroundStyle(c.muted)
                            .frame(maxWidth: .infinity)
                            .padding(.vertical, 64)
                    } else {
                        LazyVStack(alignment: .leading, spacing: 0) {
                            ForEach(groupedByDay) { group in
                                HStack {
                                    Text(group.title)
                                        .font(.piks(.footnote, weight: .semibold))
                                        .foregroundStyle(c.ink)
                                    Spacer()
                                    Text("\(group.items.count)")
                                        .font(.piks(.caption, weight: .medium))
                                        .foregroundStyle(c.subtle)
                                        .monospacedDigit()
                                }
                                .padding(.horizontal, 12)
                                .padding(.top, 14)
                                .padding(.bottom, 6)

                                LazyVGrid(columns: columns, spacing: spacing) {
                                    ForEach(Array(group.items.enumerated()), id: \.element.id) { localIdx, asset in
                                        let flatIdx = group.startFlatIndex + localIdx
                                        let isSynced = vm.backedUpLocalIds.contains(asset.localIdentifier)
                                        let isSyncing = !isSynced && vm.activeUploadLocalIds.contains(asset.localIdentifier)
                                        localMediaTile(
                                            asset: asset,
                                            isSynced: isSynced,
                                            isAutoSynced: isAutoSynced,
                                            isSyncing: isSyncing,
                                            aspectRatio: aspectRatio,
                                            cornerRadius: cornerRadius,
                                            ultraCompact: ultraCompact,
                                            showCloud: tileW >= 64
                                        ) {
                                            PiksHaptics.tick()
                                            lightboxStartIndex = flatIdx
                                        }
                                        .piksBubbleReveal(
                                            itemKey: asset.localIdentifier,
                                            revealKey: "dev_\(folder.bucketId)_\(vm.settings.gridDensity.rawValue)",
                                            staggerIndex: flatIdx < 18 ? flatIdx : 0
                                        )
                                    }
                                }
                                .padding(.horizontal, hPad)
                            }
                        }
                        .padding(.bottom, 24)
                    }
                }
            }
            .background(c.canvas)
            .onGeometryChange(for: CGFloat.self) { proxy in
                proxy.size.width
            } action: { width in
                gridWidth = width
            }

            // Full-bleed swipeable local Lightbox matching Piks Lightbox look & feel
            if let startIdx = lightboxStartIndex, !items.isEmpty {
                LocalDeviceLightboxOverlay(
                    vm: vm,
                    items: items,
                    startIndex: min(max(0, startIdx), items.count - 1),
                    onClose: { lightboxStartIndex = nil }
                )
                .transition(.opacity)
                .zIndex(50)
            }
        }
    }

    private func localMediaTile(
        asset: ScannedDeviceAsset,
        isSynced: Bool,
        isAutoSynced: Bool,
        isSyncing: Bool,
        aspectRatio: CGFloat,
        cornerRadius: CGFloat,
        ultraCompact: Bool,
        showCloud: Bool,
        onTap: @escaping () -> Void
    ) -> some View {
        let syncColor: Color = {
            if isSynced && isAutoSynced { return Color(hex: 0x10B981).opacity(0.92) }
            if isSynced { return Color(hex: 0x0EA5E9).opacity(0.92) }
            if isSyncing { return Color(hex: 0xF59E0B).opacity(0.92) }
            return Color(hex: 0x64748B).opacity(0.75)
        }()
        return Button(action: onTap) {
            Color.clear
                .aspectRatio(aspectRatio, contentMode: .fit)
                .overlay {
                    LocalPhotoAssetThumb(localIdentifier: asset.localIdentifier, size: CGSize(width: 260, height: 260))
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                }
                .overlay(alignment: .topLeading) {
                    if showCloud {
                        Image(systemName: isSynced ? "checkmark.icloud.fill" : (isSyncing ? "icloud.and.arrow.up" : "icloud.slash"))
                            .font(.piks(ultraCompact ? 10 : 11.5, weight: .semibold))
                            .foregroundStyle(.white)
                            .frame(width: ultraCompact ? 16 : 19, height: ultraCompact ? 16 : 19)
                            .background(syncColor)
                            .clipShape(RoundedRectangle(cornerRadius: 4))
                            .padding(ultraCompact ? 3 : 5)
                    }
                }
                .overlay(alignment: .bottomTrailing) {
                    if asset.mediaType == "video" {
                        HStack(spacing: 2) {
                            Image(systemName: "play.fill").font(.piks(9.5, weight: .semibold))
                            Text(FormatUtils.formatDuration(asset.durationSec))
                                .font(.piks(ultraCompact ? 10 : 11.5, weight: .semibold))
                        }
                        .foregroundStyle(.white)
                        .padding(.horizontal, 5)
                        .padding(.vertical, 2)
                        .background(.black.opacity(0.6))
                        .clipShape(RoundedRectangle(cornerRadius: 4))
                        .padding(ultraCompact ? 3 : 5)
                    }
                }
                .clipShape(RoundedRectangle(cornerRadius: cornerRadius))
        }
        .buttonStyle(.plain)
    }
}

private struct LocalDeviceLightboxOverlay: View {
    @Environment(\.piksColors) private var c
    @Bindable var vm: PiksViewModel
    let items: [ScannedDeviceAsset]
    @State var currentIndex: Int
    let onClose: () -> Void

    init(vm: PiksViewModel, items: [ScannedDeviceAsset], startIndex: Int, onClose: @escaping () -> Void) {
        self.vm = vm
        self.items = items
        self._currentIndex = State(initialValue: startIndex)
        self.onClose = onClose
    }

    var body: some View {
        let current = items.indices.contains(currentIndex) ? items[currentIndex] : nil
        ZStack {
            Color.black.ignoresSafeArea()

            TabView(selection: $currentIndex) {
                ForEach(Array(items.enumerated()), id: \.element.id) { idx, asset in
                    LocalPhotoAssetThumb(
                        localIdentifier: asset.localIdentifier,
                        size: CGSize(width: 1400, height: 1400),
                        contentMode: .fit
                    )
                    .tag(idx)
                    .ignoresSafeArea()
                }
            }
            .tabViewStyle(.page(indexDisplayMode: .never))

            VStack {
                HStack(spacing: 10) {
                    Button {
                        PiksHaptics.tap()
                        onClose()
                    } label: {
                        Image(systemName: "chevron.left")
                            .font(.piks(.headline, weight: .semibold))
                            .foregroundStyle(.white)
                            .frame(width: 36, height: 36)
                            .background(.black.opacity(0.45))
                            .clipShape(Circle())
                    }
                    if let current {
                        Text(current.displayName)
                            .font(.piks(.footnote, weight: .semibold))
                            .foregroundStyle(.white)
                            .lineLimit(1)
                    }
                    Spacer()
                }
                .padding(.horizontal, 14)
                .padding(.top, 12)
                .background(LinearGradient(colors: [.black.opacity(0.7), .clear], startPoint: .top, endPoint: .bottom))

                Spacer()

                if let current {
                    let isSynced = vm.backedUpLocalIds.contains(current.localIdentifier)
                    let isSyncing = !isSynced && vm.activeUploadLocalIds.contains(current.localIdentifier)
                    HStack {
                        HStack(spacing: 6) {
                            Image(systemName: isSynced ? "checkmark.icloud.fill" : (isSyncing ? "icloud.and.arrow.up" : "icloud.slash"))
                                .font(.piks(.subheadline, weight: .semibold))
                            Text(isSynced ? "Synced to Piks" : (isSyncing ? "Syncing…" : "On device only"))
                                .font(.piks(.footnote, weight: .semibold))
                        }
                        .foregroundStyle(isSynced ? c.success : (isSyncing ? c.accent : .white.opacity(0.85)))

                        Spacer()

                        if !isSynced && !isSyncing {
                            Button {
                                PiksHaptics.tap()
                                vm.syncOnDeviceAssetsToPiks([current])
                            } label: {
                                HStack(spacing: 5) {
                                    Image(systemName: "icloud.and.arrow.up")
                                        .font(.piks(.footnote, weight: .semibold))
                                    Text("Sync to Piks")
                                        .font(.piks(.footnote, weight: .semibold))
                                }
                                .foregroundStyle(.white)
                                .padding(.horizontal, 14)
                                .padding(.vertical, 9)
                                .background(c.accent)
                                .clipShape(Capsule())
                            }
                            .buttonStyle(.plain)
                        }
                    }
                    .padding(.horizontal, 16)
                    .padding(.vertical, 14)
                    .background(LinearGradient(colors: [.clear, .black.opacity(0.8)], startPoint: .top, endPoint: .bottom))
                }
            }
        }
    }
}

/// Fast PhotoKit thumbnail loader shared by AlbumsScreen (Device Folders) and OnDeviceFolderDetailView.
struct LocalPhotoAssetThumb: View {
    @Environment(\.piksColors) private var c
    let localIdentifier: String?
    let size: CGSize
    var contentMode: ContentMode = .fill

    @State private var image: UIImage? = nil

    var body: some View {
        ZStack {
            c.surfaceSubtle
            if let img = image {
                Image(uiImage: img)
                    .resizable()
                    .aspectRatio(contentMode: contentMode)
            } else {
                Image(systemName: "photo")
                    .font(.piks(.title3))
                    .foregroundStyle(c.subtle)
            }
        }
        .clipped()
        .task(id: localIdentifier) {
            guard let id = localIdentifier else { return }
            let assets = PHAsset.fetchAssets(withLocalIdentifiers: [id], options: nil)
            guard let asset = assets.firstObject else { return }
            let opts = PHImageRequestOptions()
            opts.deliveryMode = .opportunistic
            opts.resizeMode = .fast
            opts.isNetworkAccessAllowed = true
            PHImageManager.default().requestImage(
                for: asset,
                targetSize: size,
                contentMode: contentMode == .fit ? .aspectFit : .aspectFill,
                options: opts
            ) { img, _ in
                if let img {
                    Task { @MainActor in
                        self.image = img
                    }
                }
            }
        }
    }
}

