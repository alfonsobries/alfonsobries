import AppKit
import SwiftUI

/// Says, for a few seconds, that the app just opened is on pause.
final class PauseNotice {
    private var panel: NSPanel?
    private var hide: Task<Void, Never>?

    func show(app: String, icon: NSImage?) {
        let view = NSHostingView(rootView: PauseNoticeView(app: app, icon: icon))
        view.setFrameSize(view.fittingSize)

        let panel = panel ?? NSPanel(contentRect: .zero, styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: true)
        self.panel = panel
        panel.level = .statusBar
        panel.isOpaque = false
        panel.backgroundColor = .clear
        panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .transient]
        panel.contentView = view
        panel.setContentSize(view.fittingSize)
        if let screen = NSScreen.main?.visibleFrame {
            panel.setFrameOrigin(NSPoint(x: screen.midX - view.fittingSize.width / 2, y: screen.midY - view.fittingSize.height / 2))
        }
        panel.orderFrontRegardless()
        NSAccessibility.post(element: panel, notification: .announcementRequested, userInfo: [.announcement: "\(app) está en pausa", .priority: NSAccessibilityPriorityLevel.high.rawValue])

        hide?.cancel()
        hide = Task {
            try? await Task.sleep(for: .seconds(3))
            if !Task.isCancelled { panel.orderOut(nil) }
        }
    }
}

private struct PauseNoticeView: View {
    let app: String
    let icon: NSImage?

    var body: some View {
        VStack(spacing: 14) {
            if let icon { Image(nsImage: icon).resizable().frame(width: 72, height: 72).saturation(0.3) }
            Text("\(app) está en pausa").font(.title2.weight(.semibold))
        }
        .padding(.horizontal, 36).padding(.vertical, 28)
        .glassEffect(in: .rect(cornerRadius: 28))
        .padding(20)
    }
}
