import SwiftUI
import UIKit
import Observation
import PiksCore

private let GALLERY_DAY_HEADER_HEIGHT: CGFloat = 38
private let GALLERY_SECTION_BOTTOM_PADDING: CGFloat = 10

private struct DayGroup: Identifiable {
    let id: String
    let date: Date
    let ym: String
    let title: String
    let monthLabel: String
    let items: [MediaItem]
    let startFlatIndex: Int
}

private struct TimelineMonthAnchor: Identifiable, Equatable {
    let ym: String
    let shortLabel: String
    let fullLabel: String
    let dayGroupId: String
    let groupIndex: Int
    var id: String { ym }
}

private struct GalleryGridLayoutConfig: Equatable {
    let columns: Int
    let spacing: CGFloat
    let aspectRatio: CGFloat
}

/// Non-observable cache so `dayGroups` and `monthAnchors` are computed ONLY when items change —
/// never on scroll frames, selection toggles, or modal presentation.
private final class GalleryTimelineCache {
    private var cachedSignature: [String] = []
    private(set) var dayGroups: [DayGroup] = []
    private(set) var monthAnchors: [TimelineMonthAnchor] = []
    private(set) var flatIds: [String] = []

    func resolve(for items: [MediaItem]) -> ([DayGroup], [TimelineMonthAnchor], [String]) {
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
                        items: slice,
                        startFlatIndex: g.startFlatIndex
                    ))
                    offset += count
                }
                dayGroups = updated
            }
            return (dayGroups, monthAnchors, flatIds)
        }

        cachedSignature = sig
        var order: [String] = []
        var grouped: [String: (Date, [MediaItem])] = [:]
        let cal = Calendar.current

        for item in items {
            let day = FormatUtils.dayKey(fromIso: item.takenAt, calendar: cal)
            let key = FormatUtils.formatDayKeyString(day)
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

        for k in order {
            guard let (date, list) = grouped[k] else { continue }
            let comps = cal.dateComponents([.year, .month], from: date)
            let ym = String(format: "%04d-%02d", comps.year ?? 0, comps.month ?? 0)
            let startIdx = flat.count
            flat.append(contentsOf: list.map(\.id))
            groups.append(DayGroup(
                id: k,
                date: date,
                ym: ym,
                title: FormatUtils.formatDayHeader(date, calendar: cal),
                monthLabel: FormatUtils.formatMonthYear(date),
                items: list,
                startFlatIndex: startIdx
            ))
        }

        let shortMonths = cal.shortMonthSymbols
        var seen = Set<String>()
        var anchors: [TimelineMonthAnchor] = []
        for (gIdx, group) in groups.enumerated() {
            guard !seen.contains(group.ym) else { continue }
            seen.insert(group.ym)
            let comps = cal.dateComponents([.year, .month], from: group.date)
            let year = comps.year ?? 2026
            let month = max(1, min(12, comps.month ?? 1))
            let monText = shortMonths[month - 1]
            let shortLabel = (month == 1 || anchors.isEmpty) ? "\(year)" : monText
            let fullLabel = "\(monText) \(year)"
            anchors.append(TimelineMonthAnchor(
                ym: group.ym,
                shortLabel: shortLabel,
                fullLabel: fullLabel,
                dayGroupId: group.id,
                groupIndex: gIdx
            ))
        }

        dayGroups = groups
        monthAnchors = anchors
        flatIds = flat
        return (groups, anchors, flat)
    }
}

/// Isolated observable model read ONLY by `TimelineMonthScrubberView`, so scroll-offset updates
/// never trigger `GalleryScreen.body` or `LazyVGrid` re-evaluation (120fps scrolling).
@Observable
@MainActor
private final class GalleryScrubberModel {
    var activeMonthYm: String? = nil
    var isVisible: Bool = false
    var isScrubbing: Bool = false
    var scrubLabel: String? = nil
    var scrubFingerFraction: CGFloat = 0.5

    @ObservationIgnored var suppressTapUntil: Date = .distantPast
    @ObservationIgnored var onJumpToMonth: ((TimelineMonthAnchor, Bool) -> Void)? = nil
    @ObservationIgnored private var hideTask: Task<Void, Never>? = nil

    func revealBriefly() {
        hideTask?.cancel()
        if !isVisible {
            isVisible = true
        }
        hideTask = Task { [weak self] in
            try? await Task.sleep(nanoseconds: 1_300_000_000)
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

    private var gridRevealKey: String {
        "\(vm.section.rawValue)_\(vm.selectedAlbumId ?? "")_\(revealEpoch)"
    }

    private var visibleItems: [MediaItem] {
        vm.displayedItems
    }

    private var columns: [GridItem] {
        let count = vm.settings.gridDensity.columns
        let spacing = vm.settings.gridSpacing.points
        return Array(repeating: GridItem(.flexible(), spacing: spacing), count: count)
    }

    public var body: some View {
        let (dayGroups, monthAnchors, flatIds) = timelineCache.resolve(for: visibleItems)
        let layoutConfig = GalleryGridLayoutConfig(
            columns: vm.settings.gridDensity.columns,
            spacing: vm.settings.gridSpacing.points,
            aspectRatio: (vm.settings.gridAspect == .portrait) ? 0.75 : 1.0
        )

        ZStack(alignment: .bottom) {
            ZStack(alignment: .trailing) {
                ScrollView {
                    VStack(alignment: .leading, spacing: 0) {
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
                                    monthAnchors: monthAnchors,
                                    flatIds: flatIds,
                                    layoutConfig: layoutConfig,
                                    scrubberModel: scrubberModel,
                                    getSelectedIds: { vm.selectedIds },
                                    setSelectedIds: { next in vm.selectedIds = next },
                                    onStepDensity: { deltaCols in
                                        let cur = vm.settings.gridDensity.columns
                                        let next = min(5, max(2, cur + deltaCols))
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
                .refreshable {
                    vm.refreshing = true
                    await vm.loadMedia(reset: true)
                }

                // Sleek Auto-Hiding Right-Edge Timeline Month Scrubber (isolated observation -> zero grid re-renders)
                if monthAnchors.count >= 2 && vm.selectedIds.isEmpty {
                    TimelineMonthScrubberView(
                        anchors: monthAnchors,
                        model: scrubberModel
                    )
                }
            }

            // 2-Row Floating Multi-Select Dock
            if !vm.selectedIds.isEmpty {
                multiSelectDock
                    .transition(.move(edge: .bottom).combined(with: .opacity))
            }
        }
        .animation(.spring(response: 0.28, dampingFraction: 0.85), value: vm.selectedIds.isEmpty)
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
                    .font(.system(size: 18, weight: .semibold))
                    .foregroundStyle(allSelected ? c.accent : c.subtle)
            }
            .buttonStyle(.plain)

            Text(group.title)
                .font(.piks(14, weight: .bold))
                .foregroundStyle(c.ink)

            Text("\(group.items.count)")
                .font(.piks(11, weight: .semibold))
                .foregroundStyle(c.muted)
                .padding(.horizontal, 7)
                .padding(.vertical, 2)
                .background(c.surfaceSubtle)
                .clipShape(Capsule())

            Spacer()
        }
        .padding(.horizontal, 12)
        .frame(height: GALLERY_DAY_HEADER_HEIGHT)
        .background(c.canvas.opacity(0.96))
    }

    // MARK: - Media Tile

    private func mediaTile(_ item: MediaItem) -> some View {
        let vaultUnlocked = vm.vault.isUnlocked()
        let isLocked = item.isEncrypted && !vaultUnlocked
        let selectionMode = !vm.selectedIds.isEmpty
        let selected = vm.selectedIds.contains(item.id)
        let showShield = !isLocked && item.isEncrypted && vaultUnlocked
        let inAlbum = !isLocked && vm.selectedAlbumId == nil && !(item.albumIds?.isEmpty ?? true)
        let aspectRatio: CGFloat = (vm.settings.gridAspect == .portrait) ? 0.75 : 1.0
        let cornerRadius: CGFloat = (selected || vm.settings.roundedGridCorners) ? 10 : 0
        let gridColumns = vm.settings.gridDensity.columns
        let compactDuration = gridColumns >= 4
        let ultraCompact = gridColumns >= 5

        return Color.clear
            .aspectRatio(aspectRatio, contentMode: .fit)
            .overlay {
                ZStack {
                    PiksMediaThumbView(
                        item: item,
                        prefetcher: vm.container.prefetcher,
                        vaultUnlocked: vaultUnlocked,
                        shareKeyVersion: vm.vault.shareKeyVersion
                    )

                    if !isLocked {
                        // Subtle bottom scrim + duration pill for videos
                        if item.isVideo {
                            VStack(spacing: 0) {
                                Spacer()
                                LinearGradient(
                                    colors: [.clear, .black.opacity(0.6)],
                                    startPoint: .top,
                                    endPoint: .bottom
                                )
                                .frame(height: compactDuration ? 22 : 28)
                            }
                            .allowsHitTesting(false)
                        }

                        VStack {
                            // Top row: translucent encrypted shield + album membership (top-left), pink favorite heart (top-right)
                            HStack(alignment: .top) {
                                if showShield || inAlbum {
                                    HStack(spacing: 4) {
                                        if showShield {
                                            Image(systemName: "shield")
                                                .font(.system(size: 11, weight: .semibold))
                                                .foregroundStyle(.white.opacity(0.72))
                                                .frame(width: 18, height: 18)
                                                .background(.black.opacity(0.22))
                                                .clipShape(RoundedRectangle(cornerRadius: 4))
                                        }
                                        if inAlbum {
                                            PiksIconAlbumBadge(size: 12, color: .white.opacity(0.72))
                                                .frame(width: 18, height: 18)
                                                .background(.black.opacity(0.22))
                                                .clipShape(RoundedRectangle(cornerRadius: 4))
                                        }
                                    }
                                    .padding(5)
                                }
                                Spacer()
                                if item.isFavorite && !selectionMode {
                                    Image(systemName: "heart.fill")
                                        .font(.system(size: 15))
                                        .foregroundStyle(Color(hex: 0xFF4D6D))
                                        .shadow(color: .black.opacity(0.35), radius: 2)
                                        .padding(5)
                                }
                            }
                            Spacer()
                            // Bottom row: trash retention countdown (bottom-left) & video duration pill (bottom-right / bottom-center on dense grids)
                            HStack(alignment: .bottom, spacing: 0) {
                                if vm.section == .trash {
                                    let daysLeft = FormatUtils.daysRemainingInTrash(
                                        deletedAtIso: item.deletedAt,
                                        retentionDays: vm.user?.trashRetentionDays ?? 30
                                    )
                                    Text(daysLeft <= 0 ? "<1d left" : "\(daysLeft)d left")
                                        .font(.piks(9.5, weight: .semibold))
                                        .foregroundStyle(.white)
                                        .padding(.horizontal, 5)
                                        .padding(.vertical, 2)
                                        .background(daysLeft <= 3 ? c.danger.opacity(0.88) : .black.opacity(0.6))
                                        .clipShape(RoundedRectangle(cornerRadius: 4))
                                        .padding(.leading, 5)
                                        .padding(.bottom, 5)
                                }
                                if !compactDuration || vm.section == .trash {
                                    Spacer(minLength: 2)
                                } else {
                                    Spacer(minLength: 0)
                                }
                                if item.isVideo {
                                    HStack(spacing: compactDuration ? 1.5 : 2) {
                                        Image(systemName: "play.fill")
                                            .font(.system(size: ultraCompact ? 7 : (compactDuration ? 8 : 9)))
                                        Text(FormatUtils.formatDuration(item.durationSec))
                                            .font(.piks(ultraCompact ? 8.5 : (compactDuration ? 9 : 10.5), weight: .semibold))
                                            .lineLimit(1)
                                    }
                                    .foregroundStyle(.white)
                                    .padding(.horizontal, ultraCompact ? 4 : (compactDuration ? 4.5 : 5))
                                    .padding(.vertical, compactDuration ? 1.5 : 2)
                                    .background(.black.opacity(0.58))
                                    .clipShape(RoundedRectangle(cornerRadius: 4))
                                    .padding(.horizontal, ultraCompact ? 2 : (compactDuration ? 3 : 5))
                                    .padding(.bottom, ultraCompact ? 3 : (compactDuration ? 4 : 5))
                                }
                                if compactDuration && vm.section != .trash {
                                    Spacer(minLength: 0)
                                }
                            }
                        }
                        .allowsHitTesting(false)
                    }

                    // Selection indicator (shown in multi-select mode, matching Android)
                    if selectionMode {
                        VStack {
                            HStack {
                                Spacer()
                                ZStack {
                                    Circle()
                                        .fill(selected ? Color.white : Color.black.opacity(0.35))
                                        .overlay(
                                            Circle().stroke(selected ? c.accent : Color.white, lineWidth: 1.5)
                                        )
                                    if selected {
                                        Image(systemName: "checkmark.circle.fill")
                                            .font(.system(size: 22))
                                            .foregroundStyle(c.accent)
                                    }
                                }
                                .frame(width: 22, height: 22)
                                .padding(6)
                            }
                            Spacer()
                        }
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
            }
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
                                            .font(.piks(11, weight: .medium))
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
                        Text(cur).font(.piks(11)).foregroundStyle(c.subtle).lineLimit(1)
                    }
                }
            }
        }
        .padding(.horizontal, 12)
        .padding(.top, 10)
    }

    // MARK: - Album Detail Header (Clean 2-row layout, no redundant title, owner avatar photo & breathing permission pills)

    private func albumDetailHeader(_ album: AlbumSummary) -> some View {
        let ownerName = album.ownerDisplayName ?? album.ownerUsername ?? "Owner"
        let desc = album.description.trimmingCharacters(in: .whitespacesAndNewlines)

        return VStack(alignment: .leading, spacing: 10) {
            // Row 1: Clear bold album title + uncluttered action controls
            HStack(alignment: .center, spacing: 10) {
                Text(album.name)
                    .font(.piks(21, weight: .bold))
                    .foregroundStyle(c.ink)
                    .lineLimit(2)
                    .frame(maxWidth: .infinity, alignment: .leading)

                if !album.isSharedWithMe {
                    Button {
                        PiksHaptics.tap()
                        vm.shareAlbumTarget = album
                    } label: {
                        HStack(spacing: 5) {
                            Image(systemName: "person.2.fill").font(.system(size: 12, weight: .semibold))
                            Text(album.isShared ? "Shared" : "Share").font(.piks(12.5, weight: .semibold))
                        }
                        .foregroundStyle(album.isShared ? c.accentInk : c.ink)
                        .padding(.horizontal, 11)
                        .padding(.vertical, 7)
                        .background(album.isShared ? c.accentSoft : c.surfaceSubtle)
                        .clipShape(Capsule())
                    }
                    .buttonStyle(.plain)

                    Menu {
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
                    } label: {
                        Image(systemName: "ellipsis")
                            .font(.system(size: 15, weight: .semibold))
                            .foregroundStyle(c.ink)
                            .frame(width: 34, height: 34)
                            .background(c.surfaceSubtle)
                            .clipShape(Circle())
                    }
                } else {
                    if album.canUpload {
                        Button {
                            PiksHaptics.tap()
                            vm.showUploadSheet = true
                        } label: {
                            HStack(spacing: 5) {
                                Image(systemName: "icloud.and.arrow.up").font(.system(size: 12, weight: .semibold))
                                Text("Upload").font(.piks(12.5, weight: .semibold))
                            }
                            .foregroundStyle(c.accentInk)
                            .padding(.horizontal, 11)
                            .padding(.vertical, 7)
                            .background(c.accentSoft)
                            .clipShape(Capsule())
                        }
                        .buttonStyle(.plain)
                    }

                    Menu {
                        Button("Leave Shared Album", systemImage: "rectangle.portrait.and.arrow.right", role: .destructive) {
                            PiksHaptics.tap()
                            showLeaveSharedConfirm = true
                        }
                    } label: {
                        Image(systemName: "ellipsis")
                            .font(.system(size: 15, weight: .semibold))
                            .foregroundStyle(c.ink)
                            .frame(width: 34, height: 34)
                            .background(c.surfaceSubtle)
                            .clipShape(Circle())
                    }
                }
            }

            // Row 2: Owner avatar + metadata + uncramped permission pills
            if album.isSharedWithMe {
                HStack(spacing: 10) {
                    if let ownerId = album.ownerId, !ownerId.isEmpty {
                        PiksAvatarView(
                            userId: ownerId,
                            displayName: ownerName,
                            hasAvatar: album.ownerHasAvatar ?? true,
                            avatarVersion: album.ownerAvatarUpdatedAt,
                            prefetcher: vm.container.prefetcher,
                            size: 28
                        )
                    }
                    VStack(alignment: .leading, spacing: 2) {
                        Text("Shared by \(ownerName)")
                            .font(.piks(13, weight: .semibold))
                            .foregroundStyle(c.ink)
                            .lineLimit(1)
                        Text("\(album.itemCount) \(album.itemCount == 1 ? "item" : "items")")
                            .font(.piks(11.5))
                            .foregroundStyle(c.muted)
                    }
                    Spacer()
                }

                HStack(spacing: 8) {
                    Label(
                        album.canUpload ? "Can upload" : "View only",
                        systemImage: album.canUpload ? "icloud.and.arrow.up" : "eye"
                    )
                    .font(.piks(11.5, weight: .semibold))
                    .foregroundStyle(album.canUpload ? c.accentInk : c.muted)
                    .padding(.horizontal, 10)
                    .padding(.vertical, 5)
                    .background(album.canUpload ? c.accentSoft : c.surfaceSubtle)
                    .clipShape(Capsule())

                    Label(
                        album.allowDownload ? "Downloads allowed" : "View only · No downloads",
                        systemImage: album.allowDownload ? "arrow.down.circle" : "nosign"
                    )
                    .font(.piks(11.5, weight: .medium))
                    .foregroundStyle(album.allowDownload ? c.muted : c.warning)
                    .padding(.horizontal, 10)
                    .padding(.vertical, 5)
                    .background(album.allowDownload ? c.surfaceSubtle : c.warningSoft)
                    .clipShape(Capsule())
                }
            } else {
                HStack(spacing: 8) {
                    Text("\(album.itemCount) \(album.itemCount == 1 ? "item" : "items")")
                        .font(.piks(12.5, weight: .medium))
                        .foregroundStyle(c.muted)
                    if album.hasPublicLink {
                        Label("Public link", systemImage: "globe")
                            .font(.piks(11, weight: .semibold))
                            .foregroundStyle(c.accentInk)
                            .padding(.horizontal, 8)
                            .padding(.vertical, 3)
                            .background(c.accentSoft)
                            .clipShape(Capsule())
                    } else if album.isShared {
                        Label("Shared", systemImage: "person.2")
                            .font(.piks(11, weight: .semibold))
                            .foregroundStyle(c.accentInk)
                            .padding(.horizontal, 8)
                            .padding(.vertical, 3)
                            .background(c.accentSoft)
                            .clipShape(Capsule())
                    }
                }
            }

            if !desc.isEmpty {
                Text(desc)
                    .font(.piks(13))
                    .foregroundStyle(c.muted)
                    .lineLimit(3)
            }
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 12)
        .background(c.surface)
        .overlay(alignment: .bottom) { Rectangle().fill(c.border).frame(height: 1) }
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
                                    .font(.system(size: 12))
                                    .foregroundStyle(c.accent)
                                Text(alb.name)
                                    .font(.piks(12.5, weight: .semibold))
                                    .foregroundStyle(c.accentInk)
                                Text("\(alb.itemCount)")
                                    .font(.piks(11, weight: .medium))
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
                        .font(.system(size: 13, weight: .semibold))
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
                        .font(.system(size: 12.5, weight: .semibold))
                    Text("\(vm.settings.gridDensity.columns)")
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
        case .condensed: return "square.grid.4x3.fill"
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
                Image(systemName: "xmark.circle.fill").font(.system(size: 13))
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
        let selectedItems = vm.items.filter { vm.selectedIds.contains($0.id) }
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
                        .font(.system(size: 13, weight: .bold))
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
                    .font(.system(size: 16, weight: .semibold))
                    .foregroundStyle(iconTint ?? c.ink)
                Text(label)
                    .font(.piks(10.5, weight: .semibold))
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
    let monthAnchors: [TimelineMonthAnchor]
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
        coord.monthAnchors = monthAnchors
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
        var monthAnchors: [TimelineMonthAnchor] = []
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
            scrubberModel?.onJumpToMonth = { [weak self] anchor, animated in
                guard let self, let sv = self.scrollView else { return }
                let targetY = self.contentOffsetY(forGroupIndex: anchor.groupIndex, in: sv)
                sv.setContentOffset(CGPoint(x: sv.contentOffset.x, y: targetY), animated: animated)
                if self.scrubberModel?.activeMonthYm != anchor.ym {
                    self.scrubberModel?.activeMonthYm = anchor.ym
                }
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
            guard monthAnchors.count >= 2 else { return }
            updateActiveMonth(in: sv)
            if sv.isDragging || sv.isDecelerating {
                scrubberModel?.revealBriefly()
            }
        }

        private func updateActiveMonth(in sv: UIScrollView) {
            guard !dayGroups.isEmpty, let anchorView else { return }
            let sectionsTopY = anchorView.convert(.zero, to: sv).y
            let probeY = sv.contentOffset.y + sv.adjustedContentInset.top + 48
            let relY = probeY - sectionsTopY
            if relY <= 0 {
                let firstYm = dayGroups[0].ym
                if scrubberModel?.activeMonthYm != firstYm {
                    scrubberModel?.activeMonthYm = firstYm
                }
                return
            }

            let metrics = gridMetrics(for: sv)
            var cursorY: CGFloat = 0
            var matchedYm = dayGroups.last?.ym
            for group in dayGroups {
                let h = sectionHeight(itemCount: group.items.count, metrics: metrics)
                if relY < cursorY + h {
                    matchedYm = group.ym
                    break
                }
                cursorY += h
            }
            if scrubberModel?.activeMonthYm != matchedYm {
                scrubberModel?.activeMonthYm = matchedYm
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

        private func sectionHeight(itemCount: Int, metrics: GridMetrics) -> CGFloat {
            let rows = max(1, (itemCount + metrics.cols - 1) / metrics.cols)
            let gridH = CGFloat(rows) * metrics.tileH + CGFloat(max(0, rows - 1)) * metrics.spacing
            return GALLERY_DAY_HEADER_HEIGHT + gridH + GALLERY_SECTION_BOTTOM_PADDING
        }

        private func contentOffsetY(forGroupIndex targetGroupIdx: Int, in sv: UIScrollView) -> CGFloat {
            let sectionsTopY = anchorView?.convert(.zero, to: sv).y ?? 0
            let metrics = gridMetrics(for: sv)
            var y = sectionsTopY
            let limit = min(targetGroupIdx, dayGroups.count)
            for i in 0..<limit {
                y += sectionHeight(itemCount: dayGroups[i].items.count, metrics: metrics)
            }
            let minY = -sv.adjustedContentInset.top
            let maxY = max(minY, sv.contentSize.height - sv.bounds.height + sv.adjustedContentInset.bottom)
            return min(maxY, max(minY, y - sv.adjustedContentInset.top))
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
                let h = sectionHeight(itemCount: group.items.count, metrics: metrics)
                if relY < cursorY + h {
                    let inGridY = relY - (cursorY + GALLERY_DAY_HEADER_HEIGHT)
                    if inGridY < 0 && !allowHeaderClamp {
                        return nil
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

// MARK: - Sleek Auto-Hiding Timeline Month Scrubber (isolated observation -> zero grid re-renders)

private struct TimelineMonthScrubberView: View {
    @Environment(\.piksColors) private var c
    let anchors: [TimelineMonthAnchor]
    var model: GalleryScrubberModel

    @State private var lastScrubbedAnchorId: String? = nil
    @State private var railHeight: CGFloat = 160

    private var displayedAnchors: [TimelineMonthAnchor] {
        guard anchors.count > 12 else { return anchors }
        let step = Double(anchors.count - 1) / 11.0
        return (0..<12).map { i in anchors[min(anchors.count - 1, Int((Double(i) * step).rounded()))] }
    }

    var body: some View {
        let shown = model.isVisible || model.isScrubbing
        let activeYm = model.activeMonthYm ?? anchors.first?.ym

        HStack(alignment: .center, spacing: 10) {
            // Finger-tracking floating date pill while scrubbing
            if model.isScrubbing, let label = model.scrubLabel {
                let yOffset = (model.scrubFingerFraction - 0.5) * max(40, railHeight - 28)
                Text(label)
                    .font(.piks(12.5, weight: .bold))
                    .foregroundStyle(.white)
                    .padding(.horizontal, 12)
                    .padding(.vertical, 6)
                    .background(c.accent)
                    .clipShape(Capsule())
                    .shadow(color: .black.opacity(0.24), radius: 8, y: 3)
                    .offset(y: yOffset)
                    .transition(.opacity.combined(with: .scale(scale: 0.92, anchor: .trailing)))
            }

            // Compact, content-hugging frosted capsule rail
            VStack(spacing: 3) {
                ForEach(displayedAnchors) { anchor in
                    let isCurrent = anchor.ym == activeYm
                    Button {
                        PiksHaptics.tick()
                        model.revealBriefly()
                        model.onJumpToMonth?(anchor, true)
                    } label: {
                        Text(anchor.shortLabel)
                            .font(.piks(isCurrent ? 9.5 : 9, weight: isCurrent ? .bold : .medium))
                            .foregroundStyle(isCurrent ? c.accent : c.muted)
                            .padding(.horizontal, 5)
                            .padding(.vertical, 2.5)
                            .background(
                                Capsule()
                                    .fill(isCurrent ? c.accentSoft : Color.clear)
                            )
                    }
                    .buttonStyle(.plain)
                }
            }
            .padding(.horizontal, 4)
            .padding(.vertical, 7)
            .background(
                Capsule()
                    .fill(.ultraThinMaterial)
                    .overlay(Capsule().fill(c.surface.opacity(0.68)))
            )
            .overlay(Capsule().stroke(c.borderStrong.opacity(0.65), lineWidth: 0.75))
            .shadow(color: .black.opacity(c.isDark ? 0.32 : 0.12), radius: 8, y: 2)
            .background(
                GeometryReader { g in
                    Color.clear
                        .onAppear { railHeight = max(40, g.size.height) }
                        .onChange(of: g.size.height) { _, h in railHeight = max(40, h) }
                }
            )
            .contentShape(Rectangle().inset(by: -12))
            .gesture(
                DragGesture(minimumDistance: 4)
                    .onChanged { val in
                        guard !anchors.isEmpty else { return }
                        model.cancelTimers()
                        model.isVisible = true
                        model.isScrubbing = true
                        let frac = min(1, max(0, val.location.y / max(1, railHeight)))
                        model.scrubFingerFraction = frac
                        let idx = min(anchors.count - 1, max(0, Int(frac * CGFloat(anchors.count))))
                        let target = anchors[idx]
                        model.scrubLabel = target.fullLabel
                        if lastScrubbedAnchorId != target.id {
                            lastScrubbedAnchorId = target.id
                            PiksHaptics.tick()
                            model.onJumpToMonth?(target, false)
                        }
                    }
                    .onEnded { _ in
                        lastScrubbedAnchorId = nil
                        model.isScrubbing = false
                        model.scrubLabel = nil
                        model.revealBriefly()
                    }
            )
        }
        .padding(.trailing, 6)
        .opacity(shown ? 1 : 0)
        .scaleEffect(shown ? 1 : 0.94, anchor: .trailing)
        .allowsHitTesting(shown)
        .animation(.easeOut(duration: shown ? 0.14 : 0.24), value: shown)
        .animation(.easeOut(duration: 0.12), value: model.isScrubbing)
    }
}
