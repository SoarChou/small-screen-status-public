import AppKit
import SwiftUI

/// Source identity is independent of task state. App artwork stays in the
/// installed product; the monitor ships only system-symbol fallbacks.
struct Harness {
    let name: String
    let tint: Color
    let symbol: String

    init(_ source: String) {
        name = source
        switch source {
        case "Codex":
            tint = Color(red: 0.71, green: 0.72, blue: 1)
            symbol = "cloud.fill"
        case "Claude Code":
            tint = Color(red: 1, green: 0.65, blue: 0.49)
            symbol = "sun.max.fill"
        case "DSH":
            tint = Color(red: 0.44, green: 0.81, blue: 1)
            symbol = "water.waves"
        case "脚本":
            tint = Theme.secondary
            symbol = "terminal.fill"
        default:
            tint = Theme.secondary
            symbol = "app.dashed"
        }
    }

    private static func appIcon(_ identifier: String, file: String) -> NSImage? {
        guard let app = NSWorkspace.shared.urlForApplication(withBundleIdentifier: identifier),
              let resources = Bundle(url: app)?.resourceURL else { return nil }
        return NSImage(contentsOf: resources.appendingPathComponent(file))
    }

    private static func claudeIcon() -> NSImage? {
        let extensions = FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent(".vscode/extensions")
        let names = (try? FileManager.default.contentsOfDirectory(atPath: extensions.path)) ?? []
        for name in names.filter({ $0.hasPrefix("anthropic.claude-code-") })
            .sorted(by: { $0.localizedStandardCompare($1) == .orderedDescending }) {
            let icon = extensions.appendingPathComponent(name).appendingPathComponent("resources/claude-logo.png")
            if let image = NSImage(contentsOf: icon) { return image }
        }
        return nil
    }

    // Cache each lookup, including missing icons, across monitor refreshes.
    private static let codex = appIcon("com.openai.codex", file: "icon-codex-dark-color.png")
    private static let dsh = appIcon("com.deepseek.dsh", file: "icon.png")
    private static let claude = claudeIcon()
    var artwork: NSImage? {
        switch name {
        case "Codex": return Self.codex
        case "DSH": return Self.dsh
        case "Claude Code": return Self.claude
        default: return nil
        }
    }
}

struct HarnessIcon: View {
    let source: String
    let side: CGFloat
    var body: some View {
        let harness = Harness(source)
        let shape = RoundedRectangle(cornerRadius: side * 0.25, style: .continuous)
        Group {
            if let art = harness.artwork {
                Image(nsImage: art).resizable().interpolation(.high).scaledToFit()
                    .scaleEffect(source == "Codex" ? 1.23 : 1)
            } else {
                ZStack {
                    shape.fill(harness.tint.opacity(0.14))
                    Image(systemName: harness.symbol)
                        .font(.system(size: side * 0.58, weight: .medium)).foregroundColor(harness.tint)
                }
            }
        }
        .frame(width: side, height: side).clipShape(shape)
        .overlay(shape.strokeBorder(.white.opacity(0.14), lineWidth: 0.7))
        .accessibilityHidden(true)
    }
}

struct HarnessLabel: View {
    let source: String
    let size: CGFloat
    var selected = false
    var body: some View {
        HStack(spacing: size * 0.42) {
            HarnessIcon(source: source, side: size * 1.48)
            Text(source).foregroundColor(selected ? Theme.background : Harness(source).tint)
                .font(.system(size: size, weight: .semibold))
        }.fixedSize().accessibilityElement(children: .combine)
    }
}
