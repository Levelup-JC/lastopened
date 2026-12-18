import Foundation

/// Filename search over Spotlight. Everything here runs on the main actor,
/// which is the thread NSMetadataQuery delivers its notifications on.
@MainActor
final class SpotlightSearch: NSObject {
    private var query: NSMetadataQuery?
    private var timeout: Task<Void, Never>?
    private var pending: ((Result<[FileHit], SpotlightFailure>) -> Void)?
    private var limit: Int?
    private var keep: ((FileHit) -> Bool)?

    func stop() {
        finish(.success([]), deliver: false)
    }

    /// `limit` caps what comes back. `keep` drops non-matching paths while collecting, so a
    /// common file name does not fill the cap before the caller's path filter runs.
    func search(nameContains text: String, under root: URL, limit: Int?, keep: ((FileHit) -> Bool)? = nil) async -> Result<[FileHit], SpotlightFailure> {
        // Leave a query that is still gathering alone. Stopping it drops the result the caller is waiting for.
        guard pending == nil else {
            return .failure(SpotlightFailure(message: "上一次搜索还没结束"))
        }
        return await withCheckedContinuation { continuation in
            let metadata = NSMetadataQuery()
            metadata.searchScopes = [root as NSURL]
            metadata.predicate = NSPredicate(format: "kMDItemFSName CONTAINS[cd] %@", text)
            metadata.sortDescriptors = [
                NSSortDescriptor(key: "kMDItemLastUsedDate", ascending: false),
                NSSortDescriptor(key: "kMDItemContentModificationDate", ascending: false),
            ]

            pending = { continuation.resume(returning: $0) }
            self.limit = limit
            self.keep = keep
            query = metadata

            NotificationCenter.default.addObserver(
                self,
                selector: #selector(gatheringFinished(_:)),
                name: .NSMetadataQueryDidFinishGathering,
                object: metadata
            )

            if !metadata.start() {
                finish(.failure(SpotlightFailure(message: "Spotlight 没有启动搜索")))
                return
            }

            timeout = Task { [weak self] in
                try? await Task.sleep(nanoseconds: 8_000_000_000)
                guard !Task.isCancelled else { return }
                self?.finish(.failure(SpotlightFailure(message: "搜索超时")))
            }
        }
    }

    @objc private func gatheringFinished(_ notification: Notification) {
        guard let metadata = notification.object as? NSMetadataQuery else { return }
        metadata.disableUpdates()
        let hits = Self.collect(metadata, limit: limit, keep: keep)
        finish(.success(hits))
    }

    private func finish(_ result: Result<[FileHit], SpotlightFailure>, deliver: Bool = true) {
        timeout?.cancel()
        timeout = nil
        if let query { NotificationCenter.default.removeObserver(self, name: .NSMetadataQueryDidFinishGathering, object: query) }
        query?.stop()
        query = nil
        let callback = pending
        pending = nil
        if deliver { callback?(result) }
    }

    private static func collect(_ query: NSMetadataQuery, limit: Int?, keep: ((FileHit) -> Bool)?) -> [FileHit] {
        var hits: [FileHit] = []
        let cap = limit ?? query.resultCount
        for index in 0..<query.resultCount {
            guard hits.count < cap else { break }
            guard let item = query.result(at: index) as? NSMetadataItem else { continue }
            let name = item.value(forAttribute: "kMDItemFSName") as? String ?? ""
            let path = item.value(forAttribute: "kMDItemPath") as? String
                ?? (item.value(forAttribute: NSMetadataItemPathKey) as? String)
                ?? ""
            guard !path.isEmpty, !name.isEmpty, !name.hasPrefix(".") else { continue }
            let hit = FileHit(
                    id: path,
                    name: name,
                    path: path,
                    lastUsed: item.value(forAttribute: "kMDItemLastUsedDate") as? Date,
                    modified: item.value(forAttribute: "kMDItemContentModificationDate") as? Date
                )
            if let keep, !keep(hit) { continue }
            hits.append(hit)
        }
        return hits
    }
}
