import AppKit
import SwiftUI

/// Floating panel that sits above all windows, including full-screen apps, on every Space.
final class BoardPanel: NSPanel {
    let canvas: CanvasView
    private let store: BoardStore

    init(store: BoardStore) {
        self.store = store
        canvas = CanvasView(store: store)
        // Square by default, sized to fit comfortably on the main screen.
        let side = min(720, (NSScreen.main?.visibleFrame.height ?? 800) * 0.8).rounded()
        super.init(contentRect: NSRect(x: 0, y: 0, width: side, height: side),
                   // Not .nonactivatingPanel: windows with that flag never receive trackpad
                   // gestures (pinch), even when the app is active.
                   styleMask: [.titled, .closable, .resizable],
                   backing: .buffered, defer: false)
        title = "Chalky"
        titlebarAppearsTransparent = true
        appearance = NSAppearance(named: .darkAqua)
        backgroundColor = BoardStyle.background
        level = .floating
        collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]
        isFloatingPanel = true
        hidesOnDeactivate = false
        becomesKeyOnlyIfNeeded = false
        isReleasedWhenClosed = false
        minSize = NSSize(width: 640, height: 360) // fits the Rewind bar

        let container = NSView()
        canvas.translatesAutoresizingMaskIntoConstraints = false
        container.addSubview(canvas)

        let toolbar = NSHostingView(rootView: ToolbarView(store: store))
        toolbar.translatesAutoresizingMaskIntoConstraints = false
        container.addSubview(toolbar)

        NSLayoutConstraint.activate([
            canvas.leadingAnchor.constraint(equalTo: container.leadingAnchor),
            canvas.trailingAnchor.constraint(equalTo: container.trailingAnchor),
            canvas.topAnchor.constraint(equalTo: container.topAnchor),
            canvas.bottomAnchor.constraint(equalTo: container.bottomAnchor),
            toolbar.centerXAnchor.constraint(equalTo: container.centerXAnchor),
            toolbar.topAnchor.constraint(equalTo: container.topAnchor, constant: 8),
        ])
        contentView = container

        canvas.onHide = { [weak self] in self?.hideBoard() }

        // New autosave name so the old wide frame is dropped and the square default applies once.
        if !setFrameUsingName("GreenboardBoard") { center() }
        setFrameAutosaveName("GreenboardBoard")
    }

    override var canBecomeKey: Bool { true }
    override var canBecomeMain: Bool { true }

    var isShown: Bool { isVisible }

    func toggle() {
        isVisible ? hideBoard() : showBoard()
    }

    func showBoard() {
        // Open on the screen that holds the mouse cursor.
        let mouse = NSEvent.mouseLocation
        if let target = NSScreen.screens.first(where: { NSMouseInRect(mouse, $0.frame, false) }),
           screen != target {
            var f = frame
            let vf = target.visibleFrame
            f.size.width = min(f.width, vf.width)
            f.size.height = min(f.height, vf.height)
            f.origin = CGPoint(x: vf.midX - f.width / 2, y: vf.midY - f.height / 2)
            setFrame(f, display: false)
        }
        if NSApp.isHidden { NSApp.unhideWithoutActivation() }
        orderFrontRegardless()
        makeKey()
        makeFirstResponder(canvas)
        BoardPanel.activateApp()
    }

    func hideBoard() {
        canvas.commitText()
        if NSColorPanel.sharedColorPanelExists { NSColorPanel.shared.orderOut(nil) }
        orderOut(nil)
        canvas.itemLayer.invalidate()   // free the drawing cache while hidden; rebuilt on next open
        store.saveNow()
        // Hand focus back to whatever app was in use before the board opened.
        if NSApp.isActive { NSApp.hide(nil) }
    }

    /// macOS only delivers trackpad gestures (pinch-to-zoom) to the active app, so the board
    /// makes Chalky active while it's in use. The panel joins every Space, including
    /// full-screen ones, so activating doesn't switch Spaces.
    static func activateApp() {
        guard !NSApp.isActive else { return }
        NSApp.activate()
    }

    override func close() { hideBoard() }

    override func sendEvent(_ event: NSEvent) {
        // Keep keyboard shortcuts working after clicking toolbar buttons.
        if event.type == .keyDown, !(firstResponder is NSTextView), firstResponder !== canvas {
            makeFirstResponder(canvas)
        }
        super.sendEvent(event)
    }

    override func performKeyEquivalent(with event: NSEvent) -> Bool {
        if super.performKeyEquivalent(with: event) { return true }
        // There is no visible main menu (menu bar app), so wire up standard editing keys for text boxes.
        guard firstResponder is NSTextView,
              event.modifierFlags.intersection(.deviceIndependentFlagsMask).contains(.command),
              let key = event.charactersIgnoringModifiers?.lowercased() else { return false }
        let shift = event.modifierFlags.contains(.shift)
        let sel: Selector?
        switch key {
        case "x": sel = #selector(NSText.cut(_:))
        case "c": sel = #selector(NSText.copy(_:))
        case "v": sel = #selector(NSText.paste(_:))
        case "a": sel = #selector(NSText.selectAll(_:))
        case "z": sel = shift ? Selector(("redo:")) : Selector(("undo:"))
        default: sel = nil
        }
        guard let sel else { return false }
        return NSApp.sendAction(sel, to: nil, from: self)
    }
}

/// Bridges the shared macOS color panel to the store's current color.
final class ColorPanelBridge: NSObject {
    static let shared = ColorPanelBridge()
    weak var store: BoardStore?

    @MainActor func open(for store: BoardStore) {
        self.store = store
        let p = NSColorPanel.shared
        p.showsAlpha = false
        p.isContinuous = true
        p.hidesOnDeactivate = false
        p.level = NSWindow.Level(rawValue: NSWindow.Level.floating.rawValue + 1)
        p.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]
        p.color = store.color.nsColor
        p.setTarget(self)
        p.setAction(#selector(colorChanged(_:)))
        p.orderFrontRegardless()
    }

    @MainActor @objc private func colorChanged(_ sender: NSColorPanel) {
        store?.color = RGBA(sender.color)
    }
}
