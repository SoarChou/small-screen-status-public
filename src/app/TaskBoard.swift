import Foundation

enum TaskOrder: String, CaseIterable {
    case priority, newest, oldest, shortcut
    var title: String {
        switch self {
        case .priority: return "待处理优先"
        case .newest: return "最新开始"
        case .oldest: return "最早开始"
        case .shortcut: return "按快捷键"
        }
    }
}

struct TaskSlot: Identifiable {
    let position: Int
    let task: TaskInfo
    var id: String { task.id }

    var priority: Int {
        if task.status == "waiting" || task.interactions?.isEmpty == false { return 0 }
        return task.status == "running" ? 1 : 2
    }
}

/// Keyboard shortcuts come from the unfiltered model. Sorting and temporary
/// filtering change only the presentation, never the target of a key press.
struct TaskBoard {
    let current: [TaskSlot]
    let recent: [TaskSlot]
    let showingRecent: Bool
    let sources: [String]
    let filter: String?
    var items: [TaskSlot] { showingRecent ? recent : current }

    init(tasks: [TaskInfo], source: String?, order: TaskOrder, recentRequested: Bool) {
        let available = Set(tasks.map(\.source))
        sources = Model.supportedSources.filter(available.contains)
        let selected = source.flatMap { available.contains($0) ? $0 : nil }
        filter = selected
        let slots = tasks.enumerated().compactMap { index, task in
            selected == nil || task.source == selected ? TaskSlot(position: index + 1, task: task) : nil
        }
        let groups = Dictionary(grouping: slots) { slot in
            ["done", "error", "interrupted"].contains(slot.task.status)
        }
        current = (groups[false] ?? []).sorted { a, b in
            if order == .priority && a.priority != b.priority { return a.priority < b.priority }
            if order != .shortcut && a.task.started != b.task.started {
                return order == .oldest ? a.task.started < b.task.started : a.task.started > b.task.started
            }
            return a.position < b.position
        }
        recent = (groups[true] ?? []).sorted { a, b in
            let left = a.task.finished ?? a.task.updated
            let right = b.task.finished ?? b.task.updated
            return left == right ? a.position < b.position : left > right
        }
        showingRecent = !recent.isEmpty && (current.isEmpty || recentRequested)
    }

    func neighbor(of id: String, offset: Int) -> TaskInfo? {
        let all = current + recent
        guard all.count > 1, let i = all.firstIndex(where: { $0.id == id }) else { return nil }
        return all[(i + offset + all.count) % all.count].task
    }
}

extension Model {
    func setTaskOrder(_ order: TaskOrder) {
        taskOrder = order
        defaults.set(order.rawValue, forKey: "taskOrder")
    }
    func toggleDial() {
        digitalOnly.toggle()
        defaults.set(digitalOnly, forKey: "digitalOnly")
    }
}
