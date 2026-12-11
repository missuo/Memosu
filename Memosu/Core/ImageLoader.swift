import CryptoKit
import MemosKit
import UIKit

/// Loads images with the current account's bearer token (attachments and avatars are not public),
/// keeping them in memory and on disk so they appear instantly on the next launch.
///
/// Attachments never change once uploaded, so they are cached for good. Avatars can change, so a
/// cached avatar is shown right away and quietly refreshed once it is a day old.
final class ImageLoader {
    static let shared = ImageLoader()

    private let memory = NSCache<NSURL, UIImage>()
    private var inflight: [URL: Task<UIImage?, Never>] = [:]
    nonisolated private let directory: URL
    nonisolated private static let maxDiskBytes = 500 * 1024 * 1024
    nonisolated private static let avatarMaxAge: TimeInterval = 24 * 60 * 60

    private init() {
        memory.totalCostLimit = 120 * 1024 * 1024
        directory = FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("Images", isDirectory: true)
        try? FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        let directory = directory
        Task.detached(priority: .background) { Self.trim(directory) }
    }

    // MARK: Lookup

    /// Memory only; never blocks.
    func cached(_ url: URL) -> UIImage? { memory.object(forKey: url as NSURL) }

    /// Memory, then a small file on disk, read synchronously so cells don't flash a placeholder.
    func cachedSync(_ url: URL) -> UIImage? {
        if let hit = cached(url) { return hit }
        let file = fileURL(for: url)
        guard let size = (try? file.resourceValues(forKeys: [.fileSizeKey]))?.fileSize, size < 300 * 1024,
              let data = try? Data(contentsOf: file), let image = UIImage(data: data) else { return nil }
        store(image, for: url)
        if isStale(url, file: file) { Task { await refresh(url) } }
        return image
    }

    func image(for url: URL) async -> UIImage? {
        if let hit = cached(url) { return hit }
        let file = fileURL(for: url)
        if let image = await Self.decode(fileAt: file) {
            store(image, for: url)
            if isStale(url, file: file) { Task { await refresh(url) } }
            return image
        }
        return await download(url)
    }

    func data(for url: URL) async throws -> Data {
        let req = AccountStore.shared.client?.authorizedRequest(for: url) ?? URLRequest(url: url)
        let (data, _) = try await AccountStore.session.data(for: req)
        return data
    }

    /// Clears memory and disk, e.g. after signing out.
    func removeAll() {
        memory.removeAllObjects()
        let directory = directory
        Task.detached(priority: .utility) {
            try? FileManager.default.removeItem(at: directory)
            try? FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        }
    }

    // MARK: Network

    private func download(_ url: URL) async -> UIImage? {
        if let task = inflight[url] { return await task.value }
        // The client only attaches the token for its own host.
        let req = AccountStore.shared.client?.authorizedRequest(for: url) ?? URLRequest(url: url)
        let file = fileURL(for: url)
        let task = Task<UIImage?, Never> {
            guard let (data, response) = try? await AccountStore.session.data(for: req),
                  (response as? HTTPURLResponse).map({ (200..<300).contains($0.statusCode) }) ?? true,
                  let image = await Self.decode(data)
            else { return nil }
            await Self.write(data, to: file)
            return image
        }
        inflight[url] = task
        let image = await task.value
        inflight[url] = nil
        if let image { store(image, for: url) }
        return image
    }

    private func refresh(_ url: URL) async {
        guard inflight[url] == nil else { return }
        _ = await download(url)
    }

    // MARK: Storage

    private func store(_ image: UIImage, for url: URL) {
        let cost = Int(image.size.width * image.size.height * image.scale * image.scale * 4)
        memory.setObject(image, forKey: url as NSURL, cost: cost)
    }

    /// Keyed by the URL without its token, so each account's files stay separate by host and path.
    private func fileURL(for url: URL) -> URL {
        let digest = SHA256.hash(data: Data(url.absoluteString.utf8)).map { String(format: "%02x", $0) }.joined()
        return directory.appendingPathComponent(digest)
    }

    private func isStale(_ url: URL, file: URL) -> Bool {
        guard url.scheme != "data", url.path().contains("/avatar") else { return false }
        let modified = (try? file.resourceValues(forKeys: [.contentModificationDateKey]))?.contentModificationDate ?? .distantPast
        return Date().timeIntervalSince(modified) > Self.avatarMaxAge
    }

    @concurrent
    private nonisolated static func decode(_ data: Data) async -> UIImage? {
        guard let image = UIImage(data: data) else { return nil }
        return await image.byPreparingForDisplay() ?? image
    }

    @concurrent
    private nonisolated static func decode(fileAt file: URL) async -> UIImage? {
        guard let data = try? Data(contentsOf: file) else { return nil }
        return await decode(data)
    }

    @concurrent
    private nonisolated static func write(_ data: Data, to file: URL) async {
        try? data.write(to: file, options: .atomic)
    }

    /// Keeps the disk cache under its limit by removing the least recently written files.
    private nonisolated static func trim(_ directory: URL) {
        let keys: [URLResourceKey] = [.fileSizeKey, .contentModificationDateKey]
        guard let files = try? FileManager.default.contentsOfDirectory(at: directory, includingPropertiesForKeys: keys) else { return }
        var entries = files.compactMap { url -> (URL, Int, Date)? in
            guard let v = try? url.resourceValues(forKeys: Set(keys)) else { return nil }
            return (url, v.fileSize ?? 0, v.contentModificationDate ?? .distantPast)
        }
        var total = entries.reduce(0) { $0 + $1.1 }
        guard total > maxDiskBytes else { return }
        entries.sort { $0.2 < $1.2 }
        for (url, size, _) in entries where total > maxDiskBytes * 8 / 10 {
            try? FileManager.default.removeItem(at: url)
            total -= size
        }
    }
}

extension UIImageView {
    private static var taskKey: UInt8 = 0

    private var loadTask: Task<Void, Never>? {
        get { objc_getAssociatedObject(self, &Self.taskKey) as? Task<Void, Never> }
        set { objc_setAssociatedObject(self, &Self.taskKey, newValue, .OBJC_ASSOCIATION_RETAIN_NONATOMIC) }
    }

    func setImage(url: URL?, placeholder: UIImage? = nil) {
        loadTask?.cancel()
        guard let url else { image = placeholder; return }
        if let hit = ImageLoader.shared.cachedSync(url) { image = hit; return }
        image = placeholder
        loadTask = Task { [weak self] in
            let img = await ImageLoader.shared.image(for: url)
            guard !Task.isCancelled, let self, let img else { return }
            UIView.transition(with: self, duration: 0.18, options: .transitionCrossDissolve) { self.image = img }
        }
    }

    func cancelImageLoad() {
        loadTask?.cancel()
        loadTask = nil
    }
}
