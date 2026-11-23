#if os(iOS)
    import AVFoundation
    import Observation
    import OSLog

    /// Jellyfin titles saved to the phone for watching offline. iOS downloads
    /// them in the background, so they carry on when Stream isn't open.
    @MainActor
    @Observable
    final class MobileDownloads: NSObject {
        static let shared = MobileDownloads()

        enum State: String, Codable {
            case downloading
            case finished
            case failed
        }

        struct Record: Codable, Identifiable {
            var item: JellyfinItem
            var state: State
            var progress: Double
            /// Where iOS put the download, relative to the home folder, as
            /// Apple recommends; the absolute path changes between launches.
            var relativePath: String?
            var addedAt: Date
            /// Where it was left off on this phone.
            var position: Double?
            /// Watched to the end on this phone.
            var finishedWatching: Bool?
            /// Progress made offline that Jellyfin hasn't heard about yet.
            var needsProgressSync: Bool?

            var id: String { item.id }
        }

        private(set) var records: [String: Record] = [:]

        @ObservationIgnored private var session: AVAssetDownloadURLSession?
        @ObservationIgnored private var tasks: [String: URLSessionTask] = [:]
        @ObservationIgnored private let fileStore = JSONFileStore<[Record]>(
            fileName: "downloads.json",
            folderName: "Stream"
        )
        private static let logger = Logger(subsystem: "Stream", category: "Downloads")

        override private init() {
            super.init()
            for record in (try? fileStore.load(defaultValue: [])) ?? [] {
                records[record.id] = record
            }
            session = AVAssetDownloadURLSession(
                configuration: .background(withIdentifier: "com.lukeschenk.stream.downloads"),
                assetDownloadDelegate: self,
                delegateQueue: .main
            )
            reattach()
        }

        /// Downloads, newest first.
        var sorted: [Record] {
            records.values.sorted { $0.addedAt > $1.addedAt }
        }

        func record(for item: JellyfinItem) -> Record? {
            records[item.id]
        }

        /// The finished download's file, if it's still there.
        func localURL(for item: JellyfinItem) -> URL? {
            guard let record = records[item.id], record.state == .finished,
                  let path = record.relativePath
            else { return nil }
            let url = URL(fileURLWithPath: NSHomeDirectory()).appending(path: path)
            return FileManager.default.fileExists(atPath: url.path) ? url : nil
        }

        func posterURL(for item: JellyfinItem) -> URL? {
            let url = Self.postersFolder.appending(path: "\(item.id).jpg")
            return FileManager.default.fileExists(atPath: url.path) ? url : nil
        }

        // MARK: Downloading

        /// Asks Jellyfin for a phone-sized copy and starts saving it.
        func download(_ item: JellyfinItem, client: JellyfinClient, userID: String) async throws {
            guard records[item.id]?.state != .downloading, let session else { return }

            let source = try await client.playbackSource(
                itemID: item.id,
                userID: userID,
                profile: .download,
                forceTranscode: true
            )
            let title = [item.seriesName, item.episodeLabel, item.displayTitle].compactMap { $0 }
                .joined(separator: " · ")
            let configuration = AVAssetDownloadConfiguration(asset: AVURLAsset(url: source.url), title: title)
            let task = session.makeAssetDownloadTask(downloadConfiguration: configuration)
            task.taskDescription = item.id
            tasks[item.id] = task

            records[item.id] = Record(item: item, state: .downloading, progress: 0, relativePath: nil, addedAt: Date())
            save()
            task.resume()

            // The poster too, so the list looks right offline.
            if let posterURL = client.posterURL(for: item, maxWidth: 400),
               let (data, _) = try? await URLSession.shared.data(from: posterURL)
            {
                try? FileManager.default.createDirectory(at: Self.postersFolder, withIntermediateDirectories: true)
                try? data.write(to: Self.postersFolder.appending(path: "\(item.id).jpg"))
            }
        }

        /// Cancels a download in progress, or deletes a finished one.
        func remove(_ item: JellyfinItem) {
            tasks[item.id]?.cancel()
            tasks[item.id] = nil
            if let path = records[item.id]?.relativePath {
                try? FileManager.default.removeItem(at: URL(fileURLWithPath: NSHomeDirectory()).appending(path: path))
            }
            try? FileManager.default.removeItem(at: Self.postersFolder.appending(path: "\(item.id).jpg"))
            records[item.id] = nil
            save()
        }

        // MARK: Offline progress

        /// Where to start the download, if this phone left off partway.
        func startPosition(for item: JellyfinItem) -> Double? {
            guard let record = records[item.id], record.finishedWatching != true else { return nil }
            return record.position
        }

        /// Keeps where a download was left off, and whether Jellyfin knows.
        func saveProgress(for itemID: String, seconds: Double, duration: Double, reachedServer: Bool) {
            update(itemID) { record in
                record.position = seconds
                record.finishedWatching = duration > 0 && seconds >= duration * Self.finishedFraction
                if !reachedServer { record.needsProgressSync = true }
            }
            save()
        }

        /// Watched past this much counts as finished, as Jellyfin does.
        static let finishedFraction = 0.9

        /// Sends progress made offline to Jellyfin, so other devices carry on
        /// from there. Never moves the server's position backwards.
        func syncOfflineProgress(client: JellyfinClient, userID: String) async {
            for record in records.values where record.needsProgressSync == true {
                let id = record.id
                do {
                    let server = try await client.itemDetails(itemID: id, userID: userID).item
                    if record.finishedWatching == true {
                        if !server.isPlayed {
                            _ = try await client.setPlayed(true, itemID: id, userID: userID)
                        }
                    } else if let position = record.position, !server.isPlayed,
                              position > server.resumePositionSeconds
                    {
                        try await client.saveProgress(seconds: position, itemID: id, userID: userID)
                    }
                    update(id) { $0.needsProgressSync = nil }
                    Self.logger.notice("Synced offline progress")
                } catch {
                    // Still offline; try again next time.
                    return
                }
            }
            save()
        }

        // MARK: Bookkeeping

        private static var postersFolder: URL {
            URL.applicationSupportDirectory.appending(path: "Stream/DownloadPosters")
        }

        /// Picks up downloads that carried on while Stream was closed.
        private func reattach() {
            session?.getAllTasks { [weak self] running in
                Task { @MainActor in
                    guard let self else { return }
                    for task in running {
                        if let id = task.taskDescription {
                            self.tasks[id] = task
                        }
                    }
                    // Anything marked downloading with no task has stopped.
                    for (id, record) in self.records where record.state == .downloading && self.tasks[id] == nil {
                        self.records[id]?.state = record.relativePath == nil ? .failed : .finished
                    }
                    self.save()
                }
            }
        }

        private func save() {
            try? fileStore.save(Array(records.values))
        }

        fileprivate func update(_ id: String, _ change: (inout Record) -> Void) {
            guard var record = records[id] else { return }
            change(&record)
            records[id] = record
        }

        fileprivate func finish(_ id: String, error: Error?) {
            tasks[id] = nil
            update(id) { record in
                if let error, (error as NSError).code != NSURLErrorCancelled {
                    Self.logger.error("Download failed: \(error.localizedDescription, privacy: .public)")
                    record.state = .failed
                } else if error == nil {
                    record.state = .finished
                    record.progress = 1
                }
            }
            save()
        }
    }

    extension MobileDownloads: AVAssetDownloadDelegate {
        nonisolated func urlSession(
            _: URLSession,
            assetDownloadTask: AVAssetDownloadTask,
            willDownloadTo location: URL
        ) {
            guard let id = assetDownloadTask.taskDescription else { return }
            let path = location.relativePath
            Task { @MainActor in
                self.update(id) { $0.relativePath = path }
                self.save()
            }
        }

        nonisolated func urlSession(
            _: URLSession,
            assetDownloadTask: AVAssetDownloadTask,
            didLoad _: CMTimeRange,
            totalTimeRangesLoaded loadedTimeRanges: [NSValue],
            timeRangeExpectedToLoad: CMTimeRange
        ) {
            guard let id = assetDownloadTask.taskDescription else { return }
            let expected = timeRangeExpectedToLoad.duration.seconds
            let loaded = loadedTimeRanges.map { $0.timeRangeValue.duration.seconds }.reduce(0, +)
            guard expected > 0 else { return }
            let progress = min(loaded / expected, 1)
            Task { @MainActor in
                self.update(id) { $0.progress = progress }
            }
        }

        nonisolated func urlSession(_: URLSession, task: URLSessionTask, didCompleteWithError error: Error?) {
            guard let id = task.taskDescription else { return }
            Task { @MainActor in
                self.finish(id, error: error)
            }
        }
    }
#endif
