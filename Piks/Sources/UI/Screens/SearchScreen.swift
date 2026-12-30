import SwiftUI
import PiksCore

/// Dedicated AI-powered Search tab (separated Liquid Glass Search button on iOS 26+).
/// Clean, uncluttered discovery home with one-line quick filters, compact suggestion strip,
/// recent searches, top tags, matching albums, and a relevance-ranked results grid.
public struct SearchScreen: View {
    @Environment(\.piksColors) private var c
    @Bindable var vm: PiksViewModel

    @State private var gridWidth: CGFloat = 0

    private let aiSuggestions: [(query: String, icon: String)] = [
        ("Sunset", "sun.horizon.fill"),
        ("QR code", "qrcode"),
        ("Receipt", "doc.text.fill"),
        ("Beach", "water.waves"),
        ("Food", "fork.knife"),
        ("Car", "car.fill"),
        ("Cat", "pawprint.fill"),
        ("Document", "doc.viewfinder"),
    ]

    private var trimmedQuery: String {
        vm.searchQuery.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    private var results: [MediaItem] {
        vm.displayedItems
    }

    private var columns: [GridItem] {
        let base = min(4, max(3, vm.settings.gridDensity.columns))
        let count = PiksAdaptiveGrid.columns(base: base, width: gridWidth)
        return Array(repeating: GridItem(.flexible(), spacing: 4), count: count)
    }

    public var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                if trimmedQuery.isEmpty && vm.typeFilter == "all" {
                    discoveryContent
                } else {
                    resultsContent
                }
            }
            .padding(.horizontal, 14)
            .padding(.vertical, 12)
        }
        .background(c.canvas)
        .onGeometryChange(for: CGFloat.self) { $0.size.width } action: { gridWidth = $0 }
    }

    // MARK: - Discovery Home (Empty Query)

    private var discoveryContent: some View {
        VStack(alignment: .leading, spacing: 18) {
            // Single-line Quick Filters (no wrapping; no redundant Encrypted filter)
            HStack(spacing: 8) {
                quickFilterChip(title: "Photos", icon: "photo") {
                    vm.setTypeFilter("photo")
                }
                quickFilterChip(title: "Videos", icon: "video") {
                    vm.setTypeFilter("video")
                }
                quickFilterChip(title: "Favorites", icon: "heart.fill", tint: Color(hex: 0xF43F5E)) {
                    vm.navigate(to: .favorites)
                }
            }

            // Named People circular portrait strip (shows each person's chosen cover photo)
            if !vm.namedPeople.isEmpty {
                VStack(alignment: .leading, spacing: 8) {
                    Text("People")
                        .font(.piks(13, weight: .bold))
                        .foregroundStyle(c.muted)

                    ScrollView(.horizontal, showsIndicators: false) {
                        HStack(spacing: 12) {
                            ForEach(vm.namedPeople.prefix(15)) { person in
                                Button {
                                    PiksHaptics.tap()
                                    vm.setSearchQuery(person.name)
                                    vm.triggerImmediateSmartSearch()
                                } label: {
                                    VStack(spacing: 5) {
                                        if let img = UIImage(contentsOfFile: person.cropPath) {
                                            Image(uiImage: img)
                                                .resizable()
                                                .scaledToFill()
                                                .frame(width: 54, height: 54)
                                                .clipShape(Circle())
                                                .overlay(Circle().stroke(c.borderStrong, lineWidth: 1.5))
                                        } else {
                                            Circle()
                                                .fill(c.surfaceSubtle)
                                                .frame(width: 54, height: 54)
                                                .overlay {
                                                    Image(systemName: "person.fill")
                                                        .font(.piks(20))
                                                        .foregroundStyle(c.subtle)
                                                }
                                        }
                                        Text(person.name)
                                            .font(.piks(11.5, weight: .semibold))
                                            .foregroundStyle(c.ink)
                                            .lineLimit(1)
                                            .frame(width: 62)
                                    }
                                }
                                .buttonStyle(.plain)
                            }
                        }
                    }
                }
            }

            // Compact single-line horizontal AI suggestion strip
            if vm.settings.smartSearchEnabled {
                VStack(alignment: .leading, spacing: 8) {
                    HStack(spacing: 5) {
                        Image(systemName: "sparkles")
                            .font(.piks(12.5, weight: .semibold))
                            .foregroundStyle(c.accent)
                        Text("Try Searching")
                            .font(.piks(13, weight: .bold))
                            .foregroundStyle(c.muted)
                    }

                    ScrollView(.horizontal, showsIndicators: false) {
                        HStack(spacing: 8) {
                            ForEach(aiSuggestions, id: \.query) { suggestion in
                                Button {
                                    PiksHaptics.tap()
                                    vm.setSearchQuery(suggestion.query)
                                    vm.triggerImmediateSmartSearch()
                                } label: {
                                    HStack(spacing: 5) {
                                        Image(systemName: suggestion.icon)
                                            .font(.piks(12, weight: .semibold))
                                            .foregroundStyle(c.accent)
                                        Text(suggestion.query)
                                            .font(.piks(12.5, weight: .medium))
                                            .foregroundStyle(c.ink)
                                            .lineLimit(1)
                                    }
                                    .padding(.horizontal, 11)
                                    .padding(.vertical, 7)
                                    .background(c.surface)
                                    .clipShape(Capsule())
                                    .overlay(Capsule().stroke(c.border, lineWidth: 1))
                                }
                                .buttonStyle(.plain)
                            }
                        }
                    }
                }
            }

            // Recent Searches
            if !vm.settings.recentSearches.isEmpty {
                VStack(alignment: .leading, spacing: 10) {
                    HStack {
                        Text("Recent Searches")
                            .font(.piks(13.5, weight: .bold))
                            .foregroundStyle(c.muted)
                        Spacer()
                        Button("Clear") {
                            PiksHaptics.tap()
                            vm.settings.clearRecentSearches()
                        }
                        .font(.piks(12.5, weight: .semibold))
                        .foregroundStyle(c.accent)
                    }

                    VStack(spacing: 0) {
                        ForEach(Array(vm.settings.recentSearches.enumerated()), id: \.element) { idx, q in
                            if idx > 0 {
                                Rectangle().fill(c.border).frame(height: 1).padding(.leading, 40)
                            }
                            HStack(spacing: 10) {
                                Button {
                                    PiksHaptics.tap()
                                    vm.setSearchQuery(q)
                                    vm.triggerImmediateSmartSearch()
                                } label: {
                                    HStack(spacing: 10) {
                                        Image(systemName: "clock.arrow.circlepath")
                                            .font(.piks(14))
                                            .foregroundStyle(c.subtle)
                                        Text(q)
                                            .font(.piks(14, weight: .medium))
                                            .foregroundStyle(c.ink)
                                            .lineLimit(1)
                                        Spacer()
                                    }
                                    .contentShape(Rectangle())
                                }
                                .buttonStyle(.plain)

                                Button {
                                    PiksHaptics.tick()
                                    vm.settings.removeRecentSearch(q)
                                } label: {
                                    Image(systemName: "xmark.circle.fill")
                                        .font(.piks(15))
                                        .foregroundStyle(c.subtle)
                                }
                                .buttonStyle(.plain)
                            }
                            .padding(.horizontal, 12)
                            .padding(.vertical, 10)
                        }
                    }
                    .background(c.surface)
                    .clipShape(RoundedRectangle(cornerRadius: 12))
                    .overlay(RoundedRectangle(cornerRadius: 12).stroke(c.border, lineWidth: 1))
                }
            }

            // Top Tags
            if !vm.topTags.isEmpty {
                VStack(alignment: .leading, spacing: 10) {
                    Text("Top Tags")
                        .font(.piks(13.5, weight: .bold))
                        .foregroundStyle(c.muted)

                    ScrollView(.horizontal, showsIndicators: false) {
                        HStack(spacing: 8) {
                            ForEach(vm.topTags.prefix(12), id: \.self) { tag in
                                Button {
                                    PiksHaptics.tap()
                                    vm.setSearchQuery(tag)
                                } label: {
                                    Text("#\(tag)")
                                        .font(.piks(13, weight: .semibold))
                                        .foregroundStyle(c.accentInk)
                                        .padding(.horizontal, 12)
                                        .padding(.vertical, 7)
                                        .background(c.accentSoft)
                                        .clipShape(Capsule())
                                }
                                .buttonStyle(.plain)
                            }
                        }
                    }
                }
            }
        }
    }

    private func quickFilterChip(
        title: String,
        icon: String,
        tint: Color? = nil,
        action: @escaping () -> Void
    ) -> some View {
        Button {
            PiksHaptics.tap()
            action()
        } label: {
            HStack(spacing: 5) {
                Image(systemName: icon)
                    .font(.piks(12.5, weight: .semibold))
                    .foregroundStyle(tint ?? c.accent)
                Text(title)
                    .font(.piks(13, weight: .semibold))
                    .foregroundStyle(c.ink)
                    .lineLimit(1)
                    .minimumScaleFactor(0.85)
            }
            .frame(maxWidth: .infinity)
            .padding(.horizontal, 10)
            .padding(.vertical, 9)
            .background(c.surface)
            .clipShape(Capsule())
            .overlay(Capsule().stroke(c.border, lineWidth: 1))
        }
        .buttonStyle(.plain)
    }

    // MARK: - Search Results View

    private var resultsContent: some View {
        VStack(alignment: .leading, spacing: 14) {
            // Active filter chips + AI match badge
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 8) {
                    typeFilterPill("All", active: vm.typeFilter == "all") { vm.setTypeFilter("all") }
                    typeFilterPill("Photos", active: vm.typeFilter == "photo") { vm.setTypeFilter("photo") }
                    typeFilterPill("Videos", active: vm.typeFilter == "video") { vm.setTypeFilter("video") }
                    if !vm.smartSearchHits.isEmpty {
                        HStack(spacing: 4) {
                            Image(systemName: "sparkles").font(.piks(11.5, weight: .semibold))
                            Text("Smart · \(vm.smartSearchHits.count)")
                                .font(.piks(12, weight: .semibold))
                        }
                        .foregroundStyle(c.success)
                        .padding(.horizontal, 10)
                        .padding(.vertical, 6)
                        .background(c.successSoft)
                        .clipShape(Capsule())
                    }
                }
            }

            // Matching People horizontal strip (uses each person's custom cover photo)
            if !vm.matchingPeople.isEmpty {
                VStack(alignment: .leading, spacing: 8) {
                    Text("Matching People")
                        .font(.piks(13, weight: .bold))
                        .foregroundStyle(c.muted)
                    ScrollView(.horizontal, showsIndicators: false) {
                        HStack(spacing: 10) {
                            ForEach(vm.matchingPeople) { person in
                                Button {
                                    PiksHaptics.tap()
                                    vm.setSearchQuery(person.name)
                                } label: {
                                    HStack(spacing: 9) {
                                        if let img = UIImage(contentsOfFile: person.cropPath) {
                                            Image(uiImage: img)
                                                .resizable()
                                                .scaledToFill()
                                                .frame(width: 36, height: 36)
                                                .clipShape(Circle())
                                                .overlay(Circle().stroke(c.borderStrong, lineWidth: 1))
                                        }
                                        VStack(alignment: .leading, spacing: 1) {
                                            Text(person.name)
                                                .font(.piks(13, weight: .semibold))
                                                .foregroundStyle(c.ink)
                                                .lineLimit(1)
                                            Text("\(person.photoCount) \(person.photoCount == 1 ? "photo" : "photos")")
                                                .font(.piks(11.5))
                                                .foregroundStyle(c.muted)
                                        }
                                    }
                                    .padding(.horizontal, 10)
                                    .padding(.vertical, 7)
                                    .background(c.surface)
                                    .clipShape(Capsule())
                                    .overlay(Capsule().stroke(c.border, lineWidth: 1))
                                }
                                .buttonStyle(.plain)
                            }
                        }
                    }
                }
            }

            // Matching Albums horizontal strip
            if !vm.matchingAlbums.isEmpty {
                VStack(alignment: .leading, spacing: 8) {
                    Text("Matching Albums")
                        .font(.piks(13, weight: .bold))
                        .foregroundStyle(c.muted)
                    ScrollView(.horizontal, showsIndicators: false) {
                        HStack(spacing: 10) {
                            ForEach(vm.matchingAlbums) { alb in
                                Button {
                                    PiksHaptics.tap()
                                    vm.setSearchQuery("")
                                    vm.openAlbum(alb)
                                } label: {
                                    HStack(spacing: 8) {
                                        Image(systemName: "rectangle.stack.fill")
                                            .font(.piks(13))
                                            .foregroundStyle(c.accent)
                                        VStack(alignment: .leading, spacing: 1) {
                                            Text(alb.name)
                                                .font(.piks(13, weight: .semibold))
                                                .foregroundStyle(c.ink)
                                                .lineLimit(1)
                                            Text("\(alb.itemCount) items")
                                                .font(.piks(11.5))
                                                .foregroundStyle(c.muted)
                                        }
                                    }
                                    .padding(.horizontal, 12)
                                    .padding(.vertical, 8)
                                    .background(c.surface)
                                    .clipShape(RoundedRectangle(cornerRadius: 10))
                                    .overlay(RoundedRectangle(cornerRadius: 10).stroke(c.border, lineWidth: 1))
                                }
                                .buttonStyle(.plain)
                            }
                        }
                    }
                }
            }

            if vm.loadingMedia && results.isEmpty {
                HStack(spacing: 10) {
                    ProgressView().tint(c.accent)
                    Text("Searching your library…")
                        .font(.piks(13.5))
                        .foregroundStyle(c.muted)
                }
                .frame(maxWidth: .infinity)
                .padding(.vertical, 48)
            } else if results.isEmpty {
                VStack(spacing: 10) {
                    Image(systemName: "sparkle.magnifyingglass")
                        .font(.piks(36, weight: .light))
                        .foregroundStyle(c.subtle)
                    Text("No matches found")
                        .font(.piks(16, weight: .semibold))
                        .foregroundStyle(c.ink)
                    Text(
                        vm.settings.smartSearchEnabled
                            ? "Try another word, concept, or check Settings → Smart Private Search to ensure your library is indexed."
                            : "Try searching by filename, camera, tag, or enable Smart Private Search in Settings."
                    )
                    .font(.piks(13))
                    .foregroundStyle(c.muted)
                    .multilineTextAlignment(.center)
                    .padding(.horizontal, 16)
                }
                .frame(maxWidth: .infinity)
                .padding(.vertical, 48)
            } else {
                Text("\(results.count) \(results.count == 1 ? "result" : "results")")
                    .font(.piks(12.5, weight: .semibold))
                    .foregroundStyle(c.subtle)

                let cornerRadius: CGFloat = vm.settings.roundedGridCorners ? 8 : 0
                LazyVGrid(columns: columns, spacing: 4) {
                    ForEach(Array(results.enumerated()), id: \.element.id) { idx, item in
                        ZStack(alignment: .bottomTrailing) {
                            PiksMediaThumbView(
                                item: item,
                                prefetcher: vm.container.prefetcher,
                                vaultUnlocked: vm.vault.isUnlocked(),
                                maxPixelSize: 360
                            )
                            .aspectRatio(1, contentMode: .fill)
                            .clipped()
                            .clipShape(RoundedRectangle(cornerRadius: cornerRadius))

                            if item.isVideo {
                                HStack(spacing: 3) {
                                    Image(systemName: "play.fill").font(.piks(9, weight: .bold))
                                    if let dur = item.durationSec, dur > 0 {
                                        Text(FormatUtils.formatDuration(dur)).font(.piks(10.5, weight: .semibold))
                                    }
                                }
                                .foregroundStyle(.white)
                                .padding(.horizontal, 6)
                                .padding(.vertical, 3)
                                .background(Color.black.opacity(0.62))
                                .clipShape(Capsule())
                                .padding(5)
                            }
                        }
                        .contentShape(Rectangle())
                        .onTapGesture {
                            PiksHaptics.tick()
                            vm.customLightboxItems = results
                            vm.lightboxIndex = idx
                        }
                    }
                }
            }
        }
    }

    private func typeFilterPill(_ title: String, active: Bool, action: @escaping () -> Void) -> some View {
        Button {
            PiksHaptics.tick()
            action()
        } label: {
            Text(title)
                .font(.piks(12.5, weight: active ? .bold : .medium))
                .foregroundStyle(active ? .white : c.ink)
                .padding(.horizontal, 12)
                .padding(.vertical, 6)
                .background(active ? c.accent : c.surface)
                .clipShape(Capsule())
                .overlay(Capsule().stroke(active ? Color.clear : c.border, lineWidth: 1))
        }
        .buttonStyle(.plain)
    }
}
