import Cocoa
import Combine
import SwiftUI

enum Theme {
    static let background = Color(red: 0.059, green: 0.064, blue: 0.076)
    static let surface = Color(red: 0.105, green: 0.111, blue: 0.129)
    static let elevated = Color(red: 0.159, green: 0.168, blue: 0.19)
    static let ink = Color(white: 0.967)
    static let muted = Color(red: 0.665, green: 0.687, blue: 0.725)
    static let secondary = Color(red: 0.797, green: 0.814, blue: 0.847)
    static let accent = Color(red: 0.514, green: 0.873, blue: 0.773)
    static let line = Color.white.opacity(0.095)
    static let amber = Color(red: 1.0, green: 0.764, blue: 0.416)
    static let red = Color(red: 1.0, green: 0.516, blue: 0.492)
}

struct TaskInfo: Decodable, Identifiable {
    let id: String
    let title: String
    let source: String
    var status: String
    var stage: String
    let started: Double
    let updated: Double
    let finished: Double?
    let detail: String?
    let progress: Double?
    var sessionId: String? = nil
    var interactions: [TaskInteraction]? = nil
    var artifacts: [String]? = nil
    var transcript: String? = nil
    var color: Color {
        switch status {
        case "waiting", "unknown", "interrupted": return Theme.amber
        case "error": return Theme.red
        case "done": return Theme.muted
        default: return Theme.accent
        }
    }
    var statusLabel: String {
        switch status {
        case "done": return source == "脚本" ? "执行完成" : "本轮完成"
        case "waiting": return "等你操作"
        case "error": return "执行失败"
        case "interrupted": return "已中断"
        case "unknown": return "待确认"
        default: return "执行中"
        }
    }
    var openLabel: String { source == "脚本" || source == "Claude Code" ? "定位记录" : "打开对话" }
    var resumeCommand: String? {
        guard source == "Claude Code", UUID(uuidString: id) != nil else { return nil }
        return "/resume \(id)"
    }
    var isActive: Bool { status == "running" || status == "waiting" }
    var threadURL: URL? {
        guard source == "Codex", UUID(uuidString: id) != nil else { return nil }
        return URL(string: "codex://threads/\(id)")
    }
    func duration(at date: Date) -> String { durationText(max(0, (finished ?? (isActive ? date.timeIntervalSince1970 : updated)) - started)) }
}

struct TaskInteraction: Decodable, Identifiable {
    let id: String
    let kind: String
    let questions: [InteractionQuestion]
}
struct InteractionQuestion: Codable, Identifiable {
    let id: String
    let title: String
    let text: String
    let options: [InteractionOption]
}
struct InteractionOption: Codable { let label: String; let description: String }

func durationText(_ interval: Double) -> String {
    let seconds = max(0, Int(interval))
    if seconds >= 3600 { return String(format: "%d:%02d:%02d", seconds/3600, seconds/60%60, seconds%60) }
    return String(format: "%02d:%02d", seconds/60, seconds%60)
}

// A countdown must keep showing 1 until its actual deadline, rather than 0
// throughout the final fractional second. Elapsed task durations still round down.
func countdownText(_ interval: Double) -> String { durationText(ceil(max(0, interval))) }

struct Snapshot: Decodable {
    let heartbeat: Double
    let primary: TaskInfo?
    let active: [TaskInfo]
    let active_count: Int
    let display_tasks: [TaskInfo]?
    let error: String?
    var sourceInfo: [String: String]? = nil
}

struct WidgetDefinition: Codable, Identifiable {
    let id: String
    let kind: String
    let title: String
    let subtitle: String?
    let icon: String?
    let presets: [Int]?
    let items: [CheckItem]?
    let zones: [ClockZone]?
    let links: [QuickLink]?
    let file: String?
    var monitor: Bool? = nil
    var symbol: String {
        icon ?? ["timer":"timer", "note":"square.and.pencil", "checklist":"checklist",
                 "clock":"clock", "links":"link", "readout":"chart.bar.xaxis"][kind] ?? "square.grid.2x2"
    }
}
struct CheckItem: Codable, Identifiable { let id: String; let text: String }
struct ClockZone: Codable { let title: String; let timezone: String }
struct QuickLink: Codable { let title: String; let url: String }
struct WidgetRegistry: Codable { let version: Int; let widgets: [WidgetDefinition] }
struct Readout: Decodable { let label: String; let value: String; let detail: String? }

struct WidgetSummary: Identifiable {
    let id: String
    let title: String
    let symbol: String
    let value: String
    var attention = false
}

struct WidgetState: Codable {
    var note = ""
    var checked: [String] = []
    var timerEnd: Double?
    var timerRemaining = 25.0 * 60
    var timerDuration = 25.0 * 60
    var timerFinished = false
    var timerPhase: String? = nil
}

final class Model: ObservableObject {
    /// 任务来源的固定顺序。任务条、来源筛选和“来源”面板都按这个顺序展示。
    static let supportedSources = ["Codex", "Claude Code", "DSH", "脚本"]
    @Published var state: Snapshot?
    @Published var now = Date()
    @Published var scale: CGFloat = 1
    @Published var displayAvailable = true
    @Published var tab = "tasks" { didSet { if tab != "interactions" { reviewID = nil } } }
    @Published var reviewID: String?
    @Published var logSources: Set<String> = []
    let pageSteps = PassthroughSubject<Int, Never>()
    @Published var overviewRevision = 0
    @Published var taskOrder: TaskOrder = .priority
    @Published var digitalOnly = false
    @Published var autoPage = true
    var boardTarget: String?
    @Published var orderedIDs: [String] = []
    @Published var pinnedID: String?
    @Published var pinUntil: Date?
    @Published var widgets: [WidgetDefinition] = []
    @Published var selectedWidgetID: String?
    @Published var widgetStates: [String: WidgetState] = [:]
    @Published var toolError: String?
    @Published var storageError: String?
    @Published var registryEditError: String?
    @Published var hotkeyError: String?
    @Published var toast: String?
    @Published var lastOpenedThread: String?
    @Published var workbench = WorkbenchState()
    @Published var quickPanel: String?
    @Published var classicToolbar = false
    @Published var replyDrafts: [String: String] = [:]
    @Published var instructionDrafts: [String: String] = [:]
    @Published var readouts: [String: Readout] = [:]
    @Published var attentionAlert: AttentionAlert?
    @Published var queuedAlertCount = 0
    @Published var directSubmitted: Set<String> = []
    @Published var directReplyError: String?
    var directQuestions: [String: DirectQuestion] = [:]
    let alerts = AttentionCoordinator()
    var attentionStarted: Date?
    var savedAlertRevision = -1
    var cache: [String: TaskInfo] = [:]
    var timer: Timer?
    var lastReload = Date.distantPast
    var lastPoll = Date.distantPast
    var toastUntil = Date.distantPast
    var registeredHotkeys = 0
    let root: URL
    let defaults: UserDefaults
    var onShow: (() -> Void)?
    var onSettings: (() -> Void)?

    init(root: URL? = nil, defaults: UserDefaults = .standard) {
        self.root = root ?? FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Library/Application Support/SmallScreenStatus")
        self.defaults = defaults
        let saved = defaults.double(forKey: "fontScale")
        scale = saved > 0 ? CGFloat(saved) : 1
        classicToolbar = defaults.bool(forKey: "classicToolbar")
        taskOrder = TaskOrder(rawValue: defaults.string(forKey: "taskOrder") ?? "") ?? .priority
        digitalOnly = defaults.bool(forKey: "digitalOnly")
        autoPage = !defaults.bool(forKey: "pausePaging")
    }
    @Published var visibleSources: Set<String> = Set(Model.supportedSources)
    private let knownSources = Model.supportedSources
    var tasks: [TaskInfo] { orderedIDs.compactMap { cache[$0] }.filter { visibleSources.contains($0.source) } }
    var activeCount: Int { tasks.filter { $0.status == "running" || $0.status == "waiting" }.count }
    func sourceEnabled(_ source: String) -> Bool { visibleSources.contains(source) }
    func toggleSource(_ source: String) {
        guard knownSources.contains(source) else { return }
        if visibleSources.contains(source) {
            guard visibleSources.count > 1 else { notify("至少保留一个来源"); return }
            visibleSources.remove(source)
        } else { visibleSources.insert(source) }
        defaults.set(knownSources.filter { visibleSources.contains($0) }, forKey: "visibleSources")
        if let pinned = pinnedID, let task = cache[pinned], !visibleSources.contains(task.source) { clearPin() }
    }
    var pinnedTask: TaskInfo? { pinnedID.flatMap { cache[$0] } }
    var stale: Bool { state == nil || now.timeIntervalSince1970 - (state?.heartbeat ?? 0) > 5 }
    var selectedWidget: WidgetDefinition? { widgets.first { $0.id == selectedWidgetID } ?? widgets.first }
    var attentionTasks: [TaskInfo] { tasks.filter { $0.status == "waiting" || !($0.interactions ?? []).isEmpty } }
    var questionCount: Int {
        attentionTasks.reduce(0) { total, task in
            total + max(1, (task.interactions ?? []).reduce(0) { $0 + $1.questions.count })
        }
    }

    func setLogSource(_ source: String, enabled: Bool) {
        var next = logSources
        if enabled { next.insert(source) } else { next.remove(source) }
        do {
            try JSONEncoder().encode(next.sorted()).write(to: root.appendingPathComponent("session-sources.json"), options: .atomic)
            logSources = next
            storageError = nil
        } catch { storageError = "无法保存日志读取设置" }
    }
    func review(_ task: TaskInfo) {
        reviewID = task.id
        tab = "interactions"
    }
    var reviewTasks: [TaskInfo] {
        let pending = attentionTasks
        guard let id = reviewID, let first = pending.first(where: { $0.id == id }) else { return pending }
        return [first] + pending.filter { $0.id != id }
    }
    func overview() {
        clearPin(); quickPanel = nil; tab = "tasks"; overviewRevision += 1
    }
    private struct PreviousView: Decodable {
        let positions: [String]
        let pinned: String
        let pinUntil: Double
    }

    func start() {
        if let data = try? Data(contentsOf: root.appendingPathComponent("session-sources.json")),
           let saved = try? JSONDecoder().decode([String].self, from: data) { logSources = Set(saved) }
        if defaults.array(forKey: "visibleSources") == nil { defaults.set(true, forKey: "claudeSourceAdded") }
        if let saved = defaults.array(forKey: "visibleSources") as? [String] {
            var selected = Set(saved).intersection(knownSources)
            // Claude Code 是后加的来源，老配置里没有它。升级后默认打开一次；
            // 之后用户关掉就记住，不再强行加回来。
            if !defaults.bool(forKey: "claudeSourceAdded") {
                selected.insert("Claude Code")
                defaults.set(true, forKey: "claudeSourceAdded")
                // 写回一次，否则下次启动读到的仍是旧列表，Claude Code 又会被藏起来。
                defaults.set(knownSources.filter { selected.contains($0) }, forKey: "visibleSources")
            }
            if !selected.isEmpty { visibleSources = selected }
        }
        try? FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        let registry = root.appendingPathComponent("widgets.json")
        if !FileManager.default.fileExists(atPath: registry.path), let bundled = Bundle.main.url(forResource: "widgets", withExtension: "json") {
            try? FileManager.default.copyItem(at: bundled, to: registry)
        }
        if let data = try? Data(contentsOf: root.appendingPathComponent("tools-state.json")),
           let states = try? JSONDecoder().decode([String: WidgetState].self, from: data) { widgetStates = states }
        selectedWidgetID = defaults.string(forKey: "selectedWidget")
        loadWorkbench()
        if let data = try? Data(contentsOf: root.appendingPathComponent("attention-seen.json")),
           let keys = try? JSONDecoder().decode([String].self, from: data) { alerts.seen = Array(keys.suffix(512)) }
        if let data = try? Data(contentsOf: root.appendingPathComponent("reply-drafts.json")),
           let drafts = try? JSONDecoder().decode([String: String].self, from: data) { replyDrafts = drafts }
        if let data = try? Data(contentsOf: root.appendingPathComponent("instruction-drafts.json")),
           let drafts = try? JSONDecoder().decode([String: String].self, from: data) { instructionDrafts = drafts }
        // Read before the first tick replaces the diagnostics. Restore only
        // tasks still available from the monitor, never a cached task record.
        let previous = (try? Data(contentsOf: root.appendingPathComponent("ui-state.json")))
            .flatMap { try? JSONDecoder().decode(PreviousView.self, from: $0) }
        if let previous, Set(previous.positions).count == previous.positions.count {
            orderedIDs = previous.positions
        }
        tick(at: Date())
        if state == nil { orderedIDs = [] }
        if let previous, previous.pinUntil > now.timeIntervalSince1970,
           previous.pinUntil - now.timeIntervalSince1970 <= 300,
           tasks.contains(where: { $0.id == previous.pinned }) {
            pinnedID = previous.pinned
            pinUntil = Date(timeIntervalSince1970: previous.pinUntil)
            writeDiagnostics()
        }
        let clock = Timer(timeInterval: 0.2, repeats: true) { [weak self] _ in self?.tick(at: Date()) }
        clock.tolerance = 0.015
        // Keep updating during scroll tracking and menu interactions, too.
        RunLoop.main.add(clock, forMode: .common)
        timer = clock
    }
    func ingest(_ snapshot: Snapshot) {
        state = snapshot
        let incoming = withDirectQuestions(snapshot.display_tasks ?? snapshot.active)
        observeResults(incoming)
        var seen = Set<String>()
        var ids = incoming.map(\.id).filter { seen.insert($0).inserted }
        if snapshot.display_tasks == nil, ids.isEmpty, let primary = snapshot.primary { ids = [primary.id]; cache[primary.id] = primary }
        for task in incoming { cache[task.id] = task }
        if let pinned = pinnedID, !ids.contains(pinned), var last = cache[pinned] {
            if last.isActive {
                last.status = "unknown"; last.stage = "来源已停止更新"; last.interactions = nil
                cache[pinned] = last
            }
            ids.append(pinned)
        }
        let preserved = orderedIDs.filter { ids.contains($0) }
        let next = preserved + ids.filter { !preserved.contains($0) }
        if next != orderedIDs { orderedIDs = next }
        cache = cache.filter { ids.contains($0.key) }
        alerts.observe(tasks, now: now)
        syncAttention()
        let liveKeys = Set(incoming.flatMap { task in (task.interactions ?? []).flatMap { request in request.questions.map { draftKey(task, request, $0) } } })
        let kept = replyDrafts.filter { liveKeys.contains($0.key) }
        if kept.count != replyDrafts.count { replyDrafts = kept; saveReplyDrafts() }
    }
    func tick(at date: Date) {
        now = date
        if modalAlert == nil, let until = pinUntil, date >= until { clearPin() }
        let poll = date.timeIntervalSince(lastPoll) >= 0.5 || date < lastPoll
        if poll {
            lastPoll = date
            loadDirectQuestions()
            if let data = try? Data(contentsOf: root.appendingPathComponent("state.json")),
               let value = try? JSONDecoder().decode(Snapshot.self, from: data) { ingest(value) }
            else if let prior = state { ingest(prior) }
            else if !directQuestions.isEmpty { ingest(Snapshot(heartbeat: date.timeIntervalSince1970, primary: nil, active: [], active_count: 0, display_tasks: [], error: nil)) }
        }
        if date.timeIntervalSince(lastReload) >= 3 { lastReload = date; reloadWidgets() }
        var changed = false
        for (id, current) in widgetStates {
            if let end = current.timerEnd, date.timeIntervalSince1970 >= end {
                var value = current
                value.timerEnd = nil; value.timerRemaining = 0; value.timerFinished = true
                widgetStates[id] = value; changed = true
                notify("计时完成 · \(widgets.first { $0.id == id }?.title ?? "专注计时")")
                timerAttention(id, end: end)
            }
        }
        if changed { saveWidgets() }
        checkReminders()
        if toast != nil && date >= toastUntil { toast = nil }
        alerts.advance(now: date); syncAttention()
        if poll { writeDiagnostics() }
    }
    func task(at position: Int) -> TaskInfo? { position > 0 && position <= tasks.count ? tasks[position - 1] : nil }
    func pin(_ task: TaskInfo) {
        pinnedID = task.id; pinUntil = now.addingTimeInterval(300); tab = "tasks"
        onShow?(); writeDiagnostics()
    }
    func pin(position: Int) {
        guard let task = task(at: position) else { notify("位置 \(position) 当前没有任务"); return }
        pin(task)
    }
    func clearPin() { pinnedID = nil; pinUntil = nil }
    func open(position: Int) {
        guard let task = task(at: position) else { notify("位置 \(position) 当前没有任务"); return }
        open(task)
    }
    private func revealTranscript(_ task: TaskInfo) -> Bool {
        guard let path = task.transcript, path.hasPrefix("/"),
              FileManager.default.fileExists(atPath: path) else { return false }
        NSWorkspace.shared.activateFileViewerSelecting([URL(fileURLWithPath: path)])
        lastOpenedThread = task.id; writeDiagnostics()
        return true
    }
    func copyResume(_ task: TaskInfo) {
        guard let command = task.resumeCommand else { return }
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(command, forType: .string)
        notify("已复制 /resume，请在原项目的 Claude Code 中粘贴")
    }
    func open(_ task: TaskInfo) {
        if task.source == "DSH" {
            guard let sessionId = task.sessionId, !sessionId.isEmpty, sessionId.count <= 128 else {
                notify("DSH 会话地址不可用"); return
            }
            let dshHome = ProcessInfo.processInfo.environment["DSH_HOME"].map { URL(fileURLWithPath: $0) }
                ?? FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent(".dsh")
            let export = dshHome.appendingPathComponent("dsh-small-screen-status/sessions-export.json")
            guard let data = try? Data(contentsOf: export),
                  let payload = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
                  let stamp = payload["heartbeat"] as? Double,
                  abs(Date().timeIntervalSince1970 - (stamp > 1e11 ? stamp / 1000 : stamp)) <= 5,
                  let rows = payload["tasks"] as? [Any],
                  rows.contains(where: { ($0 as? [String: Any])?["sessionId"] as? String == sessionId }) else {
                if revealTranscript(task) { notify("DSH 插件未提供跳转，已定位本地记录") }
                else { notify("请在 DSH 中打开会话并检查小屏插件") }
                return
            }
            let requestFile = dshHome.appendingPathComponent("dsh-small-screen-status/open-session.json")
            let nonce = UUID().uuidString.lowercased()
            let request: [String: Any] = ["sessionId": sessionId, "nonce": nonce,
                                          "created": Date().timeIntervalSince1970]
            guard let data = try? JSONSerialization.data(withJSONObject: request),
                  (try? data.write(to: requestFile, options: .atomic)) != nil else {
                notify("无法发送 DSH 跳转请求"); return
            }
            guard let url = URL(string: "dsh://open"), NSWorkspace.shared.open(url) else {
                notify("无法打开 DSH"); return
            }
            DispatchQueue.main.asyncAfter(deadline: .now() + 8) { [weak self] in
                guard let self else { return }
                if let pendingData = try? Data(contentsOf: requestFile),
                   let pending = try? JSONSerialization.jsonObject(with: pendingData) as? [String: Any],
                   pending["nonce"] as? String == nonce {
                    self.notify("DSH 已打开，仍在等待会话切换")
                } else if !FileManager.default.fileExists(atPath: requestFile.path) {
                    self.lastOpenedThread = task.id
                    self.writeDiagnostics()
                }
            }
            return
        }
        if task.source == "Claude Code" {
            if !revealTranscript(task) { notify("找不到这个会话的记录文件") }
            return
        }
        guard let url = task.threadURL else {
            if task.source == "脚本" { NSWorkspace.shared.activateFileViewerSelecting([root.appendingPathComponent("tasks/\(task.id).json")]) }
            else { notify("这个任务没有可打开的对话") }
            return
        }
        if NSWorkspace.shared.open(url) { lastOpenedThread = task.id; writeDiagnostics() }
        else { notify("无法打开 Codex 对话") }
    }
    func notify(_ message: String) { toast = message; toastUntil = now.addingTimeInterval(7) }
    func toggleTab() {
        let tabs = PageSegments.pages
        tab = tabs[((tabs.firstIndex(of: tab) ?? 0) + 1) % tabs.count]
        onShow?(); writeDiagnostics()
    }
    func editInstruction(_ id: String, _ value: String) {
        instructionDrafts[id] = value
        if let data = try? JSONEncoder().encode(instructionDrafts) {
            try? data.write(to: root.appendingPathComponent("instruction-drafts.json"), options: .atomic)
        }
    }
    func draftKey(_ task: TaskInfo, _ request: TaskInteraction, _ question: InteractionQuestion) -> String {
        "\(task.id)/\(request.id)/\(question.id)"
    }
    func editReply(_ key: String, _ value: String) { holdAttention(); replyDrafts[key] = value; saveReplyDrafts() }
    func saveReplyDrafts() {
        if let data = try? JSONEncoder().encode(replyDrafts) { try? data.write(to: root.appendingPathComponent("reply-drafts.json"), options: .atomic) }
    }
    func prepareReply(_ task: TaskInfo, text: String) {
        guard task.threadURL != nil, !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return }
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(text, forType: .string)
        open(task)
        notify("回复已复制，在对话中粘贴并提交")
    }
    func selectWidget(_ id: String) { selectedWidgetID = id; defaults.set(id, forKey: "selectedWidget") }
    func openWidget(_ id: String) {
        guard widgets.contains(where: { $0.id == id }) else { return }
        selectWidget(id); tab = "tools"; onShow?(); writeDiagnostics()
    }
    func reloadWidgets() {
        do {
            let value = try JSONDecoder().decode(WidgetRegistry.self, from: Data(contentsOf: root.appendingPathComponent("widgets.json")))
            let kinds = Set(["timer", "note", "checklist", "clock", "links", "readout"])
            guard value.version == 1, Set(value.widgets.map(\.id)).count == value.widgets.count,
                  value.widgets.allSatisfy({ !$0.id.isEmpty && !$0.title.isEmpty && kinds.contains($0.kind) }) else {
                throw NSError(domain: "widgets", code: 1, userInfo: [NSLocalizedDescriptionKey: "类型、ID 或版本无效"])
            }
            widgets = value.widgets; toolError = nil
            readouts = Dictionary(uniqueKeysWithValues: widgets.compactMap { widget in
                loadReadout(widget).map { (widget.id, $0) }
            })
        } catch { toolError = "工具配置无法读取，请检查 widgets.json" }
    }
    func widgetState(_ id: String) -> WidgetState { widgetStates[id] ?? WidgetState() }
    func loadReadout(_ widget: WidgetDefinition) -> Readout? {
        guard widget.kind == "readout", let path = widget.file, path.hasPrefix("/"),
              let attributes = try? FileManager.default.attributesOfItem(atPath: path),
              let bytes = attributes[.size] as? NSNumber, bytes.intValue <= 1024 * 1024,
              let data = try? Data(contentsOf: URL(fileURLWithPath: path)), data.count <= 1024 * 1024 else { return nil }
        return try? JSONDecoder().decode(Readout.self, from: data)
    }
    var widgetSummaries: [WidgetSummary] {
        let summaries: [WidgetSummary] = widgets.compactMap { widget in
            guard widget.monitor != false else { return nil }
            let current = widgetState(widget.id)
            var value: String
            var attention = false
            switch widget.kind {
            case "timer":
                let seconds = max(0, current.timerEnd.map { $0 - now.timeIntervalSince1970 } ?? current.timerRemaining)
                attention = current.timerFinished
                if current.timerFinished { value = current.timerPhase == "break" ? "休息结束" : "计时完成" }
                else if current.timerEnd != nil { value = (current.timerPhase == "break" ? "休息 " : "") + countdownText(seconds) }
                else if current.timerRemaining < current.timerDuration { value = "暂停 \(countdownText(seconds))" }
                else { value = "待开始" }
            case "checklist":
                let ids = Set((widget.items ?? []).map(\.id))
                let checked = Set(current.checked).intersection(ids).count
                value = "\(checked)/\(ids.count)"
            case "note":
                let lines = current.note.split(separator: "\n").filter { !$0.trimmingCharacters(in: .whitespaces).isEmpty }.count
                guard lines > 0 else { return nil }
                value = "\(lines) 行笔记"
            case "clock":
                guard let zone = (widget.zones ?? []).first(where: { $0.timezone == "UTC" }) ?? widget.zones?.first,
                      let timeZone = TimeZone(identifier: zone.timezone) else { return nil }
                let formatter = DateFormatter(); formatter.timeZone = timeZone; formatter.dateFormat = "HH:mm"
                value = "\(zone.title) \(formatter.string(from: now))"
            case "readout": value = readouts[widget.id]?.value ?? "等待读数"
            default: return nil
            }
            return WidgetSummary(id: widget.id, title: widget.title, symbol: widget.symbol, value: value, attention: attention)
        }
        // Completed timers stay visible before other summaries, until reset or restarted.
        return summaries.filter(\.attention) + summaries.filter { !$0.attention }
    }
    func changeWidget(_ id: String, _ edit: (inout WidgetState) -> Void) {
        var value = widgetState(id); edit(&value); widgetStates[id] = value; saveWidgets()
    }
    func saveWidgets() {
        do {
            let data = try JSONEncoder().encode(widgetStates)
            try data.write(to: root.appendingPathComponent("tools-state.json"), options: .atomic)
            storageError = nil
        } catch { storageError = "小工具内容未保存，请检查本机存储空间或目录权限" }
    }
    func startTimer(_ id: String, minutes: Int, phase: String = "focus", at date: Date = Date()) {
        guard (1...1440).contains(minutes) else { return }
        now = date
        changeWidget(id) { $0.timerDuration = Double(minutes * 60); $0.timerRemaining = $0.timerDuration;
            $0.timerEnd = date.timeIntervalSince1970 + $0.timerDuration; $0.timerFinished = false; $0.timerPhase = phase }
    }
    func toggleTimer(_ id: String, at date: Date = Date()) {
        now = date
        changeWidget(id) {
            if let end = $0.timerEnd { $0.timerRemaining = max(0, end - date.timeIntervalSince1970); $0.timerEnd = nil }
            else { if $0.timerRemaining <= 0 { $0.timerRemaining = $0.timerDuration }; $0.timerEnd = date.timeIntervalSince1970 + $0.timerRemaining; $0.timerFinished = false }
        }
    }
    func resetTimer(_ id: String) { changeWidget(id) { $0.timerEnd = nil; $0.timerRemaining = $0.timerDuration; $0.timerFinished = false } }
    @discardableResult func addChecklistItem(_ id: String, text: String) -> Bool {
        let text = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty else { return false }
        return editChecklist(id) { $0.append(["id":"item-\(UUID().uuidString.lowercased())", "text":text]) }
    }
    @discardableResult func removeChecklistItem(_ id: String, itemID: String) -> Bool {
        editChecklist(id) { $0.removeAll { $0["id"] as? String == itemID } }
    }
    private func editChecklist(_ id: String, edit: (inout [[String:Any]]) -> Void) -> Bool {
        do {
            let path = root.appendingPathComponent("widgets.json")
            let data = try Data(contentsOf: path)
            guard var registry = try JSONSerialization.jsonObject(with: data) as? [String: Any],
                  var rows = registry["widgets"] as? [[String: Any]],
                  let index = rows.firstIndex(where: { $0["id"] as? String == id && $0["kind"] as? String == "checklist" }) else {
                throw NSError(domain: "registry", code: 1)
            }
            var items = rows[index]["items"] as? [[String: Any]] ?? []
            edit(&items)
            rows[index]["items"] = items; registry["widgets"] = rows
            let updated = try JSONSerialization.data(withJSONObject: registry, options: [.prettyPrinted, .sortedKeys])
            _ = try JSONDecoder().decode(WidgetRegistry.self, from: updated)
            try data.write(to: root.appendingPathComponent("widgets.previous.json"), options: .atomic)
            try updated.write(to: path, options: .atomic)
            registryEditError = nil; reloadWidgets(); return true
        } catch { registryEditError = "检查项未修改，请检查工具配置或本机存储"; return false }
    }
    func undoChecklistEdit() {
        do {
            let backup = root.appendingPathComponent("widgets.previous.json")
            let data = try Data(contentsOf: backup)
            _ = try JSONDecoder().decode(WidgetRegistry.self, from: data)
            try data.write(to: root.appendingPathComponent("widgets.json"), options: .atomic)
            try FileManager.default.removeItem(at: backup)
            registryEditError = nil; reloadWidgets()
        } catch { registryEditError = "没有可恢复的上一次清单修改" }
    }
    func writeDiagnostics() {
        let value: [String: Any] = ["positions":tasks.map(\.id), "pinned":pinnedID ?? "", "pinUntil":pinUntil?.timeIntervalSince1970 ?? 0,
                                  "tab":tab, "lastOpenedThread":lastOpenedThread ?? "", "registeredHotkeys":registeredHotkeys,
                                  "hotkeyError":hotkeyError ?? "", "attention":attentionAlert?.kind.rawValue ?? "",
                                  "attentionTarget":attentionAlert?.targetID ?? "", "attentionExpires":attentionAlert?.expires?.timeIntervalSince1970 ?? 0,
                                  "queuedAlerts":queuedAlertCount, "keyboardActive":NSApplication.shared.isActive,
                                  "editing":NSApplication.shared.keyWindow?.firstResponder is NSTextView]
        if let data = try? JSONSerialization.data(withJSONObject: value) { try? data.write(to: root.appendingPathComponent("ui-state.json"), options: .atomic) }
    }
}
