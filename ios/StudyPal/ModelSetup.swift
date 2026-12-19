import CryptoKit
import SwiftUI
import UniformTypeIdentifiers

@MainActor
final class ModelSetup: ObservableObject {
    enum Activity: Equatable {
        case downloading, installing
    }

    static let modelName = "Qwen2.5-1.5B-Instruct · Q4_K_M"
    static let fileType = UTType(filenameExtension: "gguf") ?? .data

    @Published private(set) var model: LocalModel?
    @Published private(set) var activity: Activity?
    @Published private(set) var progress: Double?
    @Published private(set) var error: String?
    private var task: Task<Void, Never>?

    init() {
        if let file = try? ModelFile.destination(), FileManager.default.fileExists(atPath: file.path) {
            model = LocalModel(file: file)
        }
    }

    func download() {
        start(.downloading) {
            let session = URLSession(configuration: .ephemeral)
            defer { session.finishTasksAndInvalidate() }
            let delegate = DownloadProgress { [weak self] progress in
                Task { @MainActor in
                    if self?.activity == .downloading { self?.progress = progress }
                }
            }
            let (temporaryFile, response) = try await session.download(from: ModelFile.downloadURL, delegate: delegate)
            defer { try? FileManager.default.removeItem(at: temporaryFile) }
            guard (response as? HTTPURLResponse)?.statusCode == 200 else { throw ModelFile.DownloadError.response }
            try Task.checkCancellation()
            self.activity = .installing
            return try await self.install(temporaryFile, imported: false)
        }
    }

    func importFile(_ result: Result<URL, Error>) {
        start(.installing) {
            try await self.install(result.get(), imported: true)
        }
    }

    func cancelDownload() {
        if activity == .downloading { task?.cancel() }
    }

    private func start(_ phase: Activity, operation: @escaping @MainActor () async throws -> URL) {
        guard model == nil, task == nil else { return }
        error = nil
        progress = nil
        activity = phase
        task = Task {
            defer {
                activity = nil
                progress = nil
                task = nil
            }
            do {
                model = LocalModel(file: try await operation())
            } catch {
                if !Task.isCancelled { self.error = error.localizedDescription }
            }
        }
    }

    private func install(_ file: URL, imported: Bool) async throws -> URL {
        try await Task.detached(priority: .utility) {
            let scoped = imported && file.startAccessingSecurityScopedResource()
            defer { if scoped { file.stopAccessingSecurityScopedResource() } }
            return try ModelFile.install(file, imported: imported)
        }.value
    }
}

private final class DownloadProgress: NSObject, URLSessionDownloadDelegate {
    private let update: @Sendable (Double) -> Void

    init(update: @escaping @Sendable (Double) -> Void) {
        self.update = update
    }

    func urlSession(_ session: URLSession, downloadTask: URLSessionDownloadTask,
                    didFinishDownloadingTo location: URL) {}

    func urlSession(_ session: URLSession, downloadTask: URLSessionDownloadTask, didWriteData bytesWritten: Int64,
                    totalBytesWritten: Int64, totalBytesExpectedToWrite: Int64) {
        update(min(1, Double(totalBytesWritten) / Double(ModelFile.byteCount)))
    }
}

private enum ModelFile {
    enum DownloadError: LocalizedError {
        case response, weights

        var errorDescription: String? {
            switch self {
            case .response: return "模型下载失败。请稍后重试，或从「文件」导入官方 GGUF。"
            case .weights: return "模型校验失败。请重新下载官方 Qwen2.5-1.5B-Instruct Q4_K_M GGUF。"
            }
        }
    }

    static let byteCount: Int64 = 1_117_320_736
    private static let name = "qwen2.5-1.5b-instruct-q4_k_m.gguf"
    private static let sha256 = "6a1a2eb6d15622bf3c96857206351ba97e1af16c30d7a74ee38970e434e9407e"
    static let downloadURL = URL(string: "https://modelscope.cn/models/Qwen/Qwen2.5-1.5B-Instruct-GGUF/resolve/master/" + name)!

    static func destination() throws -> URL {
        let support = try FileManager.default.url(for: .applicationSupportDirectory, in: .userDomainMask,
                                                  appropriateFor: nil, create: false)
        return support.appendingPathComponent("Models", isDirectory: true).appendingPathComponent(name)
    }

    static func install(_ source: URL, imported: Bool) throws -> URL {
        let info = try source.resourceValues(forKeys: [.isRegularFileKey, .fileSizeKey])
        guard info.isRegularFile == true, info.fileSize.map(Int64.init) == byteCount else {
            throw DownloadError.weights
        }
        let manager = FileManager.default
        let target = try destination()
        var folder = target.deletingLastPathComponent()
        try manager.createDirectory(at: folder, withIntermediateDirectories: true)
        var attributes = URLResourceValues()
        attributes.isExcludedFromBackup = true
        try folder.setResourceValues(attributes)

        let candidate = folder.appendingPathComponent("installing.gguf")
        if manager.fileExists(atPath: candidate.path) { try manager.removeItem(at: candidate) }
        defer { try? manager.removeItem(at: candidate) }
        if imported {
            try manager.copyItem(at: source, to: candidate)
        } else {
            try manager.moveItem(at: source, to: candidate)
        }
        let handle = try FileHandle(forReadingFrom: candidate)
        defer { try? handle.close() }
        var hash = SHA256()
        while let bytes = try handle.read(upToCount: 1_048_576), !bytes.isEmpty {
            hash.update(data: bytes)
        }
        let digest = hash.finalize().map { String(format: "%02x", $0) }.joined()
        guard digest == sha256 else { throw DownloadError.weights }
        try manager.moveItem(at: candidate, to: target)
        return target
    }
}
