import Foundation
import WebKit
import SwiftUI
import UniformTypeIdentifiers
#if os(macOS)
import AppKit
#elseif os(iOS)
import UIKit
#endif

/// Appearance is shared between the injected web view and the safe-area background.
final class ShellAppearance: ObservableObject {
    @Published var theme = "system"

    var colorScheme: ColorScheme? {
        switch theme {
        case "light": return .light
        case "dark": return .dark
        default: return nil
        }
    }
}

@MainActor
final class LocalBridge: NSObject, WKScriptMessageHandlerWithReply {
    private let mirrorURL: URL
    private let bookmarkURL: URL
    private var cloudBookmark: Data?
    private var cloudTimer: Timer?
    private var activationObserver: NSObjectProtocol?
    private var cloudStatus: [String: Any] = ["connected": false, "syncing": false, "pending": false, "status": "disconnected"]
    private var cloudBusy = false
    private var cloudAgain = false
    private var peersObserved = false
    private let stateStore = StateStore.shared
    private let appearance: ShellAppearance
    private var storage: [String: String]
    weak var webView: WKWebView?

    #if os(iOS)
    private var pickerReply: ((Any?, String?) -> Void)?
    private enum PickerMode { case backupImport, backupExport, cloudFolder }
    private var pickerMode = PickerMode.backupImport
    private var temporaryDirectory: URL?
    #endif

    init(appearance: ShellAppearance) {
        self.appearance = appearance
        let appSupport = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first
            ?? URL(fileURLWithPath: NSHomeDirectory(), isDirectory: true).appendingPathComponent("Library/Application Support")
        mirrorURL = appSupport.appendingPathComponent("Ritm", isDirectory: true)
            .appendingPathComponent("web-storage-v1.json", isDirectory: false)
        bookmarkURL = appSupport.appendingPathComponent("Ritm", isDirectory: true)
            .appendingPathComponent("cloud-folder.bookmark", isDirectory: false)
        cloudBookmark = try? Data(contentsOf: bookmarkURL)
        storage = (try? Data(contentsOf: mirrorURL))
            .flatMap { try? JSONDecoder().decode([String: String].self, from: $0) } ?? [:]
        super.init()
        if cloudBookmark != nil {
            cloudStatus = ["connected": true, "syncing": false, "pending": true, "status": "pending"]
        }
        let theme = storage["ritm.theme"] ?? "system"
        // Avoid a synchronous SwiftUI publication while makeView is in progress.
        Task { @MainActor [weak appearance] in appearance?.theme = theme }
    }

    func script() -> String {
        let raw = (try? JSONSerialization.data(withJSONObject: storage, options: [.sortedKeys])) ?? Data("{}".utf8)
        let encoded = raw.base64EncodedString()
        let url = Bundle.main.url(forResource: "NativeBridge", withExtension: "js")
            ?? Bundle.main.url(forResource: "NativeBridge", withExtension: "js", subdirectory: "Shared")
        let source = url.flatMap { try? String(contentsOf: $0, encoding: .utf8) } ?? ""
        return "window.__RITM_NATIVE_STORAGE__ = JSON.parse(new TextDecoder().decode(Uint8Array.from(atob('" + encoded + "'), c => c.charCodeAt(0))));\n" + source
    }

    func userContentController(_ userContentController: WKUserContentController, didReceive message: WKScriptMessage,
                               replyHandler: @escaping (Any?, String?) -> Void) {
        // Commands are available only to the app's bundled page, never to a child frame or website.
        guard message.frameInfo.isMainFrame,
              let url = message.frameInfo.request.url,
              url.scheme == "ritm", url.host == "app", url.port == nil,
              ["/", "/index.html", ""].contains(url.path),
              let body = message.body as? [String: Any], let command = body["command"] as? String else {
            replyHandler(nil, "Недопустимый источник запроса.")
            return
        }
        switch command {
        case "api":
            guard let path = body["path"] as? String, ["/api/state", "/api/ops"].contains(path),
                  let method = body["method"] as? String else {
                replyHandler(nil, "Недопустимый запрос.")
                return
            }
            let packet = stateStore.handle(path: path, method: method, body: body["body"] as? String)
            replyHandler(packet, nil)
            if method == "POST", packet["status"] as? Int == 200 { triggerCloudSync() }
        case "storageSet":
            guard let key = body["key"] as? String, allowedKey(key),
                  let value = body["value"] as? String, value.utf8.count <= 2_000_000 else {
                replyHandler(nil, "Недопустимое значение.")
                return
            }
            do {
                var next = storage
                next[key] = value
                try saveMirror(next)
            } catch { replyHandler(nil, "Не удалось сохранить данные."); return }
            if key == "ritm.theme", ["system", "light", "dark"].contains(value), appearance.theme != value {
                appearance.theme = value
            }
            replyHandler(true, nil)
        case "storageRemove":
            guard let key = body["key"] as? String, allowedKey(key) else { replyHandler(nil, "Недопустимое значение."); return }
            do {
                var next = storage
                next.removeValue(forKey: key)
                try saveMirror(next)
            } catch { replyHandler(nil, "Не удалось сохранить данные."); return }
            if key == "ritm.theme" { appearance.theme = "system" }
            replyHandler(true, nil)
        case "cloudStatus":
            replyHandler(cloudStatus, nil)
        case "cloudPickFolder":
            guard !cloudBusy else { replyHandler(nil, "Дождись завершения синхронизации."); return }
            beginFolderPicker(reply: replyHandler)
        case "cloudSync":
            triggerCloudSync()
            replyHandler(cloudStatus, nil)
        case "cloudDisconnect":
            guard !cloudBusy else { replyHandler(nil, "Дождись завершения синхронизации."); return }
            do {
                if FileManager.default.fileExists(atPath: bookmarkURL.path) {
                    try FileManager.default.removeItem(at: bookmarkURL)
                }
                cloudBookmark = nil
                peersObserved = false
                cloudStatus = ["connected": false, "syncing": false, "pending": false, "status": "disconnected"]
                emitCloudStatus()
                replyHandler(cloudStatus, nil)
            } catch { replyHandler(nil, "Не удалось отключить папку.") }
        case "importBackup":
            beginImport(reply: replyHandler)
        case "exportBackup":
            guard let text = body["text"] as? String, let data = text.data(using: .utf8), data.count <= 3_000_000,
                  let name = body["name"] as? String,
                  name.utf8.count == 20, name.range(of: #"^ritm-\d{4}-\d{2}-\d{2}\.json$"#, options: .regularExpression) != nil else {
                replyHandler(nil, "Некорректная резервная копия.")
                return
            }
            beginExport(data: data, name: name, reply: replyHandler)
        default:
            replyHandler(nil, "Неизвестная команда.")
        }
    }

    private func saveMirror(_ next: [String: String]) throws {
        if next == storage { return }
        try FileManager.default.createDirectory(at: mirrorURL.deletingLastPathComponent(),
                                                withIntermediateDirectories: true, attributes: nil)
        try JSONEncoder().encode(next).write(to: mirrorURL, options: .atomic)
        storage = next
    }

    private func allowedKey(_ key: String) -> Bool {
        return key == "ritm.theme" || key == "ritm.workspace.v1.last" ||
            key == "ritm.workspace.v1.signedOut" || key == "ritm.workspace.v1.local" ||
            key == "ritm.workspace.v1." + StateStore.scope
    }

    // iCloud Drive is an ordinary user-selected security-scoped folder. The app does
    // not need an iCloud container entitlement or any network credentials.
    nonisolated private static func makeBookmark(_ url: URL) throws -> Data {
        #if os(macOS)
        return try url.bookmarkData(options: [.withSecurityScope], includingResourceValuesForKeys: [.nameKey], relativeTo: nil)
        #else
        return try url.bookmarkData(options: [.minimalBookmark], includingResourceValuesForKeys: [.nameKey], relativeTo: nil)
        #endif
    }

    nonisolated private static func resolveBookmark(_ data: Data, stale: inout Bool) throws -> URL {
        #if os(macOS)
        return try URL(resolvingBookmarkData: data, options: [.withSecurityScope, .withoutUI],
                       relativeTo: nil, bookmarkDataIsStale: &stale)
        #else
        return try URL(resolvingBookmarkData: data, options: [],
                       relativeTo: nil, bookmarkDataIsStale: &stale)
        #endif
    }

    private func writeBookmark(_ data: Data) throws {
        try FileManager.default.createDirectory(at: bookmarkURL.deletingLastPathComponent(),
                                                withIntermediateDirectories: true, attributes: nil)
        try data.write(to: bookmarkURL, options: .atomic)
        cloudBookmark = data
    }

    private func connectFolder(_ url: URL) throws {
        guard url.startAccessingSecurityScopedResource() else { throw URLError(.noPermissionsToReadFile) }
        defer { url.stopAccessingSecurityScopedResource() }
        let values = try url.resourceValues(forKeys: [.isDirectoryKey, .nameKey])
        guard values.isDirectory == true else { throw URLError(.fileDoesNotExist) }
        let data = try Self.makeBookmark(url)
        try writeBookmark(data)
        peersObserved = false
        cloudStatus = ["connected": true, "syncing": false, "pending": true,
                       "folder": values.name ?? url.lastPathComponent, "status": "pending"]
        triggerCloudSync()
    }

    private func emitCloudStatus(changed: Bool = false) {
        // No folder name or other untrusted data is evaluated here; JS pulls a structured
        // message through the already origin-checked native bridge.
        webView?.evaluateJavaScript("window.dispatchEvent(new CustomEvent('ritmcloudstatus',{detail:{changed:" +
                                    (changed ? "true" : "false") + "}}))", completionHandler: nil)
    }

    // While the app is open, poll the folder automatically and also sync every local edit.
    func startCloudMonitoring() {
        if cloudTimer != nil { return }
        cloudTimer = Timer.scheduledTimer(withTimeInterval: 10, repeats: true) { [weak self] _ in
            Task { @MainActor in self?.syncIfActive() }
        }
        #if os(macOS)
        let notification = NSApplication.didBecomeActiveNotification
        #else
        let notification = UIApplication.didBecomeActiveNotification
        #endif
        activationObserver = NotificationCenter.default.addObserver(forName: notification, object: nil, queue: .main) {
            [weak self] _ in Task { @MainActor in self?.triggerCloudSync() }
        }
        triggerCloudSync()
    }

    func stopCloudMonitoring() {
        cloudTimer?.invalidate()
        cloudTimer = nil
        if let observer = activationObserver { NotificationCenter.default.removeObserver(observer) }
        activationObserver = nil
        cloudAgain = false
        // A coordinated write already in progress is allowed to finish atomically.
    }

    private func syncIfActive() {
        #if os(macOS)
        guard NSApplication.shared.isActive else { return }
        #else
        guard UIApplication.shared.applicationState == .active else { return }
        #endif
        triggerCloudSync()
    }

    private func triggerCloudSync() {
        guard let bookmark = cloudBookmark else { return }
        if cloudBusy { cloudAgain = true; return }
        cloudBusy = true
        cloudStatus["syncing"] = true
        emitCloudStatus()
        let store = stateStore
        // File coordination and reading iCloud placeholders can wait on a provider.
        // Do not perform that work on the UI thread.
        DispatchQueue.global(qos: .utility).async { [weak self] in
            var outcome: [String: Any] = [:]
            var refreshed: Data?
            do {
                var stale = false
                let folder = try Self.resolveBookmark(bookmark, stale: &stale)
                guard folder.startAccessingSecurityScopedResource() else { throw URLError(.noPermissionsToReadFile) }
                defer { folder.stopAccessingSecurityScopedResource() }
                let values = try folder.resourceValues(forKeys: [.isDirectoryKey, .nameKey])
                guard values.isDirectory == true else { throw URLError(.fileDoesNotExist) }
                if stale { refreshed = try Self.makeBookmark(folder) }
                outcome = store.synchronize(directory: folder)
                outcome["folder"] = values.name ?? folder.lastPathComponent
            } catch {
                outcome = ["ok": false, "pending": true, "status": "permission",
                           "error": "Папка недоступна. Выбери её заново или попробуй позже."]
            }
            DispatchQueue.main.async { [weak self] in
                guard let self = self else { return }
                if let refreshed = refreshed { try? self.writeBookmark(refreshed) }
                self.cloudBusy = false
                var next = self.cloudStatus
                for (key, value) in outcome { next[key] = value }
                next["connected"] = true
                next["syncing"] = false
                if outcome["peerSeen"] as? Bool == true {
                    self.peersObserved = true
                }
                next["peerSeen"] = self.peersObserved
                self.cloudStatus = next
                self.emitCloudStatus(changed: outcome["changed"] as? Bool == true)
                if self.cloudAgain {
                    self.cloudAgain = false
                    self.triggerCloudSync()
                }
            }
        }
    }

    private func backupText(_ url: URL) throws -> String {
        let scoped = url.startAccessingSecurityScopedResource()
        defer { if scoped { url.stopAccessingSecurityScopedResource() } }
        let values = try url.resourceValues(forKeys: [.isRegularFileKey, .fileSizeKey])
        guard values.isRegularFile == true, let count = values.fileSize, count <= 3_000_000 else {
            throw URLError(.dataLengthExceedsMaximum)
        }
        let data = try Data(contentsOf: url, options: .mappedIfSafe)
        guard data.count <= 3_000_000, let text = String(data: data, encoding: .utf8) else {
            throw CocoaError(.fileReadCorruptFile)
        }
        return text
    }

    #if os(macOS)
    private func beginFolderPicker(reply: @escaping (Any?, String?) -> Void) {
        let panel = NSOpenPanel()
        panel.title = "Подключить iCloud Drive"
        panel.message = "Выбери или создай папку «Ритм» в iCloud Drive. На iPhone нужно выбрать ту же папку."
        panel.prompt = "Подключить"
        panel.canChooseDirectories = true
        panel.canChooseFiles = false
        panel.canCreateDirectories = true
        panel.allowsMultipleSelection = false
        panel.begin { [weak self] result in
            guard result == .OK, let url = panel.url, let self = self else {
                reply(["cancelled": true], nil); return
            }
            do { try self.connectFolder(url); reply(self.cloudStatus, nil) }
            catch { reply(nil, "Не удалось подключить выбранную папку.") }
        }
    }

    private func beginImport(reply: @escaping (Any?, String?) -> Void) {
        let panel = NSOpenPanel()
        panel.title = "Восстановить дневник"
        panel.message = "Выбери резервную копию Ритма в формате JSON."
        panel.prompt = "Открыть"
        panel.allowedContentTypes = [.json]
        panel.allowsMultipleSelection = false
        panel.canChooseDirectories = false
        panel.canChooseFiles = true
        panel.begin { [weak self] result in
            guard result == .OK, let url = panel.url else { reply(["cancelled": true], nil); return }
            do { reply(["text": try self?.backupText(url) ?? "", "cancelled": false], nil) }
            catch { reply(nil, "Не удалось прочитать выбранный файл.") }
        }
    }

    private func beginExport(data: Data, name: String, reply: @escaping (Any?, String?) -> Void) {
        let panel = NSSavePanel()
        panel.title = "Сохранить резервную копию"
        panel.prompt = "Сохранить"
        panel.allowedContentTypes = [.json]
        panel.nameFieldStringValue = name
        panel.canCreateDirectories = true
        panel.begin { result in
            guard result == .OK, let url = panel.url else { reply(["cancelled": true], nil); return }
            let scoped = url.startAccessingSecurityScopedResource()
            defer { if scoped { url.stopAccessingSecurityScopedResource() } }
            do { try data.write(to: url, options: .atomic); reply(["cancelled": false], nil) }
            catch { reply(nil, "Не удалось сохранить выбранный файл.") }
        }
    }
    #else
    private func presenter() -> UIViewController? {
        guard let window = webView?.window else { return nil }
        var root = window.rootViewController
        while let next = root?.presentedViewController, !next.isBeingDismissed {
            root = next
        }
        return root
    }

    private func beginFolderPicker(reply: @escaping (Any?, String?) -> Void) {
        guard pickerReply == nil, let host = presenter() else { reply(nil, "Не удалось открыть Файлы."); return }
        pickerReply = reply
        pickerMode = .cloudFolder
        let picker = UIDocumentPickerViewController(forOpeningContentTypes: [.folder], asCopy: false)
        picker.delegate = self
        picker.allowsMultipleSelection = false
        picker.modalPresentationStyle = .formSheet
        host.present(picker, animated: true)
    }

    private func beginImport(reply: @escaping (Any?, String?) -> Void) {
        guard pickerReply == nil, let host = presenter() else { reply(nil, "Не удалось открыть Файлы."); return }
        pickerReply = reply
        pickerMode = .backupImport
        let picker = UIDocumentPickerViewController(forOpeningContentTypes: [.json], asCopy: true)
        picker.delegate = self
        picker.allowsMultipleSelection = false
        picker.modalPresentationStyle = .formSheet
        host.present(picker, animated: true)
    }

    private func beginExport(data: Data, name: String, reply: @escaping (Any?, String?) -> Void) {
        guard pickerReply == nil, let host = presenter() else { reply(nil, "Не удалось открыть Файлы."); return }
        do {
            let dir = FileManager.default.temporaryDirectory.appendingPathComponent("ritm-export-" + UUID().uuidString, isDirectory: true)
            try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
            let url = dir.appendingPathComponent(name, isDirectory: false)
            try data.write(to: url, options: .atomic)
            temporaryDirectory = dir
            pickerReply = reply
            pickerMode = .backupExport
            let picker = UIDocumentPickerViewController(forExporting: [url], asCopy: true)
            picker.delegate = self
            picker.modalPresentationStyle = .formSheet
            host.present(picker, animated: true)
        } catch { reply(nil, "Не удалось подготовить резервную копию.") }
    }

    private func finishPicker(_ result: Any?, error: String? = nil) {
        let callback = pickerReply
        pickerReply = nil
        pickerMode = .backupImport
        if let dir = temporaryDirectory {
            try? FileManager.default.removeItem(at: dir)
            temporaryDirectory = nil
        }
        callback?(result, error)
    }
    #endif
}

#if os(iOS)
extension LocalBridge: UIDocumentPickerDelegate {
    func documentPicker(_ controller: UIDocumentPickerViewController, didPickDocumentsAt urls: [URL]) {
        switch pickerMode {
        case .backupExport:
            finishPicker(["cancelled": false])
        case .backupImport:
            guard let url = urls.first else { finishPicker(["cancelled": true]); return }
            do { finishPicker(["text": try backupText(url), "cancelled": false]) }
            catch { finishPicker(nil, error: "Не удалось прочитать выбранный файл.") }
        case .cloudFolder:
            guard let url = urls.first else { finishPicker(["cancelled": true]); return }
            do { try connectFolder(url); finishPicker(cloudStatus) }
            catch { finishPicker(nil, error: "Не удалось подключить выбранную папку.") }
        }
    }

    func documentPickerWasCancelled(_ controller: UIDocumentPickerViewController) {
        finishPicker(["cancelled": true])
    }
}
#endif
