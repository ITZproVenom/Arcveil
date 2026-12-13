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

    private let memory = NSCache<NSURL, UIImage>()
    private let directory: URL
    private var inFlight: [URL: Task<UIImage?, Never>] = [:]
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

    func image(for url: URL) async -> UIImage? {
        guard !Task.isCancelled, url.scheme?.lowercased() == "https" else { return nil }
        if let cached = memory.object(forKey: url as NSURL) { return cached }

        // Coalesce concurrent requests for the same artwork; a grid asks for
        // the same poster from several cells at once while scrolling.
        if let existing = inFlight[url] {
            let generation = clearGeneration
            let result = await existing.value
            return generation == clearGeneration ? result : nil
        }

        let generation = clearGeneration
        let memoryEpoch = memoryGeneration
        let task = Task<UIImage?, Never> { [directory] in
            while activeDownloads >= downloadLimit {
                guard !Task.isCancelled, generation == clearGeneration else { return nil }
                try? await Task.sleep(for: .milliseconds(30))
            }
            guard !Task.isCancelled, generation == clearGeneration else { return nil }
            activeDownloads += 1
            defer { activeDownloads -= 1 }
            let file = Self.fileURL(for: url, in: directory)
            if let data = try? Data(contentsOf: file), let image = Self.decode(data) {
                return image
            }
            var request = URLRequest(url: url)
            request.timeoutInterval = 20
            guard let (data, response) = try? await URLSession.shared.data(for: request),
                  let http = response as? HTTPURLResponse,
                  (200...299).contains(http.statusCode),
                  let image = Self.decode(data) else {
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

        inFlight[url] = task
        let image = await task.value
        guard generation == clearGeneration else { return nil }
        inFlight[url] = nil
        if let image, memoryEpoch == memoryGeneration {
            // Without a cost the total cost limit never applies and the cache
            // is bounded only by its count, which for artwork is the
            // difference between 64 MB and several hundred.
            memory.setObject(image, forKey: url as NSURL, cost: Self.cost(of: image))
        }
        return image
    }

    // Decode at display size off the main actor. A 4K image otherwise
    // needs more memory than the entire in-memory poster cache budget.
    private static func decode(_ data: Data) -> UIImage? {
        guard let source = CGImageSourceCreateWithData(data as CFData, nil) else { return nil }
        let options: [CFString: Any] = [
            kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceCreateThumbnailWithTransform: true,
            kCGImageSourceShouldCacheImmediately: true,
            kCGImageSourceThumbnailMaxPixelSize: 1280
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
        for task in inFlight.values { task.cancel() }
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
