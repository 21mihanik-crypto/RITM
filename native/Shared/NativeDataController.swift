import Foundation
import SwiftUI
import UniformTypeIdentifiers
#if os(macOS)
import AppKit
#elseif os(iOS)
import UIKit
#endif

struct RitmCloudStatus: Equatable {
    var connected = false
    var syncing = false
    var pending = false
    var peerSeen = false
    var status = "disconnected"
    var folder: String?
    var lastSync: String?
    var error: String?
}
typealias NativeCloudStatus = RitmCloudStatus

/// Only explicit user-selected folders, retaining security-scoped access with a bookmark.
/// Local storage remains authoritative and does not wait on iCloud availability.
@MainActor
final class NativeDataController: ObservableObject {
    @Published private(set) var cloudStatus = RitmCloudStatus()
    var onChange: (() -> Void)?
    var onStatus: ((RitmCloudStatus) -> Void)?
    private let store: StateStore
    private let bookmarkURL: URL
    private let enabled: Bool
    private var bookmark: Data?
    private var timer: Timer?
    private var activationObserver: NSObjectProtocol?
    private var busy = false
    private var again = false
    private var generation = UUID()

    init(store: StateStore, dataRoot: URL? = nil, enabled: Bool = true) {
        self.store = store
        self.enabled = enabled
        let support = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first
            ?? URL(fileURLWithPath: NSHomeDirectory(), isDirectory: true).appendingPathComponent("Library/Application Support", isDirectory: true)
        bookmarkURL = (dataRoot ?? support.appendingPathComponent("Ritm", isDirectory: true)).appendingPathComponent("cloud-folder.bookmark")
        if enabled { bookmark = try? Data(contentsOf: bookmarkURL) }
        if bookmark != nil {
            cloudStatus.connected = true
            cloudStatus.pending = true
            cloudStatus.status = "pending"
        }
    }

    nonisolated private static func makeBookmark(_ url: URL) throws -> Data {
        #if os(macOS)
        return try url.bookmarkData(options: [.withSecurityScope], includingResourceValuesForKeys: [.nameKey], relativeTo: nil)
        #else
        return try url.bookmarkData(options: [.minimalBookmark], includingResourceValuesForKeys: [.nameKey], relativeTo: nil)
        #endif
    }
    nonisolated private static func resolveBookmark(_ data: Data, stale: inout Bool) throws -> URL {
        #if os(macOS)
        return try URL(resolvingBookmarkData: data, options: [.withSecurityScope, .withoutUI], relativeTo: nil, bookmarkDataIsStale: &stale)
        #else
        return try URL(resolvingBookmarkData: data, options: [], relativeTo: nil, bookmarkDataIsStale: &stale)
        #endif
    }
    private func publish(_ status: RitmCloudStatus) {
        cloudStatus = status
        onStatus?(status)
    }
    private func saveBookmark(_ data: Data) throws {
        try FileManager.default.createDirectory(at: bookmarkURL.deletingLastPathComponent(), withIntermediateDirectories: true)
        try data.write(to: bookmarkURL, options: .atomic)
        bookmark = data
    }

    func connectFolder(_ url: URL) {
        guard enabled else { return }
        guard !busy else { return }
        do {
            guard url.startAccessingSecurityScopedResource() else { throw URLError(.noPermissionsToReadFile) }
            defer { url.stopAccessingSecurityScopedResource() }
            // fileImporter grants scoped URL; never persist a guessed folder or expand permissions.
            let values = try url.resourceValues(forKeys: [.isDirectoryKey, .nameKey])
            guard values.isDirectory == true else { throw URLError(.fileDoesNotExist) }
            try saveBookmark(Self.makeBookmark(url))
            generation = UUID()
            var next = RitmCloudStatus()
            next.connected = true
            next.pending = true
            next.status = "pending"
            next.folder = values.name ?? url.lastPathComponent
            publish(next)
            synchronize()
        } catch {
            var next = cloudStatus
            next.error = "Не удалось подключить папку. Выбери её в iCloud Drive ещё раз."
            if !next.connected { next.status = "permission" }
            publish(next)
        }
    }
    func disconnect() {
        guard !busy else { return }
        do {
            if FileManager.default.fileExists(atPath: bookmarkURL.path) { try FileManager.default.removeItem(at: bookmarkURL) }
            generation = UUID()
            bookmark = nil
            again = false
            publish(RitmCloudStatus())
        } catch {
            var next = cloudStatus
            next.status = "error"
            next.error = "Не удалось отключить сохранённую папку."
            publish(next)
        }
    }
    func startMonitoring() {
        guard enabled, timer == nil else { return }
        timer = Timer.scheduledTimer(withTimeInterval: 10, repeats: true) { [weak self] _ in
            Task { @MainActor in self?.syncIfActive() }
        }
        #if os(macOS)
        let notification = NSApplication.didBecomeActiveNotification
        #else
        let notification = UIApplication.didBecomeActiveNotification
        #endif
        activationObserver = NotificationCenter.default.addObserver(forName: notification, object: nil, queue: .main) { [weak self] _ in
            Task { @MainActor in self?.synchronize() }
        }
        synchronize()
    }
    func stopMonitoring() {
        timer?.invalidate(); timer = nil
        if let observer = activationObserver { NotificationCenter.default.removeObserver(observer) }
        activationObserver = nil
        again = false
    }
    private func syncIfActive() {
        #if os(macOS)
        guard NSApplication.shared.isActive else { return }
        #else
        guard UIApplication.shared.applicationState == .active else { return }
        #endif
        synchronize()
    }
    func synchronize() {
        guard enabled, let selected = bookmark else { return }
        if busy { again = true; return }
        busy = true
        let requested = generation, store = store
        var working = cloudStatus; working.syncing = true; publish(working)
        // Provider downloads may run slowly; the state store merges with any new local edits.
        DispatchQueue.global(qos: .utility).async { [weak self] in
            var outcome: [String: Any], refreshed: Data?
            do {
                var stale = false
                let folder = try Self.resolveBookmark(selected, stale: &stale)
                guard folder.startAccessingSecurityScopedResource() else { throw URLError(.noPermissionsToReadFile) }
                defer { folder.stopAccessingSecurityScopedResource() }
                let values = try folder.resourceValues(forKeys: [.isDirectoryKey, .nameKey])
                guard values.isDirectory == true else { throw URLError(.fileDoesNotExist) }
                if stale { refreshed = try Self.makeBookmark(folder) }
                outcome = store.synchronize(directory: folder)
                outcome["folder"] = values.name ?? folder.lastPathComponent
            } catch {
                outcome = ["pending": true, "status": "permission",
                           "error": "Папка недоступна. Выбери её заново или попробуй позже."]
            }
            DispatchQueue.main.async { [weak self] in
                guard let self else { return }
                self.busy = false
                guard self.generation == requested else { return }
                if let refreshed { try? self.saveBookmark(refreshed) }
                var next = self.cloudStatus
                next.connected = true
                next.syncing = false
                next.pending = outcome["pending"] as? Bool ?? false
                next.status = outcome["status"] as? String ?? "error"
                next.peerSeen = next.peerSeen || (outcome["peerSeen"] as? Bool == true)
                next.folder = outcome["folder"] as? String ?? next.folder
                next.lastSync = outcome["lastSync"] as? String ?? next.lastSync
                next.error = outcome["error"] as? String
                self.publish(next)
                if outcome["changed"] as? Bool == true { self.onChange?() }
                if self.again { self.again = false; self.synchronize() }
            }
        }
    }
}

enum NativeBackup {
    private struct Backup: Codable {
        var format = "ritm-backup"
        var schema = 1
        var exportedAt: String
        var habits: [StateStore.Habit]
        var logs: [String: [String: Int]]
    }
    static func encode(habits: [StateStore.Habit], logs: [String: [String: Int]]) throws -> Data {
        let clean = try StateStore.validated(.init(habits: habits, logs: logs))
        let value = Backup(exportedAt: ISO8601DateFormatter().string(from: Date()), habits: clean.habits, logs: clean.logs)
        let encoder = JSONEncoder(); encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        return try encoder.encode(value)
    }
    static func decode(_ data: Data) throws -> StateStore.Contents {
        guard data.count <= 3_000_000 else { throw StateStore.Failure(413, "Файл слишком большой.") }
        let raw = try JSONDecoder().decode(StateStore.Contents.self, from: data)
        let clean = try StateStore.validated(raw)
        guard try JSONEncoder().encode(clean).count <= 750_000 else { throw StateStore.Failure(413, "Дневник слишком большой.") }
        return clean
    }
    static func read(_ url: URL) throws -> Data {
        let granted = url.startAccessingSecurityScopedResource()
        defer { if granted { url.stopAccessingSecurityScopedResource() } }
        let values = try url.resourceValues(forKeys: [.isRegularFileKey, .fileSizeKey])
        guard values.isRegularFile == true, let size = values.fileSize, size <= 3_000_000 else { throw URLError(.dataLengthExceedsMaximum) }
        let data = try Data(contentsOf: url, options: .mappedIfSafe)
        guard data.count <= 3_000_000 else { throw URLError(.dataLengthExceedsMaximum) }
        return data
    }
}

struct RitmBackupDocument: FileDocument {
    static var readableContentTypes: [UTType] { [.json] }
    static var writableContentTypes: [UTType] { [.json] }
    var data: Data
    init(data: Data = Data()) { self.data = data }
    init(configuration: ReadConfiguration) throws {
        guard let contents = configuration.file.regularFileContents, contents.count <= 3_000_000 else { throw CocoaError(.fileReadCorruptFile) }
        data = contents
    }
    func fileWrapper(configuration: WriteConfiguration) throws -> FileWrapper {
        FileWrapper(regularFileWithContents: data)
    }
}
