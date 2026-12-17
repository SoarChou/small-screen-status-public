import SwiftUI

/// A single marker denotes seconds. A filled arc is reserved for reported progress.
struct TaskMetric: View {
    @ObservedObject var model: Model
    let task: TaskInfo
    let unit: CGFloat
    @Environment(\.accessibilityReduceMotion) private var reduced
    @Environment(\.accessibilityReduceTransparency) private var opaque

    var body: some View {
        let value = task.progress.map { "\(Int($0))%" } ?? task.duration(at: model.now)
        let caption = task.progress == nil ? "耗时" : "进度"
        let motion = DisplayMotion(reduced: reduced)
        Button { model.toggleDial() } label: {
            ZStack {
                if !model.digitalOnly {
                    ring
                        .transition(motion.expand(from: .center))
                }
                VStack(spacing: 7 * unit) {
                    Text(value)
                        .font(.system(size: (model.digitalOnly ? 76 : 55) * unit,
                                      weight: .medium, design: .rounded))
                        .tracking(-1.6 * unit).monospacedDigit()
                        .lineLimit(1).minimumScaleFactor(0.48)
                        .frame(width: (model.digitalOnly ? 272 : 196) * unit)
                        .foregroundColor(Theme.ink)
                    Text(caption).font(.system(size: 19 * unit, weight: .medium)).foregroundColor(Theme.muted)
                }
            }
            .frame(width: 272 * unit, height: 272 * unit)
            .contentShape(Circle())
        }
        .buttonStyle(.plain)
        .animation(motion.unfold, value: model.digitalOnly)
        .accessibilityLabel("\(caption) \(value)")
        .help(model.digitalOnly ? "切换为简约表盘" : "切换为纯数字")
    }

    private var ring: some View {
        let tint = task.color
        let elapsed = max(0, model.now.timeIntervalSince1970 - task.started)
        return ZStack {
            Circle()
                .fill(LinearGradient(colors: [Color(white: 0.16), Theme.surface, Theme.background],
                                     startPoint: .topLeading, endPoint: .bottomTrailing))
                .overlay(Circle().strokeBorder(LinearGradient(colors: [.white.opacity(0.36), .white.opacity(0.04),
                                                                   .white.opacity(0.13)],
                                                             startPoint: .topLeading, endPoint: .bottomTrailing),
                                              lineWidth: 1.2 * unit))
            if !opaque {
                Circle().fill(RadialGradient(colors: [tint.opacity(0.105), .clear],
                                             center: .topTrailing, startRadius: 0, endRadius: 204 * unit))
            }
            Canvas { context, area in
                let radius = area.width / 2
                context.translateBy(x: radius, y: radius)
                for i in 0..<60 {
                    let major = i.isMultiple(of: 5)
                    var tick = Path()
                    tick.move(to: CGPoint(x: 0, y: 13 * unit - radius))
                    tick.addLine(to: CGPoint(x: 0, y: (major ? 24 : 17) * unit - radius))
                    context.stroke(tick, with: .color(.white.opacity(major ? 0.64 : 0.22)),
                                   style: StrokeStyle(lineWidth: (major ? 2 : 1.3) * unit, lineCap: .round))
                    context.rotate(by: .degrees(6))
                }
            }.accessibilityHidden(true)
            if let progress = task.progress {
                Circle().trim(from: 0, to: min(1, max(0, progress / 100)))
                    .stroke(tint, style: StrokeStyle(lineWidth: 5 * unit, lineCap: .round))
                    .rotationEffect(.degrees(-90)).padding(3 * unit)
                    .animation(DisplayMotion(reduced: reduced).glide, value: progress)
            } else if task.isActive && !reduced {
                Circle().fill(tint).frame(width: 8 * unit, height: 8 * unit)
                    .shadow(color: tint.opacity(0.45), radius: 4 * unit)
                    .offset(y: -120 * unit)
                    .rotationEffect(.degrees(elapsed * 6))
                    .animation(.linear(duration: 0.20), value: elapsed)
                    .id(task.started)
            }
        }
    }
}
