import Cocoa
import CoreFoundation

enum SelfTests {
    static func run() {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("small-screen-tests-\(UUID().uuidString)")
        try! FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }
        let suite = "small-screen-test-\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suite)!
        defer { defaults.removePersistentDomain(forName: suite) }
        let model = Model(root: root, defaults: defaults)
        model.now = Date(timeIntervalSince1970: 1000)
        var count = 0
        func check(_ condition: Bool, _ message: String) { count += 1; if !condition { fatalError(message) } }
        let nav = PageSegments.Host(titles: ["任务", "待处理", "工具"], label: "小屏页面")
        nav.frame = NSRect(x: 0, y: 0, width: 365, height: 46)
        if #available(macOS 27.0, *) {
            check(nav.control.value(forKey: "role") as? Int == 1, "Native tab drag role is missing")
        }
        nav.layoutSubtreeIfNeeded()
        check(nav.control.segmentCount == 3 && nav.control.trackingMode == .selectOne, "Native navigation is not single-selection")
        var visits = [String]()
        nav.select = { visits.append(PageSegments.pages[$0]) }
        for index in [1, 2, 0, 0] {
            nav.control.selectedSegment = index
            nav.changed(nav.control)
        }
        check(visits == ["interactions", "tools", "tasks", "tasks"], "Segment order or repeated activation changed")
        check(nav.control.frame.size == nav.bounds.size, "Native navigation escaped its host")
        let harnesses = Model.supportedSources.map(Harness.init)
        check(Set(harnesses.map(\.tint)).count == harnesses.count, "Sources share a tint")
        check(Set(harnesses.map(\.symbol)).count == harnesses.count, "Ambiguous fallback symbols")
        check(harnesses.allSatisfy { NSImage(systemSymbolName: $0.symbol, accessibilityDescription: nil) != nil },
              "A fallback symbol is unavailable")
        check(Harness("other").artwork == nil && Harness("other").name == "other", "Unknown source was misidentified")
        let displays = [DisplayOption(name: "Main", area: 100, isMain: true),
                        DisplayOption(name: "Large", area: 900, isMain: false),
                        DisplayOption(name: "Small", area: 200, isMain: false)]
        check(DisplayOption.selectedIndex(displays, preferred: nil) == 2, "Automatic display choice did not select the smallest secondary screen")
        check(DisplayOption.selectedIndex(displays, preferred: "Large") == 1, "Explicit display choice was ignored")
        check(DisplayOption.selectedIndex(displays, preferred: "Missing") == nil, "Disconnected explicit display covered another screen")
        check(DisplayOption.selectedIndex(Array(displays.prefix(1)), preferred: nil) == nil, "Automatic display choice covered the main screen")
        check(DisplayOption.selectedIndex(displays, preferred: "Main") == 0, "Explicit main display choice was rejected")
        let screenFrame = NSRect(x: -1600, y: -200, width: 1600, height: 900)
        let visibleFrame = NSRect(x: -1600, y: -180, width: 1600, height: 850)
        check(WindowPlacement().frame(screen: screenFrame, visible: visibleFrame) == screenFrame, "Full-screen placement changed screen bounds")
        let cornerFrame = WindowPlacement(fullScreen: false, fraction: 0.6, anchor: "top-right").frame(screen: screenFrame, visible: visibleFrame)
        check(visibleFrame.contains(cornerFrame) && abs(cornerFrame.maxX - (visibleFrame.maxX - 12)) < 1
              && abs(cornerFrame.maxY - (visibleFrame.maxY - 12)) < 1, "Corner placement escaped visible display bounds")
        let tinyFrame = NSRect(x: 100, y: 100, width: 300, height: 180)
        check(tinyFrame.contains(WindowPlacement(fullScreen: false, fraction: 0.95, anchor: "bottom-left").frame(screen: tinyFrame, visible: tinyFrame)), "Window placement overflowed a small display")
        let fakeApp = URL(fileURLWithPath: "/Applications/Example.app")
        let startupConfig = LoginStartup.configuration(app: fakeApp)
        check(LoginStartup.owned(startupConfig, app: fakeApp)
              && !LoginStartup.owned(startupConfig, app: URL(fileURLWithPath: "/Applications/Other.app")), "Startup ownership check targeted another app")
        check(startupConfig["RunAtLoad"] as? Bool == true && startupConfig["KeepAlive"] == nil, "Startup config should independently launch once at login")
        let agentsRoot = root.appendingPathComponent("LaunchAgents")
        var launchCalls: [[String]] = []
        try! LoginStartup.setEnabled(true, app: Bundle.main.bundleURL, agents: agentsRoot) { args in launchCalls.append(args); return 0 }
        let loginPath = agentsRoot.appendingPathComponent("\(LoginStartup.label).plist")
        check(FileManager.default.fileExists(atPath: loginPath.path) && launchCalls.contains { $0.first == "bootstrap" }, "Enabling startup did not write and register the login item")
        let savedLogin = try! Data(contentsOf: loginPath)
        var refused = false
        do { try LoginStartup.setEnabled(true, app: Bundle.main.bundleURL, agents: agentsRoot) { $0.first == "bootstrap" ? 1 : 0 } }
        catch { refused = true }
        check(refused && (try! Data(contentsOf: loginPath)) == savedLogin, "Failed startup registration did not restore its previous configuration")
        let unrelated = agentsRoot.appendingPathComponent("other.app.plist")
        try! Data("unrelated".utf8).write(to: unrelated)
        try! LoginStartup.setEnabled(false, app: Bundle.main.bundleURL, agents: agentsRoot) { _ in 0 }
        check(!FileManager.default.fileExists(atPath: loginPath.path) && FileManager.default.fileExists(atPath: unrelated.path), "Disabling startup left its config or touched another app")
        let a = TaskInfo(id: "11111111-1111-4111-8111-111111111111", title: "A", source: "Codex", status: "running",
                         stage: "思考中", started: 900, updated: 1000, finished: nil, detail: "进展", progress: nil)
        let b = TaskInfo(id: "22222222-2222-4222-8222-222222222222", title: "B", source: "Codex", status: "running",
                         stage: "处理中", started: 901, updated: 1001, finished: nil, detail: "进展", progress: nil)
        func snapshot(_ tasks: [TaskInfo]) -> Snapshot { Snapshot(heartbeat: 1000, primary: tasks.first, active: tasks, active_count: tasks.count, display_tasks: tasks, error: nil) }
        model.ingest(snapshot([a,b]))
        model.ingest(snapshot([b,a]))
        check(model.task(at: 1)?.id == a.id && model.task(at: 2)?.id == b.id, "Task positions moved with updates")
        check(model.task(at: 0) == nil && model.task(at: 3) == nil, "Invalid positions were accepted")
        check(a.threadURL?.absoluteString == "codex://threads/\(a.id)", "Wrong thread deep link")
        check(Model.supportedSources.contains("Claude Code"), "Claude Code source missing from the source list")
        let claudeJSON = "{\"id\":\"33333333-3333-4333-8333-333333333333\",\"title\":\"C\",\"source\":\"Claude Code\",\"status\":\"done\",\"stage\":\"本轮完成\",\"started\":900,\"updated\":1000,\"transcript\":\"/tmp/claude.jsonl\"}"
        let claude = try! JSONDecoder().decode(TaskInfo.self, from: Data(claudeJSON.utf8))
        check(claude.statusLabel == "本轮完成" && claude.threadURL == nil && claude.transcript == "/tmp/claude.jsonl",
              "Claude Code task was decoded or labelled incorrectly")
        check(claude.resumeCommand == "/resume " + claude.id && a.resumeCommand == nil, "Wrong session resume action")
        let restored = try! JSONDecoder().decode(WorkTask.self, from: JSONEncoder().encode(WorkTask(claude)))
        check(restored.task.transcript == claude.transcript, "Claude transcript lost in inbox")
        check(claude.duration(at: Date(timeIntervalSince1970: 9000)) == "01:40", "Completed clock kept running")
        let bridge = Model(root: root, defaults: defaults)
        var permission = claude
        permission.status = "waiting"; permission.stage = "等待授权"
        bridge.ingest(snapshot([permission,permission,a]))
        check(bridge.questionCount == 1 && bridge.tasks.count == 2, "Waiting hook or duplicate rows mishandled")
        bridge.toggleSource("Claude Code")
        check(bridge.questionCount == 0 && bridge.task(at: 1)?.id == a.id, "Hidden source used a position")
        bridge.toggleSource("Claude Code")
        bridge.pin(permission)
        bridge.ingest(snapshot([a]))
        check(bridge.pinnedTask?.status == "unknown", "Disappeared task still shown running")
        bridge.quickPanel = "sources"; bridge.overview()
        check(bridge.quickPanel == nil && bridge.pinnedID == nil && bridge.overviewRevision == 1, "Overview did not reset")
        bridge.ingest(Snapshot(heartbeat: 1000, primary: claude, active: [], active_count: 0, display_tasks: [], error: nil))
        check(bridge.tasks.isEmpty, "Expired primary should not replace empty display")
        bridge.setLogSource("DSH", enabled: true)
        check(bridge.logSources == ["DSH"], "Source preference not saved")
        bridge.setLogSource("DSH", enabled: false)
        // Give the live Claude session a distinct ID from the old result.
        let awaiting = TaskInfo(id: "awaiting", title: "待授权", source: "Claude Code",
                                status: "waiting", stage: "等待授权", started: 850, updated: 1002,
                                finished: nil, detail: nil, progress: nil)
        let boardRows = [a, claude, b, awaiting]
        func board(_ order: TaskOrder = .priority, source: String? = nil, recent: Bool = false) -> TaskBoard {
            TaskBoard(tasks: boardRows, source: source, order: order, recentRequested: recent)
        }
        check(board().items.map(\.position) == [4,3,1], "Priority board mixed completed rows with live work")
        check(board(.newest).items.map(\.position) == [3,1,4], "Newest start ordering wrong")
        check(board(.oldest).items.map(\.position) == [4,1,3], "Oldest start ordering wrong")
        check(board(.shortcut).items.map(\.position) == [1,3,4], "Shortcut order changed")
        check(board(source: "Codex").items.map(\.position) == [3,1], "Filter renumbered shortcuts")
        check(board(source: "DSH").filter == nil, "Vanished filter hid all tasks")
        check(board(recent: true).items.map(\.position) == [2], "Recent view contains live tasks")
        check(board().neighbor(of: awaiting.id, offset: -1)?.id == claude.id, "Backward pin wrap failed")
        check(board().neighbor(of: b.id, offset: 1)?.id == a.id, "Forward pin failed")
        let recentFailure = TaskInfo(id: "failed", title: "校验", source: "脚本", status: "error",
                                     stage: "失败", started: 899, updated: 1010, finished: 1009, detail: nil, progress: nil)
        let fallback = TaskBoard(tasks: [claude, recentFailure], source: nil, order: .shortcut, recentRequested: false)
        check(fallback.showingRecent && fallback.items.map(\.position) == [2,1], "Finished order or fallback failed")
        let resumed = TaskBoard(tasks: [a], source: nil, order: .priority, recentRequested: true)
        check(!resumed.showingRecent && resumed.items.first?.id == a.id, "Last result expiry left an empty page")
        let prefs = Model(root: root, defaults: defaults)
        prefs.setTaskOrder(.newest); prefs.toggleDial()
        let savedPrefs = Model(root: root, defaults: defaults)
        check(savedPrefs.digitalOnly && savedPrefs.taskOrder == .newest, "Dial / sort preference lost")
        prefs.ingest(snapshot([permission,awaiting]))
        prefs.review(awaiting)
        check(prefs.tab == "interactions" && prefs.reviewTasks.first?.id == awaiting.id, "Wrong pending task opened")
        prefs.tab = "tasks"
        check(prefs.reviewID == nil, "Pending target retained after leaving")
        prefs.boardTarget = awaiting.id
        check(prefs.quickTarget?.id == awaiting.id, "Quick action lost focused target")
        let reopenRoot = root.appendingPathComponent("reopen")
        try! FileManager.default.createDirectory(at: reopenRoot, withIntermediateDirectories: true)
        let until = Date().timeIntervalSince1970 + 135
        let previous: [String: Any] = ["positions":[claude.id], "pinned":claude.id, "pinUntil":until]
        let reopenState = "{\"heartbeat\":\(Date().timeIntervalSince1970),\"active\":[],\"active_count\":0,\"display_tasks\":[\(claudeJSON)]}"
        try! Data(reopenState.utf8).write(to: reopenRoot.appendingPathComponent("state.json"))
        try! JSONSerialization.data(withJSONObject: previous).write(to: reopenRoot.appendingPathComponent("ui-state.json"))
        let reopened = Model(root: reopenRoot, defaults: defaults)
        reopened.start(); reopened.timer?.invalidate()
        check(reopened.pinnedID == claude.id && abs((reopened.pinUntil?.timeIntervalSince1970 ?? 0) - until) < 0.01,
              "Restart lost or extended the pin")
        reopened.clearPin(); reopened.writeDiagnostics()
        let unpinned = Model(root: reopenRoot, defaults: defaults)
        unpinned.start(); unpinned.timer?.invalidate()
        check(unpinned.pinnedID == nil, "Restart revived a dismissed pin")
        let migrationSuite = "small-screen-source-test-\(UUID().uuidString)"
        let migrationDefaults = UserDefaults(suiteName: migrationSuite)!
        defer { migrationDefaults.removePersistentDomain(forName: migrationSuite) }
        migrationDefaults.set(["Codex", "DSH"], forKey: "visibleSources")
        let migrationModel = Model(root: root, defaults: migrationDefaults)
        migrationModel.start()
        check(migrationModel.visibleSources.contains("Claude Code"), "Existing source filter did not enable Claude Code")
        check(migrationDefaults.stringArray(forKey: "visibleSources")?.contains("Claude Code") == true,
              "Migrated source filter was not saved")
        migrationModel.toggleSource("Claude Code")
        migrationModel.timer?.invalidate()
        let remigration = Model(root: root, defaults: migrationDefaults)
        remigration.start()
        check(!remigration.visibleSources.contains("Claude Code"), "Disabled Claude Code source was re-enabled")
        remigration.timer?.invalidate()
        let pendingJSON = "{\"id\":\"\(a.id)\",\"title\":\"A\",\"source\":\"Codex\",\"status\":\"waiting\",\"stage\":\"等待你的操作\",\"started\":900,\"updated\":1000,\"interactions\":[{\"id\":\"call-a\",\"kind\":\"question\",\"questions\":[{\"id\":\"0\",\"title\":\"待回答\",\"text\":\"选哪一个？\",\"options\":[{\"label\":\"A\",\"description\":\"解释\"}]}]}]}"
        let waiting = try! JSONDecoder().decode(TaskInfo.self, from: Data(pendingJSON.utf8))
        model.ingest(snapshot([waiting,b]))
        check(model.questionCount == 1 && model.attentionTasks.first?.id == a.id, "Pending questions were not decoded")
        let request = waiting.interactions![0], question = waiting.interactions![0].questions[0]
        let key = model.draftKey(waiting, request, question)
        model.editReply(key, "自己的答案")
        check(model.replyDrafts[key] == "自己的答案" && model.questionCount == 1, "Draft falsely resolved a request")
        model.ingest(snapshot([a,b]))
        check(model.questionCount == 0 && model.replyDrafts[key] == nil, "Resolved questions or drafts remained")
        model.editInstruction(a.id, "下一步处理任务")
        let drafts = try! JSONDecoder().decode([String:String].self, from: Data(contentsOf: root.appendingPathComponent("instruction-drafts.json")))
        check(drafts[a.id] == "下一步处理任务" && drafts[b.id] == nil, "Instruction drafts were not scoped to their target")
        model.toggleTab(); check(model.tab == "interactions", "Tab cycling skipped interactions")
        model.toggleTab(); model.toggleTab(); check(model.tab == "tasks", "Tab cycling did not return to tasks")
        model.pin(position: 2)
        check(model.pinnedID == b.id && model.pinUntil?.timeIntervalSince1970 == 1300, "Pin duration or position wrong")
        model.ingest(snapshot([a]))
        check(model.pinnedTask?.id == b.id && model.tasks.count == 2, "Pinned result vanished when absent from overview")
        model.tick(at: Date(timeIntervalSince1970: 1299))
        check(model.pinnedID == b.id, "Pin expired early")
        model.tick(at: Date(timeIntervalSince1970: 1300))
        check(model.pinnedID == nil, "Pin failed to expire")
        check(Hotkeys.operation(101)?.0 == "open" && Hotkeys.operation(209)?.1 == 9 && Hotkeys.operation(999) == nil, "Shortcut routing incorrect")
        check(Hotkeys.operation(302)?.0 == "note" && Hotkeys.operation(303)?.0 == "results"
              && Hotkeys.operation(304)?.0 == "remind" && Hotkeys.operation(305)?.0 == "timer", "Quick action shortcuts routed incorrectly")
        check(Set(Hotkeys.numberCodes).count == 9, "Position key codes overlap")
        model.now = Date(timeIntervalSince1970: 2000)
        model.startTimer("focus", minutes: 5, at: model.now)
        model.now = Date(timeIntervalSince1970: 2121)
        model.toggleTimer("focus", at: model.now)
        check(model.widgetState("focus").timerRemaining == 179 && model.widgetState("focus").timerEnd == nil, "Pause lost remaining time")
        model.toggleTimer("focus", at: model.now)
        model.tick(at: Date(timeIntervalSince1970: 2301))
        check(model.widgetState("focus").timerFinished && model.widgetState("focus").timerEnd == nil, "Timer did not complete")
        check(countdownText(59.001) == "01:00" && countdownText(0.001) == "00:01" && countdownText(0) == "00:00",
              "Countdown displayed zero or dropped a second before the deadline")
        check(durationText(0.999) == "00:00", "Elapsed task duration was incorrectly rounded up")
        let precise = Model(root: root, defaults: defaults)
        precise.now = Date(timeIntervalSince1970: 1000) // Deliberately stale last UI refresh.
        precise.startTimer("fractional", minutes: 1, at: Date(timeIntervalSince1970: 2000.375))
        check(precise.widgetState("fractional").timerEnd == 2060.375, "Start used the previous UI refresh time")
        precise.toggleTimer("fractional", at: Date(timeIntervalSince1970: 2001.625))
        check(precise.widgetState("fractional").timerRemaining == 58.75, "Pause lost fractional remaining time")
        precise.toggleTimer("fractional", at: Date(timeIntervalSince1970: 3000.125))
        check(precise.widgetState("fractional").timerEnd == 3058.875, "Resume accumulated rounding error")
        precise.tick(at: Date(timeIntervalSince1970: 3058.874))
        check(!precise.widgetState("fractional").timerFinished, "Timer completed before its precise deadline")
        precise.tick(at: Date(timeIntervalSince1970: 3058.875))
        check(precise.widgetState("fractional").timerFinished, "Timer missed its precise deadline")
        // Exercise the real scheduled timer in a common tracking mode. A timer
        // registered only in the default mode stalls here, reproducing the bug.
        let ticking = Model(root: root.appendingPathComponent("clock"), defaults: defaults)
        ticking.start()
        defer { ticking.timer?.invalidate() }
        let began = Date()
        ticking.changeWidget("short") { $0.timerEnd = began.addingTimeInterval(0.25).timeIntervalSince1970 }
        let tracking = RunLoop.Mode("SmallScreenTrackingTest")
        CFRunLoopAddCommonMode(CFRunLoopGetMain(), CFRunLoopMode(rawValue: tracking.rawValue as CFString))
        let limit = began.addingTimeInterval(0.45)
        while Date() < limit { _ = RunLoop.main.run(mode: tracking, before: limit) }
        check(ticking.now.timeIntervalSince(began) >= 0.25, "UI clock stalled while tracking interaction")
        check(ticking.widgetState("short").timerFinished, "Timer completion stalled while tracking interaction")
        model.changeWidget("notes") { $0.note = "待处理问题" }
        model.changeWidget("checklist") { $0.checked = ["input"] }
        let data = try! Data(contentsOf: root.appendingPathComponent("tools-state.json"))
        let saved = try! JSONDecoder().decode([String: WidgetState].self, from: data)
        check(saved["notes"]?.note == "待处理问题" && saved["checklist"]?.checked == ["input"], "Tool state was not saved")
        let sample = "{\"version\":1,\"widgets\":[{\"id\":\"n\",\"kind\":\"note\",\"title\":\"新工具\"}]}"
        try! Data(sample.utf8).write(to: root.appendingPathComponent("widgets.json"))
        model.reloadWidgets()
        check(model.widgets.first?.title == "新工具", "Registry hot reload failed")
        try! Data("invalid".utf8).write(to: root.appendingPathComponent("widgets.json"))
        model.reloadWidgets()
        check(model.widgets.first?.title == "新工具" && model.toolError != nil, "Invalid registry replaced existing tools")
        let coordinator = AttentionCoordinator()
        let time = Date(timeIntervalSince1970: 1000)
        coordinator.observe([a], now: time)
        coordinator.enqueue(AttentionAlert(id: "timer-test", kind: .timer, title: "计时", targetID: "focus", created: time), now: time)
        coordinator.observe([waiting], now: time.addingTimeInterval(1))
        check(coordinator.active?.source == waiting.source, "Question lost its source")
        check(coordinator.active?.kind == .question && coordinator.queue.first?.kind == .timer, "Question did not preempt timer")
        coordinator.holdQuestion(); coordinator.advance(now: time.addingTimeInterval(60))
        check(coordinator.active?.kind == .question && coordinator.active?.expires == nil, "Editing question was dismissed by timeout")
        coordinator.observe([a], now: time.addingTimeInterval(61))
        check(coordinator.active?.kind == .timer, "Answering question did not resume queued notification")
        coordinator.advance(now: time.addingTimeInterval(82))
        check(coordinator.active == nil, "Timer notification failed to expire")
        coordinator.observe([waiting], now: time.addingTimeInterval(83))
        check(coordinator.active == nil, "An already shown question repeated")
        let done = TaskInfo(id: a.id, title: a.title, source: "Codex", status: "done", stage: "本轮完成", started: 900, updated: 1100, finished: 1100, detail: nil, progress: nil)
        let resultEvents = AttentionCoordinator()
        resultEvents.observe([done], now: time)
        check(resultEvents.active == nil, "Historical completions were replayed on startup")
        resultEvents.observe([a], now: time.addingTimeInterval(1)); resultEvents.observe([done], now: time.addingTimeInterval(2))
        check(resultEvents.active?.kind == .completion, "Real completion was not shown")
        check(resultEvents.active?.source == a.source, "Completion lost its source")
        resultEvents.observe([done], now: time.addingTimeInterval(3))
        check(resultEvents.queue.isEmpty, "Completion was duplicated on refresh")
        let quiet = Model(root: root, defaults: defaults)
        var focusRequests = 0
        quiet.onShow = { focusRequests += 1 }
        quiet.now = time
        quiet.ingest(snapshot([a]))
        quiet.ingest(snapshot([done]))
        check(quiet.attentionAlert?.kind == .completion && quiet.modalAlert == nil && focusRequests == 0,
              "Completion interrupted the foreground task")
        quiet.presentQuickPanel("note")
        check(quiet.quickPanel == "note", "Completion blocked quick actions")
        quiet.ingest(snapshot([waiting]))
        check(quiet.modalAlert?.kind == .question, "A pending question failed to interrupt the completion banner")
        let still = DisplayMotion(reduced: true)
        check(still.glide == nil && still.update == nil && still.unfold == nil, "Reduced motion started animations")
        let restore = Model(root: root, defaults: defaults)
        restore.now = time; restore.ingest(snapshot([a,b])); restore.pin(b); restore.tab = "tools"
        restore.timerAttention("focus", end: 1000)
        restore.tick(at: time.addingTimeInterval(25))
        check(restore.attentionAlert == nil && restore.tab == "tools" && restore.pinnedID == b.id && restore.pinUntil?.timeIntervalSince1970 == 1325,
              "Notification changed the previous page or consumed pin time")
        try! Data("{\"version\":1,\"widgets\":[{\"id\":\"list\",\"kind\":\"checklist\",\"title\":\"我的清单\",\"items\":[],\"customField\":\"保留\"}]}".utf8).write(to: root.appendingPathComponent("widgets.json"))
        check(model.addChecklistItem("list", text: "自己的任务步骤"), "Adding a real checklist item failed")
        let registry = try! JSONSerialization.jsonObject(with: Data(contentsOf: root.appendingPathComponent("widgets.json"))) as! [String:Any]
        let row = (registry["widgets"] as! [[String:Any]])[0]
        check((row["items"] as! [[String:Any]])[0]["text"] as? String == "自己的任务步骤" && row["customField"] as? String == "保留",
              "Checklist edit lost the item or unrelated configuration")
        let directRoot = root.appendingPathComponent("direct")
        let requestFolder = directRoot.appendingPathComponent("screen-requests")
        try! FileManager.default.createDirectory(at: requestFolder, withIntermediateDirectories: true)
        let directModel = Model(root: directRoot, defaults: defaults)
        let liveTime = Date().timeIntervalSince1970
        let requestID = UUID().uuidString.lowercased()
        let firstQuestion = InteractionQuestion(id: "0", title: "选择", text: "采用哪套配置？", options: [])
        let secondQuestion = InteractionQuestion(id: "1", title: "说明", text: "补充要求？", options: [])
        let liveRequest = DirectQuestion(id: requestID, threadID: a.id, title: a.title, questions: [firstQuestion, secondQuestion],
                                        created: liveTime, expires: liveTime + 300, pid: getpid(), status: "pending")
        let requestPath = requestFolder.appendingPathComponent("\(requestID).json")
        try! JSONEncoder().encode(liveRequest).write(to: requestPath)
        directModel.loadDirectQuestions(); directModel.ingest(snapshot([a,b]))
        let directTask = directModel.cache[a.id]!, directRequest = directTask.interactions![0]
        check(directModel.questionCount == 2 && directTask.status == "waiting" && directModel.cache[b.id]?.status == "running",
              "Direct question was not scoped to its original task")
        directModel.editReply(directModel.draftKey(directTask, directRequest, firstQuestion), "配置甲")
        check(!directModel.submitDirectAnswer(directTask, directRequest), "Partial multi-question answers were submitted")
        directModel.editReply(directModel.draftKey(directTask, directRequest, secondQuestion), "中文要求")
        check(directModel.submitDirectAnswer(directTask, directRequest), "Direct answer was not written")
        let answerPath = requestFolder.appendingPathComponent("\(requestID).answer.json")
        let delivered = try! JSONSerialization.jsonObject(with: Data(contentsOf: answerPath)) as! [String:Any]
        check(delivered["threadID"] as? String == a.id && (delivered["answers"] as? [String:String])?["1"] == "中文要求",
              "Direct answer lost text or targeted the wrong task")
        check(!directModel.submitDirectAnswer(directTask, directRequest), "Direct answer was submitted twice")
        let acknowledged = DirectQuestion(id: requestID, threadID: a.id, title: a.title, questions: liveRequest.questions,
                                         created: liveTime, expires: liveTime + 300, pid: getpid(), status: "answered")
        try! JSONEncoder().encode(acknowledged).write(to: requestPath)
        directModel.loadDirectQuestions(); directModel.ingest(snapshot([a,b]))
        check(directModel.questionCount == 0 && directModel.attentionAlert == nil && directModel.replyDrafts.isEmpty,
              "Acknowledged direct question or drafts remained")
        let composing = StatusTextView(frame: .zero)
        var committedText = ""
        composing.onCommittedText = { committedText = $0.string }
        composing.setMarkedText("中文", selectedRange: NSRange(location: 2, length: 0), replacementRange: NSRange(location: NSNotFound, length: 0))
        composing.unmarkText()
        check(!composing.hasMarkedText() && committedText == "中文", "IME commit failed to publish the final text")
        let workRoot = root.appendingPathComponent("workbench")
        try! FileManager.default.createDirectory(at: workRoot, withIntermediateDirectories: true)
        let work = Model(root: workRoot, defaults: defaults)
        work.now = time; work.ingest(snapshot([a,b]))
        work.editQuickDraft("实验现象与下一步")
        check(work.saveQuickNote(taskID: b.id), "Quick note failed to save")
        check(work.workbench.notes.first?.task?.id == b.id && work.workbench.draft.isEmpty, "Note lost task association or retained draft")
        work.addReminder(task: WorkTask(a), minutes: 5)
        work.now = time.addingTimeInterval(301); work.checkReminders()
        check(work.alerts.active?.kind == .reminder && work.pendingReminders.isEmpty, "Reminder missed its deadline")
        work.alerts.dismiss(now: work.now); work.checkReminders()
        check(work.alerts.active == nil, "Delivered reminder repeated")
        var produced = done; produced.artifacts = ["/tmp/report.pdf"]
        work.ingest(snapshot([produced,b])); work.ingest(snapshot([produced,b]))
        check(work.workbench.results.count == 1 && work.workbench.results.first?.paths == ["/tmp/report.pdf"], "Completion inbox duplicated or lost artifact")
        work.markResultRead(work.workbench.results[0].id)
        let reloaded = Model(root: workRoot, defaults: defaults); reloaded.loadWorkbench()
        check(reloaded.workbench.notes.count == 1 && reloaded.unreadResults == 0 && reloaded.pendingReminders.isEmpty, "Workbench state failed to restore")
        let historical = Model(root: workRoot.appendingPathComponent("absent"), defaults: defaults)
        historical.ingest(snapshot([produced]))
        check(historical.workbench.results.isEmpty, "Historical completions replayed into the inbox")
        work.alerts.clear(); work.syncAttention()
        work.quickPanel = nil
        Hotkeys(model: work).perform(302)
        check(work.quickPanel == "note", "Global note action did not open quick note")
        work.quickPanel = nil
        work.alerts.enqueue(AttentionAlert(id: "urgent-test", kind: .question, title: "Q", targetID: a.id, created: work.now), now: work.now)
        work.syncAttention(); Hotkeys(model: work).perform(305)
        check(work.quickPanel == nil && work.attentionAlert?.kind == .question, "Quick action displaced an urgent question")
        print("Native behavior checks: \(count) passed")
    }
}
