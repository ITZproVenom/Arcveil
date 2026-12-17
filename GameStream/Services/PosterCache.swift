import UIKit
import ImageIO
import CryptoKit

/// Two-level artwork cache: memory, then disk, then the network.
///
/// Every step that touches the file system runs off the main actor. In 1.x the
/// cache was a `@MainActor` type that read files with `Data(contentsOf:)`, so
/// scrolling a grid of posters performed synchronous disk reads on the main
/// thread and the interface stuttered.
actor PosterCache {
    static let shared = PosterCache()

    struct Key: Hashable, Sendable {
        let url: URL?
        let thumbnail: Bool
    }
    private struct Request {
        let token: UUID
        let task: Task<UIImage?, Never>
        var readers: Int
    }
    private let memory = NSCache<NSString, UIImage>()
    private let directory: URL
    private var inFlight: [Key: Request] = [:]
    private var waiting: [CheckedContinuation<Void, Never>] = []
    /// Invalidates downloads that began before the user cleared the cache.
    private var clearGeneration = 0
    private var memoryGeneration = 0
    private var activeDownloads = 0
    private let downloadLimit = 4
    /// How much artwork is kept on disk.
    ///
    /// The posters are large - a few hundred thousand bytes each - and a
    /// catalogue of five hundred titles is a hundred megabytes of files
    /// that were never tidied away. The cache now keeps itself to a size.
    private let diskLimit = 240 * 1024 * 1024
    private var estimatedDiskUsage: Int?

    private init() {
        let caches = FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask)[0]
        directory = caches.appendingPathComponent("Posters", isDirectory: true)
        try? FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        memory.countLimit = 100
        memory.totalCostLimit = 24 * 1024 * 1024
    }

    func image(for url: URL, thumbnail: Bool = false) async -> UIImage? {
        guard !Task.isCancelled, url.scheme?.lowercased() == "https" else { return nil }
        let key = Key(url: url, thumbnail: thumbnail)
        let name = ((thumbnail ? "small:" : "full:") + url.absoluteString) as NSString
        if let cached = memory.object(forKey: name) { return cached }
        let generation = clearGeneration
        let memoryEpoch = memoryGeneration
        if inFlight[key] != nil {
            inFlight[key]?.readers += 1
        } else {
            let task = Task<UIImage?, Never> {
                await load(url, thumbnail: thumbnail, generation: generation)
            }
            inFlight[key] = Request(token: UUID(), task: task, readers: 1)
        }
        guard let request = inFlight[key] else { return nil }
        let result = await withTaskCancellationHandler {
            await request.task.value
        } onCancel: {
            Task { await self.releaseReader(key, token: request.token) }
        }
        guard generation == clearGeneration else { return nil }
        if inFlight[key]?.token == request.token {
            inFlight[key] = nil
            if let result, memoryEpoch == memoryGeneration {
                memory.setObject(result, forKey: name, cost: Self.cost(of: result))
            }
        }
        return Task.isCancelled ? nil : result
    }

    private func releaseReader(_ key: Key, token: UUID) {
        guard var request = inFlight[key], request.token == token else { return }
        request.readers -= 1
        if request.readers == 0 {
            request.task.cancel()
            inFlight[key] = nil
        } else {
            inFlight[key] = request
        }
    }

    // A slot passes directly to the next caller. A disappearing cell
    // cancels its download only when no other visible cell needs it.
    private func load(_ url: URL, thumbnail: Bool, generation: Int) async -> UIImage? {
        guard !Task.isCancelled, generation == clearGeneration else { return nil }
        let pixels = thumbnail ? 512 : 1280
        let file = Self.fileURL(for: url, in: directory)
        if let data = try? Data(contentsOf: file), let image = Self.decode(data, pixels: pixels) {
            return image
        }
        if activeDownloads >= downloadLimit {
            await withCheckedContinuation { waiting.append($0) }
        } else {
            activeDownloads += 1
        }
        defer {
            if waiting.isEmpty { activeDownloads -= 1 }
            else { waiting.removeFirst().resume() }
        }
        guard !Task.isCancelled, generation == clearGeneration else { return nil }
        var request = URLRequest(url: url)
        request.timeoutInterval = 20
        guard let (data, response) = try? await URLSession.shared.data(for: request),
              let http = response as? HTTPURLResponse,
              (200...299).contains(http.statusCode),
              !Task.isCancelled, let image = Self.decode(data, pixels: pixels) else {
            return nil
        }
        guard generation == clearGeneration, !Task.isCancelled else { return nil }
        do {
            try data.write(to: file, options: .atomic)
            if let used = estimatedDiskUsage { estimatedDiskUsage = used + data.count }
            if estimatedDiskUsage == nil || (estimatedDiskUsage ?? 0) > diskLimit {
                await trimDiskIfNeeded()
            }
        } catch {
            // Cache storage can be evicted while the app is running.
            try? FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        }
        return image
    }

    // Decode at display size off the main actor. A 4K image otherwise
    // needs more memory than the entire in-memory poster cache budget.
    private static func decode(_ data: Data, pixels: Int) -> UIImage? {
        guard let source = CGImageSourceCreateWithData(data as CFData, nil) else { return nil }
        let options: [CFString: Any] = [
            kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceCreateThumbnailWithTransform: true,
            kCGImageSourceShouldCacheImmediately: true,
            kCGImageSourceThumbnailMaxPixelSize: pixels
        ]
        guard let cgImage = CGImageSourceCreateThumbnailAtIndex(source, 0, options as CFDictionary) else { return nil }
        return UIImage(cgImage: cgImage)
    }

    /// Roughly the decoded size in bytes.
    private static func cost(of image: UIImage) -> Int {
        let pixels = Int(image.size.width * image.scale) * Int(image.size.height * image.scale)
        return max(1, pixels * 4)
    }

    /// Removes the oldest artwork until the cache is back under its limit.
    private func trimDiskIfNeeded() async {
        let keys: [URLResourceKey] = [.fileSizeKey, .contentAccessDateKey, .creationDateKey]
        guard let files = try? FileManager.default.contentsOfDirectory(
            at: directory, includingPropertiesForKeys: keys) else { return }
        var entries: [(url: URL, size: Int, date: Date)] = []
        var total = 0
        for file in files {
            guard let values = try? file.resourceValues(forKeys: Set(keys)) else { continue }
            let size = values.fileSize ?? 0
            total += size
            let date = values.contentAccessDate ?? values.creationDate ?? .distantPast
            entries.append((file, size, date))
        }
        estimatedDiskUsage = total
        guard total > diskLimit else { return }
        // The least recently used go first.
        entries.sort { $0.date < $1.date }
        for entry in entries {
            guard total > diskLimit * 9 / 10 else { break }
            do {
                try FileManager.default.removeItem(at: entry.url)
                total -= entry.size
            } catch { continue }
        }
        estimatedDiskUsage = total
        // The log belongs to the main actor, and the cache is an actor of
        // its own, so the line is written from there.
        await MainActor.run {
            AppLog.shared.info("cache", "the artwork cache was tidied back to its limit")
        }
    }

    func purgeMemory() {
        memoryGeneration &+= 1
        memory.removeAllObjects()
    }

    func clear() {
        clearGeneration &+= 1
        estimatedDiskUsage = nil
        for request in inFlight.values { request.task.cancel() }
        inFlight.removeAll()
        memory.removeAllObjects()
        try? FileManager.default.removeItem(at: directory)
        try? FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
    }

    func diskUsage() -> Int {
        let keys: Set<URLResourceKey> = [.fileSizeKey]
        guard let contents = try? FileManager.default.contentsOfDirectory(
            at: directory, includingPropertiesForKeys: Array(keys)
        ) else { return 0 }
        return contents.reduce(0) { total, file in
            total + ((try? file.resourceValues(forKeys: keys).fileSize) ?? 0)
        }
    }

    private static func fileURL(for url: URL, in directory: URL) -> URL {
        let digest = SHA256.hash(data: Data(url.absoluteString.utf8))
        let name = digest.map { String(format: "%02x", $0) }.joined()
        return directory.appendingPathComponent(name).appendingPathExtension("img")
    }
}
