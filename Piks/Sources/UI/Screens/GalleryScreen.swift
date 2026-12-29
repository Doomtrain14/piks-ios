import SwiftUI
import UIKit
import Observation
import PiksCore

private let GALLERY_DAY_HEADER_BASE_HEIGHT: CGFloat = 44
private let GALLERY_DAY_GAP_ABOVE: CGFloat = 24
private let GALLERY_MONTH_BREAK_FIRST_HEIGHT: CGFloat = 44
private let GALLERY_MONTH_BREAK_NEXT_HEIGHT: CGFloat = 66
private let GALLERY_SECTION_BOTTOM_PADDING: CGFloat = 8

private struct DayGroup: Identifiable {
    let id: String
    let date: Date
    let ym: String
    let title: String
    let monthLabel: String
    let monthBreakTitle: String?
    let monthItemCount: Int
    let isFirstGroup: Bool
    let items: [MediaItem]
    let startFlatIndex: Int
}

private struct GalleryGridLayoutConfig: Equatable {
    let columns: Int
    let spacing: CGFloat
    let aspectRatio: CGFloat
}

/// Non-observable cache so `dayGroups` are computed ONLY when items change —
/// never on scroll frames, selection toggles, or modal presentation.
private final class GalleryTimelineCache {
    private var cachedSignature: [String] = []
    private(set) var dayGroups: [DayGroup] = []
    private(set) var flatIds: [String] = []

    func resolve(for items: [MediaItem]) -> ([DayGroup], [String]) {
        let sig = items.map { "\($0.id)|\($0.takenAt)" }
        if sig == cachedSignature && dayGroups.reduce(0, { $0 + $1.items.count }) == items.count {
            // Refresh item snapshots inside existing groups (e.g. favorite/tag updates) without re-parsing dates
            if !items.isEmpty {
                var offset = 0
                var updated: [DayGroup] = []
                updated.reserveCapacity(dayGroups.count)
                for g in dayGroups {
                    let count = g.items.count
                    let slice = Array(items[offset..<(offset + count)])
                    updated.append(DayGroup(
                        id: g.id,
                        date: g.date,
                        ym: g.ym,
                        title: g.title,
                        monthLabel: g.monthLabel,
                        monthBreakTitle: g.monthBreakTitle,
                        monthItemCount: g.monthItemCount,
                        isFirstGroup: g.isFirstGroup,
                        items: slice,
                        startFlatIndex: g.startFlatIndex
                    ))
                    offset += count
                }
                dayGroups = updated
            }
            return (dayGroups, flatIds)
        }

        cachedSignature = sig
        var order: [String] = []
        var grouped: [String: (Date, [MediaItem])] = [:]
        var monthTotals: [String: Int] = [:]
        let cal = Calendar.current

        for item in items {
            let day = FormatUtils.dayKey(fromIso: item.takenAt, calendar: cal)
            let key = FormatUtils.formatDayKeyString(day)
            let comps = cal.dateComponents([.year, .month], from: day)
            let ym = String(format: "%04d-%02d", comps.year ?? 0, comps.month ?? 0)
            monthTotals[ym, default: 0] += 1
            if grouped[key] == nil {
                order.append(key)
                grouped[key] = (day, [])
            }
            grouped[key]?.1.append(item)
        }

        var groups: [DayGroup] = []
        groups.reserveCapacity(order.count)
        var flat: [String] = []
        flat.reserveCapacity(items.count)
        var lastYm: String? = nil

        for (idx, k) in order.enumerated() {
            guard let (date, list) = grouped[k] else { continue }
            let comps = cal.dateComponents([.year, .month], from: date)
            let ym = String(format: "%04d-%02d", comps.year ?? 0, comps.month ?? 0)
            let isMonthStart = ym != lastYm
            lastYm = ym
            let startIdx = flat.count
            flat.append(contentsOf: list.map(\.id))
            groups.append(DayGroup(
                id: k,
                date: date,
                ym: ym,
                title: FormatUtils.formatDayHeader(date, calendar: cal),
                monthLabel: FormatUtils.formatMonthYear(date),
                monthBreakTitle: isMonthStart ? FormatUtils.formatMonthBreakHeader(date) : nil,
                monthItemCount: monthTotals[ym] ?? list.count,
                isFirstGroup: idx == 0,
                items: list,
                startFlatIndex: startIdx
            ))
        }

        dayGroups = groups
        flatIds = flat
        return (groups, flat)
    }
}

/// Isolated observable model read ONLY by `SimpleTimelineScrollerView`, so scroll-offset updates
/// never trigger `GalleryScreen.body` or `LazyVGrid` re-evaluation (120fps scrolling).
@Observable
@MainActor
private final class GalleryScrubberModel {
    var scrollFraction: CGFloat = 0
    var canScroll: Bool = false
    var currentMonthLabel: String = ""
    var isVisible: Bool = false
    var isScrubbing: Bool = false

    @ObservationIgnored var suppressTapUntil: Date = .distantPast
    @ObservationIgnored var onScrubToFraction: ((CGFloat) -> Void)? = nil
    @ObservationIgnored private var hideTask: Task<Void, Never>? = nil

    func revealBriefly() {
        hideTask?.cancel()
        if !isVisible {
            isVisible = true
        }
        hideTask = Task { [weak self] in
            try? await Task.sleep(nanoseconds: 2_000_000_000)
            guard !Task.isCancelled else { return }
            await MainActor.run { [weak self] in
                guard let self, !self.isScrubbing else { return }
                self.isVisible = false
            }
        }
    }

    func cancelTimers() {
        hideTask?.cancel()
        hideTask = nil
    }
}

/// High-FPS SwiftUI photo & video timeline matching Android's GalleryScreen 1:1.
public struct GalleryScreen: View {
    @Environment(\.piksColors) private var c
    @Bindable var vm: PiksViewModel

    @State private var showBulkTagSheet = false
    @State private var showAlbumCoverPicker = false
    @State private var showFilterSheet = false
    @State private var showLeaveSharedConfirm = false
    @State private var showDeleteAlbumConfirm = false
    @State private var showEmptyTrashConfirm = false

    @State private var timelineCache = GalleryTimelineCache()
    @State private var scrubberModel = GalleryScrubberModel()
    @State private var revealEpoch: Int = 0
    @State private var gridWidth: CGFloat = 0

    private var gridRevealKey: String {
        "\(vm.section.rawValue)_\(vm.selectedAlbumId ?? "")_\(revealEpoch)"
    }

    private var visibleItems: [MediaItem] {
        vm.displayedItems
    }

    /// The chosen density on iPhone; iPad and landscape add columns so tiles stay about phone-sized.
    private var effectiveColumnCount: Int {
        PiksAdaptiveGrid.columns(base: vm.settings.gridDensity.columns, width: gridWidth)
    }

    private var columns: [GridItem] {
        let count = effectiveColumnCount
        let spacing = vm.settings.gridSpacing.points
        return Array(repeating: GridItem(.flexible(), spacing: spacing), count: count)
    }

    public var body: some View {
        let (dayGroups, flatIds) = timelineCache.resolve(for: visibleItems)
        let layoutConfig = GalleryGridLayoutConfig(
            columns: effectiveColumnCount,
            spacing: vm.settings.gridSpacing.points,
            aspectRatio: (vm.settings.gridAspect == .portrait) ? 0.75 : 1.0
        )

        ZStack(alignment: .bottom) {
            ZStack(alignment: .trailing) {
                ScrollView {
                    VStack(alignment: .leading, spacing: 0) {
                        // Smart Album Header (Recently Uploaded / Favorites opened from Albums tab)
                        if vm.selectedAlbum == nil, let smart = vm.activeSmartAlbum {
                            smartAlbumHeader(smart)
                        }

                        // Album Detail Header (when viewing inside an album)
                        if let album = vm.selectedAlbum {
                            albumDetailHeader(album)
                        }

                        // Active Filter Chips Bar
                        if vm.typeFilter != "all" || vm.encFilter != "all" || !vm.searchQuery.isEmpty || !vm.dateFrom.isEmpty || !vm.dateTo.isEmpty {
                            activeFiltersBar
                        }

                        // On This Day Memories Carousel (Photos home only)
                        if vm.section == .photos && vm.selectedAlbumId == nil && vm.activeFilterCount == 0 && !vm.memories.isEmpty && vm.searchQuery.isEmpty {
                            memoriesCarousel
                        }

                        // Matching Albums row when searching by album name
                        if !vm.matchingAlbums.isEmpty {
                            matchingAlbumsRow
                        }

                        // Trash Summary & Live Empty Trash Progress Header
                        if vm.section == .trash {
                            trashSummaryHeader
                        }

                        // Single-row utility bar (count, Reset, Filter sheet trigger, 1-tap Grid Density cycle)
                        utilityBar

                        if vm.loadingMedia && visibleItems.isEmpty {
                            skeletonGrid
                        } else if visibleItems.isEmpty {
                            emptyState
                        } else {
                            LazyVStack(alignment: .leading, spacing: 0, pinnedViews: [.sectionHeaders]) {
                                ForEach(dayGroups) { group in
                                    if let monthTitle = group.monthBreakTitle {
                                        monthBreakView(
                                            title: monthTitle,
                                            count: group.monthItemCount,
                                            isFirst: group.isFirstGroup
                                        )
                                    } else {
                                        Color.clear
                                            .frame(height: GALLERY_DAY_GAP_ABOVE)
                                    }
                                    Section {
                                        LazyVGrid(columns: columns, spacing: vm.settings.gridSpacing.points) {
                                            ForEach(Array(group.items.enumerated()), id: \.element.id) { localIdx, item in
                                                let flatIdx = group.startFlatIndex + localIdx
                                                mediaTile(item)
                                                    .piksBubbleReveal(
                                                        itemKey: item.id,
                                                        revealKey: gridRevealKey,
                                                        staggerIndex: flatIdx < 15 ? flatIdx : 0,
                                                        isFastScrolling: { scrubberModel.isScrubbing },
                                                        isDeleting: vm.deletingIds.contains(item.id)
                                                    )
                                                    .onAppear {
                                                        if item.id == vm.items.last?.id && vm.nextCursor != nil {
                                                            Task { await vm.loadMedia(reset: false) }
                                                        }
                                                        if !scrubberModel.isScrubbing {
                                                            let nextStart = flatIdx + 1
                                                            if nextStart < visibleItems.count {
                                                                let nextEnd = min(visibleItems.count, nextStart + 24)
                                                                vm.container.prefetcher.prefetchThumbnails(
                                                                    items: Array(visibleItems[nextStart..<nextEnd])
                                                                )
                                                            }
                                                        }
                                                    }
                                            }
                                        }
                                        .padding(.horizontal, vm.settings.gridSpacing == .none ? 0 : 8)
                                        .padding(.bottom, GALLERY_SECTION_BOTTOM_PADDING)
                                        .animation(.spring(response: 0.34, dampingFraction: 0.92), value: vm.settings.gridDensity)
                                        .animation(.spring(response: 0.30, dampingFraction: 0.92), value: vm.settings.gridSpacing)
                                        .animation(.spring(response: 0.30, dampingFraction: 0.92), value: vm.settings.gridAspect)
                                        .animation(.easeInOut(duration: 0.2), value: vm.settings.roundedGridCorners)
                                    } header: {
                                        dayHeader(group)
                                    }
                                    .id(group.id)
                                }

                                if vm.loadingMedia && !vm.items.isEmpty {
                                    ProgressView()
                                        .tint(c.accent)
                                        .frame(maxWidth: .infinity)
                                        .padding(.vertical, 20)
                                }
                            }
                            .background(alignment: .topLeading) {
                                // Mounted on LazyVStack itself so it is NEVER lazily recycled while scrolling,
                                // and its origin (.zero) is the exact content Y where DayGroup sections start.
                                GalleryScrollBridge(
                                    dayGroups: dayGroups,
                                    flatIds: flatIds,
                                    layoutConfig: layoutConfig,
                                    scrubberModel: scrubberModel,
                                    getSelectedIds: { vm.selectedIds },
                                    setSelectedIds: { next in vm.selectedIds = next },
                                    onStepDensity: { deltaCols in
                                        let cur = vm.settings.gridDensity.columns
                                        let next = min(8, max(2, cur + deltaCols))
                                        guard next != cur else { return }
                                        PiksHaptics.tap()
                                        withAnimation(.spring(response: 0.34, dampingFraction: 0.92)) {
                                            vm.settings.setGridDensity(GridDensity.fromColumns(next))
                                        }
                                        Task { await vm.syncProfilePreferences() }
                                    }
                                )
                                .frame(width: 1, height: 1)
                            }
                        }

                        Spacer(minLength: vm.selectedIds.isEmpty ? 28 : 148)
                    }
                }
                .scrollIndicators(.hidden)
                .refreshable {
                    vm.refreshing = true
                    await vm.loadMedia(reset: true)
                }

                // Simple smooth right-edge scroller (isolated observation -> zero grid re-renders)
                if vm.selectedIds.isEmpty {
                    SimpleTimelineScrollerView(model: scrubberModel)
                }
            }

            // 2-Row Floating Multi-Select Dock
            if !vm.selectedIds.isEmpty {
                multiSelectDock
                    .transition(.move(edge: .bottom).combined(with: .opacity))
            }
        }
        .animation(.spring(response: 0.28, dampingFraction: 0.85), value: vm.selectedIds.isEmpty)
        .onGeometryChange(for: CGFloat.self) { proxy in
            proxy.size.width
        } action: { width in
            gridWidth = width
        }
        .sheet(isPresented: $showBulkTagSheet) {
            TagEditorSheet(
                title: "Tag \(vm.selectedIds.count) item\(vm.selectedIds.count == 1 ? "" : "s")",
                initialTags: [],
                recentTags: vm.settings.recentTags,
                suggestedTags: vm.topTags
            ) { newTags in
                let ids = Array(vm.selectedIds)
                Task { await vm.bulkAddTags(ids: ids, newTags: newTags) }
            }
        }
        .sheet(isPresented: $showAlbumCoverPicker) {
            if let album = vm.selectedAlbum {
                albumCoverPickerSheet(album: album)
            }
        }
        .sheet(isPresented: $showFilterSheet) {
            GalleryFilterSheet(vm: vm)
        }
        .alert("Empty Trash?", isPresented: $showEmptyTrashConfirm) {
            Button("Cancel", role: .cancel) {}
            Button("Empty Trash", role: .destructive) {
                vm.requestEmptyTrash()
            }
        } message: {
            Text("Permanently delete all items in Trash? You'll be asked to confirm with your account password.")
        }
        .alert("Leave Shared Album?", isPresented: $showLeaveSharedConfirm) {
            Button("Cancel", role: .cancel) {}
            Button("Leave", role: .destructive) {
                if let album = vm.selectedAlbum {
                    Task { await vm.leaveSharedAlbum(id: album.id) }
                }
            }
        } message: {
            Text("You will lose access to \"\(vm.selectedAlbum?.name ?? "this album")\" unless the owner shares it with you again.")
        }
        .alert("Delete \"\(vm.selectedAlbum?.name ?? "Album")\"?", isPresented: $showDeleteAlbumConfirm) {
            Button("Cancel", role: .cancel) {}
            Button("Delete", role: .destructive) {
                if let album = vm.selectedAlbum {
                    Task { await vm.deleteAlbum(id: album.id) }
                }
            }
        } message: {
            Text("Photos and videos inside this album will remain safely in your library.")
        }
        .onChange(of: vm.section) { _, _ in
            revealEpoch += 1
        }
        .onChange(of: vm.selectedAlbumId) { _, _ in
            revealEpoch += 1
        }
        .onDisappear {
            scrubberModel.cancelTimers()
        }
    }

    private func smartAlbumHeader(_ kind: SmartAlbumKind) -> some View {
        let title = kind == .recentlyUploaded ? "Recently Uploaded" : "Favorites"
        return HStack(spacing: 10) {
            Button {
                PiksHaptics.tap()
                vm.closeAlbumDetail()
            } label: {
                Image(systemName: "chevron.left")
                    .font(.piks(.headline, weight: .semibold))
                    .foregroundStyle(c.ink)
                    .frame(width: 34, height: 34)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)

            VStack(alignment: .leading, spacing: 1) {
                Text(title)
                    .font(.piks(.title3, weight: .bold))
                    .foregroundStyle(c.ink)
                    .lineLimit(1)
                Text("\(vm.totalCount) \(vm.totalCount == 1 ? "item" : "items")")
                    .font(.piks(.caption, weight: .medium))
                    .foregroundStyle(c.muted)
            }
            Spacer()
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 10)
        .background(c.surface)
        .overlay(alignment: .bottom) {
            Rectangle().fill(c.border).frame(height: 1)
        }
    }

    // MARK: - Month Break Header

    private func monthBreakView(title: String, count: Int, isFirst: Bool) -> some View {
        HStack(spacing: 10) {
            Text(title)
                .font(.piks(17, weight: .bold))
                .foregroundStyle(c.ink)
                .lineLimit(1)

            Rectangle()
                .fill(c.border)
                .frame(height: 1)

            Text("\(count) \(count == 1 ? "item" : "items")")
                .font(.piks(11.5, weight: .medium))
                .foregroundStyle(c.subtle)
                .monospacedDigit()
                .fixedSize()
        }
        .padding(.horizontal, 12)
        .padding(.top, isFirst ? 12 : 34)
        .padding(.bottom, 4)
        .frame(height: isFirst ? GALLERY_MONTH_BREAK_FIRST_HEIGHT : GALLERY_MONTH_BREAK_NEXT_HEIGHT, alignment: .bottom)
    }

    // MARK: - Sticky Day Header with One-Tap Select Day Checkbox & Count Pill

    private func dayHeader(_ group: DayGroup) -> some View {
        let groupIds = group.items.map(\.id)
        let allSelected = !groupIds.isEmpty && groupIds.allSatisfy { vm.selectedIds.contains($0) }
        return HStack(spacing: 8) {
            Button {
                PiksHaptics.tap()
                vm.toggleSelectDay(itemIds: groupIds)
            } label: {
                Image(systemName: allSelected ? "checkmark.circle.fill" : "circle")
                    .font(.piks(18, weight: .semibold))
                    .foregroundStyle(allSelected ? c.accent : c.subtle)
            }
            .buttonStyle(.plain)

            Text(group.title)
                .font(.piks(14, weight: .bold))
                .foregroundStyle(c.ink)

            Text("\(group.items.count)")
                .font(.piks(11.5, weight: .semibold))
                .foregroundStyle(c.muted)
                .padding(.horizontal, 7)
                .padding(.vertical, 2)
                .background(c.surfaceSubtle)
                .clipShape(Capsule())

            Spacer()
        }
        .padding(.horizontal, 12)
        .padding(.top, 4)
        .padding(.bottom, 10)
        .frame(height: GALLERY_DAY_HEADER_BASE_HEIGHT)
        .background(c.canvas.opacity(0.96))
    }

    // MARK: - Media Tile

    private func mediaTile(_ item: MediaItem) -> some View {
        let vaultUnlocked = vm.vault.isUnlocked()
        let isLocked = item.isEncrypted && !vaultUnlocked
        let selectionMode = !vm.selectedIds.isEmpty
        let selected = vm.selectedIds.contains(item.id)
        let aspectRatio: CGFloat = (vm.settings.gridAspect == .portrait) ? 0.75 : 1.0
        let cornerRadius: CGFloat = (selected || vm.settings.roundedGridCorners) ? (effectiveColumnCount >= 7 ? 6 : 10) : 0
        let hPad: CGFloat = vm.settings.gridSpacing == .none ? 0 : 8
        let spacing = vm.settings.gridSpacing.points
        let cols = max(1, effectiveColumnCount)
        let availW = gridWidth > 0 ? gridWidth : 390
        let tileW = max(1, (availW - 2 * hPad - CGFloat(cols - 1) * spacing) / CGFloat(cols))

        // Progressively drop non-essential badges on small tiles so thumbnails stay crisp and clean
        let showAlbum = !isLocked && tileW >= 78 && vm.selectedAlbumId == nil && !(item.albumIds?.isEmpty ?? true)
        let showCloudBadge = !isLocked && tileW >= 64
        let showHeart = !isLocked && tileW >= 54 && item.isFavorite && !selectionMode
        let showDurationText = tileW >= 54
        let showTrashBadge = vm.section == .trash && tileW >= 54
        let compactDuration = tileW < 92
        let ultraCompact = tileW < 74

        return Color.clear
            .aspectRatio(aspectRatio, contentMode: .fit)
            .overlay {
                // Keep thumbnail in its own overlay sized strictly to Color.clear so badges can NEVER push width
                PiksMediaThumbView(
                    item: item,
                    prefetcher: vm.container.prefetcher,
                    vaultUnlocked: vaultUnlocked,
                    shareKeyVersion: vm.vault.shareKeyVersion
                )
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            }
            .overlay {
                if !isLocked {
                    ZStack {
                        // Subtle bottom scrim for videos
                        if item.isVideo {
                            VStack(spacing: 0) {
                                Spacer()
                                LinearGradient(
                                    colors: [.clear, .black.opacity(0.6)],
                                    startPoint: .top,
                                    endPoint: .bottom
                                )
                                .frame(height: compactDuration ? 20 : 28)
                            }
                        }

                        VStack(spacing: 0) {
                            // Top row: cloud-sync status + album membership (top-left), favorite heart (top-right)
                            if showCloudBadge || showAlbum || showHeart {
                                HStack(alignment: .top, spacing: 2) {
                                    if showCloudBadge || showAlbum {
                                        HStack(spacing: 3) {
                                            if showCloudBadge {
                                                let isSynced = item.storageStatus == "synced"
                                                let isPending = item.storageStatus == "staging" || item.storageStatus == "syncing" || item.storageStatus == "pending"
                                                let cloudIcon = isSynced ? "checkmark.icloud" : (isPending ? "icloud.and.arrow.up" : "exclamationmark.icloud")
                                                let cloudTint: Color = isSynced ? .white.opacity(0.85) : (isPending ? c.accent : c.warning)
                                                Image(systemName: cloudIcon)
                                                    .font(.piks(ultraCompact ? 9.5 : 11, weight: .semibold))
                                                    .foregroundStyle(cloudTint)
                                                    .frame(width: ultraCompact ? 15 : 18, height: ultraCompact ? 15 : 18)
                                                    .background(.black.opacity(0.28))
                                                    .clipShape(RoundedRectangle(cornerRadius: 4))
                                            }
                                            if showAlbum {
                                                PiksIconAlbumBadge(size: 12, color: .white.opacity(0.75))
                                                    .frame(width: 18, height: 18)
                                                    .background(.black.opacity(0.24))
                                                    .clipShape(RoundedRectangle(cornerRadius: 4))
                                            }
                                        }
                                        .padding(ultraCompact ? 3 : 5)
                                    }
                                    Spacer(minLength: 0)
                                    if showHeart {
                                        Image(systemName: "heart.fill")
                                            .font(.piks(ultraCompact ? 12 : 15))
                                            .foregroundStyle(Color(hex: 0xFF4D6D))
                                            .shadow(color: .black.opacity(0.35), radius: 2)
                                            .padding(ultraCompact ? 3 : 5)
                                    }
                                }
                            }
                            Spacer(minLength: 0)
                            // Bottom row: trash retention countdown & video duration/play badge
                            if showTrashBadge || item.isVideo {
                                HStack(alignment: .bottom, spacing: 0) {
                                    if showTrashBadge {
                                        let daysLeft = FormatUtils.daysRemainingInTrash(
                                            deletedAtIso: item.deletedAt,
                                            retentionDays: vm.user?.trashRetentionDays ?? 30
                                        )
                                        Text(daysLeft <= 0 ? "<1d" : "\(daysLeft)d")
                                            .font(.piks(ultraCompact ? 8 : 9.5, weight: .semibold))
                                            .foregroundStyle(.white)
                                            .lineLimit(1)
                                            .padding(.horizontal, 4)
                                            .padding(.vertical, 2)
                                            .background(daysLeft <= 3 ? c.danger.opacity(0.88) : .black.opacity(0.6))
                                            .clipShape(RoundedRectangle(cornerRadius: 4))
                                            .padding(.leading, 4)
                                            .padding(.bottom, 4)
                                    }
                                    if !compactDuration || showTrashBadge || !showDurationText {
                                        Spacer(minLength: 0)
                                    } else {
                                        Spacer(minLength: 0)
                                    }
                                    if item.isVideo {
                                        if showDurationText {
                                            HStack(spacing: compactDuration ? 1.5 : 2) {
                                                Image(systemName: "play.fill")
                                                    .font(.piks(ultraCompact ? 7 : (compactDuration ? 8 : 9)))
                                                Text(FormatUtils.formatDuration(item.durationSec))
                                                    .font(.piks(ultraCompact ? 10 : (compactDuration ? 10.5 : 11.5), weight: .semibold))
                                                    .lineLimit(1)
                                            }
                                            .foregroundStyle(.white)
                                            .padding(.horizontal, ultraCompact ? 3.5 : (compactDuration ? 4.5 : 5))
                                            .padding(.vertical, compactDuration ? 1.5 : 2)
                                            .background(.black.opacity(0.58))
                                            .clipShape(RoundedRectangle(cornerRadius: 4))
                                            .padding(.horizontal, ultraCompact ? 2 : (compactDuration ? 3 : 5))
                                            .padding(.bottom, ultraCompact ? 3 : (compactDuration ? 4 : 5))
                                        } else {
                                            Image(systemName: "play.fill")
                                                .font(.piks(8.5, weight: .bold))
                                                .foregroundStyle(.white)
                                                .padding(3)
                                                .background(.black.opacity(0.6))
                                                .clipShape(Circle())
                                                .padding(3)
                                        }
                                    }
                                    if compactDuration && !showTrashBadge && showDurationText {
                                        Spacer(minLength: 0)
                                    }
                                }
                            }
                        }
                    }
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                    .allowsHitTesting(false)
                }
            }
            .overlay(alignment: .topTrailing) {
                // Selection indicator (scaled down cleanly on tiny tiles)
                if selectionMode {
                    let checkSize: CGFloat = tileW < 58 ? 17 : 22
                    ZStack {
                        Circle()
                            .fill(selected ? Color.white : Color.black.opacity(0.35))
                            .overlay(
                                Circle().stroke(selected ? c.accent : Color.white, lineWidth: 1.5)
                            )
                        if selected {
                            Image(systemName: "checkmark.circle.fill")
                                .font(.piks(checkSize))
                                .foregroundStyle(c.accent)
                        }
                    }
                    .frame(width: checkSize, height: checkSize)
                    .padding(tileW < 58 ? 3 : 6)
                    .allowsHitTesting(false)
                }
            }
            .clipShape(RoundedRectangle(cornerRadius: cornerRadius))
            .overlay(
                RoundedRectangle(cornerRadius: cornerRadius)
                    .stroke(selected ? c.accent : Color.clear, lineWidth: 2.5)
            )
            .scaleEffect(selected ? 0.92 : 1.0)
            .animation(.spring(response: 0.25, dampingFraction: 0.8), value: selected)
            .contentShape(Rectangle())
            .onTapGesture {
                guard Date() >= scrubberModel.suppressTapUntil else { return }
                if selectionMode {
                    PiksHaptics.tick()
                    vm.toggleSelection(item.id)
                } else if let idx = visibleItems.firstIndex(where: { $0.id == item.id }) {
                    vm.customLightboxItems = (visibleItems.count != vm.items.count) ? visibleItems : nil
                    vm.lightboxIndex = idx
                }
            }
    }

    // MARK: - On This Day Memories Carousel

    private var memoriesCarousel: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("On This Day")
                .font(.piks(15, weight: .bold))
                .foregroundStyle(c.ink)
                .padding(.horizontal, 12)
                .padding(.top, 10)

            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 10) {
                    ForEach(vm.memories) { group in
                        if let cover = group.items.first {
                            Button {
                                vm.customLightboxItems = group.items
                                vm.lightboxIndex = 0
                            } label: {
                                ZStack(alignment: .bottomLeading) {
                                    PiksMediaThumbView(
                                        item: cover,
                                        prefetcher: vm.container.prefetcher,
                                        vaultUnlocked: vm.vault.isUnlocked(),
                                        maxPixelSize: 480
                                    )
                                    .frame(width: 152, height: 186)
                                    .clipped()

                                    LinearGradient(
                                        colors: [.clear, .black.opacity(0.75)],
                                        startPoint: .center,
                                        endPoint: .bottom
                                    )

                                    VStack(alignment: .leading, spacing: 2) {
                                        Text(MemoriesHelper.formatYearsAgo(group.yearsAgo))
                                            .font(.piks(13.5, weight: .bold))
                                            .foregroundStyle(.white)
                                        Text("\(group.year) · \(group.items.count) item\(group.items.count == 1 ? "" : "s")")
                                            .font(.piks(11.5, weight: .medium))
                                            .foregroundStyle(.white.opacity(0.85))
                                    }
                                    .padding(10)
                                }
                                .frame(width: 152, height: 186)
                                .clipShape(RoundedRectangle(cornerRadius: 12))
                                .overlay(RoundedRectangle(cornerRadius: 12).stroke(c.border, lineWidth: 1))
                            }
                            .buttonStyle(.plain)
                        }
                    }
                }
                .padding(.horizontal, 12)
                .padding(.bottom, 6)
            }
        }
    }

    // MARK: - Trash Summary Header

    private var trashSummaryHeader: some View {
        let count = vm.user?.trashCount ?? vm.items.count
        let bytes = vm.user?.trashSizeBytes ?? vm.items.reduce(0) { $0 + $1.sizeBytes }
        let retention = vm.user?.trashRetentionDays ?? 30

        return PiksCard {
            HStack {
                VStack(alignment: .leading, spacing: 3) {
                    Text("Trash · \(count) item\(count == 1 ? "" : "s")")
                        .font(.piks(15, weight: .bold))
                        .foregroundStyle(c.ink)
                    Text("\(FormatUtils.formatBytes(bytes)) reclaimable · Auto-deleted after \(retention) days")
                        .font(.piks(12))
                        .foregroundStyle(c.muted)
                }
                Spacer()
                if count > 0 && vm.emptyTrashJob?.isRunning != true {
                    Button {
                        showEmptyTrashConfirm = true
                    } label: {
                        Text("Empty")
                            .font(.piks(12.5, weight: .bold))
                            .foregroundStyle(.white)
                            .padding(.horizontal, 12)
                            .padding(.vertical, 7)
                            .background(c.danger)
                            .clipShape(Capsule())
                    }
                    .buttonStyle(.plain)
                }
            }

            if let job = vm.emptyTrashJob, job.isRunning {
                VStack(alignment: .leading, spacing: 6) {
                    HStack {
                        Text("Purging Trash: \(job.deleted)/\(job.total) (\(job.progressPct)%)")
                            .font(.piks(12.5, weight: .semibold))
                            .foregroundStyle(c.danger)
                        Spacer()
                        Text("Freed \(FormatUtils.formatBytes(job.freedBytes))")
                            .font(.piks(12))
                            .foregroundStyle(c.muted)
                    }
                    ProgressView(value: Double(job.progressPct), total: 100)
                        .tint(c.danger)
                    if let cur = job.currentItemName, !cur.isEmpty {
                        Text(cur).font(.piks(11.5)).foregroundStyle(c.subtle).lineLimit(1)
                    }
                }
            }
        }
        .padding(.horizontal, 12)
        .padding(.top, 10)
    }

    // MARK: - Album Detail Header (clean square Album Cover + Title + Shared Member Avatars)

    private func albumDetailHeader(_ album: AlbumSummary) -> some View {
        let ownerName = album.ownerDisplayName ?? album.ownerUsername ?? "Owner"
        let desc = album.description.trimmingCharacters(in: .whitespacesAndNewlines)
        let itemCountText = "\(album.itemCount) \(album.itemCount == 1 ? "item" : "items")"
        let coverRadius: CGFloat = vm.settings.roundedGridCorners ? 10 : 0

        return VStack(alignment: .leading, spacing: 10) {
            // Row 1: 54pt Album Cover + Title & subtitle + overflow menu
            HStack(alignment: .center, spacing: 12) {
                Button {
                    if !album.isSharedWithMe && !visibleItems.isEmpty {
                        PiksHaptics.tap()
                        showAlbumCoverPicker = true
                    }
                } label: {
                    ZStack {
                        c.surfaceSubtle
                        if let coverId = album.coverMediaId {
                            PiksAlbumCoverView(
                                coverMediaId: coverId,
                                isEncrypted: album.coverIsEncrypted,
                                prefetcher: vm.container.prefetcher,
                                vaultUnlocked: vm.vault.isUnlocked(),
                                shareKeyVersion: vm.vault.shareKeyVersion,
                                maxPixelSize: 200
                            )
                        } else {
                            Image(systemName: "photo.on.rectangle.angled")
                                .font(.piks(.title3))
                                .foregroundStyle(c.subtle)
                        }
                    }
                    .frame(width: 54, height: 54)
                    .clipShape(RoundedRectangle(cornerRadius: coverRadius))
                    .overlay(RoundedRectangle(cornerRadius: coverRadius).stroke(c.border, lineWidth: 1))
                }
                .buttonStyle(.plain)

                VStack(alignment: .leading, spacing: 2) {
                    Text(album.name)
                        .font(.piks(20, weight: .bold))
                        .foregroundStyle(c.ink)
                        .lineLimit(1)
                        .minimumScaleFactor(0.75)
                        .truncationMode(.tail)

                    if !desc.isEmpty {
                        Text(desc)
                            .font(.piks(.caption))
                            .foregroundStyle(c.muted)
                            .lineLimit(1)
                    } else {
                        Text(album.isSharedWithMe ? "Shared by \(ownerName) · \(itemCountText)" : itemCountText)
                            .font(.piks(.caption))
                            .foregroundStyle(c.muted)
                            .lineLimit(1)
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)

                albumOptionsMenu(album)
            }

            // Row 2: Shared member profile photo stack on left, compact actions on right
            HStack(spacing: 8) {
                HStack(spacing: 8) {
                    if album.isSharedWithMe, let ownerId = album.ownerId, !ownerId.isEmpty {
                        PiksAvatarView(
                            userId: ownerId,
                            displayName: ownerName,
                            hasAvatar: album.ownerHasAvatar ?? true,
                            avatarVersion: album.ownerAvatarUpdatedAt,
                            prefetcher: vm.container.prefetcher,
                            size: 26
                        )
                        .overlay(Circle().stroke(c.surface, lineWidth: 1.5))
                    }

                    if !album.sharedMembers.isEmpty {
                        let shown = Array(album.sharedMembers.prefix(4))
                        let extra = max(0, album.sharedMembers.count - shown.count)
                        Button {
                            if !album.isSharedWithMe {
                                PiksHaptics.tap()
                                vm.shareAlbumTarget = album
                            }
                        } label: {
                            HStack(spacing: -7) {
                                ForEach(shown) { member in
                                    PiksAvatarView(
                                        userId: member.userId,
                                        displayName: member.displayName.isEmpty ? member.username : member.displayName,
                                        hasAvatar: member.hasAvatar,
                                        avatarVersion: member.avatarUpdatedAt,
                                        prefetcher: vm.container.prefetcher,
                                        size: 26
                                    )
                                    .overlay(Circle().stroke(c.surface, lineWidth: 1.5))
                                }
                                if extra > 0 {
                                    Text("+\(extra)")
                                        .font(.piks(.caption2, weight: .semibold))
                                        .foregroundStyle(c.ink)
                                        .frame(width: 26, height: 26)
                                        .background(c.surfaceSubtle)
                                        .clipShape(Circle())
                                        .overlay(Circle().stroke(c.surface, lineWidth: 1.5))
                                }
                            }
                        }
                        .buttonStyle(.plain)
                    }

                    if !desc.isEmpty || (!album.isSharedWithMe && album.sharedMembers.isEmpty) {
                        Text(album.isSharedWithMe && !album.allowDownload ? "\(itemCountText) · Downloads off" : itemCountText)
                            .font(.piks(.caption))
                            .foregroundStyle(c.muted)
                            .lineLimit(1)
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)

                if album.isShared || album.isSharedWithMe {
                    albumChatButton(album)
                }
                if album.isSharedWithMe {
                    albumHeaderChip(
                        systemImage: "icloud.and.arrow.up",
                        title: "Upload",
                        highlighted: album.canUpload,
                        enabled: album.canUpload
                    ) {
                        vm.showUploadSheet = true
                    }
                } else {
                    albumHeaderChip(
                        systemImage: "person.2.fill",
                        title: album.isShared ? "Shared" : "Share",
                        highlighted: album.isShared,
                        enabled: true
                    ) {
                        vm.shareAlbumTarget = album
                    }
                }
            }
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 12)
        .background(c.surface)
        .overlay(alignment: .bottom) { Rectangle().fill(c.border).frame(height: 1) }
    }

    private func albumOptionsMenu(_ album: AlbumSummary) -> some View {
        Menu {
            if album.isSharedWithMe {
                Button("Leave Shared Album", systemImage: "rectangle.portrait.and.arrow.right", role: .destructive) {
                    PiksHaptics.tap()
                    showLeaveSharedConfirm = true
                }
            } else {
                Button("Choose Cover Photo", systemImage: "photo.badge.checkmark") {
                    showAlbumCoverPicker = true
                }
                if album.coverMediaId != nil {
                    Button("Reset Cover", systemImage: "arrow.counterclockwise") {
                        Task { await vm.setAlbumCover(albumId: album.id, mediaId: nil, clear: true) }
                    }
                }
                Divider()
                Button("Delete Album", systemImage: "trash", role: .destructive) {
                    PiksHaptics.tap()
                    showDeleteAlbumConfirm = true
                }
            }
        } label: {
            Image(systemName: "ellipsis")
                .font(.piks(15, weight: .semibold))
                .foregroundStyle(c.ink)
                .frame(width: 34, height: 34)
                .background(c.surfaceSubtle)
                .clipShape(Circle())
        }
    }

    private func albumHeaderChip(
        systemImage: String,
        title: String,
        highlighted: Bool,
        enabled: Bool,
        action: @escaping () -> Void
    ) -> some View {
        Button {
            guard enabled else { return }
            PiksHaptics.tap()
            action()
        } label: {
            HStack(spacing: 5) {
                Image(systemName: systemImage).font(.piks(12, weight: .semibold))
                Text(title).font(.piks(12.5, weight: .semibold)).lineLimit(1)
            }
            .foregroundStyle(enabled ? (highlighted ? c.accentInk : c.ink) : c.subtle)
            .padding(.horizontal, 11)
            .padding(.vertical, 7)
            .background(highlighted && enabled ? c.accentSoft : c.surfaceSubtle)
            .clipShape(Capsule())
            .opacity(enabled ? 1 : 0.55)
            .fixedSize()
        }
        .buttonStyle(.plain)
        .disabled(!enabled)
    }

    private func albumChatButton(_ album: AlbumSummary) -> some View {
        let unread = vm.unreadAlbumCommentCounts[album.id] ?? 0
        return Button {
            PiksHaptics.tap()
            vm.openAlbumChat(album: album, attachedMedia: nil)
        } label: {
            HStack(spacing: 4) {
                Image(systemName: "bubble.left.and.bubble.right.fill")
                    .font(.piks(12, weight: .semibold))
                Text(unread > 0 ? "Chat (\(unread))" : "Chat")
                    .font(.piks(12.5, weight: .semibold))
            }
            .foregroundStyle(unread > 0 ? .white : c.accentInk)
            .padding(.horizontal, 10)
            .padding(.vertical, 7)
            .background(unread > 0 ? c.accent : c.accentSoft)
            .clipShape(Capsule())
            .fixedSize()
        }
        .buttonStyle(.plain)
    }

    private var matchingAlbumsRow: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text("Matching Albums")
                .font(.piks(11.5, weight: .semibold))
                .foregroundStyle(c.subtle)
                .padding(.horizontal, 12)
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 8) {
                    ForEach(vm.matchingAlbums) { alb in
                        Button {
                            vm.openAlbum(alb)
                        } label: {
                            HStack(spacing: 6) {
                                Image(systemName: "rectangle.stack.fill")
                                    .font(.piks(12))
                                    .foregroundStyle(c.accent)
                                Text(alb.name)
                                    .font(.piks(12.5, weight: .semibold))
                                    .foregroundStyle(c.accentInk)
                                Text("\(alb.itemCount)")
                                    .font(.piks(11.5, weight: .medium))
                                    .foregroundStyle(c.accentInk.opacity(0.75))
                            }
                            .padding(.horizontal, 12)
                            .padding(.vertical, 7)
                            .background(c.accentSoft)
                            .clipShape(RoundedRectangle(cornerRadius: 10))
                        }
                        .buttonStyle(.plain)
                    }
                }
                .padding(.horizontal, 12)
            }
        }
        .padding(.top, 8)
    }

    private var utilityBar: some View {
        let shownCount = vm.searchQuery.isEmpty ? max(vm.totalCount, visibleItems.count) : visibleItems.count
        return HStack(spacing: 10) {
            Text("\(shownCount) \(shownCount == 1 ? "item" : "items")")
                .font(.piks(12, weight: .medium))
                .foregroundStyle(c.subtle)
            if vm.activeFilterCount > 0 {
                Button("Reset") {
                    vm.resetFilters()
                }
                .font(.piks(12, weight: .semibold))
                .foregroundStyle(c.accent)
            }
            Spacer()

            Button {
                showFilterSheet = true
            } label: {
                HStack(spacing: 5) {
                    Image(systemName: "line.3.horizontal.decrease.circle")
                        .font(.piks(13, weight: .semibold))
                    Text(vm.activeFilterCount > 0 ? "Filters (\(vm.activeFilterCount))" : "Filter")
                        .font(.piks(12, weight: .semibold))
                }
                .foregroundStyle(vm.activeFilterCount > 0 ? c.accentInk : c.muted)
                .padding(.horizontal, 10)
                .padding(.vertical, 6)
                .background(vm.activeFilterCount > 0 ? c.accentSoft : c.surfaceSubtle)
                .clipShape(Capsule())
            }
            .buttonStyle(.plain)

            Button {
                let order: [GridDensity] = [.condensed, .compact, .comfortable, .large]
                let idx = order.firstIndex(of: vm.settings.gridDensity) ?? 2
                let next = order[(idx + 1) % order.count]
                UIImpactFeedbackGenerator(style: .light).impactOccurred()
                withAnimation(.spring(response: 0.34, dampingFraction: 0.92)) {
                    vm.settings.setGridDensity(next)
                }
                Task { await vm.syncProfilePreferences() }
            } label: {
                HStack(spacing: 4) {
                    Image(systemName: densityIconName)
                        .font(.piks(12.5, weight: .semibold))
                    Text("\(effectiveColumnCount)")
                        .font(.piks(11.5, weight: .bold))
                }
                .foregroundStyle(c.muted)
                .padding(.horizontal, 9)
                .padding(.vertical, 6)
                .background(c.surfaceSubtle)
                .clipShape(Capsule())
                .contentShape(Capsule())
            }
            .buttonStyle(.plain)
        }
        .padding(.horizontal, 12)
        .padding(.top, 6)
        .padding(.bottom, 2)
    }

    private var densityIconName: String {
        switch vm.settings.gridDensity {
        case .micro, .ultra, .dense, .condensed: return "square.grid.4x3.fill"
        case .compact: return "square.grid.3x3.fill"
        case .comfortable: return "square.grid.3x2.fill"
        case .large: return "square.grid.2x2.fill"
        }
    }

    private var activeFiltersBar: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 8) {
                if vm.typeFilter != "all" {
                    removableFilterPill(label: vm.typeFilter == "video" ? "Videos" : "Photos") {
                        vm.setTypeFilter("all")
                    }
                }
                if vm.encFilter != "all" {
                    removableFilterPill(label: vm.encFilter == "true" ? "Encrypted" : "Standard") {
                        vm.setEncFilter("all")
                    }
                }
                if !vm.dateFrom.isEmpty || !vm.dateTo.isEmpty {
                    removableFilterPill(label: "Date: \(vm.dateFrom.isEmpty ? "…" : vm.dateFrom) → \(vm.dateTo.isEmpty ? "…" : vm.dateTo)") {
                        vm.setDateRange(from: "", to: "")
                    }
                }
                if !vm.searchQuery.isEmpty {
                    removableFilterPill(label: "Query: \(vm.searchQuery)") {
                        vm.setSearchQuery("")
                    }
                    if !vm.smartSearchHits.isEmpty {
                        HStack(spacing: 4) {
                            Image(systemName: "sparkles").font(.piks(11, weight: .semibold))
                            Text("Smart Search · \(vm.smartSearchHits.count)")
                                .font(.piks(11.5, weight: .semibold))
                        }
                        .foregroundStyle(c.success)
                        .padding(.horizontal, 10)
                        .padding(.vertical, 5)
                        .background(c.successSoft)
                        .clipShape(Capsule())
                    }
                }
            }
            .padding(.horizontal, 12)
            .padding(.vertical, 6)
        }
    }

    private func removableFilterPill(label: String, onClear: @escaping () -> Void) -> some View {
        HStack(spacing: 5) {
            Text(label).font(.piks(12, weight: .semibold))
            Button(action: onClear) {
                Image(systemName: "xmark.circle.fill").font(.piks(13))
            }
            .buttonStyle(.plain)
        }
        .foregroundStyle(c.accentInk)
        .padding(.horizontal, 10)
        .padding(.vertical, 5)
        .background(c.accentSoft)
        .clipShape(Capsule())
    }

    // MARK: - 2-Row Floating Multi-Select Dock

    private var multiSelectDock: some View {
        let count = vm.selectedIds.count
        let selectedItems = visibleItems.filter { vm.selectedIds.contains($0.id) }
        let isSharedWithMe = vm.selectedAlbum?.isSharedWithMe == true
        let allowDownload = vm.selectedAlbum?.allowDownload ?? true
        let allSelectedFav = !selectedItems.isEmpty && selectedItems.allSatisfy(\.isFavorite)
        return VStack(spacing: 10) {
            // Row 1: Count + Clear + Prominent Danger Delete (or Restore / Delete Forever in Trash)
            HStack(spacing: 10) {
                Button {
                    PiksHaptics.tap()
                    vm.clearSelection()
                } label: {
                    Image(systemName: "xmark")
                        .font(.piks(13, weight: .bold))
                        .foregroundStyle(c.ink)
                        .frame(width: 30, height: 30)
                        .background(c.surfaceSubtle)
                        .clipShape(Circle())
                }
                .buttonStyle(.plain)

                Text("\(count) selected")
                    .font(.piks(14, weight: .bold))
                    .foregroundStyle(c.ink)

                Spacer()

                if vm.section == .trash {
                    Button {
                        PiksHaptics.tap()
                        Task { await vm.restoreFromTrash(ids: Array(vm.selectedIds)) }
                    } label: {
                        Label("Restore", systemImage: "arrow.uturn.backward")
                            .font(.piks(12.5, weight: .bold))
                            .foregroundStyle(.white)
                            .padding(.horizontal, 12)
                            .padding(.vertical, 8)
                            .background(c.accent)
                            .clipShape(Capsule())
                    }
                    .buttonStyle(.plain)

                    Button {
                        PiksHaptics.tap()
                        vm.requestPermanentDelete(ids: Array(vm.selectedIds))
                    } label: {
                        Label("Delete Forever", systemImage: "trash.fill")
                            .font(.piks(12.5, weight: .bold))
                            .foregroundStyle(.white)
                            .padding(.horizontal, 12)
                            .padding(.vertical, 8)
                            .background(c.danger)
                            .clipShape(Capsule())
                    }
                    .buttonStyle(.plain)
                } else if !isSharedWithMe {
                    Button {
                        PiksHaptics.tap()
                        Task { await vm.moveToTrash(ids: Array(vm.selectedIds)) }
                    } label: {
                        Label("Delete", systemImage: "trash.fill")
                            .font(.piks(13, weight: .bold))
                            .foregroundStyle(.white)
                            .padding(.horizontal, 14)
                            .padding(.vertical, 8)
                            .background(c.danger)
                            .clipShape(Capsule())
                    }
                    .buttonStyle(.plain)
                }
            }

            // Row 2: Evenly spaced labeled action buttons (non-trash)
            if vm.section != .trash {
                HStack(spacing: 0) {
                    if !isSharedWithMe {
                        dockAction(
                            icon: allSelectedFav ? "heart.fill" : "heart",
                            label: allSelectedFav ? "Unfav" : "Favorite",
                            iconTint: allSelectedFav ? Color(hex: 0xFF4D6D) : nil
                        ) {
                            Task { await vm.bulkFavoriteSelected() }
                        }
                        dockAction(icon: "tag", label: "Tag") {
                            showBulkTagSheet = true
                        }
                        dockAction(icon: "rectangle.stack.badge.plus", label: "Album") {
                            vm.albumPickerTargetIds = Array(vm.selectedIds)
                        }
                    }
                    if vm.selectedAlbumId != nil && !isSharedWithMe {
                        dockAction(icon: "minus.circle", label: "Remove") {
                            Task { await vm.removeItemsFromCurrentAlbum(mediaIds: Array(vm.selectedIds)) }
                        }
                    }
                    if allowDownload {
                        dockAction(icon: "square.and.arrow.down", label: "Save") {
                            Task { await vm.bulkSaveSelected() }
                        }
                        dockAction(icon: "square.and.arrow.up", label: "Share") {
                            Task { await vm.shareItems(selectedItems) }
                        }
                    }
                }
            }
        }
        .padding(12)
        .background(c.surfaceRaised)
        .clipShape(RoundedRectangle(cornerRadius: 16))
        .overlay(RoundedRectangle(cornerRadius: 16).stroke(c.borderStrong, lineWidth: 1))
        .shadow(color: .black.opacity(0.28), radius: 14, y: 6)
        .padding(.horizontal, 12)
        .padding(.bottom, 12)
    }

    private func dockAction(icon: String, label: String, iconTint: Color? = nil, action: @escaping () -> Void) -> some View {
        Button {
            PiksHaptics.tap()
            action()
        } label: {
            VStack(spacing: 4) {
                Image(systemName: icon)
                    .font(.piks(16, weight: .semibold))
                    .foregroundStyle(iconTint ?? c.ink)
                Text(label)
                    .font(.piks(11.5, weight: .semibold))
                    .foregroundStyle(c.ink)
            }
            .frame(maxWidth: .infinity)
            .padding(.vertical, 4)
        }
        .buttonStyle(.plain)
    }

    // MARK: - Album Cover Picker & Empty State

    private func albumCoverPickerSheet(album: AlbumSummary) -> some View {
        NavigationStack {
            ScrollView {
                LazyVGrid(columns: [GridItem(.adaptive(minimum: 96), spacing: 6)], spacing: 6) {
                    ForEach(vm.items) { item in
                        Button {
                            Task { await vm.setAlbumCover(albumId: album.id, mediaId: item.id) }
                            showAlbumCoverPicker = false
                        } label: {
                            PiksMediaThumbView(
                                item: item,
                                prefetcher: vm.container.prefetcher,
                                vaultUnlocked: vm.vault.isUnlocked()
                            )
                            .aspectRatio(1, contentMode: .fit)
                            .clipShape(RoundedRectangle(cornerRadius: 8))
                            .overlay(
                                RoundedRectangle(cornerRadius: 8)
                                    .stroke(album.coverMediaId == item.id ? c.accent : Color.clear, lineWidth: 3)
                            )
                        }
                        .buttonStyle(.plain)
                    }
                }
                .padding(12)
            }
            .background(c.canvas)
            .navigationTitle("Choose Album Cover")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel") { showAlbumCoverPicker = false }
                }
            }
        }
    }

    private var skeletonGrid: some View {
        LazyVGrid(columns: columns, spacing: 6) {
            ForEach(0..<18, id: \.self) { _ in
                ShimmerBlock()
                    .aspectRatio(1, contentMode: .fit)
                    .clipShape(RoundedRectangle(cornerRadius: 8))
            }
        }
        .padding(10)
    }

    private var emptyState: some View {
        VStack(spacing: 12) {
            EmptyStateArtwork(kind: emptyArtKind)
            Text(emptyTitle)
                .font(.piks(17, weight: .bold))
                .foregroundStyle(c.ink)
            Text(emptySubtitle)
                .font(.piks(13))
                .foregroundStyle(c.muted)
                .multilineTextAlignment(.center)
                .padding(.horizontal, 32)
            if vm.section == .photos && !hasActiveSearchOrFilters {
                PiksPrimaryButton(title: "Upload photos & videos", icon: "icloud.and.arrow.up") {
                    PiksHaptics.tap()
                    vm.showUploadSheet = true
                }
                .frame(maxWidth: 240)
                .padding(.top, 6)
            }
        }
        .frame(maxWidth: .infinity)
        .padding(.vertical, 64)
    }

    private var hasActiveSearchOrFilters: Bool {
        vm.activeFilterCount > 0 || !vm.searchQuery.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }

    private var emptyArtKind: EmptyStateKind {
        if hasActiveSearchOrFilters { return .search }
        switch vm.section {
        case .favorites: return .favorites
        case .trash: return .trash
        default: return .photos
        }
    }

    private var emptyTitle: String {
        if hasActiveSearchOrFilters { return "No Matching Items" }
        switch vm.section {
        case .favorites: return "No Favorites Yet"
        case .trash: return "Trash is Empty"
        default: return "No Photos or Videos Yet"
        }
    }

    private var emptySubtitle: String {
        if hasActiveSearchOrFilters { return "Try adjusting or resetting your active filters." }
        switch vm.section {
        case .favorites: return "Tap the heart on any photo or video to pin it here."
        case .trash: return "Deleted items appear here before permanent cleanup."
        default: return "Tap the Upload button or enable Auto Backup to get started."
        }
    }
}

private struct GalleryFilterSheet: View {
    @Environment(\.piksColors) private var c
    @Environment(\.dismiss) private var dismiss
    @Bindable var vm: PiksViewModel

    @State private var useDateRange = false
    @State private var fromDate = Calendar.current.date(byAdding: .month, value: -1, to: Date()) ?? Date()
    @State private var toDate = Date()

    var body: some View {
        NavigationStack {
            Form {
                Section("Media Type") {
                    Picker("Type", selection: Binding(
                        get: { vm.typeFilter },
                        set: { vm.setTypeFilter($0) }
                    )) {
                        Text("All").tag("all")
                        Text("Photos").tag("photo")
                        Text("Videos").tag("video")
                    }
                    .pickerStyle(.segmented)
                    .listRowBackground(Color.clear)
                    .listRowInsets(EdgeInsets(top: 4, leading: 0, bottom: 4, trailing: 0))
                }

                Section("Encryption") {
                    Picker("Privacy", selection: Binding(
                        get: { vm.encFilter },
                        set: { vm.setEncFilter($0) }
                    )) {
                        Text("All").tag("all")
                        Text("Encrypted").tag("true")
                        Text("Standard").tag("false")
                    }
                    .pickerStyle(.segmented)
                    .listRowBackground(Color.clear)
                    .listRowInsets(EdgeInsets(top: 4, leading: 0, bottom: 4, trailing: 0))
                }

                Section("Date Range") {
                    Toggle("Filter by Date Range", isOn: $useDateRange)
                        .tint(c.accent)
                        .onChange(of: useDateRange) { _, on in
                            if !on {
                                vm.setDateRange(from: "", to: "")
                            } else {
                                applyDates()
                            }
                        }
                    if useDateRange {
                        DatePicker("From", selection: $fromDate, displayedComponents: .date)
                            .onChange(of: fromDate) { _, _ in applyDates() }
                        DatePicker("To", selection: $toDate, displayedComponents: .date)
                            .onChange(of: toDate) { _, _ in applyDates() }
                    }
                }

                if vm.activeFilterCount > 0 {
                    Section {
                        Button(role: .destructive) {
                            useDateRange = false
                            vm.resetFilters()
                        } label: {
                            Label("Reset All Filters", systemImage: "arrow.counterclockwise")
                                .frame(maxWidth: .infinity)
                        }
                    }
                }
            }
            .navigationTitle("Filter Library")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("Done") { dismiss() }
                }
            }
            .onAppear {
                if !vm.dateFrom.isEmpty || !vm.dateTo.isEmpty {
                    useDateRange = true
                    if let d1 = FormatUtils.parseIsoDate(vm.dateFrom) { fromDate = d1 }
                    if let d2 = FormatUtils.parseIsoDate(vm.dateTo) { toDate = d2 }
                }
            }
        }
        .presentationDetents([.medium, .large])
    }

    private func applyDates() {
        let f = FormatUtils.formatDayKeyString(fromDate)
        let t = FormatUtils.formatDayKeyString(toDate)
        vm.setDateRange(from: f, to: t)
    }
}

// MARK: - Native UIScrollView Gesture & Scroll Bridge (120fps scrolling + long-press drag-select + live pinch zoom)

private struct GalleryScrollBridge: UIViewRepresentable {
    let dayGroups: [DayGroup]
    let flatIds: [String]
    let layoutConfig: GalleryGridLayoutConfig
    let scrubberModel: GalleryScrubberModel
    let getSelectedIds: () -> Set<String>
    let setSelectedIds: (Set<String>) -> Void
    let onStepDensity: (Int) -> Void

    func makeCoordinator() -> Coordinator {
        Coordinator()
    }

    func makeUIView(context: Context) -> UIView {
        let view = UIView(frame: .zero)
        view.isUserInteractionEnabled = false
        view.backgroundColor = .clear
        return view
    }

    func updateUIView(_ uiView: UIView, context: Context) {
        let coord = context.coordinator
        coord.anchorView = uiView
        coord.dayGroups = dayGroups
        coord.flatIds = flatIds
        coord.layoutConfig = layoutConfig
        coord.scrubberModel = scrubberModel
        coord.getSelectedIds = getSelectedIds
        coord.setSelectedIds = setSelectedIds
        coord.onStepDensity = onStepDensity

        coord.attachIfNeeded(from: uiView)
        if coord.scrollView == nil {
            DispatchQueue.main.async { [weak coord, weak uiView] in
                guard let coord, let uiView else { return }
                coord.attachIfNeeded(from: uiView)
            }
        }
    }

    static func dismantleUIView(_ uiView: UIView, coordinator: Coordinator) {
        coordinator.detach()
    }

    @MainActor
    final class Coordinator: NSObject, UIGestureRecognizerDelegate {
        weak var anchorView: UIView?
        weak var scrollView: UIScrollView?

        var dayGroups: [DayGroup] = []
        var flatIds: [String] = []
        var layoutConfig = GalleryGridLayoutConfig(columns: 3, spacing: 2, aspectRatio: 1.0)
        var scrubberModel: GalleryScrubberModel?
        var getSelectedIds: (() -> Set<String>)?
        var setSelectedIds: ((Set<String>) -> Void)?
        var onStepDensity: ((Int) -> Void)?

        private var offsetObservation: NSKeyValueObservation?
        private var longPressGR: UILongPressGestureRecognizer?
        private var pinchGR: UIPinchGestureRecognizer?
        private var displayLink: CADisplayLink?

        // Drag-select state
        private var dragAnchorIdx: Int? = nil
        private var dragLastIdx: Int? = nil
        private var dragBaseSelection: Set<String> = []
        private var dragSelecting: Bool = true
        private var lastViewportPoint: CGPoint = .zero
        private var autoScrollVelocityPtPerSec: CGFloat = 0

        // Pinch state
        private var pinchLastStepScale: CGFloat = 1.0

        func attachIfNeeded(from view: UIView) {
            var cur: UIView? = view.superview
            while let parent = cur {
                if let sv = parent as? UIScrollView {
                    if scrollView !== sv {
                        detach()
                        scrollView = sv
                        install(on: sv)
                    }
                    wireScrubberJump()
                    return
                }
                cur = parent.superview
            }
        }

        private func install(on sv: UIScrollView) {
            let lp = UILongPressGestureRecognizer(target: self, action: #selector(handleLongPress(_:)))
            lp.minimumPressDuration = 0.35
            lp.allowableMovement = 10
            lp.delaysTouchesBegan = false
            lp.delaysTouchesEnded = false
            lp.cancelsTouchesInView = true
            lp.delegate = self
            sv.addGestureRecognizer(lp)
            longPressGR = lp

            let pinch = UIPinchGestureRecognizer(target: self, action: #selector(handlePinch(_:)))
            pinch.cancelsTouchesInView = false
            pinch.delegate = self
            sv.addGestureRecognizer(pinch)
            pinchGR = pinch

            offsetObservation = sv.observe(\.contentOffset, options: [.new]) { [weak self] scrollView, _ in
                Task { @MainActor [weak self] in
                    self?.onScrollOffsetChanged(scrollView)
                }
            }
            wireScrubberJump()
            updateActiveMonth(in: sv)
        }

        private func wireScrubberJump() {
            scrubberModel?.onScrubToFraction = { [weak self] frac in
                guard let self, let sv = self.scrollView else { return }
                let minY = -sv.adjustedContentInset.top
                let maxY = max(minY, sv.contentSize.height - sv.bounds.height + sv.adjustedContentInset.bottom)
                guard maxY > minY else { return }
                let targetY = minY + min(1, max(0, frac)) * (maxY - minY)
                sv.setContentOffset(CGPoint(x: sv.contentOffset.x, y: targetY), animated: false)
                self.updateActiveMonth(in: sv)
            }
        }

        func detach() {
            stopAutoScroll()
            offsetObservation?.invalidate()
            offsetObservation = nil
            if let sv = scrollView {
                if let lp = longPressGR { sv.removeGestureRecognizer(lp) }
                if let pinch = pinchGR { sv.removeGestureRecognizer(pinch) }
            }
            longPressGR = nil
            pinchGR = nil
            scrollView = nil
        }

        // MARK: - UIGestureRecognizerDelegate

        func gestureRecognizer(
            _ gestureRecognizer: UIGestureRecognizer,
            shouldRecognizeSimultaneouslyWith otherGestureRecognizer: UIGestureRecognizer
        ) -> Bool {
            if gestureRecognizer === pinchGR {
                return true
            }
            if gestureRecognizer === longPressGR {
                // Allow UIScrollView pan to start immediately with 0ms delay whenever user drags;
                // once long-press actually triggers (.began), we cancel pan cleanly.
                return longPressGR?.state == .possible
            }
            return false
        }

        // MARK: - Scroll Tracking (KVO)

        private func onScrollOffsetChanged(_ sv: UIScrollView) {
            guard !dayGroups.isEmpty, let model = scrubberModel else { return }
            let minY = -sv.adjustedContentInset.top
            let maxY = max(minY, sv.contentSize.height - sv.bounds.height + sv.adjustedContentInset.bottom)
            let range = maxY - minY
            let scrollable = range > 60
            if model.canScroll != scrollable {
                model.canScroll = scrollable
            }
            if scrollable && !model.isScrubbing {
                let frac = min(1, max(0, (sv.contentOffset.y - minY) / range))
                if abs(model.scrollFraction - frac) > 0.001 {
                    model.scrollFraction = frac
                }
            }
            updateActiveMonth(in: sv)
            if scrollable && (sv.isDragging || sv.isDecelerating) {
                model.revealBriefly()
            }
        }

        private func updateActiveMonth(in sv: UIScrollView) {
            guard !dayGroups.isEmpty, let anchorView else { return }
            let sectionsTopY = anchorView.convert(.zero, to: sv).y
            let probeY = sv.contentOffset.y + sv.adjustedContentInset.top + 60
            let relY = probeY - sectionsTopY
            if relY <= 0 {
                let firstLabel = dayGroups[0].monthLabel
                if scrubberModel?.currentMonthLabel != firstLabel {
                    scrubberModel?.currentMonthLabel = firstLabel
                }
                return
            }

            let metrics = gridMetrics(for: sv)
            var cursorY: CGFloat = 0
            var matchedLabel = dayGroups.last?.monthLabel ?? ""
            for group in dayGroups {
                let h = sectionHeight(for: group, metrics: metrics)
                if relY < cursorY + h {
                    matchedLabel = group.monthLabel
                    break
                }
                cursorY += h
            }
            if scrubberModel?.currentMonthLabel != matchedLabel {
                scrubberModel?.currentMonthLabel = matchedLabel
            }
        }

        // MARK: - Live Mid-Pinch Grid Density Zoom

        @objc private func handlePinch(_ gr: UIPinchGestureRecognizer) {
            switch gr.state {
            case .began:
                pinchLastStepScale = 1.0
            case .changed:
                guard gr.numberOfTouches >= 2 else { return }
                let rel = gr.scale / max(0.01, pinchLastStepScale)
                if rel > 1.24 {
                    pinchLastStepScale = gr.scale
                    onStepDensity?(-1) // Zoom in -> fewer, larger columns
                } else if rel < 0.78 {
                    pinchLastStepScale = gr.scale
                    onStepDensity?(1) // Zoom out -> more, denser columns
                }
            case .ended, .cancelled, .failed:
                pinchLastStepScale = 1.0
            default:
                break
            }
        }

        // MARK: - Long-Press + Drag Contiguous Multi-Select & 120fps Edge Auto-Scroll

        @objc private func handleLongPress(_ gr: UILongPressGestureRecognizer) {
            guard let sv = scrollView else { return }
            let contentPt = gr.location(in: sv)
            let viewportPt = CGPoint(x: contentPt.x - sv.contentOffset.x, y: contentPt.y - sv.contentOffset.y)

            switch gr.state {
            case .began:
                guard let hitIdx = hitTestItemIndex(contentPoint: contentPt, in: sv, allowHeaderClamp: false),
                      hitIdx < flatIds.count else {
                    // Long-pressed outside media tiles (e.g. header/carousel) — cancel gracefully
                    gr.isEnabled = false
                    gr.isEnabled = true
                    return
                }
                // Cancel any active scroll-view pan so drag smoothly selects tiles
                sv.panGestureRecognizer.isEnabled = false
                sv.panGestureRecognizer.isEnabled = true

                let startId = flatIds[hitIdx]
                let currentSel = getSelectedIds?() ?? []
                dragAnchorIdx = hitIdx
                dragLastIdx = hitIdx
                dragBaseSelection = currentSel
                dragSelecting = !currentSel.contains(startId)
                lastViewportPoint = viewportPt
                scrubberModel?.suppressTapUntil = Date().addingTimeInterval(0.45)

                PiksHaptics.medium()
                setSelectedIds?(dragSelecting ? currentSel.union([startId]) : currentSel.subtracting([startId]))

            case .changed:
                guard dragAnchorIdx != nil else { return }
                lastViewportPoint = viewportPt
                scrubberModel?.suppressTapUntil = Date().addingTimeInterval(0.45)
                applyHitTest(at: contentPt, in: sv)
                updateEdgeAutoScroll(viewportY: viewportPt.y, viewportHeight: sv.bounds.height)

            case .ended, .cancelled, .failed:
                stopAutoScroll()
                if dragAnchorIdx != nil {
                    scrubberModel?.suppressTapUntil = Date().addingTimeInterval(0.32)
                }
                dragAnchorIdx = nil
                dragLastIdx = nil
                dragBaseSelection = []

            default:
                break
            }
        }

        private func applyHitTest(at contentPt: CGPoint, in sv: UIScrollView) {
            guard let anchor = dragAnchorIdx,
                  let curIdx = hitTestItemIndex(contentPoint: contentPt, in: sv, allowHeaderClamp: true),
                  curIdx != dragLastIdx,
                  !flatIds.isEmpty else {
                return
            }
            dragLastIdx = curIdx
            let lo = max(0, min(anchor, curIdx))
            let hi = min(flatIds.count - 1, max(anchor, curIdx))
            let rangeIds = Set(flatIds[lo...hi])
            PiksHaptics.tick()
            setSelectedIds?(
                dragSelecting
                    ? dragBaseSelection.union(rangeIds)
                    : dragBaseSelection.subtracting(rangeIds)
            )
        }

        private func updateEdgeAutoScroll(viewportY: CGFloat, viewportHeight: CGFloat) {
            let edgeZone: CGFloat = 76
            let maxSpeed: CGFloat = 620
            if viewportY < edgeZone {
                let factor = min(1, max(0.18, (edgeZone - viewportY) / edgeZone))
                autoScrollVelocityPtPerSec = -maxSpeed * factor
                startAutoScrollIfNeeded()
            } else if viewportY > viewportHeight - edgeZone {
                let factor = min(1, max(0.18, (viewportY - (viewportHeight - edgeZone)) / edgeZone))
                autoScrollVelocityPtPerSec = maxSpeed * factor
                startAutoScrollIfNeeded()
            } else {
                stopAutoScroll()
            }
        }

        private func startAutoScrollIfNeeded() {
            guard displayLink == nil else { return }
            let link = CADisplayLink(target: self, selector: #selector(stepAutoScroll(_:)))
            link.add(to: .main, forMode: .common)
            displayLink = link
        }

        private func stopAutoScroll() {
            autoScrollVelocityPtPerSec = 0
            displayLink?.invalidate()
            displayLink = nil
        }

        @objc private func stepAutoScroll(_ link: CADisplayLink) {
            guard dragAnchorIdx != nil, let sv = scrollView, autoScrollVelocityPtPerSec != 0 else {
                stopAutoScroll()
                return
            }
            let dt = CGFloat(min(0.05, max(0.004, link.targetTimestamp - link.timestamp)))
            let minY = -sv.adjustedContentInset.top
            let maxY = max(minY, sv.contentSize.height - sv.bounds.height + sv.adjustedContentInset.bottom)
            let nextY = min(maxY, max(minY, sv.contentOffset.y + autoScrollVelocityPtPerSec * dt))
            if abs(nextY - sv.contentOffset.y) > 0.25 {
                sv.setContentOffset(CGPoint(x: sv.contentOffset.x, y: nextY), animated: false)
                let contentPt = CGPoint(x: sv.contentOffset.x + lastViewportPoint.x, y: nextY + lastViewportPoint.y)
                applyHitTest(at: contentPt, in: sv)
            }
        }

        // MARK: - O(groups) Section & Tile Geometry Math (zero per-tile GeometryReader)

        private struct GridMetrics {
            let cols: Int
            let spacing: CGFloat
            let hPad: CGFloat
            let tileW: CGFloat
            let tileH: CGFloat
        }

        private func gridMetrics(for sv: UIScrollView) -> GridMetrics {
            let cols = max(1, layoutConfig.columns)
            let spacing = layoutConfig.spacing
            let hPad: CGFloat = spacing == 0 ? 0 : 8
            let contentW = max(1, sv.bounds.width)
            let tileW = max(1, (contentW - 2 * hPad - CGFloat(cols - 1) * spacing) / CGFloat(cols))
            let tileH = max(1, tileW / max(0.2, layoutConfig.aspectRatio))
            return GridMetrics(cols: cols, spacing: spacing, hPad: hPad, tileW: tileW, tileH: tileH)
        }

        private func leadingHeight(for group: DayGroup) -> CGFloat {
            if group.monthBreakTitle != nil {
                return group.isFirstGroup ? GALLERY_MONTH_BREAK_FIRST_HEIGHT : GALLERY_MONTH_BREAK_NEXT_HEIGHT
            }
            return GALLERY_DAY_GAP_ABOVE
        }

        private func sectionHeight(for group: DayGroup, metrics: GridMetrics) -> CGFloat {
            let rows = max(1, (group.items.count + metrics.cols - 1) / metrics.cols)
            let gridH = CGFloat(rows) * metrics.tileH + CGFloat(max(0, rows - 1)) * metrics.spacing
            return leadingHeight(for: group) + GALLERY_DAY_HEADER_BASE_HEIGHT + gridH + GALLERY_SECTION_BOTTOM_PADDING
        }

        private func hitTestItemIndex(contentPoint: CGPoint, in sv: UIScrollView, allowHeaderClamp: Bool) -> Int? {
            guard !dayGroups.isEmpty, let anchorView else { return nil }
            let sectionsTopY = anchorView.convert(.zero, to: sv).y
            let relY = contentPoint.y - sectionsTopY
            if relY < 0 {
                return allowHeaderClamp ? 0 : nil
            }

            let metrics = gridMetrics(for: sv)
            var cursorY: CGFloat = 0
            for group in dayGroups {
                let rows = max(1, (group.items.count + metrics.cols - 1) / metrics.cols)
                let leadH = leadingHeight(for: group)
                let gridH = CGFloat(rows) * metrics.tileH + CGFloat(max(0, rows - 1)) * metrics.spacing
                let h = leadH + GALLERY_DAY_HEADER_BASE_HEIGHT + gridH + GALLERY_SECTION_BOTTOM_PADDING
                if relY < cursorY + h {
                    let inGridY = relY - (cursorY + leadH + GALLERY_DAY_HEADER_BASE_HEIGHT)
                    if !allowHeaderClamp {
                        // Strict hit-test on long-press start: ignore headers, padding, gaps, and empty trailing cells
                        guard inGridY >= 0 && inGridY < gridH else { return nil }
                        let xInGrid = contentPoint.x - metrics.hPad
                        let totalGridW = CGFloat(metrics.cols) * metrics.tileW + CGFloat(max(0, metrics.cols - 1)) * metrics.spacing
                        guard xInGrid >= 0 && xInGrid < totalGridW else { return nil }
                        let rowStep = max(1, metrics.tileH + metrics.spacing)
                        let colStep = max(1, metrics.tileW + metrics.spacing)
                        let row = Int(inGridY / rowStep)
                        let col = Int(xInGrid / colStep)
                        let yInCell = inGridY - CGFloat(row) * rowStep
                        let xInCell = xInGrid - CGFloat(col) * colStep
                        guard yInCell <= metrics.tileH && xInCell <= metrics.tileW else { return nil }
                        guard row >= 0 && row < rows && col >= 0 && col < metrics.cols else { return nil }
                        let localIdx = row * metrics.cols + col
                        guard localIdx < group.items.count else { return nil }
                        return group.startFlatIndex + localIdx
                    }
                    let clampedGridY = max(0, inGridY)
                    let row = min(rows - 1, max(0, Int(clampedGridY / max(1, metrics.tileH + metrics.spacing))))
                    let col = min(metrics.cols - 1, max(0, Int((contentPoint.x - metrics.hPad) / max(1, metrics.tileW + metrics.spacing))))
                    let localIdx = min(group.items.count - 1, row * metrics.cols + col)
                    return group.startFlatIndex + localIdx
                }
                cursorY += h
            }
            return allowHeaderClamp ? max(0, flatIds.count - 1) : nil
        }
    }
}

// MARK: - Simple Smooth Right-Edge Scroller (tactile handle, shows Month & Year beside thumb ONLY while dragging)

private struct SimpleTimelineScrollerView: View {
    @Environment(\.piksColors) private var c
    var model: GalleryScrubberModel

    @State private var lastHapticMonth: String = ""
    private let thumbHeight: CGFloat = 52

    var body: some View {
        let shown = model.canScroll && (model.isVisible || model.isScrubbing)
        GeometryReader { geo in
            let usable = max(1, geo.size.height - thumbHeight)
            let thumbY = min(1, max(0, model.scrollFraction)) * usable

            ZStack(alignment: .topTrailing) {
                Color.clear
                    .frame(width: 48, height: geo.size.height)
                    .contentShape(Rectangle())

                // Easy-to-grab tactile pill handle with up/down chevrons
                ZStack {
                    Capsule()
                        .fill(model.isScrubbing ? c.accent : c.surfaceRaised.opacity(0.94))
                        .overlay(
                            Capsule().stroke(
                                model.isScrubbing ? c.accent : c.borderStrong,
                                lineWidth: 1
                            )
                        )
                        .frame(width: model.isScrubbing ? 24 : 20, height: thumbHeight)
                        .shadow(color: Color.black.opacity(c.isDark ? 0.42 : 0.16), radius: 6, y: 2)

                    Image(systemName: "chevron.up.chevron.down")
                        .font(.piks(10, weight: .bold))
                        .foregroundStyle(model.isScrubbing ? .white : c.muted)
                }
                .padding(.trailing, 4)
                .offset(y: thumbY)
                .opacity(shown ? 1 : 0)
                .animation(.easeOut(duration: shown ? 0.14 : 0.24), value: shown)
                .animation(.spring(response: 0.22, dampingFraction: 0.8), value: model.isScrubbing)
            }
            .overlay(alignment: .topTrailing) {
                // Floating Month & Year pill beside the thumb — shown ONLY while actively dragging
                if model.isScrubbing && !model.currentMonthLabel.isEmpty {
                    Text(model.currentMonthLabel)
                        .font(.piks(12.5, weight: .bold))
                        .foregroundStyle(.white)
                        .fixedSize()
                        .padding(.horizontal, 13)
                        .padding(.vertical, 6)
                        .background(Capsule().fill(c.accent))
                        .shadow(color: .black.opacity(0.24), radius: 8, y: 3)
                        .padding(.trailing, 36)
                        .offset(y: thumbY + (thumbHeight - 30) / 2)
                        .allowsHitTesting(false)
                        .transition(.opacity.combined(with: .scale(scale: 0.92, anchor: .trailing)))
                }
            }
            .gesture(
                DragGesture(minimumDistance: 0)
                    .onChanged { val in
                        guard model.canScroll else { return }
                        if !model.isScrubbing {
                            PiksHaptics.tick()
                            lastHapticMonth = model.currentMonthLabel
                        }
                        model.cancelTimers()
                        model.isVisible = true
                        model.isScrubbing = true
                        let frac = min(1, max(0, (val.location.y - thumbHeight / 2) / usable))
                        model.scrollFraction = frac
                        model.onScrubToFraction?(frac)
                        if !model.currentMonthLabel.isEmpty && model.currentMonthLabel != lastHapticMonth {
                            lastHapticMonth = model.currentMonthLabel
                            PiksHaptics.tick()
                        }
                    }
                    .onEnded { _ in
                        model.isScrubbing = false
                        lastHapticMonth = ""
                        model.revealBriefly()
                    }
            )
        }
        .frame(width: 48)
        .padding(.top, 52)
        .padding(.bottom, 22)
        .allowsHitTesting(shown)
    }
}
