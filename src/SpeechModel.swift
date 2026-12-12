import Foundation
import CryptoKit

enum SpeechModel: String, CaseIterable, Identifiable {
    case standard = "base.en", accurate = "small.en"
    var id: String { rawValue }
    var title: String { self == .standard ? "Standard · 57 MB" : "Higher accuracy · 181 MB" }
    var file: String { "ggml-\(rawValue)-q5_1.bin" }
    var sha256: String {
        self == .standard ? "4baf70dd0d7c4247ba2b81fafd9c01005ac77c2f9ef064e00dcf195d0e2fdd2f"
                          : "bfdff4894dcb76bbf647d56263ea2a96645423f1669176f4844a1bf8e478ad30"
    }
    var bytes: Int64 { self == .standard ? 59721011 : 190098681 }
    var url: URL { URL(string: "https://huggingface.co/ggerganov/whisper.cpp/resolve/main/\(file)")! }

    static var support: URL {
        FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Library/Application Support/Video Boss")
    }
    var localURL: URL { Self.support.appendingPathComponent("Models/\(file)") }
    var isInstalled: Bool { FileManager.default.fileExists(atPath: localURL.path) }

    func verify(_ file: URL) throws {
        let handle = try FileHandle(forReadingFrom: file); defer { try? handle.close() }
        var digest = SHA256(); var count: Int64 = 0
        while let data = try handle.read(upToCount: 1_048_576), !data.isEmpty { digest.update(data: data); count += Int64(data.count) }
        guard count == bytes, digest.finalize().map({ String(format: "%02x", $0) }).joined() == sha256 else {
            throw VBError(message: "The speech model failed verification. Remove it and download again.")
        }
    }
}

/// Downloads a model file with progress; the caller verifies the checksum afterwards.
final class ModelDownloader: NSObject, URLSessionDownloadDelegate, @unchecked Sendable {
    private let lock = NSLock()
    private var continuation: CheckedContinuation<URL, Error>?
    private var task: URLSessionDownloadTask?
    var onProgress: (@Sendable (Double) -> Void)?

    func download(_ url: URL) async throws -> URL {
        let session = URLSession(configuration: .ephemeral, delegate: self, delegateQueue: nil)
        defer { session.finishTasksAndInvalidate() }
        return try await withTaskCancellationHandler {
            try await withCheckedThrowingContinuation { (c: CheckedContinuation<URL, Error>) in
                lock.lock(); continuation = c
                let t = session.downloadTask(with: url); task = t; lock.unlock(); t.resume()
            }
        } onCancel: { [weak self] in self?.task?.cancel() }
    }

    private func finish(_ result: Result<URL, Error>) {
        lock.lock(); let c = continuation; continuation = nil; lock.unlock()
        c?.resume(with: result)
    }
    func urlSession(_ s: URLSession, downloadTask: URLSessionDownloadTask, didWriteData _: Int64, totalBytesWritten w: Int64, totalBytesExpectedToWrite e: Int64) {
        onProgress?(Double(w) / Double(max(1, e)))
    }
    func urlSession(_ s: URLSession, downloadTask: URLSessionDownloadTask, didFinishDownloadingTo location: URL) {
        guard (downloadTask.response as? HTTPURLResponse)?.statusCode == 200 else {
            finish(.failure(VBError(message: "The model server could not complete the download."))); return
        }
        let dest = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        do { try FileManager.default.moveItem(at: location, to: dest); finish(.success(dest)) }
        catch { finish(.failure(error)) }
    }
    func urlSession(_ s: URLSession, task: URLSessionTask, didCompleteWithError error: Error?) {
        if let error { finish(.failure(error)) }
    }
}
