import CryptoKit
import Foundation

/// Bounded immutable-image cache; filenames contain no source path or credentials.
/// The caller scopes the directory to the configured server, and purges on removal.
public actor PhotoCache {
    private let directory: URL
    private let limit: Int
    private let maxMemoryBytes: Int
    private var memory: [String: Data] = [:]
    private var order: [String] = []
    private var memoryBytes = 0
    public init(directory: URL, limit: Int = 24, maxMemoryBytes: Int = 32 * 1024 * 1024) {
        self.directory = directory
        self.limit = max(1, limit)
        self.maxMemoryBytes = max(1, maxMemoryBytes)
    }
    private func key(_ value: String) -> String {
        SHA256.hash(data: Data(value.utf8)).map { String(format: "%02x", $0) }.joined()
    }
    public func data(for value: String) -> Data? {
        let name = key(value)
        if let data = memory[name] {
            order.removeAll { $0 == name }
            order.append(name)
            return data
        }
        guard let data = try? Data(contentsOf: directory.appendingPathComponent(name)) else { return nil }
        remember(data, name: name)
        return data
    }
    public func insert(_ data: Data, for value: String) {
        let name = key(value)
        remember(data, name: name)
        do {
            try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
            try data.write(to: directory.appendingPathComponent(name), options: [.atomic, .completeFileProtection])
            var values = URLResourceValues()
            values.isExcludedFromBackup = true
            var folder = directory
            try folder.setResourceValues(values)
            let files = try FileManager.default.contentsOfDirectory(
                at: directory, includingPropertiesForKeys: [.contentModificationDateKey])
            let sorted = files.sorted {
                ((try? $0.resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate)
                    ?? .distantPast)
                    > ((try? $1.resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate)
                        ?? .distantPast)
            }
            for file in sorted.dropFirst(limit) { try? FileManager.default.removeItem(at: file) }
        } catch {
            // Cache failure must not prevent a live image from displaying.
        }
    }
    public func purgeMemory() {
        memory.removeAll()
        order.removeAll()
        memoryBytes = 0
    }
    public func clear() {
        purgeMemory()
        try? FileManager.default.removeItem(at: directory)
    }
    private func remember(_ data: Data, name: String) {
        if let existing = memory.removeValue(forKey: name) { memoryBytes -= existing.count }
        order.removeAll { $0 == name }
        guard data.count <= maxMemoryBytes else { return }
        memory[name] = data
        memoryBytes += data.count
        order.append(name)
        while order.count > limit || memoryBytes > maxMemoryBytes, !order.isEmpty {
            let evicted = order.removeFirst()
            if let removed = memory.removeValue(forKey: evicted) { memoryBytes -= removed.count }
        }
    }
}

/// Media requests must never follow redirects to a different host.
public final class PhotoSessionDelegate: NSObject, URLSessionTaskDelegate, Sendable {
    public func urlSession(
        _ session: URLSession, task: URLSessionTask,
        willPerformHTTPRedirection response: HTTPURLResponse,
        newRequest request: URLRequest,
        completionHandler: @escaping @Sendable (URLRequest?) -> Void
    ) {
        completionHandler(nil)
    }
}
