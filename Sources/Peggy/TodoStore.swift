import Combine
import Foundation
import PeggyCore
import UserNotifications

@MainActor
final class TodoStore: NSObject, ObservableObject, UNUserNotificationCenterDelegate {
    @Published private(set) var items: [TodoItem] = []
    @Published var notice: String?
    private let defaults: UserDefaults
    private let key: String
    private let notifications: Bool
    private var unreadable = false
    private var clearNotice: Task<Void, Never>?
    private var updates: [UUID: Task<Void, Never>] = [:]
    private var authorization: Task<Bool, Error>?

    init(_ defaults: UserDefaults, notifications: Bool = true) {
        self.defaults = defaults
        self.notifications = notifications && !ProcessInfo.processInfo.arguments.contains("--smoke-test")
        key = self.notifications ? "todo.local.v1" : "todo.test.v1"
        super.init()
        if let data = defaults.data(forKey: key) {
            do {
                items = try JSONDecoder().decode([TodoItem].self, from: data)
            } catch {
                // Preserve the original list on disk if this build cannot decode it.
                unreadable = true
                notice = "无法读取待办，已保留原清单"
            }
        }
        // Pending notifications survive relaunch. Don't re-schedule or ask for access on startup.
        if self.notifications && items.contains(where: { $0.remind && !$0.completed }) {
            UNUserNotificationCenter.current().delegate = self
        }
    }

    func save(_ item: TodoItem) {
        var item = item
        item.text = item.text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !item.text.isEmpty else { return }
        if item.due == nil { item.remind = false }
        var next = items
        let index = items.firstIndex { $0.id == item.id }
        let hadReminder = index.map { items[$0].remind } ?? false
        if let index { next[index] = item } else { next.append(item) }
        guard persist(next) else { return }
        if item.remind || hadReminder { updateReminder(item.id, item: item) }
    }

    func appendLines(_ lines: [String]) -> Bool {
        let additions = lines.map { line in
            let time = TodoTime.detect(line)
            return TodoItem(text: line, due: time?.date, remind: time?.remind ?? false)
        }
        guard persist(items + additions) else { return false }
        for item in additions where item.remind { updateReminder(item.id, item: item) }
        return true
    }

    func toggle(_ id: UUID) {
        guard var item = items.first(where: { $0.id == id }) else { return }
        item.completed.toggle()
        save(item)
    }

    func remove(_ id: UUID) {
        guard let item = items.first(where: { $0.id == id }),
              persist(items.filter { $0.id != id }) else { return }
        if item.remind { updateReminder(id, item: nil) }
    }

    private func persist(_ next: [TodoItem]) -> Bool {
        guard !unreadable else {
            notice = "无法读取待办，未覆盖原清单"
            return false
        }
        guard let data = try? JSONEncoder().encode(next) else {
            show("待办保存失败，请重试")
            return false
        }
        defaults.set(data, forKey: key)
        items = next
        return true
    }

    private func show(_ message: String) {
        clearNotice?.cancel()
        notice = message
        clearNotice = Task { [weak self] in
            do { try await Task.sleep(for: .seconds(5)) } catch { return }
            if self?.notice == message { self?.notice = nil }
        }
    }

    private func authorized(_ center: UNUserNotificationCenter) async throws -> Bool {
        if let authorization { return try await authorization.value }
        switch await center.notificationSettings().authorizationStatus {
        case .authorized, .provisional: return true
        case .notDetermined:
            try Task.checkCancellation()
            if let authorization { return try await authorization.value }
            let request = Task { try await center.requestAuthorization(options: [.alert, .sound]) }
            authorization = request
            defer { authorization = nil }
            return try await request.value
        default: return false
        }
    }

    private func updateReminder(_ id: UUID, item: TodoItem?) {
        guard notifications else { return }
        let center = UNUserNotificationCenter.current()
        center.delegate = self
        let identifier = "peggy.todo." + id.uuidString
        let previous = updates[id]
        previous?.cancel()
        center.removePendingNotificationRequests(withIdentifiers: [identifier])
        center.removeDeliveredNotifications(withIdentifiers: [identifier])
        // Serialize changes per item. An older add may still be in flight when the user
        // completes, deletes or reschedules it during a permission prompt.
        updates[id] = Task { [weak self] in
            await previous?.value
            guard let self, !Task.isCancelled else { return }
            defer { if !Task.isCancelled { updates[id] = nil } }
            if previous != nil { center.removePendingNotificationRequests(withIdentifiers: [identifier]) }
            guard let item, !item.completed, item.remind, let due = item.due else { return }
            guard due > Date() else { show("已保存，提醒时间已过"); return }
            do {
                let allowed = try await authorized(center)
                try Task.checkCancellation()
                guard allowed else { show("已保存，未开启通知"); return }
                let interval = due.timeIntervalSinceNow
                guard interval > 0 else { show("已保存，提醒时间已过"); return }
                let content = UNMutableNotificationContent()
                content.title = "待办提醒"
                content.body = item.text
                content.sound = .default
                let trigger = UNTimeIntervalNotificationTrigger(timeInterval: interval, repeats: false)
                try await center.add(UNNotificationRequest(identifier: identifier, content: content, trigger: trigger))
            } catch {
                if !Task.isCancelled { show("已保存，未能安排提醒") }
            }
        }
    }

    nonisolated func userNotificationCenter(_ center: UNUserNotificationCenter,
                                            willPresent notification: UNNotification,
                                            withCompletionHandler completion: @escaping (UNNotificationPresentationOptions) -> Void) {
        completion([.banner, .sound])
    }
}
