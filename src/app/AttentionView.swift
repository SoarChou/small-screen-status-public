import SwiftUI

/// Completion occupies the existing footer. No key focus change or screen takeover.
struct CompletionBar: View {
    @ObservedObject var model: Model
    let alert: AttentionAlert
    let size: CGFloat

    var body: some View {
        HStack(spacing: 15 * size) {
            Label("本轮完成", systemImage: "checkmark.circle.fill")
                .foregroundColor(Theme.accent).fixedSize()
            if let source = alert.source ?? model.cache[alert.targetID]?.source {
                HarnessLabel(source: source, size: 18 * size)
            }
            Text(alert.title).lineLimit(1).truncationMode(.middle)
            Spacer(minLength: 0)
            if let task = model.cache[alert.targetID] {
                Button(task.openLabel) { model.dismissAttention(); model.open(task) }
            }
            Button("查看产物") { model.dismissAttention(); model.presentQuickPanel("results") }
            Button { model.dismissAttention() } label: {
                Image(systemName: "xmark").frame(width: 38 * size, height: 40 * size)
            }.accessibilityLabel("关闭完成提示")
        }
        .buttonStyle(.plain).font(.system(size: 20 * size, weight: .medium))
        .padding(.horizontal, 18 * size).frame(height: 48 * size)
        .displayGlass(26 * size)
    }
}

struct AttentionOverlay: View {
    @ObservedObject var model: Model
    let alert: AttentionAlert
    let unit: CGFloat
    var size: CGFloat { unit * model.scale }
    var tint: Color { alert.kind == .failure ? Theme.red : (alert.kind == .timer ? Theme.amber : Theme.accent) }
    var symbol: String { switch alert.kind { case .question: return "bubble.left.and.text.bubble.right.fill"; case .timer: return "timer"; case .failure: return "exclamationmark.triangle.fill"; case .completion: return "checkmark.circle.fill"; case .reminder: return "bell.badge" } }
    var body: some View {
        ZStack {
            VStack(alignment: .leading, spacing: 16 * unit) {
                HStack(spacing: 12 * unit) {
                    Image(systemName: symbol).font(.system(size: 29 * size)).foregroundColor(tint)
                    Text(alert.kind == .question ? "需要你回答" : (alert.kind == .timer ? "计时结束" : (alert.kind == .failure ? "任务需要检查" : (alert.kind == .reminder ? "回来看一下" : "本轮完成"))))
                        .font(.system(size: 30 * size, weight: .semibold))
                    Spacer()
                    if let deadline = alert.expires {
                        Text("\(Int(ceil(max(0, deadline.timeIntervalSince(model.now))))) 秒后返回")
                            .font(.system(size: 23 * size)).monospacedDigit().foregroundColor(Theme.muted)
                    } else { Text("正在处理").font(.system(size: 23 * size)).foregroundColor(Theme.muted) }
                    Button { model.dismissAttention() } label: { Image(systemName: "xmark").font(.system(size: 26 * size)) }
                        .buttonStyle(.plain).padding(7 * unit).accessibilityLabel("关闭提示并返回")
                }
                HStack(spacing: 14 * unit) {
                    if let source = alert.source ?? model.cache[alert.targetID]?.source {
                        HarnessLabel(source: source, size: 20 * size)
                    }
                    Text(alert.title).font(.system(size: 27 * size, weight: .medium)).lineLimit(2).foregroundColor(Theme.muted)
                }
                Rectangle().fill(tint.opacity(0.25)).frame(height: 1)
                if alert.kind == .question {
                    content.frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .center)
                } else {
                    ScrollView { content.frame(maxWidth: .infinity).padding(.vertical, 6 * unit) }
                        .frame(maxHeight: .infinity)
                }
                HStack {
                    Text(model.queuedAlertCount > 0 ? "还有 \(model.queuedAlertCount) 条提示" : "结束提示后返回原页面")
                        .font(.system(size: 23 * size)).foregroundColor(Theme.muted)
                    Spacer()
                    Button(alert.kind == .question ? "暂时返回" : "知道了，返回") { model.dismissAttention() }
                        .font(.system(size: 25 * size, weight: .medium)).buttonStyle(ControlStyle())
                }
            }.padding(26 * unit).displayGlass(32 * unit, strong: true)
                .padding(22 * unit)
        }.foregroundColor(Theme.ink)
    }
    @ViewBuilder var content: some View {
        switch alert.kind {
        case .reminder:
            VStack(spacing: 24 * unit) {
                Image(systemName: "bell.badge").font(.system(size: 64 * size)).foregroundColor(Theme.accent)
                Text("到了约定的时间").font(.system(size: 36 * size, weight: .semibold))
                HStack {
                    Button("查看任务") { model.closeAttention(); model.openRememberedTask(alert.targetID) }
                        .buttonStyle(ControlStyle(selected: true))
                    Button("再过 5 分钟") { model.snoozeReminder(alert); model.dismissAttention() }
                        .buttonStyle(ControlStyle())
                }.font(.system(size: 26 * size))
            }
        case .question:
            if let task = model.cache[alert.targetID], let request = task.interactions?.first(where: { $0.id == alert.requestID }) {
                ScrollView {
                    VStack(spacing: 12 * unit) {
                        ForEach(request.questions) { question in
                            QuestionCard(model: model, task: task, request: request, question: question, unit: unit)
                        }
                    }
                }
            } else { Text("问题已处理").font(.system(size: 35 * size)) }
        case .timer:
            let state = model.widgetState(alert.targetID)
            VStack(spacing: 20 * unit) {
                Image(systemName: "timer").font(.system(size: 56 * size)).foregroundColor(tint)
                Text(state.timerPhase == "break" ? "休息结束，开始下一轮" : "专注完成，休息一下")
                    .font(.system(size: 42 * size, weight: .semibold))
                Text("本轮 \(Int(state.timerDuration / 60)) 分钟")
                    .font(.system(size: 24 * size)).foregroundColor(Theme.muted)
                HStack(spacing: 14 * unit) {
                    Button(state.timerPhase == "break" ? "开始 25 分钟专注" : "开始 5 分钟休息") {
                        model.startTimer(alert.targetID, minutes: state.timerPhase == "break" ? 25 : 5, phase: state.timerPhase == "break" ? "focus" : "break")
                        model.dismissAttention()
                    }.buttonStyle(ControlStyle(selected: true))
                    Button("查看计时器") { model.closeAttention(); model.openWidget(alert.targetID) }.buttonStyle(ControlStyle())
                }.font(.system(size: 26 * size, weight: .medium))
            }
        case .completion: EmptyView()
        case .failure:
            VStack(spacing: 18 * unit) {
                Image(systemName: symbol).font(.system(size: 70 * size)).foregroundColor(tint)
                Text(model.cache[alert.targetID]?.status == "interrupted" ? "任务已中断" : "执行失败")
                    .font(.system(size: 48 * size, weight: .semibold))
                if let task = model.cache[alert.targetID] {
                    Text("用时 \(task.duration(at: model.now))").font(.system(size: 25 * size, design: .monospaced)).foregroundColor(Theme.muted)
                    Button(task.openLabel) {
                        model.closeAttention(); model.open(task)
                    }.font(.system(size: 26 * size)).buttonStyle(ControlStyle(selected: true))
                }
            }
        }
    }
}
