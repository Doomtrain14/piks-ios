import SwiftUI
import UIKit
import UserNotifications
import PiksCore

/// Settings → Message Notifications: delivery health at a glance plus a one-tap end-to-end test.
struct MessageNotificationsSheet: View {
    @Environment(\.piksColors) private var c
    @Environment(\.scenePhase) private var scenePhase
    @Environment(\.openURL) private var openURL
    @Bindable var vm: PiksViewModel
    let onDone: () -> Void

    @State private var authStatus: UNAuthorizationStatus = .notDetermined
    @State private var refreshStatus: UIBackgroundRefreshStatus = .available
    @State private var testing = false
    @State private var testResult: String? = nil

    private var permissionGranted: Bool {
        authStatus == .authorized || authStatus == .provisional || authStatus == .ephemeral
    }

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    statusRow(
                        "System notifications",
                        value: permissionGranted ? "Allowed" : (authStatus == .notDetermined ? "Not asked" : "Off"),
                        good: permissionGranted
                    )
                    statusRow(
                        "Live connection",
                        value: vm.sseConnected ? "Connected" : "Connecting…",
                        good: vm.sseConnected
                    )
                    statusRow(
                        "Background App Refresh",
                        value: refreshStatus == .available ? "On" : "Off",
                        good: refreshStatus == .available
                    )
                    if !permissionGranted || refreshStatus != .available {
                        Button("Open iOS Settings") {
                            if let url = URL(string: UIApplication.openSettingsURLString) {
                                openURL(url)
                            }
                        }
                    }
                } header: {
                    Text("Status")
                }

                Section {
                    Button {
                        testing = true
                        testResult = nil
                        Task {
                            testResult = await vm.sendTestNotification()
                            testing = false
                            await reloadStatus()
                        }
                    } label: {
                        HStack {
                            Text("Send Test Notification")
                            Spacer()
                            if testing { ProgressView() }
                        }
                    }
                    .disabled(testing)
                    if let testResult {
                        Text(testResult)
                            .font(.footnote)
                            .foregroundStyle(c.muted)
                    }
                } footer: {
                    Text(
                        "While Piks is open, messages arrive instantly. After you leave Piks, iOS keeps the connection "
                            + "for about 30 seconds and then only lets Piks check for new messages from time to time "
                            + "(Background App Refresh), so alerts can be delayed. Instant alerts on a closed app need "
                            + "Apple Push, which is not available to self-signed apps."
                    )
                }
            }
            .navigationTitle("Message Notifications")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) { Button("Done", action: onDone) }
            }
            .task { await reloadStatus() }
            .onChange(of: scenePhase) { _, phase in
                if phase == .active {
                    Task { await reloadStatus() }
                }
            }
        }
        .presentationDetents([.medium, .large])
    }

    private func statusRow(_ label: String, value: String, good: Bool) -> some View {
        HStack(spacing: 10) {
            Circle()
                .fill(good ? c.success : c.warning)
                .frame(width: 8, height: 8)
            Text(label)
            Spacer()
            Text(value)
                .font(.subheadline.weight(.semibold))
                .foregroundStyle(good ? c.success : c.warning)
        }
    }

    @MainActor
    private func reloadStatus() async {
        authStatus = await PiksNotificationManager.shared.authorizationStatus()
        refreshStatus = UIApplication.shared.backgroundRefreshStatus
    }
}
