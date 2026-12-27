import Foundation

/// Each request owns its query. All mutable Foundation objects live on one serial queue.
final class SpotlightSearch: @unchecked Sendable {
    private let queue = OperationQueue()
    private let root: SearchRoot
    private let parsed: PathQuery
    private var metadata: NSMetadataQuery?
    private var observers: [NSObjectProtocol] = []
    enum Update: Sendable { case rows([FileHit]), unavailable }
    private var continuation: AsyncStream<Update>.Continuation?
    private var sentFirst = false
    private var stopped = false
    private let cancellation = Progress(totalUnitCount: 1)

    init(_ root: SearchRoot, _ parsed: PathQuery) {
        self.root = root
        self.parsed = parsed
        queue.maxConcurrentOperationCount = 1
        queue.qualityOfService = .userInitiated
    }

    func results() -> AsyncStream<Update> {
        AsyncStream { stream in
            stream.onTermination = { [self] _ in
                cancellation.cancel()
                queue.addOperation { self.stop() }
            }
            queue.addOperation {
                guard !self.stopped else { stream.finish(); return }
                self.continuation = stream
                let q = NSMetadataQuery()
                self.metadata = q
                q.operationQueue = self.queue
                q.searchScopes = [self.root.url as NSURL]
                q.notificationBatchingInterval = 0.08
                q.predicate = NSPredicate(format: "kMDItemFSName CONTAINS[cd] %@", self.parsed.fileNameContains)
                q.sortDescriptors = [
                    NSSortDescriptor(key: "kMDItemLastUsedDate", ascending: false),
                    NSSortDescriptor(key: "kMDItemContentModificationDate", ascending: false),
                ]
                for (name, final) in [(Notification.Name.NSMetadataQueryGatheringProgress, false),
                                      (.NSMetadataQueryDidFinishGathering, true)] {
                    self.observers.append(NotificationCenter.default.addObserver(forName: name, object: q,
                            queue: nil) { [weak self] _ in
                        self?.queue.addOperation { [weak self] in self?.collect(final: final) }
                    })
                }
                guard q.start() else { stream.yield(.unavailable); self.stop(); return }
                DispatchQueue.global().asyncAfter(deadline: .now() + 2) { [weak self] in
                    self?.queue.addOperation { [weak self] in
                        guard let self, !self.stopped else { return }
                        // A progress snapshot is never a complete answer on timeout.
                        self.continuation?.yield(.unavailable)
                        self.stop()
                    }
                }
            }
        }
    }

    private func stop() {
        guard !stopped else { return }
        stopped = true
        for observer in observers { NotificationCenter.default.removeObserver(observer) }
        observers.removeAll()
        metadata?.stop()
        metadata = nil
        continuation?.finish()
        continuation = nil
    }

    private func collect(final: Bool) {
        guard let q = metadata, final || !sentFirst else { return }
        q.disableUpdates()
        var hits: [FileHit] = []
        var limit = CandidateLimit()
        for index in 0..<q.resultCount {
            if cancellation.isCancelled || (!final && hits.count >= 8) { break }
            guard let item = q.result(at: index) as? NSMetadataItem,
                  let path = item.value(forAttribute: "kMDItemPath") as? String,
                  root.contains(path),
                  let name = path.split(separator: "/").last, !name.hasPrefix("."),
                  !root.excludes(path, application: name.lowercased().hasSuffix(".app")),
                  let score = parsed.score(path) else { continue }
            // Missing dates are common. NSMetadataItem.values(forAttributes:) can throw for nil values.
            hits.append(FileHit(id: path, name: String(name), path: path,
                                lastUsed: item.value(forAttribute: "kMDItemLastUsedDate") as? Date,
                                modified: item.value(forAttribute: "kMDItemContentModificationDate") as? Date,
                                matchScore: score))
            if !sentFirst && hits.count == 1 {
                continuation?.yield(.rows(hits))
                sentFirst = true
            }
            if limit.reached(afterApplication: name.lowercased().hasSuffix(".app")) { break }
        }
        q.enableUpdates()
        if hits.count > 1 || final {
            continuation?.yield(.rows(hits))
            sentFirst = true
        }
        if final { stop() }
    }
}
