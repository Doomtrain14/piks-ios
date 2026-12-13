import Foundation
import UserNotifications

/// Native iOS local notification helper for upload, download, and shared album chat banners
/// (works in both background and foreground via UNUserNotificationCenterDelegate).
public final class PiksNotificationManager: NSObject, UNUserNotificationCenterDelegate, @unchecked Sendable {
    public static let shared = PiksNotificationManager()

    private static let seenIdsKey = "piks.seenNotificationIds.v1"
    private static let maxSeenIds = 200

    private let lock = NSLock()
    private var requestedAuth = false
    public var onOpenAlbumChat: (@MainActor @Sendable (String) -> Void)?

    private override init() {
        super.init()
    }

    public func registerDelegate() {
        UNUserNotificationCenter.current().delegate = self
    }

    public func hasSeen(_ id: String) -> Bool {
        lock.withLock {
            let list = UserDefaults.standard.stringArray(forKey: Self.seenIdsKey) ?? []
            return list.contains(id)
        }
    }

    /// Marks a notification ID as seen (persisted across foreground & background refresh).
    /// Returns true if this is the first time seeing the ID.
    @discardableResult
    public func markSeenIfNew(_ id: String) -> Bool {
        lock.withLock {
            var list = UserDefaults.standard.stringArray(forKey: Self.seenIdsKey) ?? []
            if list.contains(id) {
                return false
            }
            list.append(id)
            if list.count > Self.maxSeenIds {
                list.removeFirst(list.count - Self.maxSeenIds)
            }
            UserDefaults.standard.set(list, forKey: Self.seenIdsKey)
            return true
        }
    }

    public func clearSeenNotifications() {
        lock.withLock {
            UserDefaults.standard.removeObject(forKey: Self.seenIdsKey)
        }
    }

    public func requestAuthorizationIfNeeded() {
        let shouldRequest: Bool = lock.withLock {
            if requestedAuth { return false }
            requestedAuth = true
            return true
        }
        guard shouldRequest else { return }
        UNUserNotificationCenter.current().requestAuthorization(options: [.alert, .sound, .badge]) { _, _ in }
    }

    /// Ensures notification permission is resolved before submitting the request so the
    /// very first alert is never dropped while the iOS permission prompt is pending.
    private func scheduleAfterAuth(
        _ request: UNNotificationRequest,
        onComplete: (@Sendable (Bool) -> Void)? = nil
    ) {
        let center = UNUserNotificationCenter.current()
        center.getNotificationSettings { settings in
            switch settings.authorizationStatus {
            case .authorized, .provisional, .ephemeral:
                center.add(request) { err in
                    onComplete?(err == nil)
                }
            case .notDetermined:
                center.requestAuthorization(options: [.alert, .sound, .badge]) { granted, _ in
                    if granted {
                        center.add(request) { err in
                            onComplete?(err == nil)
                        }
                    } else {
                        onComplete?(false)
                    }
                }
            default:
                onComplete?(false)
            }
        }
    }

    public func notifyUploadComplete(
        uploaded: Int,
        skippedDuplicates: Int = 0,
        failed: Int = 0,
        singleFilename: String? = nil
    ) {
        guard uploaded > 0 || failed > 0 else { return }

        let content = UNMutableNotificationContent()
        if failed > 0 && uploaded > 0 {
            content.title = "Uploaded \(uploaded), \(failed) failed"
        } else if failed > 0 {
            content.title = "\(failed) upload\(failed == 1 ? "" : "s") failed"
        } else if uploaded == 1, let name = singleFilename, !name.isEmpty {
            content.title = "Upload complete"
            content.body = "\(name) saved to Piks"
        } else {
            content.title = "Upload complete"
        }

        if content.body.isEmpty {
            var parts: [String] = []
            if uploaded > 0 { parts.append("\(uploaded) \(uploaded == 1 ? "item" : "items") saved to Piks") }
            if skippedDuplicates > 0 { parts.append("\(skippedDuplicates) duplicates skipped") }
            if failed > 0 { parts.append("\(failed) failed") }
            content.body = parts.joined(separator: " · ")
        }
        content.sound = .default

        let req = UNNotificationRequest(
            identifier: "piks.upload.summary.\(UUID().uuidString)",
            content: content,
            trigger: nil
        )
        scheduleAfterAuth(req)
    }

    public func notifyDownloadComplete(
        saved: Int,
        failed: Int = 0,
        singleFilename: String? = nil
    ) {
        guard saved > 0 || failed > 0 else { return }

        let content = UNMutableNotificationContent()
        if failed > 0 && saved > 0 {
            content.title = "Downloaded \(saved), \(failed) failed"
            content.body = "\(saved) saved to Photos · \(failed) failed"
        } else if failed > 0 {
            content.title = "\(failed) download\(failed == 1 ? "" : "s") failed"
            content.body = "Open Downloads in Piks to retry."
        } else if saved == 1, let name = singleFilename, !name.isEmpty {
            content.title = "Download complete"
            content.body = "\(name) saved to Photos"
        } else {
            content.title = "Download complete"
            content.body = "\(saved) \(saved == 1 ? "item" : "items") saved to Photos"
        }
        content.sound = .default

        let req = UNNotificationRequest(
            identifier: "piks.download.summary.\(UUID().uuidString)",
            content: content,
            trigger: nil
        )
        scheduleAfterAuth(req)
    }

    public func notifyAlbumComment(
        notificationId: String? = nil,
        albumId: String,
        albumName: String,
        senderName: String,
        messagePreview: String,
        isReply: Bool = false,
        onDispatched: (@Sendable (Bool) -> Void)? = nil
    ) {
        let content = UNMutableNotificationContent()
        content.title = isReply ? "\(senderName) replied in \(albumName)" : "\(senderName) in \(albumName)"
        content.body = messagePreview.isEmpty ? "New message in shared album" : messagePreview
        content.sound = .default
        content.threadIdentifier = "piks.album.chat.\(albumId)"
        content.userInfo = ["albumId": albumId]
        if #available(iOS 15.0, *) {
            content.interruptionLevel = .active
        }

        let req = UNNotificationRequest(
            identifier: "piks.album.comment.\(albumId).\(notificationId ?? UUID().uuidString)",
            content: content,
            trigger: nil
        )
        scheduleAfterAuth(req) { [weak self] delivered in
            if delivered, let notificationId {
                self?.markSeenIfNew(notificationId)
            }
            onDispatched?(delivered)
        }
    }

    /// Current system permission for alerts (used by Settings → Message Notifications).
    public func authorizationStatus() async -> UNAuthorizationStatus {
        await withCheckedContinuation { cont in
            UNUserNotificationCenter.current().getNotificationSettings { settings in
                cont.resume(returning: settings.authorizationStatus)
            }
        }
    }

    /// Posts a local notification used by Settings → Message Notifications → Send test.
    public func notifyTest(message: String, onDispatched: (@Sendable (Bool) -> Void)? = nil) {
        let content = UNMutableNotificationContent()
        content.title = "Piks"
        content.body = message
        content.sound = .default
        if #available(iOS 15.0, *) {
            content.interruptionLevel = .active
        }
        let req = UNNotificationRequest(
            identifier: "piks.test.\(UUID().uuidString)",
            content: content,
            trigger: nil
        )
        scheduleAfterAuth(req) { delivered in
            onDispatched?(delivered)
        }
    }

    // Show crisp banner + sound even while Piks is active in the foreground
    public func userNotificationCenter(
        _ center: UNUserNotificationCenter,
        willPresent notification: UNNotification,
        withCompletionHandler completionHandler: @escaping (UNNotificationPresentationOptions) -> Void
    ) {
        completionHandler([.banner, .sound, .list])
    }

    // Open the shared album chat when the user taps an album chat notification
    public func userNotificationCenter(
        _ center: UNUserNotificationCenter,
        didReceive response: UNNotificationResponse,
        withCompletionHandler completionHandler: @escaping () -> Void
    ) {
        if let albumId = response.notification.request.content.userInfo["albumId"] as? String, !albumId.isEmpty {
            let handler = onOpenAlbumChat
            Task { @MainActor in
                handler?(albumId)
            }
        }
        completionHandler()
    }
}
