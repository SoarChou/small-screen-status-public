import AppKit
import SwiftUI

/// The tab role invokes AppKit's continuous glass tracking. A normal
/// select-one control highlights a whole segment instead of following the drag.
struct PageSegments: NSViewRepresentable {
    static let pages = ["tasks", "interactions", "tools"]
    let titles: [String]
    let label: String
    let selection: Int
    let select: (Int) -> Void
    @Environment(\.isEnabled) private var enabled

    final class Host: NSView {
        let control: NSSegmentedControl
        var select: ((Int) -> Void)?
        private var observer: Any?
        private var press: (x: CGFloat, segment: Int)?
        private var dragged = false

        init(titles: [String], label: String) {
            control = NSSegmentedControl(labels: titles, trackingMode: .selectOne, target: nil, action: nil)
            super.init(frame: .zero)
            control.target = self
            control.action = #selector(changed(_:))
            control.segmentDistribution = .fillEqually
            control.controlSize = .large
            if #available(macOS 14.0, *) { clipsToBounds = false }
            #if compiler(>=6.2)
            if #available(macOS 26.0, *) {
                control.controlSize = .extraLarge
                control.borderShape = .capsule
            }
            #endif
            if #available(macOS 27.0, *) {
                #if canImport(AppKit, _version: 2775)
                control.role = .tabs
                #else
                // Command Line Tools can require the 26.x SwiftUI SDK.
                // AppKit 27's public NSSegmentedControlRoleTabs has raw value 1.
                control.setValue(1, forKey: "role")
                #endif
            }
            control.font = .systemFont(ofSize: 16, weight: .medium)
            control.setAccessibilityLabel(label)
            addSubview(control)
        }
        required init?(coder: NSCoder) { nil }

        // AppKit also sends an action when a drag ends back on its
        // starting segment. Only an actual repeat click should reset the page.
        override func viewWillMove(toWindow newWindow: NSWindow?) {
            if let observer { NSEvent.removeMonitor(observer); self.observer = nil }
            super.viewWillMove(toWindow: newWindow)
            guard newWindow != nil else { return }
            observer = NSEvent.addLocalMonitorForEvents(matching: [.leftMouseDown, .leftMouseDragged]) { [weak self] event in
                guard let self, event.window === self.window else { return event }
                let point = self.convert(event.locationInWindow, from: nil)
                if event.type == .leftMouseDown {
                    self.press = self.bounds.contains(point) ? (point.x, self.control.selectedSegment) : nil
                    self.dragged = false
                } else if let start = self.press, abs(point.x - start.x) > 5 {
                    self.dragged = true
                }
                return event
            }
        }

        deinit {
            if let observer { NSEvent.removeMonitor(observer) }
        }

        override func layout() {
            super.layout()
            let height = control.intrinsicContentSize.height
            guard bounds.height > 0, height > 0 else { return }
            control.frame = bounds
            control.bounds.size = NSSize(width: bounds.width * height / bounds.height, height: height)
        }

        @objc func changed(_ sender: NSSegmentedControl) {
            guard sender.isEnabled, (0..<sender.segmentCount).contains(sender.selectedSegment) else { return }
            let returned = dragged && press?.segment == sender.selectedSegment
            press = nil
            dragged = false
            if !returned { select?(sender.selectedSegment) }
        }
    }

    func makeNSView(context: Context) -> Host { Host(titles: titles, label: label) }

    func updateNSView(_ view: Host, context: Context) {
        view.select = select
        let control = view.control
        // Rebuilding the control, or rewriting its selection on each clock
        // tick, interrupts a drag. Only synchronize actual external changes.
        for (index, title) in titles.enumerated() where control.label(forSegment: index) != title {
            control.setLabel(title, forSegment: index)
        }
        if control.selectedSegment != selection { control.selectedSegment = selection }
        if control.isEnabled != enabled { control.isEnabled = enabled }
    }
}
