import Foundation
import SwiftUI
#if os(macOS)
import AppKit
import Darwin
#endif

/// Runtime probe only on an explicitly requested disposable CI launch.
/// A distinct journal directory and disabled folder controller keep real data untouched.
enum RitmSmokeTest {
    static let enabled = ProcessInfo.processInfo.arguments.contains("--ritm-smoke-test")
    static let dataRoot: URL? = enabled
        ? FileManager.default.temporaryDirectory.appendingPathComponent("ritm-smoke-" + UUID().uuidString, isDirectory: true) : nil

    #if os(macOS)
    @MainActor private static var started = false
    @MainActor static func start(model: RitmModel) {
        guard enabled, !started else { return }
        started = true
        NSApplication.shared.activate(ignoringOtherApps: true)
        // Give SwiftUI enough time to create and paint the actual app window.
        Task { @MainActor in
            for _ in 0..<60 {
                if let window = NSApplication.shared.windows.first(where: { $0.isVisible && $0.frame.width > 500 && $0.frame.height > 400 }),
                   let view = window.contentView {
                    if painted(view) || hasTodayIdentifier(view) {
                        verify(model)
                        return
                    }
                }
                try? await Task.sleep(nanoseconds: 350_000_000)
            }
            finish(ok: false, message: "no painted native Today window")
        }
    }

    @MainActor private static func painted(_ view: NSView) -> Bool {
        guard view.bounds.width > 250, view.bounds.height > 250,
              let bitmap = view.bitmapImageRepForCachingDisplay(in: view.bounds) else { return false }
        view.cacheDisplay(in: view.bounds, to: bitmap)
        let w = bitmap.pixelsWide, h = bitmap.pixelsHigh
        guard w > 100, h > 100 else { return false }
        var colors = Set<String>()
        for iy in 2...17 {
            for ix in 2...17 {
                guard let pixel = bitmap.colorAt(x: min(w-1,w*ix/20), y: min(h-1,h*iy/20)),
                      let c = pixel.usingColorSpace(.deviceRGB), c.alphaComponent > 0.8 else { continue }
                colors.insert("\(Int(c.redComponent * 12))-\(Int(c.greenComponent * 12))-\(Int(c.blueComponent * 12))")
            }
        }
        return colors.count >= 5
    }

    @MainActor private static func hasTodayIdentifier(_ view: NSView) -> Bool {
        // Query only this process's accessibility tree; no cross-app permission needed.
        let identifier = NSSelectorFromString("accessibilityIdentifier")
        let title = NSSelectorFromString("accessibilityTitle")
        let label = NSSelectorFromString("accessibilityLabel")
        let children = NSSelectorFromString("accessibilityChildren")
        var visited = Set<ObjectIdentifier>()
        func inspect(_ object: NSObject, depth: Int) -> Bool {
            guard depth < 30, visited.count < 2000, visited.insert(ObjectIdentifier(object)).inserted else { return false }
            for selector in [identifier,title,label] where object.responds(to: selector) {
                if let t = object.perform(selector)?.takeUnretainedValue() as? String,
                   t.hasPrefix("ritm.today") || t == "Сегодня" { return true }
            }
            if object.responds(to: children), let elements = object.perform(children)?.takeUnretainedValue() as? [NSObject],
               elements.contains(where: { inspect($0,depth: depth+1) }) { return true }
            if let v = object as? NSView { return v.subviews.contains(where: { inspect($0,depth: depth+1) }) }
            return false
        }
        return inspect(view,depth:0)
    }

    @MainActor private static func verify(_ model: RitmModel) {
        guard let root = dataRoot, model.reload(), model.habits.isEmpty, model.error == nil else {
            finish(ok:false,message:"isolated state not empty or failed to load"); return
        }
        let day = RitmCalendar.day()
        let habit = StateStore.Habit(id: "smoke-native", name: "Проверка интерфейса", icon: "book", color: "sage",
            schedule: [0,1,2,3,4,5,6], target: 2, unit: "мин", note: "", startDate: day, archivedAt: nil)
        guard model.upsert(habit), model.setLog(habitID: habit.id, date: day, value: 2), model.value(habit,day) == 2 else {
            finish(ok:false,message:"create or mark failed"); return
        }
        let restored = StateStore(fileURL: root.appendingPathComponent("journal.json"))
        let response = restored.handle(path:"/api/state",method:"GET",body:nil)
        guard response["status"] as? Int == 200,
              let body = response["body"] as? String, let raw = try? JSONSerialization.jsonObject(with: Data(body.utf8)) as? [String:Any],
              let records = raw["logs"] as? [String:[String:Int]], records[habit.id]?[day] == 2 else {
            finish(ok:false,message:"saved habit did not survive reload"); return
        }
        // Read with an independent parser so the runtime smoke proves the real scene hooked its
        // writer and the last mark reached the widget payload. No production file is involved.
        let snapshotURL = root.appendingPathComponent("widget/today-v1.json")
        guard let bytes = try? Data(contentsOf: snapshotURL),
              let object = try? JSONSerialization.jsonObject(with: bytes) as? [String: Any],
              let days = object["days"] as? [[String: Any]],
              let current = days.first(where: { $0["key"] as? String == day }),
              current["total"] as? Int == 1, current["done"] as? Int == 1,
              let rows = current["rows"] as? [[String: Any]], rows.first?["name"] as? String == habit.name,
              rows.first?["value"] as? Int == 2 else {
            finish(ok: false, message: "actual host did not publish isolated widget snapshot"); return
        }
        finish(ok: true, message:"painted SwiftUI window and durable isolated journal; widget summary verified")
    }

    @MainActor private static func finish(ok: Bool, message: String) {
        if let root = dataRoot { try? FileManager.default.removeItem(at:root) }
        let line = ok ? "RITM_NATIVE_SMOKE_OK " + message : "RITM_NATIVE_SMOKE_FAILED " + message
        print(line); fflush(stdout)
        exit(ok ? 0 : 1)
    }
    #else
    @MainActor static func start(model: RitmModel) {}
    #endif
}
