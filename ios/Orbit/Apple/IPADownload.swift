import Foundation
import OrbitKit

/// Downloads an app straight from its source (Orbit servers never see it), over
/// HTTPS only, refusing anything bigger than the limit while it arrives.
enum IPADownload {
    static let limitBytes: Int64 = 500 << 20

    static func fetch(_ url: URL, into folder: URL) async throws -> URL {
        guard url.scheme?.lowercased() == "https" else { throw InstallFailure.downloadFailed }
        let job = Job(limit: limitBytes)
        let session = URLSession(configuration: .ephemeral, delegate: job, delegateQueue: nil)
        defer { session.finishTasksAndInvalidate() }
        let location = try await job.run(session.downloadTask(with: url))
        let target = folder.appendingPathComponent("app.ipa")
        try FileManager.default.moveItem(at: location, to: target)
        return target
    }

    private final class Job: NSObject, URLSessionDownloadDelegate, @unchecked Sendable {
        private let limit: Int64
        private let lock = NSLock()
        private var continuation: CheckedContinuation<URL, Error>?
        private var moved: URL?
        private var failure: Error?

        init(limit: Int64) { self.limit = limit }

        func run(_ task: URLSessionDownloadTask) async throws -> URL {
            try await withTaskCancellationHandler {
                try await withCheckedThrowingContinuation { continuation in
                    lock.withLock { self.continuation = continuation }
                    task.resume()
                }
            } onCancel: { task.cancel() }
        }

        private func finish(_ result: Result<URL, Error>) {
            let pending = lock.withLock { () -> CheckedContinuation<URL, Error>? in
                defer { continuation = nil }
                return continuation
            }
            pending?.resume(with: result)
        }

        func urlSession(
            _ session: URLSession, downloadTask: URLSessionDownloadTask, didWriteData bytesWritten: Int64,
            totalBytesWritten: Int64, totalBytesExpectedToWrite: Int64
        ) {
            if totalBytesWritten > limit || totalBytesExpectedToWrite > limit {
                lock.withLock { failure = InstallFailure.tooBig }
                downloadTask.cancel()
            }
        }

        func urlSession(_ session: URLSession, downloadTask: URLSessionDownloadTask, didFinishDownloadingTo location: URL) {
            // The file is deleted when this returns, so keep it first.
            let keep = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
            do {
                try FileManager.default.moveItem(at: location, to: keep)
                lock.withLock { moved = keep }
            } catch {
                lock.withLock { failure = InstallFailure.downloadFailed }
            }
        }

        func urlSession(_ session: URLSession, task: URLSessionTask, didCompleteWithError error: Error?) {
            let (kept, failed) = lock.withLock { (moved, failure) }
            if let failed {
                finish(.failure(failed))
            } else if error != nil || (task.response as? HTTPURLResponse)?.statusCode != 200 {
                finish(.failure(InstallFailure.downloadFailed))
            } else if let kept {
                finish(.success(kept))
            } else {
                finish(.failure(InstallFailure.downloadFailed))
            }
        }

        // Only follow redirects that stay on HTTPS.
        func urlSession(
            _ session: URLSession, task: URLSessionTask, willPerformHTTPRedirection response: HTTPURLResponse,
            newRequest request: URLRequest, completionHandler: @escaping (URLRequest?) -> Void
        ) {
            completionHandler(request.url?.scheme?.lowercased() == "https" ? request : nil)
        }
    }
}
