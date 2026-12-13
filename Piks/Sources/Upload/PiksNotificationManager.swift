import Foundation
import UserNotifications

/// Native iOS local notification helper for upload and download completion banners
/// (works in both background and foreground via UNUserNotificationCenterDelegate).
public final class PiksNotificationManager: NSObject, UNUserNotificationCenterDelegate, @unchecked Sendable {
    public static let shared = PiksNotificationManager()

    private let lock = NSLock()
    private var requestedAuth = false

    private override init() {
        super.init()
    }

    public func registerDelegate() {
        UNUserNotificationCenter.current().delegate = self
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

    public func notifyUploadComplete(
        uploaded: Int,
        skippedDuplicates: Int = 0,
        failed: Int = 0,
        singleFilename: String? = nil
    ) {
        guard uploaded > 0 || failed > 0 else { return }
        requestAuthorizationIfNeeded()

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
        UNUserNotificationCenter.current().add(req, withCompletionHandler: nil)
    }

    public func notifyDownloadComplete(
        saved: Int,
        failed: Int = 0,
        singleFilename: String? = nil
    ) {
        guard saved > 0 || failed > 0 else { return }
        requestAuthorizationIfNeeded()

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
        UNUserNotificationCenter.current().add(req, withCompletionHandler: nil)
    }

    public func notifyAlbumComment(
        albumId: String,
        albumName: String,
        senderName: String,
        messagePreview: String,
        isReply: Bool = false
    ) {
        requestAuthorizationIfNeeded()

        let content = UNMutableNotificationContent()
        content.title = isReply ? "\(senderName) replied in \(albumName)" : "\(senderName) in \(albumName)"
        content.body = messagePreview.isEmpty ? "New message in shared album" : messagePreview
        content.sound = .default
        content.userInfo = ["albumId": albumId]

        let req = UNNotificationRequest(
            identifier: "piks.album.comment.\(albumId).\(UUID().uuidString)",
            content: content,
            trigger: nil
        )
        UNUserNotificationCenter.current().add(req, withCompletionHandler: nil)
    }

    // Show crisp banner + sound even while Piks is active in the foreground
    public func userNotificationCenter(
        _ center: UNUserNotificationCenter,
        willPresent notification: UNNotification,
        withCompletionHandler completionHandler: @escaping (UNNotificationPresentationOptions) -> Void
    ) {
        completionHandler([.banner, .sound, .list])
    }
}
