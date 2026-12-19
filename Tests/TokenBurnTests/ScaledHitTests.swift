import AppKit
import SwiftUI
import Testing
@testable import TokenBurn

/// The Deck is scaled by the resize grip. Clicks must land on the control drawn
/// under the cursor, not on whatever sits at the unscaled position.
@MainActor
struct ScaledHitTests {
    @Test(arguments: [0.65, 0.7, 0.985, 1.0, 1.27, 1.8, 2.0], [false, true])
    func topBarButtonsFollowTheCursorAtAnyScale(scale: Double, compact: Bool) throws {
        _ = NSApplication.shared
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        let suite = UUID().uuidString
        let defaults = try #require(UserDefaults(suiteName: suite))
        defer {
            try? FileManager.default.removeItem(at: folder)
            defaults.removePersistentDomain(forName: suite)
        }
        let store = Store(toolPaths: ToolPaths(bins: [], helpers: []), defaults: defaults, stateDirectory: folder)
        defaults.set(compact, forKey: DeckLayout.compactKey)
        var minimized = 0
        var menuAnchors: [CGPoint] = []
        let deckScale = DeckScale()
        deckScale.value = scale
        let size = CGSize(width: (compact ? 298 : 428) * scale, height: (compact ? 120 : 241) * scale)
        let window = NSWindow(contentRect: NSRect(x: 200, y: 200, width: size.width, height: size.height),
                              styleMask: [.borderless], backing: .buffered, defer: false)
        let widget = Widget(store: store, resize: { [weak window] newSize in
            window?.setContentSize(CGSize(width: newSize.width * scale, height: newSize.height * scale))
        }, minimize: { minimized += 1 }, showAppMenu: { menuAnchors.append($0) })
        let host = NSHostingView(rootView: ScaledWidget(scale: deckScale, widget: widget).defaultAppStorage(defaults))
        host.sizingOptions = []
        window.contentView = host
        window.orderFrontRegardless()
        defer { window.orderOut(nil) }
        RunLoop.main.run(until: Date().addingTimeInterval(0.3))

        // Test both the one-row toolbar and the two-row compact vertical toolbar.
        func click(buttonFromRight index: Int, vertical: Bool = false, secondRow: Bool = false) throws {
            let slim = compact && vertical
            let inset = (slim ? 7.5 : compact || vertical ? 9.0 : 15.0) + 13.5 + Double(index) * 30
            let centerY: Double = slim ? (secondRow ? 44 : 16) : vertical ? 19 : compact ? 15 : 22
            let point = NSPoint(x: host.bounds.width - inset * scale, y: host.bounds.height - centerY * scale)
            for type in [NSEvent.EventType.leftMouseDown, .leftMouseUp] {
                let event = try #require(NSEvent.mouseEvent(with: type, location: point, modifierFlags: [], timestamp: ProcessInfo.processInfo.systemUptime,
                                                            windowNumber: window.windowNumber, context: nil, eventNumber: 0, clickCount: 1, pressure: 1))
                window.sendEvent(event)
            }
            RunLoop.main.run(until: Date().addingTimeInterval(0.1))
        }
        try click(buttonFromRight: 0)
        let anchor = try #require(menuAnchors.first)
        #expect(abs(anchor.x - (size.width - (compact ? 36 : 42) * scale)) <= 1)
        #expect(abs(anchor.y - (compact ? 28 : 35) * scale) <= 1)
        #expect(minimized == 0)
        try click(buttonFromRight: 6)
        #expect(minimized == 1)
        #expect(menuAnchors.count == 1)

        try click(buttonFromRight: 4)
        #expect(defaults.bool(forKey: DeckLayout.verticalKey))
        #expect(defaults.bool(forKey: DeckLayout.compactKey) == compact)
        #expect(abs(host.bounds.width - (compact ? 132 : 298) * scale) <= 1)
        #expect(abs(host.bounds.height - (compact ? 309 : 419) * scale) <= 1)
        try click(buttonFromRight: 0, vertical: true, secondRow: compact)
        #expect(menuAnchors.count == 2)
        try click(buttonFromRight: compact ? 2 : 6, vertical: true)
        #expect(minimized == 2)
        try click(buttonFromRight: compact ? 0 : 4, vertical: true)
        #expect(!defaults.bool(forKey: DeckLayout.verticalKey))
        #expect(abs(host.bounds.width - size.width) <= 1)
        #expect(abs(host.bounds.height - size.height) <= 1)
    }
}
