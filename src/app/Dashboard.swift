import SwiftUI

private struct ControlScaleKey: EnvironmentKey { static let defaultValue: CGFloat = 1 }
extension EnvironmentValues {
    var controlScale: CGFloat {
        get { self[ControlScaleKey.self] }
        set { self[ControlScaleKey.self] = newValue }
    }
}

struct ControlStyle: ButtonStyle {
    var selected = false
    @Environment(\.controlScale) private var scale
    @Environment(\.isEnabled) private var enabled
    @Environment(\.accessibilityReduceMotion) private var reduced
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(.system(size: 23 * scale, weight: .medium))
            .minimumScaleFactor(0.82)
            .foregroundColor(selected ? Theme.background : Theme.ink)
            .padding(.horizontal, 16 * scale).padding(.vertical, 9 * scale)
            .frame(minHeight: 48 * scale)
            .contentShape(Rectangle())
            .background(RoundedRectangle(cornerRadius: 16 * scale, style: .continuous)
                .fill(selected ? Theme.ink : Color.white.opacity(configuration.isPressed ? 0.16 : 0.075)))
            .opacity(enabled ? 1 : 0.42)
            .scaleEffect(configuration.isPressed && !reduced ? 0.98 : 1)
            .animation(.easeOut(duration: 0.16), value: configuration.isPressed)
    }
}

struct Dashboard: View {
    @ObservedObject var model: Model
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.accessibilityReduceTransparency) private var opaque
    @State private var recentRequested = false
    @State private var forward = true
    @State private var lastTab = "tasks"
    private let tabs = PageSegments.pages
    private var motion: DisplayMotion { DisplayMotion(reduced: reduceMotion) }
    private var focused: TaskInfo? { model.pinnedTask ?? (visibleSlots.count == 1 ? visibleSlots.first?.task : nil) }
    private var blocked: Bool { model.modalAlert != nil || model.quickPanel != nil }
    @State private var selectedSource: String?
    @State private var page = 0
    @State private var individual = false
    @State private var manualUntil = Date.distantPast
    @State private var hoverList = false
    @State private var lastTurn = Date.distantPast
    private let rotationInterval: TimeInterval = 20
    private var board: TaskBoard {
        TaskBoard(tasks: model.tasks, source: selectedSource, order: model.taskOrder, recentRequested: recentRequested)
    }
    private var slots: [TaskSlot] { board.items }
    private var hasStrip: Bool { model.tasks.count > 1 || model.pinnedID != nil || board.showingRecent }
    private var listSize: Int { model.scale > 1.1 ? 2 : 3 }
    private var pageSize: Int { individual ? 1 : listSize }
    private func toggleReadingMode() {
        manualChoice()
        let first = currentPage * pageSize
        individual.toggle()
        page = first / pageSize
    }
    var pageCount: Int { max(1, (slots.count + pageSize - 1) / pageSize) }
    var currentPage: Int { min(page, pageCount - 1) }
    private var visibleSlots: [TaskSlot] { Array(slots.dropFirst(currentPage * pageSize).prefix(pageSize)) }
    private func manualChoice() { manualUntil = model.now.addingTimeInterval(60); lastTurn = model.now }
    private func showPage(_ next: Int, forward direction: Bool) {
        manualChoice()
        forward = direction
        page = next
    }
    private func navigate(_ step: Int) {
        if let pinned = model.pinnedID {
            if let task = board.neighbor(of: pinned, offset: step) { model.pin(task) }
        } else if pageCount > 1 {
            showPage((currentPage + step + pageCount) % pageCount, forward: step > 0)
        }
    }
    private func showSource(_ next: String?) {
        manualChoice()
        let order = [""] + board.sources
        forward = (order.firstIndex(of: next ?? "") ?? 0) > (order.firstIndex(of: selectedSource ?? "") ?? 0)
        selectedSource = next; recentRequested = false; page = 0; model.clearPin()
    }
    private func stepRotation() {
        guard model.autoPage, model.tab == "tasks", model.pinnedID == nil, model.attentionAlert == nil,
              model.quickPanel == nil, pageCount > 1, !hoverList, !reduceMotion, model.now >= manualUntil else { return }
        if lastTurn == .distantPast { lastTurn = model.now; return }
        guard model.now.timeIntervalSince(lastTurn) >= rotationInterval else { return }
        lastTurn = model.now
        forward = true; page = (currentPage + 1) % pageCount
    }
    var body: some View {
        GeometryReader { geo in
            let unit = max(0.01, min(geo.size.width / 1080, geo.size.height / 540))
            let size = unit * min(1.15, max(0.90, model.scale))
            let direction: CGFloat = (tabs.firstIndex(of: model.tab) ?? 0) >= (tabs.firstIndex(of: lastTab) ?? 0) ? 1 : -1
            ZStack {
                Theme.background
                if !opaque {
                    // Reflected light stays along the control rails, away from the reading area.
                    RadialGradient(colors: [Theme.accent.opacity(0.16), .clear],
                                   center: UnitPoint(x: 0.36, y: -0.12), startRadius: 0, endRadius: 305 * unit)
                    RadialGradient(colors: [Color.cyan.opacity(0.16), .clear],
                                   center: UnitPoint(x: 0.87, y: -0.08), startRadius: 0, endRadius: 220 * unit)
                    RadialGradient(colors: [Color.cyan.opacity(0.16), .clear],
                                   center: UnitPoint(x: 0.18, y: 1.10), startRadius: 0, endRadius: 245 * unit)
                    if let task = focused, model.tab == "tasks", !model.digitalOnly {
                        RadialGradient(colors: [task.color.opacity(0.105), .clear],
                                       center: UnitPoint(x: 0.82, y: 0.50), startRadius: 50 * unit, endRadius: 310 * unit)
                            .allowsHitTesting(false).transition(.opacity)
                    }
                }
                VStack(spacing: 12 * unit) {
                    header(size: size)
                    ZStack {
                        workspace(unit: unit, size: size)
                            .id(model.tab)
                            .transition(motion.slide(64 * unit * direction))
                    }.frame(maxHeight: .infinity)
                    if let result = model.attentionAlert, result.kind == .completion, model.tab == "tasks" {
                        CompletionBar(model: model, alert: result, size: size)
                            .id(result.id).transition(motion.lift(14 * unit))
                    } else if model.tab == "tasks" || model.toast != nil {
                        footer(size: size)
                            .transition(motion.lift(10 * unit))
                            .animation(motion.update, value: model.toast)
                            .animation(motion.glide, value: model.pinnedID)
                    }
                }
                .padding(.horizontal, 28 * unit).padding(.vertical, 17 * unit)
                .frame(width: geo.size.width, height: geo.size.height)
                .foregroundColor(Theme.ink)
                .animation(motion.glide, value: model.tab)
                .animation(motion.update, value: model.toast)
                .scaleEffect(blocked && !reduceMotion ? 0.955 : 1)
                .disabled(blocked)
                .accessibilityHidden(blocked)
                if blocked {
                    Color.black.opacity(0.48).transition(.opacity).zIndex(1)
                }
                if let alert = model.modalAlert {
                    AttentionOverlay(model: model, alert: alert, unit: unit)
                        .id(alert.id)
                        .transition(motion.expand(from: .center)).zIndex(3)
                } else if let panel = model.quickPanel {
                    QuickPanel(model: model, unit: unit, panel: panel)
                        .id(panel)
                        .transition(motion.lift(48 * unit).combined(with: motion.expand(from: .bottom)))
                        .zIndex(2)
                }
            }
            .clipped()
            .environment(\.controlScale, unit * min(1.18, model.scale))
            .animation(motion.unfold, value: model.quickPanel)
            .animation(motion.unfold, value: model.attentionAlert?.id)
        }
        .preferredColorScheme(.dark)
        .onAppear { lastTurn = model.now; lastTab = model.tab; model.boardTarget = focused?.id }
        .onChange(of: focused?.id) { model.boardTarget = $0 }
        .onChange(of: model.taskOrder) { _ in page = 0; manualChoice() }
        .onChange(of: board.showingRecent) { _ in page = 0; lastTurn = model.now }
        .onChange(of: board.recent.isEmpty) { if $0 { recentRequested = false } }
        .onChange(of: model.pinnedID) { id in
            if let id, let task = model.cache[id], let filter = selectedSource, filter != task.source {
                selectedSource = nil
            }
            lastTurn = model.now
        }
        .onChange(of: slots.filter { $0.priority == 0 }.map(\.id)) { ids in
            if !ids.isEmpty, !hoverList, !blocked, model.pinnedID == nil,
               model.taskOrder == .priority, model.now >= manualUntil { page = 0; lastTurn = model.now }
        }
        .onChange(of: model.tab) { next in lastTab = next; lastTurn = model.now }
        .onChange(of: blocked) { _ in lastTurn = model.now }
        .onChange(of: model.now) { _ in stepRotation() }
        .onReceive(model.pageSteps) { navigate($0) }
        .onChange(of: model.overviewRevision) { _ in individual = false; showSource(nil) }
        .onChange(of: pageCount) { _ in page = currentPage; lastTurn = model.now }
        .onChange(of: board.sources) { next in
            if next.count <= 1 || selectedSource.map({ !next.contains($0) }) == true {
                selectedSource = nil; page = 0
            }
        }
    }

    @ViewBuilder private func workspace(unit: CGFloat, size: CGFloat) -> some View {
        if model.tab == "tools" {
            WidgetWorkspace(model: model, unit: unit)
        } else if model.tab == "interactions" {
            InteractionWorkspace(model: model, unit: unit)
        } else {
            VStack(spacing: 9 * unit) {
                if hasStrip {
                    taskStrip(size: size).transition(motion.lift(-14 * unit))
                }
                ZStack {
                    content(unit: unit)
                }
                .frame(maxHeight: .infinity)
                .onHover { hoverList = $0; lastTurn = model.now }
                .onDisappear { hoverList = false }
            }
            .animation(motion.glide, value: slots.map(\.id))
            .animation(motion.update, value: hasStrip)
            .animation(motion.unfold, value: individual)
            .animation(motion.unfold, value: model.pinnedID)
            .animation(motion.glide, value: selectedSource)
            .animation(motion.glide, value: currentPage)
        }
    }

    @ViewBuilder private func content(unit: CGFloat) -> some View {
        if let task = focused {
            let row = visibleSlots.firstIndex(where: { $0.id == task.id }) ?? 0
            let y = (CGFloat(row) + 0.5) / CGFloat(max(1, visibleSlots.count))
            Spotlight(model: model, task: task, unit: unit, pinned: model.pinnedID != nil)
                .id(task.id)
                .transition(model.pinnedID == nil && pageCount > 1 ? motion.slide((forward ? 1 : -1) * 72 * unit) : motion.expand(from: UnitPoint(x: 0.32, y: y)))
                .zIndex(1)
        } else if slots.isEmpty {
            VStack(spacing: 16 * unit) {
                Image(systemName: model.stale ? "antenna.radiowaves.left.and.right.slash" : "moon.stars")
                    .font(.system(size: 50 * unit, weight: .light)).foregroundColor(Theme.accent)
                Text(model.stale ? "正在连接监测器" : "暂无任务")
                    .font(.system(size: 34 * unit, weight: .medium))
                Text(Model.supportedSources.filter(model.sourceEnabled).joined(separator: "    ·    "))
                    .font(.system(size: 21 * unit)).foregroundColor(Theme.muted)
            }.frame(maxWidth: .infinity, maxHeight: .infinity)
        } else {
            VStack(spacing: 0) {
                ForEach(visibleSlots) { slot in
                    TaskRow(model: model, slot: slot, unit: unit, compact: pageSize == 3 && slots.count > 2)
                        .transition(motion.lift(18 * unit))
                        .overlay(alignment: .bottom) {
                            if slot.id != visibleSlots.last?.id {
                                Rectangle().fill(Color.white.opacity(0.115)).frame(height: 1)
                                    .padding(.horizontal, 24 * unit)
                            }
                        }
                }

            }
            .frame(maxHeight: .infinity, alignment: .top)
            .clipShape(RoundedRectangle(cornerRadius: 28 * unit, style: .continuous))
            .background(Theme.surface, in: RoundedRectangle(cornerRadius: 28 * unit, style: .continuous))
            .id("\(selectedSource ?? "all"):\(board.showingRecent):\(currentPage)")
            .transition(motion.slide((forward ? 1 : -1) * 72 * unit))
        }
    }

    private func header(size: CGFloat) -> some View {
        ZStack {
            HStack(spacing: 10 * size) {
                Text(model.now, style: .time)
                    .font(.system(size: 27 * size, weight: .semibold, design: .rounded))
                    .monospacedDigit()
                Spacer(minLength: 0)
                Button { model.presentQuickPanel("sources") } label: {
                    Image(systemName: "slider.horizontal.3").font(.system(size: 21 * size)).frame(width: 30 * size, height: 30 * size)
                }.help("管理任务来源和日志补读").accessibilityLabel("任务来源")
                    .monitorButton(size: size, icon: true)
                Button { model.onSettings?() } label: {
                    Image(systemName: "gearshape").font(.system(size: 21 * size)).frame(width: 30 * size, height: 30 * size)
                }.help("小屏设置").accessibilityLabel("打开小屏设置")
                    .monitorButton(size: size, icon: true)
            }
            let pending = model.questionCount
            PageSegments(titles: ["任务", pending > 0 ? "待处理 \(pending)" : "待处理", "工具"],
                         label: "小屏页面", selection: tabs.firstIndex(of: model.tab) ?? 0) { index in
                let page = tabs[index]
                if page == "tasks" && model.tab == page { model.overview() }
                else { model.tab = page }
            }
            .frame(width: 365 * size, height: 46 * size)

        }.frame(height: 52 * size)
    }

    @ViewBuilder private func sectionSwitch(size: CGFloat) -> some View {
        let current = "当前 \(board.current.count)"
        let recent = "最近结束 \(board.recent.count)"
        if !board.current.isEmpty && !board.recent.isEmpty {
            PageSegments(titles: [current, recent], label: "任务范围", selection: board.showingRecent ? 1 : 0) { index in
                manualChoice()
                forward = index == 1
                recentRequested = index == 1
                page = 0
            }.frame(width: 246 * size, height: 38 * size)
        } else {
            Text(board.showingRecent ? recent : current)
                .font(.system(size: 21 * size, weight: .semibold)).monospacedDigit()
        }
    }

    private func taskStrip(size: CGFloat) -> some View {
        HStack(spacing: 24 * size) {
            if model.pinnedID != nil {
                if let until = model.pinUntil {
                    Label("已固定  " + countdownText(until.timeIntervalSince(model.now)), systemImage: "pin.fill")
                        .monospacedDigit().foregroundColor(Theme.accent)
                }
                Spacer(minLength: 0)
            } else {
                sectionSwitch(size: size)
                Spacer(minLength: 0)
                if board.sources.count > 1 {
                    Menu {
                        Button("全部来源") { showSource(nil) }
                        ForEach(board.sources, id: \.self) { source in
                            Button { showSource(source) } label: {
                                Label(source, systemImage: Harness(source).symbol)
                            }
                        }
                    } label: {
                        HStack(spacing: 6 * size) {
                            if let source = board.filter {
                                HarnessLabel(source: source, size: 18 * size)
                            } else { Text("全部来源") }
                            Image(systemName: "chevron.down").font(.system(size: 13 * size, weight: .semibold))
                        }
                    }.menuStyle(.button).buttonStyle(.plain).menuIndicator(.hidden).fixedSize()
                        .help("临时按来源筛选")
                }
                if !board.showingRecent && board.current.count > 1 {
                    Menu {
                        ForEach(TaskOrder.allCases, id: \.self) { order in
                            Button { model.setTaskOrder(order) } label: {
                                if model.taskOrder == order { Label(order.title, systemImage: "checkmark") }
                                else { Text(order.title) }
                            }
                        }
                    } label: {
                        HStack(spacing: 6 * size) {
                            Image(systemName: "arrow.up.arrow.down").font(.system(size: 16 * size))
                            Text(model.taskOrder.title)
                        }
                    }.menuStyle(.button).buttonStyle(.plain).menuIndicator(.hidden).fixedSize()
                        .help("调整当前任务的显示顺序")
                }
            }
        }
        .foregroundColor(Theme.secondary).lineLimit(1)
        .font(.system(size: 19 * size, weight: .medium))
        .frame(height: 40 * size).padding(.horizontal, 9 * size)
    }

    private func readingControls(size: CGFloat) -> some View {
        let all = board.current + board.recent
        let pinIndex = all.firstIndex(where: { $0.id == model.pinnedID })
        let count = pinIndex == nil ? pageCount : all.count
        let index = pinIndex ?? currentPage
        let compact = count > 1
        return HStack(spacing: 4 * size) {
            if all.isEmpty {
                Button { model.presentQuickPanel("sources") } label: {
                    Label("任务来源", systemImage: "slider.horizontal.3")
                }
            } else if pinIndex != nil {
                Button { model.clearPin() } label: {
                    Label("取消固定", systemImage: "pin.slash")
                }.help("取消固定，返回总览")
            } else if slots.count > 1 {
                Button { toggleReadingMode() } label: {
                    Label(individual ? "列表" : (compact ? "逐条" : "逐条查看"), systemImage: individual ? "list.bullet" : "rectangle.on.rectangle")
                }.help(individual ? "返回任务列表" : "逐条查看进展和表盘")
            } else {
                Button { model.toggleDial() } label: {
                    Label(model.digitalOnly ? "简约表盘" : "数字计时", systemImage: model.digitalOnly ? "clock" : "timer")
                }.help("切换耗时和进度显示方式")
            }
            if compact {
                Rectangle().fill(Theme.line).frame(width: 1, height: 22 * size)
                Button { navigate(-1) } label: {
                    Image(systemName: "chevron.left").frame(width: 17 * size)
                }.accessibilityLabel(pinIndex == nil ? "上一页" : "上一个任务")
                Text("\(index + 1) / \(count)").monospacedDigit()
                    .font(.system(size: 19 * size, weight: .medium)).foregroundColor(Theme.ink)
                Button { navigate(1) } label: {
                    Image(systemName: "chevron.right").frame(width: 17 * size)
                }.accessibilityLabel(pinIndex == nil ? "下一页" : "下一个任务")
                if pinIndex == nil && !reduceMotion {
                    Button {
                        model.autoPage.toggle()
                        model.defaults.set(!model.autoPage, forKey: "pausePaging")
                        lastTurn = model.now; manualUntil = model.now
                    } label: {
                        Image(systemName: model.autoPage ? "pause.fill" : "play.fill")
                            .font(.system(size: 16 * size)).frame(width: 17 * size)
                    }.help(model.autoPage ? "暂停自动翻页" : "恢复自动翻页")
                        .accessibilityLabel(model.autoPage ? "暂停自动翻页" : "恢复自动翻页")
                }
            }
        }
        .buttonStyle(BarButton(size: size))
        .fixedSize(horizontal: true, vertical: false)
        .padding(.horizontal, 6 * size).padding(.vertical, 3 * size)
        .controlGlass(28 * size, opaque: opaque)
        .animation(motion.glide, value: compact)
    }

    private func footer(size: CGFloat) -> some View {
        HStack(spacing: 8 * size) {
            if let toast = model.toast {
                Text(toast).foregroundColor(Theme.accent)
            } else if model.stale {
                Label("监测器未连接，正在重试", systemImage: "exclamationmark.triangle").foregroundColor(Theme.amber)
            } else if let error = model.hotkeyError ?? model.state?.error {
                Text(error).foregroundColor(Theme.amber)
            } else if model.tab == "tasks", !model.classicToolbar {
                QuickActionBar(model: model, size: size * 0.93)
            } else if model.tab == "tasks", !model.widgetSummaries.isEmpty {
                ToolStatusStrip(model: model, size: size)
            } else {
                Text("⌃⌥⌘ 1–9 跳转 · 加 ⇧ 固定").foregroundColor(Theme.secondary)
            }
            Spacer(minLength: 0)
            if model.tab == "tasks" {
                readingControls(size: size * 0.93)
            }
        }.lineLimit(1).buttonStyle(.plain).font(.system(size: 19 * size)).foregroundColor(Theme.muted)
            .frame(height: 48 * size)
    }
}

struct BarButton: ButtonStyle {
    let size: CGFloat
    @Environment(\.accessibilityReduceMotion) private var reduced
    @State private var hover = false
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(.system(size: 22 * size, weight: .medium))
            .foregroundColor(hover ? Theme.ink : Theme.secondary)
            .padding(.horizontal, 13 * size).frame(minHeight: 48 * size)
            .background(hover ? Color.white.opacity(0.095) : .clear, in: Capsule())
            .contentShape(Rectangle()).onHover { hover = $0 }
            .scaleEffect(configuration.isPressed && !reduced ? 0.95 : 1)
            .opacity(configuration.isPressed ? 0.65 : 1)
            .animation(.easeOut(duration: 0.13), value: configuration.isPressed)
            .animation(.easeOut(duration: 0.14), value: hover)
    }
}

private extension TaskInfo {
    var symbol: String {
        switch status {
        case "done": return "checkmark.circle.fill"
        case "waiting": return "hand.raised.fill"
        case "interrupted": return "pause.circle"
        case "error": return "exclamationmark.triangle.fill"
        case "unknown": return "questionmark.circle"
        default: return "waveform"
        }
    }
    var activity: String {
        if status == "running", !["", "执行中", "进行中"].contains(stage) { return stage }
        if status == "waiting", stage == "等待授权" { return stage }
        return statusLabel
    }
}

/// Short updates occupy their natural height. Longer ones scroll in place,
/// and tapping the text opens the existing full, selectable pinned view.
private struct TaskDetail: View {
    let text: String
    let fontSize: CGFloat
    let rows: Int
    let expand: () -> Void
    @Environment(\.accessibilityReduceMotion) private var reduced

    private func paragraph(_ limit: Int? = nil) -> some View {
        Text(text)
            .font(.system(size: fontSize))
            .lineSpacing(fontSize * 0.12)
            .foregroundColor(Theme.secondary)
            .lineLimit(limit)
            .fixedSize(horizontal: false, vertical: true)
            .frame(maxWidth: .infinity, alignment: .leading)
    }

    var body: some View {
        // Ask the active font for an exact whole-line height, including CJK
        // fallback glyphs. The measuring text is never drawn or announced.
        paragraph(rows).hidden().accessibilityHidden(true)
            .overlay(alignment: .topLeading) {
                ViewThatFits(in: .vertical) {
                    paragraph()
                    HStack(spacing: 6) {
                        ScrollView(.vertical, showsIndicators: false) { paragraph() }
                        Image(systemName: "chevron.down")
                            .font(.system(size: fontSize * 0.65, weight: .medium))
                            .foregroundColor(Theme.muted).accessibilityHidden(true)
                    }
                }
            }
            .contentShape(Rectangle())
            .onTapGesture(perform: expand)
            .accessibilityAddTraits(.isButton)
            .accessibilityHint("展开完整进展并固定五分钟")
            .accessibilityAction { expand() }
            .id(text)
            .transition(DisplayMotion(reduced: reduced).lift(5))
    }
}

private struct ShortcutKey: View {
    let number: Int
    let size: CGFloat
    var body: some View {
        Text(String(number)).font(.system(size: 16 * size, weight: .semibold, design: .rounded))
            .frame(width: 22 * size, height: 24 * size)
            .background(Color.white.opacity(0.078), in: RoundedRectangle(cornerRadius: 5 * size))
    }
}

private struct TaskRow: View {
    @ObservedObject var model: Model
    let slot: TaskSlot
    let unit: CGFloat
    let compact: Bool
    @State private var hovered = false
    @Environment(\.accessibilityReduceMotion) private var reduced
    private var task: TaskInfo { slot.task }

    var body: some View {
        let size = unit * min(compact ? 1.06 : 1.26, max(0.9, model.scale))
        let motion = DisplayMotion(reduced: reduced)
        HStack(spacing: 18 * unit) {
            Button {
                if task.status == "waiting" { model.review(task) }
                else { model.pin(task) }
            } label: {
                VStack(spacing: 6 * unit) {
                    HarnessIcon(source: task.source, side: (compact ? 39 : 45) * unit)
                    Text(task.source).font(.system(size: 17 * size, weight: .semibold))
                        .foregroundColor(Harness(task.source).tint).lineLimit(1).minimumScaleFactor(0.80)
                }.frame(width: 112 * unit).contentShape(Rectangle())
            }.help(task.status == "waiting" ? "查看待处理事项" : "展开进展")
                .accessibilityLabel(task.source + (task.status == "waiting" ? "，查看待处理事项" : "，展开进展"))
            VStack(alignment: .leading, spacing: 7 * unit) {
                Button { model.open(task) } label: {
                    Text(task.title).font(.system(size: (compact ? 27 : 30) * size, weight: .semibold))
                        .lineLimit(1).truncationMode(.middle)
                        .frame(maxWidth: .infinity, alignment: .leading).contentShape(Rectangle())
                }.help("\(task.openLabel) · \(task.title)")
                if let progress = task.progress, task.isActive {
                    GeometryReader { geo in
                        Capsule().fill(Theme.line)
                        Capsule().fill(task.color).frame(width: geo.size.width * min(1, max(0, progress / 100)))
                    }.frame(height: 4 * unit)
                }
                if let detail = task.detail, !detail.isEmpty {
                    TaskDetail(text: detail, fontSize: 20 * size, rows: compact && task.progress != nil ? 1 : (compact || model.scale > 1.1 ? 2 : 3)) {
                        model.pin(task)
                    }
                }
            }.frame(maxWidth: .infinity, alignment: .leading)
            VStack(alignment: .trailing, spacing: 5 * unit) {
                Text(task.progress.map { "\(Int($0))%" } ?? task.duration(at: model.now))
                    .font(.system(size: 30 * size, weight: .medium, design: .rounded)).monospacedDigit()
                Button {
                    if task.status == "waiting" { model.review(task) }
                    else { model.pin(task) }
                } label: {
                    Label(task.activity, systemImage: task.symbol).font(.system(size: 19 * size, weight: .medium))
                        .foregroundColor(task.color).id(task.activity).transition(.opacity)
                }
                .animation(motion.update, value: task.activity)
                .help(task.status == "waiting" ? "查看待处理事项" : "展开进展")
            }.frame(width: 156 * unit, alignment: .trailing).lineLimit(1).minimumScaleFactor(0.76)
            HStack(spacing: 6 * unit) {
                Rectangle().fill(Theme.line).frame(width: 1, height: 35 * unit)
                Button { model.pin(task) } label: {
                    HStack(spacing: 7 * unit) {
                        Image(systemName: "pin")
                        if slot.position <= 9 {
                            ShortcutKey(number: slot.position, size: size)
                        }
                    }.frame(width: 70 * unit, height: 48 * unit).contentShape(Rectangle())
                }.accessibilityLabel("固定任务 \(slot.position) 五分钟")
                    .help(slot.position <= 9 ? "固定 5 分钟 · ⌃⌥⌘⇧\(slot.position)" : "固定 5 分钟")
                Button { model.open(task) } label: {
                    Image(systemName: task.source == "Claude Code" || task.source == "脚本" ? "folder" : "arrow.up.right")
                        .frame(width: 44 * unit, height: 48 * unit).contentShape(Rectangle())
                }.accessibilityLabel("\(task.openLabel) \(slot.position)")
                    .help(task.openLabel)
            }.foregroundColor(hovered ? Theme.ink : Theme.muted)
        }
        .font(.system(size: 21 * size)).buttonStyle(.plain)
        .padding(.horizontal, 22 * unit)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .contextMenu {
            Button(task.openLabel) { model.open(task) }
            Button("固定 5 分钟") { model.pin(task) }
            if task.resumeCommand != nil { Button("复制 /resume") { model.copyResume(task) } }
        }
        .background(hovered ? Color.white.opacity(0.075) : .clear)
        .animation(DisplayMotion(reduced: reduced).update, value: task.detail)
        .animation(DisplayMotion(reduced: reduced).update, value: task.progress)
        .onHover { hovered = $0 }.animation(.easeOut(duration: 0.16), value: hovered)
    }
}

private struct Spotlight: View {
    @ObservedObject var model: Model
    let task: TaskInfo
    let unit: CGFloat
    let pinned: Bool

    private func fullText(size: CGFloat) -> some View {
        VStack(alignment: .leading, spacing: 12 * unit) {
            Text(task.title).font(.system(size: 35 * size, weight: .semibold))
            if let detail = task.detail, !detail.isEmpty {
                Text(detail).font(.system(size: 23 * size)).foregroundColor(Theme.secondary)
                    .lineSpacing(3 * unit)
            }
        }.lineLimit(nil).fixedSize(horizontal: false, vertical: true)
            .frame(maxWidth: .infinity, alignment: .leading).textSelection(.enabled)
    }

    @Environment(\.accessibilityReduceMotion) private var reduced

    var body: some View {
        let size = unit * min(1.22, max(0.9, model.scale))
        HStack(spacing: 32 * unit) {
            VStack(alignment: .leading, spacing: 15 * unit) {
                HStack(spacing: 12 * unit) {
                    HarnessLabel(source: task.source, size: 22 * size)
                    Rectangle().fill(Theme.line).frame(width: 1, height: 21 * size).padding(.horizontal, 4 * unit)
                    if task.status == "waiting" {
                        Button { model.review(task) } label: {
                            Label(task.activity, systemImage: task.symbol).foregroundColor(task.color)
                        }.buttonStyle(.plain).help("查看待处理事项")
                    } else {
                        ActivityLabel(text: task.activity, symbol: task.symbol, tint: task.color, size: size)
                    }
                }.font(.system(size: 24 * size, weight: .semibold)).lineLimit(1)
                if pinned {
                    ViewThatFits(in: .vertical) {
                        fullText(size: size)
                        ScrollView { fullText(size: size) }
                    }
                } else {
                    Button { model.open(task) } label: {
                        Text(task.title).font(.system(size: 42 * size, weight: .semibold))
                            .lineLimit(2).minimumScaleFactor(0.8).multilineTextAlignment(.leading)
                    }.buttonStyle(.plain).help(task.title)
                    if let detail = task.detail, !detail.isEmpty {
                        TaskDetail(text: detail, fontSize: 24 * size, rows: model.scale > 1.1 ? 2 : 4) {
                            model.pin(task)
                        }
                    }
                }
                HStack(spacing: 12 * unit) {
                    Button { model.open(task) } label: {
                        Label(task.openLabel, systemImage: task.source == "脚本" || task.source == "Claude Code" ? "folder" : "arrow.up.right")
                            .font(.system(size: 20 * size, weight: .semibold))
                            .padding(.horizontal, 5 * size).frame(minHeight: 32 * size)
                    }.monitorButton(size: size, primary: true)
                    if task.resumeCommand != nil {
                        Button { model.copyResume(task) } label: {
                            Text("复制 /resume").font(.system(size: 19 * size, weight: .medium))
                                .frame(minHeight: 32 * size)
                        }.monitorButton(size: size)
                    }
                    if !pinned {
                        Button { model.pin(task) } label: {
                            HStack(spacing: 7 * size) {
                                Label("固定", systemImage: "pin")
                                if model.tasks.count > 1, let index = model.tasks.firstIndex(where: { $0.id == task.id }), index < 9 {
                                    ShortcutKey(number: index + 1, size: size)
                                }
                            }.font(.system(size: 19 * size, weight: .medium))
                                .padding(.horizontal, 4 * size).frame(minHeight: 32 * size)
                        }.monitorButton(size: size).help("固定监测 5 分钟")
                    }
                }.lineLimit(1).minimumScaleFactor(0.7).padding(.top, 8 * unit)
            }.frame(maxWidth: .infinity, alignment: .leading)
            TaskMetric(model: model, task: task, unit: unit)
        }
        .animation(DisplayMotion(reduced: reduced).update, value: task.detail)
        .padding(.horizontal, 22 * unit).padding(.vertical, 12 * unit)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }
}
