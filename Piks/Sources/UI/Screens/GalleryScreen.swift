import SwiftUI
import PiksCore

private struct DayGroup: Identifiable {
    let id: String
    let date: Date
    let ym: String
    let title: String
    let monthLabel: String
    let items: [MediaItem]
}

private struct TimelineMonthAnchor: Identifiable, Equatable {
    let ym: String
    let shortLabel: String
    let fullLabel: String
    let dayGroupId: String
    var id: String { ym }
}

private struct GalleryTileFramesKey: PreferenceKey {
    static let defaultValue: [String: CGRect] = [:]
    static func reduce(value: inout [String: CGRect], nextValue: () -> [String: CGRect]) {
        value.merge(nextValue(), uniquingKeysWith: { _, new in new })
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

    // Live mid-pinch zoom tracking
    @State private var pinchLastStepScale: CGFloat = 1.0

    // Long-press + drag range selection & edge auto-scroll state
    @State private var tileFrames: [String: CGRect] = [:]
    @State private var scrollViewportHeight: CGFloat = 600
    @State private var dragAnchorIdx: Int? = nil
    @State private var dragLastIdx: Int? = nil
    @State private var dragBaseSelection: Set<String> = []
    @State private var dragSelecting: Bool = true
    @State private var dragAutoScrollDir: Int = 0 // -1 = up, 0 = none, 1 = down
    @State private var suppressTapUntil: Date = .distantPast

    // Auto-hiding Timeline Month Scrubber state
    @State private var scrubbingMonth: String? = nil
    @State private var lastScrubbedAnchorId: String? = nil
    @State private var visibleGroupIds: Set<String> = []
    @State private var scrubberVisible: Bool = false
    @State private var scrubberHideTask: Task<Void, Never>? = nil

    private var visibleItems: [MediaItem] {
        vm.displayedItems
    }

    private var dayGroups: [DayGroup] {
        var order: [String] = []
        var grouped: [String: (Date, [MediaItem])] = [:]
        let cal = Calendar.current

        for item in visibleItems {
            let day = FormatUtils.dayKey(fromIso: item.takenAt)
            let key = FormatUtils.formatDayKeyString(day)
            if grouped[key] == nil {
                order.append(key)
                grouped[key] = (day, [])
            }
            grouped[key]?.1.append(item)
        }
        return order.compactMap { k in
            guard let (date, list) = grouped[k] else { return nil }
            let comps = cal.dateComponents([.year, .month], from: date)
            let ym = String(format: "%04d-%02d", comps.year ?? 0, comps.month ?? 0)
            return DayGroup(
                id: k,
                date: date,
                ym: ym,
                title: FormatUtils.formatDayHeader(date),
                monthLabel: FormatUtils.formatMonthYear(date),
                items: list
            )
        }
    }

    private var monthAnchors: [TimelineMonthAnchor] {
        let cal = Calendar.current
        let shortMonths = cal.shortMonthSymbols
        var seen = Set<String>()
        var anchors: [TimelineMonthAnchor] = []
        for group in dayGroups {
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
                dayGroupId: group.id
            ))
        }
        return anchors
    }

    private var activeMonthYm: String? {
        if let firstVisible = dayGroups.first(where: { visibleGroupIds.contains($0.id) }) {
            return firstVisible.ym
        }
        return monthAnchors.first?.ym
    }

    private var columns: [GridItem] {
        let count = vm.settings.gridDensity.columns
        let spacing = vm.settings.gridSpacing.points
        return Array(repeating: GridItem(.flexible(), spacing: spacing), count: count)
    }

    public var body: some View {
        ZStack(alignment: .bottom) {
            ScrollViewReader { proxy in
                ZStack(alignment: .trailing) {
                    ScrollView {
                        LazyVStack(alignment: .leading, spacing: 0, pinnedViews: [.sectionHeaders]) {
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
                                ForEach(dayGroups) { group in
                                    Section {
                                        LazyVGrid(columns: columns, spacing: vm.settings.gridSpacing.points) {
                                            ForEach(group.items) { item in
                                                mediaTile(item)
                                                    .id("tile_\(item.id)")
                                                    .onAppear {
                                                        if item.id == vm.items.last?.id && vm.nextCursor != nil {
                                                            Task { await vm.loadMedia(reset: false) }
                                                        }
                                                    }
                                            }
                                        }
                                        .padding(.horizontal, vm.settings.gridSpacing == .none ? 0 : 8)
                                        .padding(.bottom, 10)
                                        .animation(.spring(response: 0.34, dampingFraction: 0.92), value: vm.settings.gridDensity)
                                        .animation(.spring(response: 0.30, dampingFraction: 0.92), value: vm.settings.gridSpacing)
                                        .animation(.spring(response: 0.30, dampingFraction: 0.92), value: vm.settings.gridAspect)
                                        .animation(.easeInOut(duration: 0.2), value: vm.settings.roundedGridCorners)
                                    } header: {
                                        dayHeader(group)
                                            .onAppear {
                                                visibleGroupIds.insert(group.id)
                                                revealScrubberBriefly()
                                            }
                                            .onDisappear {
                                                visibleGroupIds.remove(group.id)
                                                revealScrubberBriefly()
                                            }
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

                            Spacer(minLength: vm.selectedIds.isEmpty ? 28 : 148)
                        }
                    }
                    .coordinateSpace(name: "galleryScroll")
                    .background(
                        GeometryReader { geo in
                            Color.clear
                                .onAppear { scrollViewportHeight = max(1, geo.size.height) }
                                .onChange(of: geo.size.height) { _, h in scrollViewportHeight = max(1, h) }
                        }
                    )
                    .onPreferenceChange(GalleryTileFramesKey.self) { frames in
                        tileFrames = frames
                    }
                    .refreshable {
                        vm.refreshing = true
                        await vm.loadMedia(reset: true)
                    }
                    .simultaneousGesture(
                        MagnificationGesture()
                            .onChanged { val in
                                let rel = val / max(0.01, pinchLastStepScale)
                                let currentCols = vm.settings.gridDensity.columns
                                if rel > 1.24 && currentCols > 2 {
                                    pinchLastStepScale = val
                                    PiksHaptics.tap()
                                    withAnimation(.spring(response: 0.34, dampingFraction: 0.92)) {
                                        vm.settings.setGridDensity(GridDensity.fromColumns(currentCols - 1))
                                    }
                                    Task { await vm.syncProfilePreferences() }
                                } else if rel < 0.78 && currentCols < 5 {
                                    pinchLastStepScale = val
                                    PiksHaptics.tap()
                                    withAnimation(.spring(response: 0.34, dampingFraction: 0.92)) {
                                        vm.settings.setGridDensity(GridDensity.fromColumns(currentCols + 1))
                                    }
                                    Task { await vm.syncProfilePreferences() }
                                }
                            }
                            .onEnded { _ in
                                pinchLastStepScale = 1.0
                            }
                    )
                    .task(id: dragAutoScrollDir) {
                        guard dragAutoScrollDir != 0 else { return }
                        while !Task.isCancelled && dragAutoScrollDir != 0 {
                            guard let anchor = dragAnchorIdx else { break }
                            let items = visibleItems
                            guard !items.isEmpty else { break }
                            let cur = dragLastIdx ?? anchor
                            let step = max(1, vm.settings.gridDensity.columns)
                            let nextIdx = min(items.count - 1, max(0, cur + dragAutoScrollDir * step))
                            if nextIdx != cur {
                                dragLastIdx = nextIdx
                                applyDragRangeSelection(anchor: anchor, current: nextIdx, items: items)
                                withAnimation(.linear(duration: 0.14)) {
                                    proxy.scrollTo("tile_\(items[nextIdx].id)", anchor: dragAutoScrollDir > 0 ? .bottom : .top)
                                }
                            }
                            try? await Task.sleep(nanoseconds: 145_000_000)
                        }
                    }

                    // Auto-hiding Right-Edge Timeline Month Scrubber Capsule (matches Android TimelineScrubberOverlay)
                    if monthAnchors.count >= 2 && vm.selectedIds.isEmpty {
                        monthScrubber(proxy: proxy)
                    }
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
        .onDisappear {
            scrubberHideTask?.cancel()
            dragAutoScrollDir = 0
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
        .padding(.vertical, 8)
        .background(c.canvas.opacity(0.95))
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
            .background(
                GeometryReader { g in
                    Color.clear.preference(
                        key: GalleryTileFramesKey.self,
                        value: [item.id: g.frame(in: .named("galleryScroll"))]
                    )
                }
            )
            .contentShape(Rectangle())
            .onTapGesture {
                guard Date() >= suppressTapUntil else { return }
                if selectionMode {
                    PiksHaptics.tick()
                    vm.toggleSelection(item.id)
                } else if let idx = visibleItems.firstIndex(where: { $0.id == item.id }) {
                    vm.customLightboxItems = (visibleItems.count != vm.items.count) ? visibleItems : nil
                    vm.lightboxIndex = idx
                }
            }
            .gesture(
                LongPressGesture(minimumDuration: 0.35)
                    .sequenced(before: DragGesture(minimumDistance: 0, coordinateSpace: .named("galleryScroll")))
                    .onChanged { value in
                        switch value {
                        case .second(true, nil):
                            beginDragRangeSelect(itemId: item.id)
                        case .second(true, let drag?):
                            if dragAnchorIdx == nil {
                                beginDragRangeSelect(itemId: item.id)
                            }
                            updateDragRangeSelect(at: drag.location)
                        default:
                            break
                        }
                    }
                    .onEnded { _ in
                        endDragRangeSelect()
                    }
            )
    }

    private func beginDragRangeSelect(itemId: String) {
        let items = visibleItems
        guard let idx = items.firstIndex(where: { $0.id == itemId }) else { return }
        dragAnchorIdx = idx
        dragLastIdx = idx
        dragBaseSelection = vm.selectedIds
        dragSelecting = !dragBaseSelection.contains(itemId)
        suppressTapUntil = Date().addingTimeInterval(0.45)
        PiksHaptics.medium()
        if dragSelecting {
            vm.selectedIds = dragBaseSelection.union([itemId])
        } else {
            vm.selectedIds = dragBaseSelection.subtracting([itemId])
        }
    }

    private func updateDragRangeSelect(at location: CGPoint) {
        guard let anchor = dragAnchorIdx else { return }
        suppressTapUntil = Date().addingTimeInterval(0.45)

        // Edge auto-scroll detection
        let topEdge: CGFloat = 76
        let bottomEdge: CGFloat = max(topEdge + 40, scrollViewportHeight - 88)
        if location.y < topEdge {
            dragAutoScrollDir = -1
        } else if location.y > bottomEdge {
            dragAutoScrollDir = 1
        } else {
            dragAutoScrollDir = 0
        }

        let items = visibleItems
        guard let curIdx = hitTestMediaIndex(at: location, items: items), curIdx != dragLastIdx else { return }
        dragLastIdx = curIdx
        applyDragRangeSelection(anchor: anchor, current: curIdx, items: items)
    }

    private func applyDragRangeSelection(anchor: Int, current: Int, items: [MediaItem]) {
        guard !items.isEmpty else { return }
        let lo = max(0, min(anchor, current))
        let hi = min(items.count - 1, max(anchor, current))
        let rangeIds = Set(items[lo...hi].map(\.id))
        PiksHaptics.tick()
        vm.selectedIds = dragSelecting
            ? dragBaseSelection.union(rangeIds)
            : dragBaseSelection.subtracting(rangeIds)
    }

    private func endDragRangeSelect() {
        dragAnchorIdx = nil
        dragLastIdx = nil
        dragAutoScrollDir = 0
        suppressTapUntil = Date().addingTimeInterval(0.35)
    }

    private func hitTestMediaIndex(at point: CGPoint, items: [MediaItem]) -> Int? {
        if let exact = tileFrames.first(where: { $0.value.contains(point) }) {
            return items.firstIndex(where: { $0.id == exact.key })
        }
        // Fallback: nearest tile within 20pt (handles spacing gutters smoothly)
        var bestId: String? = nil
        var bestDistSq: CGFloat = 400
        for (id, rect) in tileFrames {
            let clampedX = min(max(point.x, rect.minX), rect.maxX)
            let clampedY = min(max(point.y, rect.minY), rect.maxY)
            let dx = point.x - clampedX
            let dy = point.y - clampedY
            let dSq = dx * dx + dy * dy
            if dSq < bestDistSq {
                bestDistSq = dSq
                bestId = id
            }
        }
        if let bestId {
            return items.firstIndex(where: { $0.id == bestId })
        }
        return nil
    }

    private func revealScrubberBriefly() {
        guard monthAnchors.count >= 2 else { return }
        scrubberHideTask?.cancel()
        if !scrubberVisible {
            withAnimation(.easeIn(duration: 0.12)) { scrubberVisible = true }
        }
        scrubberHideTask = Task {
            try? await Task.sleep(nanoseconds: 1_500_000_000)
            guard !Task.isCancelled, scrubbingMonth == nil else { return }
            await MainActor.run {
                withAnimation(.easeOut(duration: 0.20)) { scrubberVisible = false }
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

    // MARK: - Album Detail Header

    private func albumDetailHeader(_ album: AlbumSummary) -> some View {
        HStack(spacing: 10) {
            Button {
                vm.closeAlbumDetail()
            } label: {
                Image(systemName: "chevron.left")
                    .font(.system(size: 16, weight: .bold))
                    .foregroundStyle(c.ink)
                    .frame(width: 34, height: 34)
                    .background(c.surfaceSubtle)
                    .clipShape(Circle())
            }
            .buttonStyle(.plain)

            VStack(alignment: .leading, spacing: 2) {
                HStack(spacing: 6) {
                    Text(album.name)
                        .font(.piks(16, weight: .bold))
                        .foregroundStyle(c.ink)
                        .lineLimit(1)
                    if album.isSharedWithMe {
                        Text(album.canUpload ? "Can upload" : "View only")
                            .font(.piks(10, weight: .bold))
                            .foregroundStyle(c.accentInk)
                            .padding(.horizontal, 7)
                            .padding(.vertical, 2)
                            .background(c.accentSoft)
                            .clipShape(Capsule())
                    }
                }
                HStack(spacing: 6) {
                    Text("\(album.itemCount) item\(album.itemCount == 1 ? "" : "s")")
                        .font(.piks(12))
                        .foregroundStyle(c.muted)
                    if album.isSharedWithMe, let owner = album.ownerDisplayName ?? album.ownerUsername {
                        Text("· Shared by \(owner)")
                            .font(.piks(12))
                            .foregroundStyle(c.accent)
                            .lineLimit(1)
                    }
                }
            }

            Spacer()

            if !album.isSharedWithMe {
                Button {
                    vm.shareAlbumTarget = album
                } label: {
                    HStack(spacing: 4) {
                        Image(systemName: "person.2.fill").font(.system(size: 12, weight: .semibold))
                        Text(album.isShared ? "Shared" : "Share").font(.piks(12, weight: .semibold))
                    }
                    .foregroundStyle(album.isShared ? c.accentInk : c.ink)
                    .padding(.horizontal, 10)
                    .padding(.vertical, 7)
                    .background(album.isShared ? c.accentSoft : c.surfaceSubtle)
                    .clipShape(RoundedRectangle(cornerRadius: 8))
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
                        vm.showUploadSheet = true
                    } label: {
                        HStack(spacing: 4) {
                            Image(systemName: "icloud.and.arrow.up").font(.system(size: 12, weight: .semibold))
                            Text("Upload").font(.piks(12, weight: .semibold))
                        }
                        .foregroundStyle(c.accentInk)
                        .padding(.horizontal, 10)
                        .padding(.vertical, 7)
                        .background(c.accentSoft)
                        .clipShape(RoundedRectangle(cornerRadius: 8))
                    }
                    .buttonStyle(.plain)
                }
                Button("Leave") {
                    showLeaveSharedConfirm = true
                }
                .font(.piks(12.5, weight: .semibold))
                .foregroundStyle(c.danger)
            }
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 10)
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
                    }
                    dockAction(icon: "rectangle.stack.badge.plus", label: "Album") {
                        vm.albumPickerTargetIds = Array(vm.selectedIds)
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

    // MARK: - Right-Edge Auto-Hiding Timeline Month Scrubber (matches Android TimelineScrubberOverlay)

    private func monthScrubber(proxy: ScrollViewProxy) -> some View {
        let anchors = monthAnchors
        let displayedAnchors: [TimelineMonthAnchor] = {
            if anchors.count <= 14 { return anchors }
            let step = Double(anchors.count) / 14.0
            return (0..<14).map { i in anchors[min(anchors.count - 1, Int(Double(i) * step))] }
        }()
        let activeYm = activeMonthYm
        let isShown = scrubberVisible || scrubbingMonth != nil

        return GeometryReader { geo in
            let railHeight = max(120, geo.size.height * 0.62)
            HStack(spacing: 8) {
                Spacer()

                if let label = scrubbingMonth {
                    Text(label)
                        .font(.piks(12.5, weight: .bold))
                        .foregroundStyle(.white)
                        .padding(.horizontal, 12)
                        .padding(.vertical, 6)
                        .background(c.accent)
                        .clipShape(RoundedRectangle(cornerRadius: 8))
                        .shadow(color: .black.opacity(0.22), radius: 5, y: 2)
                        .transition(.opacity)
                }

                VStack(spacing: 0) {
                    ForEach(displayedAnchors) { anchor in
                        let isCurrent = anchor.ym == activeYm
                        Button {
                            PiksHaptics.tick()
                            revealScrubberBriefly()
                            withAnimation(.easeInOut(duration: 0.22)) {
                                proxy.scrollTo(anchor.dayGroupId, anchor: .top)
                            }
                        } label: {
                            Text(anchor.shortLabel)
                                .font(.piks(9, weight: isCurrent ? .bold : .medium))
                                .foregroundStyle(isCurrent ? c.accent : c.subtle)
                                .padding(.horizontal, 4)
                                .padding(.vertical, 2)
                                .frame(maxHeight: .infinity)
                                .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                    }
                }
                .padding(.horizontal, 3)
                .padding(.vertical, 6)
                .frame(height: railHeight)
                .background(c.surface.opacity(0.88))
                .clipShape(Capsule())
                .overlay(Capsule().stroke(c.border, lineWidth: 1))
                .opacity(isShown ? 1 : 0.01)
                .animation(.easeInOut(duration: 0.16), value: isShown)
                .padding(.trailing, 3)
                .contentShape(Rectangle().inset(by: -12))
                .gesture(
                    DragGesture(minimumDistance: 0)
                        .onChanged { val in
                            guard !anchors.isEmpty else { return }
                            scrubberHideTask?.cancel()
                            scrubberVisible = true
                            let frac = min(1, max(0, val.location.y / max(1, railHeight)))
                            let idx = min(anchors.count - 1, max(0, Int(frac * CGFloat(anchors.count))))
                            let target = anchors[idx]
                            if lastScrubbedAnchorId != target.id {
                                lastScrubbedAnchorId = target.id
                                PiksHaptics.tick()
                                proxy.scrollTo(target.dayGroupId, anchor: .top)
                            }
                            scrubbingMonth = target.fullLabel
                        }
                        .onEnded { _ in
                            lastScrubbedAnchorId = nil
                            scrubbingMonth = nil
                            revealScrubberBriefly()
                        }
                )
            }
            .frame(maxHeight: .infinity)
        }
    }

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
            ScrollView {
                VStack(alignment: .leading, spacing: 16) {
                    PiksCard {
                        Text("Media Type")
                            .font(.piks(14, weight: .bold))
                            .foregroundStyle(c.ink)
                        Picker("Type", selection: Binding(
                            get: { vm.typeFilter },
                            set: { vm.setTypeFilter($0) }
                        )) {
                            Text("All").tag("all")
                            Text("Photos").tag("photo")
                            Text("Videos").tag("video")
                        }
                        .pickerStyle(.segmented)
                    }

                    PiksCard {
                        Text("Encryption")
                            .font(.piks(14, weight: .bold))
                            .foregroundStyle(c.ink)
                        Picker("Privacy", selection: Binding(
                            get: { vm.encFilter },
                            set: { vm.setEncFilter($0) }
                        )) {
                            Text("All").tag("all")
                            Text("Encrypted").tag("true")
                            Text("Standard").tag("false")
                        }
                        .pickerStyle(.segmented)
                    }

                    PiksCard {
                        Toggle("Filter by Date Range", isOn: $useDateRange)
                            .font(.piks(14, weight: .bold))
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
                                .font(.piks(13.5))
                                .onChange(of: fromDate) { _, _ in applyDates() }
                            DatePicker("To", selection: $toDate, displayedComponents: .date)
                                .font(.piks(13.5))
                                .onChange(of: toDate) { _, _ in applyDates() }
                        }
                    }

                    if vm.activeFilterCount > 0 {
                        PiksSecondaryButton(title: "Reset All Filters", icon: "arrow.counterclockwise") {
                            useDateRange = false
                            vm.resetFilters()
                        }
                    }
                }
                .padding(14)
            }
            .background(c.canvas)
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
