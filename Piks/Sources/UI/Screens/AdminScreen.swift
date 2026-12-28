import SwiftUI
import Charts
import PiksCore

private enum AdminUserFilter: String, CaseIterable {
    case all = "All"
    case active = "Active"
    case admins = "Admins"
    case vault = "Vault"
    case disabled = "Disabled"
}

private enum AdminUserSort: String, CaseIterable {
    case storage = "Storage"
    case media = "Media"
    case lastActive = "Last active"
    case name = "Name"
    case newest = "Newest"
}

private let ADMIN_POLICY_QUOTA_PRESETS_GB = [0, 10, 25, 50, 100]
private let ADMIN_USER_QUOTA_PRESETS_GB = [0, 5, 25, 50, 100, 250]
private let ADMIN_TRASH_PRESETS_DAYS = [7, 14, 30, 60, 90]
private let ADMIN_VIDEO_COLOR = Color(hex: 0x06B6D4)
private let ADMIN_USER_PALETTE: [Color] = [
    Color(hex: 0x448AFF),
    Color(hex: 0x06B6D4),
    Color(hex: 0x10B981),
    Color(hex: 0xF59E0B),
    Color(hex: 0x8B5CF6),
    Color(hex: 0xF43F5E),
]

/// Portrait-friendly Administrator Dashboard matching Android's AdminScreen 1:1.
public struct AdminScreen: View {
    @Environment(\.piksColors) private var c
    @Bindable var vm: PiksViewModel

    @State private var chartRangeDays: Int = 14
    @State private var chartMetric: String = "count" // "count" | "bytes"
    @State private var selectedChartIndex: Int? = nil

    @State private var userQuery = ""
    @State private var userFilter: AdminUserFilter = .all
    @State private var userSort: AdminUserSort = .storage

    @State private var showCreateUser = false
    @State private var managingUser: AdminUserSummary? = nil

    // Policy form
    @State private var allowRegistration = false
    @State private var requireEncryption = true
    @State private var defaultQuotaGb = ""
    @State private var trashRetentionDays = ""
    @State private var savingPolicies = false

    private var filteredUsers: [AdminUserSummary] {
        let q = userQuery.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        let filtered = vm.adminUsers.filter { u in
            let matchesFilter: Bool = switch userFilter {
            case .all: true
            case .active: !u.isDisabled
            case .admins: u.role == "admin"
            case .vault: u.hasVault
            case .disabled: u.isDisabled
            }
            guard matchesFilter else { return false }
            if q.isEmpty { return true }
            return u.username.lowercased().contains(q) || u.displayName.lowercased().contains(q)
        }
        switch userSort {
        case .storage: return filtered.sorted { $0.usedBytes > $1.usedBytes }
        case .media: return filtered.sorted { $0.mediaCount > $1.mediaCount }
        case .lastActive: return filtered.sorted { ($0.lastActiveAt ?? "") > ($1.lastActiveAt ?? "") }
        case .name: return filtered.sorted { $0.displayName.lowercased() < $1.displayName.lowercased() }
        case .newest: return filtered.sorted { $0.createdAt > $1.createdAt }
        }
    }

    public var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 14) {
                HStack {
                    VStack(alignment: .leading, spacing: 2) {
                        Text("Administration")
                            .font(.piks(22, weight: .bold))
                            .foregroundStyle(c.ink)
                        Text("Analytics, storage health, policies & accounts")
                            .font(.piks(12))
                            .foregroundStyle(c.muted)
                    }
                    Spacer()
                    Button {
                        PiksHaptics.tap()
                        Task { await vm.loadAdminDashboard() }
                    } label: {
                        Image(systemName: "arrow.clockwise")
                            .font(.system(size: 14, weight: .semibold))
                            .foregroundStyle(c.ink)
                            .frame(width: 34, height: 34)
                            .background(c.surfaceSubtle)
                            .clipShape(Circle())
                    }
                    .buttonStyle(.plain)
                }

                if vm.adminLoading && vm.adminOverview == nil {
                    ProgressView().frame(maxWidth: .infinity).padding(.vertical, 48)
                } else {
                    if let ov = vm.adminOverview {
                        kpiGrid(ov.totals)
                        uploadActivityChartCard(ov.uploadTimeline)
                        libraryCompositionCard(ov.totals)
                        storageByUserCard
                        runtimeAndStorageCard(ov.system)
                    }
                    systemPoliciesCard
                    usersManagementCard
                }
            }
            .padding(14)
        }
        .background(c.canvas)
        .onChange(of: vm.adminSettings) { _, st in
            syncPolicyInputs(st)
        }
        .onAppear {
            syncPolicyInputs(vm.adminSettings)
        }
        .sheet(isPresented: $showCreateUser) {
            AdminCreateUserSheet(vm: vm)
        }
        .sheet(item: $managingUser) { target in
            AdminManageUserSheet(vm: vm, targetUser: target)
        }
    }

    private func syncPolicyInputs(_ st: SystemSettings?) {
        guard let st else { return }
        allowRegistration = st.allowRegistration
        requireEncryption = st.requireEncryption
        defaultQuotaGb = st.defaultUserQuotaBytes > 0
            ? String(format: "%.0f", Double(st.defaultUserQuotaBytes) / 1_073_741_824.0)
            : "0"
        trashRetentionDays = String(st.trashRetentionDays)
    }

    // MARK: - KPI Cards

    private func kpiGrid(_ t: AdminOverviewTotals) -> some View {
        LazyVGrid(columns: [GridItem(.flexible(), spacing: 10), GridItem(.flexible(), spacing: 10)], spacing: 10) {
            kpiCard("Users", "\(t.activeUsers)/\(t.users)", sub: "\(t.vaultUsers) with Vault", tint: c.accent)
            kpiCard("Library", "\(t.mediaCount)", sub: "\(t.photoCount) photos · \(t.videoCount) videos", tint: c.success)
            kpiCard("Storage Used", FormatUtils.formatBytes(t.usedBytes), sub: "Trash: \(FormatUtils.formatBytes(t.trashBytes))", tint: c.warning)
            kpiCard("Sessions", "\(t.activeSessions)", sub: "\(t.albumCount) albums · \(t.publicLinkCount) links", tint: c.accentInk)
        }
    }

    private func kpiCard(_ title: String, _ value: String, sub: String, tint: Color) -> some View {
        PiksCard {
            Text(title).font(.piks(12, weight: .semibold)).foregroundStyle(c.muted)
            Text(value).font(.piks(22, weight: .bold)).foregroundStyle(tint)
            Text(sub).font(.piks(11)).foregroundStyle(c.subtle).lineLimit(1)
        }
    }

    // MARK: - Interactive 14D / 30D Upload Activity Chart (Items vs Volume + Tap-to-Inspect)

    private func uploadActivityChartCard(_ timeline: [AdminUploadTimelinePoint]) -> some View {
        let sliced = Array(timeline.suffix(chartRangeDays))
        let totalCount = sliced.reduce(0) { $0 + $1.count }
        let totalPhotos = sliced.reduce(0) { $0 + $1.photos }
        let totalVideos = sliced.reduce(0) { $0 + $1.videos }
        let totalBytes = sliced.reduce(Int64(0)) { $0 + $1.bytes }
        let maxVal: Int64 = max(1, sliced.map { chartMetric == "count" ? Int64($0.count) : $0.bytes }.max() ?? 1)
        let selectedPoint: AdminUploadTimelinePoint? = selectedChartIndex.flatMap { idx in
            idx >= 0 && idx < sliced.count ? sliced[idx] : nil
        }

        return PiksCard {
            VStack(alignment: .leading, spacing: 2) {
                Text("Upload Activity")
                    .font(.piks(15, weight: .bold))
                    .foregroundStyle(c.ink)
                Text("\(totalCount) items (\(totalPhotos) photos · \(totalVideos) videos) · \(FormatUtils.formatBytes(totalBytes))")
                    .font(.piks(11.5))
                    .foregroundStyle(c.muted)
                    .lineLimit(1)
            }

            HStack(spacing: 8) {
                PiksSegmentedBar(
                    options: [("count", "Items"), ("bytes", "Volume")],
                    selected: chartMetric
                ) { next in
                    chartMetric = next
                }
                .frame(maxWidth: .infinity)

                PiksSegmentedBar(
                    options: [(14, "14D"), (30, "30D")],
                    selected: chartRangeDays
                ) { days in
                    chartRangeDays = days
                    selectedChartIndex = nil
                }
                .frame(width: 112)
            }

            if sliced.isEmpty {
                Text("No upload activity yet.").font(.piks(12.5)).foregroundStyle(c.muted).padding(.vertical, 16)
            } else {
                if let pt = selectedPoint {
                    HStack {
                        Text("\(formatShortDate(pt.date)): \(pt.count) uploads (\(pt.photos)p · \(pt.videos)v)")
                            .font(.piks(11.5, weight: .semibold))
                            .foregroundStyle(c.accentInk)
                            .lineLimit(1)
                        Spacer()
                        Text(FormatUtils.formatBytes(pt.bytes))
                            .font(.piks(11.5, weight: .semibold))
                            .foregroundStyle(c.accentInk)
                    }
                    .padding(.horizontal, 10)
                    .padding(.vertical, 6)
                    .background(c.accentSoft)
                    .clipShape(RoundedRectangle(cornerRadius: 6))
                } else {
                    HStack(spacing: 12) {
                        legendDot(color: c.accent, label: "Photos")
                        legendDot(color: ADMIN_VIDEO_COLOR, label: "Videos")
                        Spacer()
                        Text("Tap a bar for details")
                            .font(.piks(11))
                            .foregroundStyle(c.subtle)
                    }
                }

                // Interactive tap-to-inspect stacked bar chart
                GeometryReader { geo in
                    let barSpacing: CGFloat = chartRangeDays == 14 ? 5 : 2
                    HStack(alignment: .bottom, spacing: barSpacing) {
                        ForEach(Array(sliced.enumerated()), id: \.offset) { idx, pt in
                            let val = chartMetric == "count" ? Int64(pt.count) : pt.bytes
                            let frac: CGFloat = val > 0 ? min(1, max(0.08, CGFloat(Double(val) / Double(maxVal)))) : 0.03
                            let videoRatio: CGFloat = pt.count > 0 ? CGFloat(pt.videos) / CGFloat(pt.count) : 0
                            let isSelected = selectedChartIndex == idx
                            let barH = max(3, geo.size.height * frac)

                            Button {
                                PiksHaptics.tick()
                                selectedChartIndex = isSelected ? nil : idx
                            } label: {
                                VStack(spacing: 0) {
                                    Spacer(minLength: 0)
                                    if val == 0 {
                                        RoundedRectangle(cornerRadius: 2)
                                            .fill(c.border)
                                            .frame(height: 3)
                                    } else {
                                        VStack(spacing: 0) {
                                            if videoRatio > 0 {
                                                Rectangle()
                                                    .fill(ADMIN_VIDEO_COLOR)
                                                    .frame(height: barH * videoRatio)
                                            }
                                            if videoRatio < 1 {
                                                Rectangle()
                                                    .fill(c.accent)
                                                    .frame(height: barH * (1 - videoRatio))
                                            }
                                        }
                                        .clipShape(RoundedRectangle(cornerRadius: 3))
                                        .overlay(
                                            RoundedRectangle(cornerRadius: 3)
                                                .stroke(isSelected ? c.ink : Color.clear, lineWidth: 1.5)
                                        )
                                    }
                                }
                                .frame(maxWidth: .infinity, maxHeight: .infinity)
                                .contentShape(Rectangle())
                            }
                            .buttonStyle(.plain)
                        }
                    }
                }
                .frame(height: 118)
                .padding(.top, 4)

                HStack {
                    if let first = sliced.first {
                        Text(formatShortDate(first.date)).font(.piks(10.5)).foregroundStyle(c.subtle)
                    }
                    Spacer()
                    if sliced.count >= 3 {
                        Text(formatShortDate(sliced[sliced.count / 2].date)).font(.piks(10.5)).foregroundStyle(c.subtle)
                    }
                    Spacer()
                    if let last = sliced.last {
                        Text(formatShortDate(last.date)).font(.piks(10.5)).foregroundStyle(c.subtle)
                    }
                }
            }
        }
    }

    // MARK: - Library Composition Donut & Breakdown

    private func libraryCompositionCard(_ t: AdminOverviewTotals) -> some View {
        PiksCard {
            Text("Library Composition")
                .font(.piks(15, weight: .bold))
                .foregroundStyle(c.ink)

            HStack(spacing: 16) {
                Chart {
                    SectorMark(angle: .value("Photos", max(0, t.photoCount)), innerRadius: .ratio(0.58), angularInset: 2)
                        .foregroundStyle(c.accent)
                    SectorMark(angle: .value("Videos", max(0, t.videoCount)), innerRadius: .ratio(0.58), angularInset: 2)
                        .foregroundStyle(ADMIN_VIDEO_COLOR)
                }
                .frame(width: 110, height: 110)

                VStack(alignment: .leading, spacing: 6) {
                    breakdownRow("Photos", "\(t.photoCount) (\(FormatUtils.formatBytes(t.photoBytes)))", color: c.accent)
                    breakdownRow("Videos", "\(t.videoCount) (\(FormatUtils.formatBytes(t.videoBytes)))", color: ADMIN_VIDEO_COLOR)
                    Divider().background(c.border)
                    breakdownRow("Encrypted", "\(t.encryptedCount) (\(FormatUtils.formatBytes(t.encryptedBytes)))", color: c.success)
                    breakdownRow("Storage Saver", "\(t.storageSaverCount) · Original: \(t.originalQualityCount)", color: c.muted)
                }
            }
        }
    }

    private func breakdownRow(_ label: String, _ value: String, color: Color) -> some View {
        HStack(spacing: 6) {
            Circle().fill(color).frame(width: 8, height: 8)
            Text(label).font(.piks(12, weight: .semibold)).foregroundStyle(c.ink)
            Spacer()
            Text(value).font(.piks(11.5)).foregroundStyle(c.muted)
        }
    }

    // MARK: - Clickable Storage by User

    private var storageByUserCard: some View {
        let sorted = Array(vm.adminUsers.sorted { $0.usedBytes > $1.usedBytes }.prefix(8))
        let maxBytes = max(1, sorted.map(\.usedBytes).max() ?? 1)
        return PiksCard {
            HStack {
                Text("Storage by User")
                    .font(.piks(15, weight: .bold))
                    .foregroundStyle(c.ink)
                Spacer()
                Text("Tap to manage")
                    .font(.piks(11))
                    .foregroundStyle(c.subtle)
            }

            ForEach(Array(sorted.enumerated()), id: \.element.id) { idx, u in
                let barColor = ADMIN_USER_PALETTE[idx % ADMIN_USER_PALETTE.count]
                Button {
                    PiksHaptics.tap()
                    managingUser = u
                } label: {
                    VStack(alignment: .leading, spacing: 4) {
                        HStack {
                            Text(u.displayName)
                                .font(.piks(12.5, weight: .semibold))
                                .foregroundStyle(c.ink)
                                .lineLimit(1)
                            Spacer()
                            Text("\(FormatUtils.formatBytes(u.usedBytes)) · \(u.mediaCount) items")
                                .font(.piks(11.5))
                                .foregroundStyle(c.muted)
                        }
                        GeometryReader { geo in
                            ZStack(alignment: .leading) {
                                Capsule().fill(c.surfaceSubtle)
                                Capsule().fill(barColor)
                                    .frame(width: max(4, geo.size.width * CGFloat(Double(u.usedBytes) / Double(maxBytes))))
                            }
                        }
                        .frame(height: 6)
                    }
                    .padding(.vertical, 2)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
            }
        }
    }

    // MARK: - Runtime & Storage Health (Disk Usage Progress Bar + Mini Boxes)

    private func runtimeAndStorageCard(_ sys: AdminSystemRuntime) -> some View {
        PiksCard {
            HStack {
                Text("Storage & Runtime")
                    .font(.piks(15, weight: .bold))
                    .foregroundStyle(c.ink)
                Spacer()
                if let st = vm.adminStorage {
                    HStack(spacing: 4) {
                        Image(systemName: st.ok ? "checkmark.circle.fill" : "exclamationmark.triangle.fill")
                            .font(.system(size: 12))
                        Text(st.ok ? "Connected" : "Error")
                            .font(.piks(11, weight: .bold))
                    }
                    .foregroundStyle(st.ok ? c.success : c.danger)
                    .padding(.horizontal, 8)
                    .padding(.vertical, 3)
                    .background(st.ok ? c.successSoft : c.dangerSoft)
                    .clipShape(RoundedRectangle(cornerRadius: 6))
                }
            }

            if let st = vm.adminStorage {
                Text("Driver: \(st.driver) · Target: \(st.target)")
                    .font(.piks(12))
                    .foregroundStyle(c.muted)

                if let total = st.totalBytes, total > 0, let free = st.freeBytes {
                    let used = st.usedBytes ?? max(0, total - free)
                    let usedFrac = min(1.0, max(0.0, Double(used) / Double(total)))
                    let usedPct = Int(usedFrac * 100.0)
                    VStack(alignment: .leading, spacing: 5) {
                        HStack {
                            Text("\(FormatUtils.formatBytes(used)) used (\(usedPct)%)")
                                .font(.piks(12, weight: .semibold))
                                .foregroundStyle(c.ink)
                            Spacer()
                            Text("\(FormatUtils.formatBytes(free)) free")
                                .font(.piks(11.5))
                                .foregroundStyle(c.subtle)
                        }
                        GeometryReader { geo in
                            ZStack(alignment: .leading) {
                                RoundedRectangle(cornerRadius: 3).fill(c.border)
                                RoundedRectangle(cornerRadius: 3)
                                    .fill(usedFrac > 0.9 ? c.danger : c.accent)
                                    .frame(width: geo.size.width * max(0.02, CGFloat(usedFrac)))
                            }
                        }
                        .frame(height: 6)
                    }
                }

                if st.pendingSyncCount > 0 || st.failedSyncCount > 0 {
                    HStack {
                        Text("Sync queue: \(st.pendingSyncCount) pending · \(st.failedSyncCount) failed")
                            .font(.piks(12, weight: .medium))
                            .foregroundStyle(st.failedSyncCount > 0 ? c.danger : c.warning)
                        Spacer()
                        if st.failedSyncCount > 0 {
                            Button("Retry Sync") {
                                PiksHaptics.tap()
                                Task { await vm.adminRetryStorageSync() }
                            }
                            .font(.piks(12, weight: .bold))
                            .foregroundStyle(c.accent)
                        }
                    }
                }
                if !st.ok && !st.message.isEmpty {
                    Text(st.message).font(.piks(12)).foregroundStyle(c.danger)
                }
            }

            HStack(spacing: 8) {
                miniRuntimeBox("SQLite DB", FormatUtils.formatBytes(sys.dbSizeBytes))
                miniRuntimeBox("Memory", FormatUtils.formatBytes(sys.memoryRssBytes))
                miniRuntimeBox("Uptime", formatUptime(sys.uptimeSeconds))
            }
        }
    }

    private func miniRuntimeBox(_ title: String, _ value: String) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(title).font(.piks(10.5)).foregroundStyle(c.subtle)
            Text(value).font(.piks(12.5, weight: .semibold)).foregroundStyle(c.ink).lineLimit(1)
        }
        .padding(9)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(c.surfaceSubtle)
        .clipShape(RoundedRectangle(cornerRadius: 8))
    }

    // MARK: - System Policies with Quota & Retention Preset Chips

    private var systemPoliciesCard: some View {
        PiksCard {
            Text("System Policies")
                .font(.piks(15, weight: .bold))
                .foregroundStyle(c.ink)

            Toggle("Allow public self-registration", isOn: $allowRegistration)
                .font(.piks(13.5))
                .tint(c.accent)

            Toggle(isOn: $requireEncryption) {
                VStack(alignment: .leading, spacing: 2) {
                    Text("Require end-to-end encryption")
                        .font(.piks(13.5))
                        .foregroundStyle(c.ink)
                    Text("Enforces zero-knowledge encryption for all uploads. Users cannot disable it.")
                        .font(.piks(11.5))
                        .foregroundStyle(c.subtle)
                }
            }
            .tint(c.accent)

            VStack(alignment: .leading, spacing: 6) {
                Text("Default User Quota (GB, 0 = Unlimited)").font(.piks(11.5)).foregroundStyle(c.muted)
                PiksTextField("0", text: $defaultQuotaGb, keyboard: .numberPad)
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 6) {
                        ForEach(ADMIN_POLICY_QUOTA_PRESETS_GB, id: \.self) { gb in
                            let selected = Int(defaultQuotaGb) == gb
                            presetChip(label: gb == 0 ? "Unlimited" : "\(gb) GB", selected: selected) {
                                defaultQuotaGb = "\(gb)"
                            }
                        }
                    }
                }
            }

            VStack(alignment: .leading, spacing: 6) {
                Text("Trash Retention (days)").font(.piks(11.5)).foregroundStyle(c.muted)
                PiksTextField("30", text: $trashRetentionDays, keyboard: .numberPad)
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 6) {
                        ForEach(ADMIN_TRASH_PRESETS_DAYS, id: \.self) { days in
                            let selected = Int(trashRetentionDays) == days
                            presetChip(label: "\(days)d", selected: selected) {
                                trashRetentionDays = "\(days)"
                            }
                        }
                    }
                }
            }

            PiksPrimaryButton(title: "Save System Policies", icon: "checkmark", loading: savingPolicies) {
                PiksHaptics.tap()
                Task {
                    savingPolicies = true
                    let qBytes = (Int64(defaultQuotaGb) ?? 0) * 1_073_741_824
                    let ret = max(1, Int(trashRetentionDays) ?? 30)
                    do {
                        vm.adminSettings = try await vm.container.api.adminUpdateSettings(
                            allowRegistration: allowRegistration,
                            defaultUserQuotaBytes: qBytes,
                            trashRetentionDays: ret,
                            requireEncryption: requireEncryption
                        )
                        if let me = try? await vm.container.api.me() {
                            vm.user = me
                        }
                        vm.showToast("System policies saved")
                    } catch {
                        vm.showToast("Save failed: \(error.localizedDescription)")
                    }
                    savingPolicies = false
                }
            }
        }
    }

    // MARK: - Users List with Search, Filter Chips, Sort Dropdown & Relative Last Active

    private var usersManagementCard: some View {
        let shown = filteredUsers
        return PiksCard {
            HStack {
                Text(shown.count == vm.adminUsers.count ? "Users (\(vm.adminUsers.count))" : "Users (\(shown.count)/\(vm.adminUsers.count))")
                    .font(.piks(15, weight: .bold))
                    .foregroundStyle(c.ink)
                Spacer()
                Button {
                    PiksHaptics.tap()
                    showCreateUser = true
                } label: {
                    Label("Add User", systemImage: "person.badge.plus")
                        .font(.piks(12.5, weight: .bold))
                        .foregroundStyle(.white)
                        .padding(.horizontal, 12)
                        .padding(.vertical, 6)
                        .background(c.accent)
                        .clipShape(Capsule())
                }
                .buttonStyle(.plain)
            }

            // Search + Sort row
            HStack(spacing: 8) {
                PiksTextField("Name or @username", text: $userQuery, leadingIcon: "magnifyingglass")
                Menu {
                    ForEach(AdminUserSort.allCases, id: \.self) { option in
                        Button {
                            PiksHaptics.tick()
                            userSort = option
                        } label: {
                            if userSort == option {
                                Label("Sort by \(option.rawValue)", systemImage: "checkmark")
                            } else {
                                Text("Sort by \(option.rawValue)")
                            }
                        }
                    }
                } label: {
                    HStack(spacing: 4) {
                        Image(systemName: "slider.horizontal.3").font(.system(size: 13))
                        Text(userSort.rawValue).font(.piks(12, weight: .semibold)).lineLimit(1)
                    }
                    .foregroundStyle(c.ink)
                    .padding(.horizontal, 10)
                    .frame(height: 42)
                    .background(c.surfaceSubtle)
                    .clipShape(RoundedRectangle(cornerRadius: 8))
                    .overlay(RoundedRectangle(cornerRadius: 8).stroke(c.borderStrong, lineWidth: 1))
                }
            }

            // Filter chips strip
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 6) {
                    ForEach(AdminUserFilter.allCases, id: \.self) { f in
                        let cnt = countForFilter(f)
                        presetChip(label: "\(f.rawValue) (\(cnt))", selected: userFilter == f) {
                            userFilter = f
                        }
                    }
                }
            }

            if shown.isEmpty {
                Text("No users match your filter.")
                    .font(.piks(12.5))
                    .foregroundStyle(c.subtle)
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 16)
            } else {
                ForEach(Array(shown.enumerated()), id: \.element.id) { idx, u in
                    if idx > 0 { Divider().background(c.border) }
                    Button {
                        PiksHaptics.tap()
                        managingUser = u
                    } label: {
                        HStack(spacing: 10) {
                            PiksAvatarView(
                                userId: u.id,
                                displayName: u.displayName,
                                hasAvatar: u.hasAvatar,
                                avatarVersion: u.avatarUpdatedAt,
                                prefetcher: vm.container.prefetcher,
                                size: 36
                            )
                            VStack(alignment: .leading, spacing: 2) {
                                HStack(spacing: 6) {
                                    Text(u.displayName).font(.piks(13.5, weight: .semibold)).foregroundStyle(c.ink).lineLimit(1)
                                    if u.role == "admin" {
                                        Text("ADMIN").font(.piks(9.5, weight: .bold)).foregroundStyle(c.accent)
                                            .padding(.horizontal, 6).padding(.vertical, 2)
                                            .background(c.accentSoft).clipShape(Capsule())
                                    }
                                    if u.hasVault {
                                        Image(systemName: "shield.fill")
                                            .font(.system(size: 10))
                                            .foregroundStyle(c.success)
                                    }
                                    if u.isDisabled {
                                        Text("DISABLED").font(.piks(9.5, weight: .bold)).foregroundStyle(c.danger)
                                            .padding(.horizontal, 6).padding(.vertical, 2)
                                            .background(c.dangerSoft).clipShape(Capsule())
                                    }
                                }
                                Text("@\(u.username) · \(u.mediaCount) items · \(FormatUtils.formatBytes(u.usedBytes))")
                                    .font(.piks(11.5))
                                    .foregroundStyle(c.muted)
                                    .lineLimit(1)
                                Text("Last active: \(formatRelativeActive(u.lastActiveAt))\(u.activeSessionCount > 0 ? " · \(u.activeSessionCount) active" : "")")
                                    .font(.piks(10.5))
                                    .foregroundStyle(c.subtle)
                                    .lineLimit(1)
                            }
                            Spacer()
                            Image(systemName: "chevron.right").font(.caption).foregroundStyle(c.subtle)
                        }
                        .padding(.vertical, 4)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                }
            }
        }
    }

    private func countForFilter(_ f: AdminUserFilter) -> Int {
        switch f {
        case .all: return vm.adminUsers.count
        case .active: return vm.adminUsers.filter { !$0.isDisabled }.count
        case .admins: return vm.adminUsers.filter { $0.role == "admin" }.count
        case .vault: return vm.adminUsers.filter(\.hasVault).count
        case .disabled: return vm.adminUsers.filter(\.isDisabled).count
        }
    }

    private func presetChip(label: String, selected: Bool, action: @escaping () -> Void) -> some View {
        Button {
            PiksHaptics.tick()
            action()
        } label: {
            Text(label)
                .font(.piks(11.5, weight: selected ? .semibold : .medium))
                .foregroundStyle(selected ? c.accentInk : c.muted)
                .padding(.horizontal, 10)
                .padding(.vertical, 6)
                .background(selected ? c.accentSoft : c.surfaceSubtle)
                .clipShape(RoundedRectangle(cornerRadius: 6))
                .overlay(
                    RoundedRectangle(cornerRadius: 6)
                        .stroke(selected ? c.accent.opacity(0.45) : c.border, lineWidth: 1)
                )
        }
        .buttonStyle(.plain)
    }

    private func formatUptime(_ totalSeconds: Int64) -> String {
        let s = max(0, totalSeconds)
        let days = s / 86_400
        let hours = (s % 86_400) / 3_600
        let mins = (s % 3_600) / 60
        if days > 0 { return "\(days)d \(hours)h" }
        if hours > 0 { return "\(hours)h \(mins)m" }
        return "\(max(1, mins))m"
    }

    private func formatRelativeActive(_ iso: String?) -> String {
        guard let iso, !iso.isEmpty else { return "Never" }
        guard let date = FormatUtils.parseIsoDate(iso) else { return "—" }
        let diff = max(0, Int64(Date().timeIntervalSince(date)))
        if diff < 60 { return "Just now" }
        if diff < 3_600 { return "\(diff / 60)m ago" }
        if diff < 86_400 { return "\(diff / 3_600)h ago" }
        if diff < 86_400 * 30 { return "\(diff / 86_400)d ago" }
        return String(iso.prefix(10))
    }

    private func formatShortDate(_ yyyyMmDd: String) -> String {
        guard let date = FormatUtils.parseIsoDate(yyyyMmDd) else { return String(yyyyMmDd.suffix(5)) }
        let cal = Calendar.current
        let comps = cal.dateComponents([.month, .day], from: date)
        let mIdx = max(1, min(12, comps.month ?? 1)) - 1
        return "\(cal.shortMonthSymbols[mIdx]) \(comps.day ?? 1)"
    }

    private func legendDot(color: Color, label: String) -> some View {
        HStack(spacing: 5) {
            Circle().fill(color).frame(width: 8, height: 8)
            Text(label).font(.piks(11.5)).foregroundStyle(c.muted)
        }
    }
}

private struct AdminCreateUserSheet: View {
    @Environment(\.piksColors) private var c
    @Environment(\.dismiss) private var dismiss
    @Bindable var vm: PiksViewModel

    @State private var username = ""
    @State private var displayName = ""
    @State private var password = ""
    @State private var role = "user"
    @State private var quotaGb = "0"
    @State private var hideFromShare = false
    @State private var busy = false
    @State private var error: String? = nil

    var body: some View {
        NavigationStack {
            ScrollView {
                PiksCard {
                    PiksTextField("Username (3+ chars)", text: $username)
                    PiksTextField("Display name", text: $displayName, autocapitalization: .words)
                    PiksPasswordField("Initial password (8+ chars)", text: $password)
                    Picker("Role", selection: $role) {
                        Text("User").tag("user")
                        Text("Admin").tag("admin")
                    }
                    .pickerStyle(.segmented)
                    PiksTextField("Quota GB (0 = unlimited)", text: $quotaGb, keyboard: .numberPad)
                    ScrollView(.horizontal, showsIndicators: false) {
                        HStack(spacing: 6) {
                            ForEach(ADMIN_USER_QUOTA_PRESETS_GB, id: \.self) { gb in
                                let sel = Int(quotaGb) == gb
                                Button {
                                    PiksHaptics.tick()
                                    quotaGb = "\(gb)"
                                } label: {
                                    Text(gb == 0 ? "Unlimited" : "\(gb) GB")
                                        .font(.piks(11.5, weight: sel ? .semibold : .medium))
                                        .foregroundStyle(sel ? c.accentInk : c.muted)
                                        .padding(.horizontal, 9)
                                        .padding(.vertical, 5)
                                        .background(sel ? c.accentSoft : c.surfaceSubtle)
                                        .clipShape(RoundedRectangle(cornerRadius: 6))
                                        .overlay(RoundedRectangle(cornerRadius: 6).stroke(sel ? c.accent.opacity(0.45) : c.border, lineWidth: 1))
                                }
                                .buttonStyle(.plain)
                            }
                        }
                    }
                    Toggle("Hide from share search", isOn: $hideFromShare).font(.piks(13.5)).tint(c.accent)
                    if let error { Text(error).font(.piks(12.5)).foregroundStyle(c.danger) }
                    PiksPrimaryButton(
                        title: "Create User",
                        loading: busy,
                        disabled: username.trimmingCharacters(in: .whitespacesAndNewlines).count < 3 || password.count < 8
                    ) {
                        Task {
                            busy = true; error = nil
                            let cleanUser = username.trimmingCharacters(in: .whitespacesAndNewlines)
                            let qBytes = (Int64(quotaGb) ?? 0) * 1_073_741_824
                            do {
                                _ = try await vm.container.api.adminCreateUser(
                                    username: cleanUser,
                                    displayName: displayName,
                                    password: password,
                                    role: role,
                                    quotaBytes: qBytes,
                                    hideFromShareSearch: hideFromShare
                                )
                                await vm.loadAdminDashboard()
                                vm.showToast("Created user @\(cleanUser)")
                                dismiss()
                            } catch {
                                self.error = error.localizedDescription
                            }
                            busy = false
                        }
                    }
                }
                .padding(14)
            }
            .background(c.canvas)
            .navigationTitle("Add User")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } } }
        }
    }
}

private struct AdminManageUserSheet: View {
    @Environment(\.piksColors) private var c
    @Environment(\.dismiss) private var dismiss
    @Bindable var vm: PiksViewModel
    let targetUser: AdminUserSummary

    @State private var displayName: String
    @State private var role: String
    @State private var quotaGb: String
    @State private var isDisabled: Bool
    @State private var hideFromShareSearch: Bool
    @State private var setupWizardCompleted: Bool
    @State private var newPassword = ""
    @State private var busy = false
    @State private var showDeleteUserConfirm = false

    init(vm: PiksViewModel, targetUser: AdminUserSummary) {
        self.vm = vm
        self.targetUser = targetUser
        self._displayName = State(initialValue: targetUser.displayName)
        self._role = State(initialValue: targetUser.role)
        self._quotaGb = State(initialValue: String(targetUser.quotaBytes / 1_073_741_824))
        self._isDisabled = State(initialValue: targetUser.isDisabled)
        self._hideFromShareSearch = State(initialValue: targetUser.hideFromShareSearch)
        self._setupWizardCompleted = State(initialValue: targetUser.setupWizardCompleted)
    }

    private var isSelf: Bool {
        targetUser.id == vm.user?.id
    }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(spacing: 14) {
                    PiksCard {
                        Text("@\(targetUser.username) · \(targetUser.activeSessionCount) active session\(targetUser.activeSessionCount == 1 ? "" : "s")\(isSelf ? " · You" : "")")
                            .font(.piks(12.5))
                            .foregroundStyle(c.muted)

                        PiksTextField("Display name", text: $displayName, autocapitalization: .words)
                        Picker("Role", selection: $role) {
                            Text("User").tag("user")
                            Text("Admin").tag("admin")
                        }
                        .pickerStyle(.segmented)
                        .disabled(isSelf)
                        if isSelf {
                            Text("You cannot demote or disable your own administrator account.")
                                .font(.piks(11.5))
                                .foregroundStyle(c.muted)
                        }
                        PiksTextField("Quota GB (0 = unlimited)", text: $quotaGb, keyboard: .numberPad)
                        ScrollView(.horizontal, showsIndicators: false) {
                            HStack(spacing: 6) {
                                ForEach(ADMIN_USER_QUOTA_PRESETS_GB, id: \.self) { gb in
                                    let sel = Int(quotaGb) == gb
                                    Button {
                                        PiksHaptics.tick()
                                        quotaGb = "\(gb)"
                                    } label: {
                                        Text(gb == 0 ? "Unlimited" : "\(gb) GB")
                                            .font(.piks(11.5, weight: sel ? .semibold : .medium))
                                            .foregroundStyle(sel ? c.accentInk : c.muted)
                                            .padding(.horizontal, 9)
                                            .padding(.vertical, 5)
                                            .background(sel ? c.accentSoft : c.surfaceSubtle)
                                            .clipShape(RoundedRectangle(cornerRadius: 6))
                                            .overlay(RoundedRectangle(cornerRadius: 6).stroke(sel ? c.accent.opacity(0.45) : c.border, lineWidth: 1))
                                    }
                                    .buttonStyle(.plain)
                                }
                            }
                        }
                        Toggle("Account disabled", isOn: $isDisabled)
                            .font(.piks(13.5))
                            .tint(c.danger)
                            .disabled(isSelf)
                        Toggle("Hide from share search", isOn: $hideFromShareSearch).font(.piks(13.5)).tint(c.accent)
                        Toggle("Setup Wizard completed", isOn: $setupWizardCompleted).font(.piks(13.5)).tint(c.accent)
                        PiksPasswordField("Reset password (8+ chars, blank to keep)", text: $newPassword)

                        PiksPrimaryButton(
                            title: "Save Changes",
                            loading: busy,
                            disabled: !newPassword.isEmpty && newPassword.count < 8
                        ) {
                            Task {
                                busy = true
                                let qBytes = (Int64(quotaGb) ?? 0) * 1_073_741_824
                                do {
                                    try await vm.container.api.adminUpdateUser(
                                        id: targetUser.id,
                                        displayName: displayName,
                                        role: isSelf ? nil : role,
                                        quotaBytes: qBytes,
                                        isDisabled: isSelf ? nil : isDisabled,
                                        hideFromShareSearch: hideFromShareSearch,
                                        setupWizardCompleted: setupWizardCompleted,
                                        newPassword: newPassword.isEmpty ? nil : newPassword
                                    )
                                    await vm.loadAdminDashboard()
                                    vm.showToast("Updated @\(targetUser.username)")
                                    dismiss()
                                } catch {
                                    vm.showToast("Update failed: \(error.localizedDescription)")
                                }
                                busy = false
                            }
                        }
                    }

                    PiksCard {
                        PiksSecondaryButton(title: "Revoke All Active Sessions", icon: "rectangle.portrait.and.arrow.right") {
                            Task {
                                if let revoked = try? await vm.container.api.adminRevokeUserSessions(id: targetUser.id) {
                                    await vm.loadAdminDashboard()
                                    vm.showToast("Revoked \(revoked) session\(revoked == 1 ? "" : "s")")
                                }
                            }
                        }
                        if !isSelf {
                            PiksSecondaryButton(title: "Delete User Account", icon: "trash", danger: true) {
                                PiksHaptics.tap()
                                showDeleteUserConfirm = true
                            }
                        }
                    }
                }
                .padding(14)
            }
            .background(c.canvas)
            .alert("Delete @\(targetUser.username)?", isPresented: $showDeleteUserConfirm) {
                Button("Cancel", role: .cancel) {}
                Button("Delete Account", role: .destructive) {
                    Task {
                        do {
                            try await vm.container.api.adminDeleteUser(id: targetUser.id)
                            await vm.loadAdminDashboard()
                            vm.showToast("Deleted @\(targetUser.username)")
                            dismiss()
                        } catch {
                            vm.showToast("Delete failed: \(error.localizedDescription)")
                        }
                    }
                }
            } message: {
                Text("This permanently deletes @\(targetUser.username), their uploaded media, albums, and active sessions. This action cannot be undone.")
            }
            .navigationTitle("Manage User")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .cancellationAction) { Button("Close") { dismiss() } } }
        }
    }
}
