import Foundation
import PiksCore

/// Out-of-process iOS background URLSession chunk uploader (`nsurlsessiond`).
/// Keeps active chunk uploads alive even after iOS suspends the app, and wakes
/// the app via `application(_:handleEventsForBackgroundURLSession:completionHandler:)`.
public final class BackgroundURLSessionUploader: NSObject, URLSessionDataDelegate, URLSessionTaskDelegate, @unchecked Sendable {
    public static let sessionIdentifier = "com.piks.ios.bg.upload"
    public static let shared = BackgroundURLSessionUploader()

    private let lock = NSLock()
    private var continuations: [Int: CheckedContinuation<UploadChunkResponse, Error>] = [:]
    private var responseBuffers: [Int: Data] = [:]
    private var tempFiles: [Int: URL] = [:]
    private var systemCompletionHandler: (() -> Void)? = nil
    private let decoder = JSONDecoder()
    private let stagingDir: URL

    private lazy var session: URLSession = {
        let cfg = URLSessionConfiguration.background(withIdentifier: Self.sessionIdentifier)
        cfg.sessionSendsLaunchEvents = true
        cfg.isDiscretionary = false
        cfg.shouldUseExtendedBackgroundIdleMode = true
        cfg.waitsForConnectivity = true
        cfg.timeoutIntervalForRequest = 120
        cfg.timeoutIntervalForResource = 60 * 60
        let queue = OperationQueue()
        queue.name = "com.piks.ios.bg.upload.delegate"
        queue.maxConcurrentOperationCount = 2
        return URLSession(configuration: cfg, delegate: self, delegateQueue: queue)
    }()

    private override init() {
        let caches = FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask).first
            ?? FileManager.default.temporaryDirectory
        self.stagingDir = caches.appendingPathComponent("piks_bg_chunks", isDirectory: true)
        super.init()
        try? FileManager.default.createDirectory(at: stagingDir, withIntermediateDirectories: true)
    }

    /// Touch session at app launch so iOS re-attaches any in-flight background transfers.
    public func warmUp() {
        _ = session
    }

    public func setSystemCompletionHandler(_ handler: @escaping () -> Void) {
        lock.withLock {
            systemCompletionHandler = handler
        }
        _ = session
    }

    public func uploadChunk(
        url: URL,
        cookieHeader: String?,
        data: Data
    ) async throws -> UploadChunkResponse {
        try? FileManager.default.createDirectory(at: stagingDir, withIntermediateDirectories: true)
        let tempURL = stagingDir.appendingPathComponent("chunk_\(UUID().uuidString).bin")
        try data.write(to: tempURL, options: .atomic)

        var req = URLRequest(url: url)
        req.httpMethod = "PUT"
        req.setValue("application/octet-stream", forHTTPHeaderField: "Content-Type")
        if let cookie = cookieHeader, !cookie.isEmpty {
            req.setValue(cookie, forHTTPHeaderField: "Cookie")
        }

        let task = session.uploadTask(with: req, fromFile: tempURL)
        let taskId = task.taskIdentifier

        return try await withTaskCancellationHandler {
            try await withCheckedThrowingContinuation { (cont: CheckedContinuation<UploadChunkResponse, Error>) in
                lock.withLock {
                    continuations[taskId] = cont
                    responseBuffers[taskId] = Data()
                    tempFiles[taskId] = tempURL
                }
                task.resume()
            }
        } onCancel: {
            task.cancel()
        }
    }

    public func urlSession(_ session: URLSession, dataTask: URLSessionDataTask, didReceive data: Data) {
        let taskId = dataTask.taskIdentifier
        lock.withLock {
            responseBuffers[taskId, default: Data()].append(data)
        }
    }

    public func urlSession(_ session: URLSession, task: URLSessionTask, didCompleteWithError error: Error?) {
        let taskId = task.taskIdentifier
        let (cont, buf, tempURL): (CheckedContinuation<UploadChunkResponse, Error>?, Data, URL?) = lock.withLock {
            let c = continuations.removeValue(forKey: taskId)
            let b = responseBuffers.removeValue(forKey: taskId) ?? Data()
            let u = tempFiles.removeValue(forKey: taskId)
            return (c, b, u)
        }
        if let tempURL {
            try? FileManager.default.removeItem(at: tempURL)
        }
        guard let cont else { return }

        if let error {
            cont.resume(throwing: error)
            return
        }
        guard let http = task.response as? HTTPURLResponse else {
            cont.resume(throwing: ApiException(status: 0, message: "Invalid background upload response"))
            return
        }
        if !(200...299).contains(http.statusCode) {
            var message = "HTTP \(http.statusCode)"
            var code: String? = nil
            var expectedOffset: Int64? = nil
            if let obj = try? JSONSerialization.jsonObject(with: buf) as? [String: Any] {
                if let errStr = obj["error"] as? String { message = errStr }
                if let c = obj["code"] as? String { code = c }
                if let exp = obj["expectedOffset"] as? NSNumber { expectedOffset = exp.int64Value }
            }
            cont.resume(throwing: ApiException(
                status: http.statusCode,
                message: message,
                code: code,
                expectedOffset: expectedOffset
            ))
            return
        }
        do {
            let decoded = try decoder.decode(UploadChunkResponse.self, from: buf)
            cont.resume(returning: decoded)
        } catch {
            cont.resume(throwing: error)
        }
    }

    public func urlSessionDidFinishEvents(forBackgroundURLSession session: URLSession) {
        let handler: (() -> Void)? = lock.withLock {
            let h = systemCompletionHandler
            systemCompletionHandler = nil
            return h
        }
        if let handler {
            DispatchQueue.main.async {
                handler()
            }
        }
    }
}
