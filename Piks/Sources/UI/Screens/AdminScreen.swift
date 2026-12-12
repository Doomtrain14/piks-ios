import SwiftUI
import Charts
import PiksCore

/// Portrait-friendly Administrator Dashboard powered by Swift Charts,
/// matching Android's AdminScreen 1:1.
public struct AdminScreen: View {
    @Environment(\.piksColors) private var c
    @Bindable var vm: PiksViewModel

    @State private var chartRangeDays: Int = 14
    @State private var showCreateUser = false
    @State private var managingUser: AdminUserSummary? = nil

    // Policy form
    @State private var allowRegistration = false
    @State private var defaultQuotaGb = ""
    @State private var trashRetentionDays = ""
    @State private var savingPolicies = false

    public var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 14) {
                HStack {
                    Text("Admin Dashboard")
                        .font(.piks(20, weight: .bold))
                        .foregroundStyle(c.ink)
                    Spacer()
                    Button {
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

    // MARK: - 14D / 30D Interactive Upload Activity Chart

    private func uploadActivityChartCard(_ timeline: [AdminUploadTimelinePoint]) -> some View {
        let sliced = Array(timeline.suffix(chartRangeDays))
        return PiksCard {
            HStack {
                Text("Upload Activity")
                    .font(.piks(15, weight: .bold))
                    .foregroundStyle(c.ink)
                Spacer()
                Picker("Days", selection: $chartRangeDays) {
                    Text("14D").tag(14)
                    Text("30D").tag(30)
                }
                .pickerStyle(.segmented)
                .frame(width: 110)
            }

            if sliced.isEmpty {
                Text("No upload activity yet.").font(.piks(12.5)).foregroundStyle(c.muted).padding(.vertical, 16)
            } else {
                Chart {
                    ForEach(sliced) { pt in
                        BarMark(
                            x: .value("Date", String(pt.date.suffix(5))),
                            y: .value("Uploads", pt.photos)
                        )
                        .foregroundStyle(by: .value("Type", "Photos"))
                        .cornerRadius(3)

                        BarMark(
                            x: .value("Date", String(pt.date.suffix(5))),
                            y: .value("Uploads", pt.videos)
                        )
                        .foregroundStyle(by: .value("Type", "Videos"))
                        .cornerRadius(3)
                    }
                }
                .chartForegroundStyleScale([
                    "Photos": c.accent,
                    "Videos": c.warning,
                ])
                .chartLegend(.hidden)
                .chartXAxis {
                    AxisMarks(values: .automatic(desiredCount: 5)) { _ in
                        AxisValueLabel().font(.piks(10))
                    }
                }
                .frame(height: 170)

                HStack(spacing: 14) {
                    legendDot(color: c.accent, label: "Photos")
                    legendDot(color: c.warning, label: "Videos")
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
                        .foregroundStyle(c.warning)
                }
                .frame(width: 110, height: 110)

                VStack(alignment: .leading, spacing: 6) {
                    breakdownRow("Photos", "\(t.photoCount) (\(FormatUtils.formatBytes(t.photoBytes)))", color: c.accent)
                    breakdownRow("Videos", "\(t.videoCount) (\(FormatUtils.formatBytes(t.videoBytes)))", color: c.warning)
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

    // MARK: - Storage by User

    private var storageByUserCard: some View {
        let maxBytes = max(1, vm.adminUsers.map(\.usedBytes).max() ?? 1)
        return PiksCard {
            Text("Storage by User")
                .font(.piks(15, weight: .bold))
                .foregroundStyle(c.ink)

            ForEach(vm.adminUsers.sorted { $0.usedBytes > $1.usedBytes }.prefix(8)) { u in
                VStack(alignment: .leading, spacing: 4) {
                    HStack {
                        Text(u.displayName).font(.piks(12.5, weight: .semibold)).foregroundStyle(c.ink)
                        Spacer()
                        Text(FormatUtils.formatBytes(u.usedBytes)).font(.piks(12)).foregroundStyle(c.muted)
                    }
                    GeometryReader { geo in
                        ZStack(alignment: .leading) {
                            Capsule().fill(c.surfaceSubtle)
                            Capsule().fill(c.accent)
                                .frame(width: max(4, geo.size.width * CGFloat(Double(u.usedBytes) / Double(maxBytes))))
                        }
                    }
                    .frame(height: 6)
                }
            }
        }
    }

    // MARK: - Runtime & Storage Health

    private func runtimeAndStorageCard(_ sys: AdminSystemRuntime) -> some View {
        PiksCard {
            Text("Runtime & Storage Health")
                .font(.piks(15, weight: .bold))
                .foregroundStyle(c.ink)

            if let st = vm.adminStorage {
                HStack {
                    Image(systemName: st.ok ? "checkmark.circle.fill" : "exclamationmark.triangle.fill")
                        .foregroundStyle(st.ok ? c.success : c.danger)
                    Text("\(st.driver.uppercased()) · \(st.message)")
                        .font(.piks(13, weight: .semibold))
                        .foregroundStyle(c.ink)
                }
                if let total = st.totalBytes, let free = st.freeBytes {
                    Text("Disk free: \(FormatUtils.formatBytes(free)) / \(FormatUtils.formatBytes(total))")
                        .font(.piks(12))
                        .foregroundStyle(c.muted)
                }
                if st.pendingSyncCount > 0 || st.failedSyncCount > 0 {
                    HStack {
                        Text("Sync pending: \(st.pendingSyncCount) · failed: \(st.failedSyncCount)")
                            .font(.piks(12))
                            .foregroundStyle(st.failedSyncCount > 0 ? c.danger : c.warning)
                        Spacer()
                        Button("Retry Sync") {
                            Task { await vm.adminRetryStorageSync() }
                        }
                        .font(.piks(12, weight: .bold))
                        .foregroundStyle(c.accent)
                    }
                }
            }

            Divider().background(c.border)
            Text("Node \(sys.nodeVersion) · Uptime \(sys.uptimeSeconds / 3600)h · DB \(FormatUtils.formatBytes(sys.dbSizeBytes)) · RSS \(FormatUtils.formatBytes(sys.memoryRssBytes))")
                .font(.piks(11.5))
                .foregroundStyle(c.muted)
        }
    }

    // MARK: - System Policies

    private var systemPoliciesCard: some View {
        PiksCard {
            Text("System Policies")
                .font(.piks(15, weight: .bold))
                .foregroundStyle(c.ink)

            Toggle("Allow public self-registration", isOn: $allowRegistration)
                .font(.piks(13.5))
                .tint(c.accent)

            HStack(spacing: 10) {
                VStack(alignment: .leading, spacing: 4) {
                    Text("Default Quota (GB, 0=∞)").font(.piks(11.5)).foregroundStyle(c.muted)
                    PiksTextField("0", text: $defaultQuotaGb, keyboard: .numberPad)
                }
                VStack(alignment: .leading, spacing: 4) {
                    Text("Trash Retention (days)").font(.piks(11.5)).foregroundStyle(c.muted)
                    PiksTextField("30", text: $trashRetentionDays, keyboard: .numberPad)
                }
            }

            PiksPrimaryButton(title: "Save System Policies", icon: "checkmark", loading: savingPolicies) {
                Task {
                    savingPolicies = true
                    let qBytes = (Int64(defaultQuotaGb) ?? 0) * 1_073_741_824
                    let ret = max(1, Int(trashRetentionDays) ?? 30)
                    do {
                        vm.adminSettings = try await vm.container.api.adminUpdateSettings(
                            allowRegistration: allowRegistration,
                            defaultUserQuotaBytes: qBytes,
                            trashRetentionDays: ret
                        )
                        vm.showToast("System policies saved")
                    } catch {
                        vm.showToast("Save failed: \(error.localizedDescription)")
                    }
                    savingPolicies = false
                }
            }
        }
    }

    // MARK: - Users List

    private var usersManagementCard: some View {
        PiksCard {
            HStack {
                Text("Users (\(vm.adminUsers.count))")
                    .font(.piks(15, weight: .bold))
                    .foregroundStyle(c.ink)
                Spacer()
                Button {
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

            ForEach(vm.adminUsers) { u in
                Button {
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
                                Text(u.displayName).font(.piks(13.5, weight: .semibold)).foregroundStyle(c.ink)
                                if u.role == "admin" {
                                    Text("ADMIN").font(.piks(9.5, weight: .bold)).foregroundStyle(c.accent)
                                        .padding(.horizontal, 6).padding(.vertical, 2)
                                        .background(c.accentSoft).clipShape(Capsule())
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
