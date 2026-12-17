import SwiftUI

/// Keep animation transactions local. The monitor publishes a clock tick every 200 ms.
struct DisplayMotion {
    let reduced: Bool
    var glide: Animation? { reduced ? nil : .timingCurve(0.32, 0.05, 0.2, 1, duration: 0.42) }
    var unfold: Animation? { reduced ? nil : .timingCurve(0.24, 0.04, 0.16, 1, duration: 0.46) }
    var update: Animation? { reduced ? nil : .easeInOut(duration: 0.23) }

    // Separate the two text layers during a move. At halfway the outgoing
    // text has almost vanished, so a new paragraph never sits over a full one.
    private func reveal(x: CGFloat = 0, scale: CGFloat = 1, anchor: UnitPoint = .center) -> AnyTransition {
        .modifier(active: DisplayReveal(phase: 0, x: x, scale: scale, anchor: anchor),
                  identity: DisplayReveal(phase: 1, x: x, scale: scale, anchor: anchor))
    }

    func slide(_ distance: CGFloat) -> AnyTransition {
        guard !reduced else { return .identity }
        return .asymmetric(insertion: reveal(x: distance), removal: reveal(x: -distance * 0.65))
    }

    func expand(from origin: UnitPoint) -> AnyTransition {
        reduced ? .identity : reveal(scale: 0.86, anchor: origin)
    }

    func lift(_ distance: CGFloat) -> AnyTransition {
        reduced ? .identity : .offset(y: distance).combined(with: .opacity)
    }
}

private struct DisplayReveal: AnimatableModifier {
    var phase: CGFloat
    let x: CGFloat
    let scale: CGFloat
    let anchor: UnitPoint
    var animatableData: CGFloat {
        get { phase }
        set { phase = newValue }
    }
    func body(content: Content) -> some View {
        content.scaleEffect(scale + (1 - scale) * phase, anchor: anchor)
            .offset(x: x * (1 - phase))
            .opacity(Double(min(1, max(0, (phase - 0.39) / 0.61))))
    }
}

private struct DisplayGlass: ViewModifier {
    let radius: CGFloat
    let strong: Bool
    @Environment(\.accessibilityReduceTransparency) private var opaque

    func body(content: Content) -> some View {
        let shape = RoundedRectangle(cornerRadius: radius, style: .continuous)
        content.background {
            shape.fill(strong || opaque ? Theme.surface : Color.white.opacity(0.042))
                .overlay(shape.fill(LinearGradient(colors: [.white.opacity(0.038), .clear],
                                                   startPoint: .top, endPoint: .bottom)))
                .overlay(shape.strokeBorder(LinearGradient(colors: [.white.opacity(0.17), .white.opacity(0.055)],
                                                           startPoint: .top, endPoint: .bottom), lineWidth: 1))
                .shadow(color: .black.opacity(strong ? 0.25 : 0.10), radius: radius * 0.35, y: 4)
        }
    }
}

extension View {
    /// Keep a narrow rim visible even when the always-on display is not key.
    /// The control's bezel and tracking are left to the system.
    private func rim(_ strength: Double = 1) -> some View {
        overlay {
            Capsule().strokeBorder(LinearGradient(stops: [
                .init(color: .white.opacity(0.36 * strength), location: 0),
                .init(color: .white.opacity(0.10 * strength), location: 0.38),
                .init(color: .white.opacity(0.04 * strength), location: 0.70),
                .init(color: .white.opacity(0.21 * strength), location: 1)
            ], startPoint: .topLeading, endPoint: .bottomTrailing), lineWidth: 0.85)
            .allowsHitTesting(false)
        }
    }

    /// These controls live on a secondary display while the user's keyboard
    /// normally belongs to another application. Keep the labels legible.
    @ViewBuilder func monitorButton(size: CGFloat, primary: Bool = false, icon: Bool = false) -> some View {
        #if compiler(>=6.2)
        if #available(macOS 26.0, *) {
            if primary {
                self.buttonStyle(.glassProminent).controlSize(size < 0.7 ? .regular : .extraLarge)
                    .background(LinearGradient(colors: [Theme.accent.opacity(0.24), .cyan.opacity(0.09)],
                                               startPoint: .topLeading, endPoint: .bottomTrailing), in: Capsule())
                    .rim()
                    .environment(\.appearsActive, true)
            } else {
                self.buttonStyle(.glass).buttonBorderShape(icon ? .circle : .capsule)
                    .controlSize(size < 0.7 ? .regular : .extraLarge).rim(0.85)
                    .environment(\.appearsActive, true)
            }
        } else {
            self.buttonStyle(ControlStyle(selected: primary))
        }
        #else
        self.buttonStyle(ControlStyle(selected: primary))
        #endif
    }

    @ViewBuilder func controlGlass(_ radius: CGFloat, opaque: Bool, clear: Bool = false) -> some View {
        #if compiler(>=6.2)
        if #available(macOS 26.0, *), !opaque {
            self.glassEffect(clear ? .clear : .regular, in: Capsule()).rim(clear ? 0.8 : 1)
                .environment(\.appearsActive, true)
        } else {
            self.displayGlass(radius)
        }
        #else
        self.displayGlass(radius)
        #endif
    }

    func displayGlass(_ radius: CGFloat, strong: Bool = false) -> some View {
        modifier(DisplayGlass(radius: radius, strong: strong))
    }
}

struct ActivityLabel: View {
    let text: String
    let symbol: String
    let tint: Color
    let size: CGFloat
    @Environment(\.accessibilityReduceMotion) private var reduced
    var body: some View {
        let motion = DisplayMotion(reduced: reduced)
        ZStack {
            Label(text, systemImage: symbol)
                .id(text + symbol)
                .transition(motion.lift(6 * size))
        }
        .foregroundColor(tint)
        .animation(motion.update, value: text)
        .animation(motion.update, value: symbol)
    }
}
