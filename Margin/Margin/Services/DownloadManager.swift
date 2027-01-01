import AppKit
import Observation
import WebKit

/// Tracks all downloads of the app (shared by every window). Files go straight to the
/// user's Downloads folder; the sandbox marks them as quarantined, so Gatekeeper checks
/// them on first open. The list itself lives in memory only.
@Observable
final class DownloadManager: NSObject {
    @Observable
    final class Item: Identifiable {
        enum State: Equatable {
            case running
            case finished
            case failed(String)
            case cancelled
        }

        let id = UUID()
        /// Started from a Tor tab. Shown with the Tor accent so it is clear where it came from.
        let isPrivate: Bool
        fileprivate(set) var filename: String
        fileprivate(set) var destination: URL?
        fileprivate(set) var state: State = .running
        fileprivate(set) var fractionCompleted: Double = 0
        fileprivate(set) var receivedBytes: Int64 = 0
        /// Expected size; zero or less when the server did not announce it.
        fileprivate(set) var totalBytes: Int64 = 0

        @ObservationIgnored fileprivate let download: WKDownload

        fileprivate init(download: WKDownload, isPrivate: Bool) {
            self.download = download
            self.isPrivate = isPrivate
            self.filename = download.originalRequest?.url?.lastPathComponent ?? "Download"
        }

        var isRunning: Bool { state == .running }
    }

    private(set) var items: [Item] = []

    @ObservationIgnored private var progressTask: Task<Void, Never>?

    var runningCount: Int { items.filter(\.isRunning).count }

    // MARK: Actions

    func track(_ download: WKDownload, isPrivate: Bool) {
        download.delegate = self
        items.insert(Item(download: download, isPrivate: isPrivate), at: 0)
        updateDockBadge()
        startProgressUpdates()
    }

    func cancel(_ item: Item) {
        guard item.isRunning else { return }
        item.state = .cancelled
        item.download.cancel { _ in }
        removePartialFile(of: item)
        updateDockBadge()
    }

    func reveal(_ item: Item) {
        guard let destination = item.destination,
              FileManager.default.fileExists(atPath: destination.path) else { return }
        NSWorkspace.shared.activateFileViewerSelecting([destination])
    }

    func remove(_ item: Item) {
        guard !item.isRunning else { return }
        items.removeAll { $0 === item }
    }

    func clearInactive() {
        items.removeAll { !$0.isRunning }
    }

    // MARK: Progress

    /// WKDownload reports progress through `Progress`; polling it while something runs is
    /// simpler and cheaper than KVO across threads.
    private func startProgressUpdates() {
        guard progressTask == nil else { return }
        progressTask = Task { [weak self] in
            while let self, self.items.contains(where: \.isRunning) {
                for item in self.items where item.isRunning {
                    let progress = item.download.progress
                    item.receivedBytes = progress.completedUnitCount
                    if progress.totalUnitCount > 0 {
                        item.totalBytes = progress.totalUnitCount
                        item.fractionCompleted = progress.fractionCompleted
                    }
                }
                try? await Task.sleep(for: .milliseconds(250))
            }
            self?.progressTask = nil
        }
    }

    private func item(for download: WKDownload) -> Item? {
        items.first { $0.download === download }
    }

    private func updateDockBadge() {
        let running = runningCount
        NSApp.dockTile.badgeLabel = running > 0 ? "\(running)" : nil
    }

    private func removePartialFile(of item: Item) {
        guard let destination = item.destination else { return }
        try? FileManager.default.removeItem(at: destination)
    }

    // MARK: File names

    /// Strips path separators and hidden-file dots so a server cannot choose the location.
    static func sanitizedFilename(_ suggested: String) -> String {
        var name = suggested
            .replacingOccurrences(of: "/", with: "-")
            .replacingOccurrences(of: ":", with: "-")
            .trimmingCharacters(in: .whitespacesAndNewlines.union(.controlCharacters))
        while name.hasPrefix(".") { name.removeFirst() }
        if name.isEmpty { name = "Download" }
        if name.count > 200 {
            let ext = (name as NSString).pathExtension
            name = String(name.prefix(190)) + (ext.isEmpty ? "" : "." + ext)
        }
        return name
    }

    /// "file.pdf" → "file (1).pdf" if taken on disk or by another running download.
    private func uniqueDestination(for filename: String, in directory: URL) -> URL {
        let base = (filename as NSString).deletingPathExtension
        let ext = (filename as NSString).pathExtension
        let reserved = Set(items.filter(\.isRunning).compactMap { $0.destination?.lastPathComponent })

        var candidate = filename
        var counter = 1
        while FileManager.default.fileExists(atPath: directory.appendingPathComponent(candidate).path)
                || reserved.contains(candidate) {
            candidate = ext.isEmpty ? "\(base) (\(counter))" : "\(base) (\(counter)).\(ext)"
            counter += 1
        }
        return directory.appendingPathComponent(candidate)
    }
}

// MARK: - WKDownloadDelegate

extension DownloadManager: WKDownloadDelegate {
    func download(
        _ download: WKDownload,
        decideDestinationUsing response: URLResponse,
        suggestedFilename: String
    ) async -> URL? {
        guard let item = item(for: download), item.isRunning else { return nil }
        guard let directory = FileManager.default.urls(for: .downloadsDirectory, in: .userDomainMask).first else {
            item.state = .failed(String(localized: "Downloads-Ordner nicht gefunden."))
            updateDockBadge()
            return nil
        }
        let destination = uniqueDestination(for: Self.sanitizedFilename(suggestedFilename), in: directory)
        item.filename = destination.lastPathComponent
        item.destination = destination
        if response.expectedContentLength > 0 {
            item.totalBytes = response.expectedContentLength
        }
        return destination
    }

    func downloadDidFinish(_ download: WKDownload) {
        guard let item = item(for: download) else { return }
        item.state = .finished
        item.fractionCompleted = 1
        if item.totalBytes <= 0 { item.totalBytes = item.receivedBytes }
        updateDockBadge()
        if !NSApp.isActive { NSApp.requestUserAttention(.informationalRequest) }
    }

    func download(_ download: WKDownload, didFailWithError error: Error, resumeData: Data?) {
        guard let item = item(for: download), item.state != .cancelled else { return }
        item.state = .failed(error.localizedDescription)
        removePartialFile(of: item)
        updateDockBadge()
    }
}
