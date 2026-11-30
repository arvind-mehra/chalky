import AppKit
import SwiftUI

@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate {
    private var statusItem: NSStatusItem!
    private var store: BoardStore!
    private var panel: BoardPanel!
    private var settingsWindow: NSWindow?

    func applicationDidFinishLaunching(_ notification: Notification) {
        Self.migrateFromGreenboard()
        store = BoardStore()
        _ = ChalkTexture.roughness // generate the board texture up front so the first open is instant
        panel = BoardPanel(store: store)

        statusItem = NSStatusBar.system.statusItem(withLength: NSStatusItem.squareLength)
        if let button = statusItem.button {
            let img = NSImage(systemSymbolName: "scribble.variable", accessibilityDescription: "Chalky")
            img?.isTemplate = true
            button.image = img
            button.target = self
            button.action = #selector(statusClicked(_:))
            button.sendAction(on: [.leftMouseUp, .rightMouseUp])
            button.toolTip = "Chalky: click to toggle, right-click for menu"
        }

        HotKeyManager.shared.handler = { [weak self] in self?.panel.toggle() }
        HotKeySettings.shared.applyStored()

        if CommandLine.arguments.contains("--show") { panel.showBoard() }    }

    /// The app used to be called Greenboard: carry its board, Rewind history and settings over once.
    private static func migrateFromGreenboard() {
        let fm = FileManager.default
        let base = fm.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
        let old = base.appendingPathComponent("Greenboard", isDirectory: true)
        let new = base.appendingPathComponent("Chalky", isDirectory: true)
        if fm.fileExists(atPath: old.path) && !fm.fileExists(atPath: new.path) {
            try? fm.moveItem(at: old, to: new)
        }
        let defaults = UserDefaults.standard
        if let oldPrefs = defaults.persistentDomain(forName: "local.greenboard") {
            for (key, value) in oldPrefs where defaults.object(forKey: key) == nil {
                defaults.set(value, forKey: key)
            }
        }
    }

    func applicationWillTerminate(_ notification: Notification) {
        store.saveNow()
    }

    @objc private func statusClicked(_ sender: NSStatusBarButton) {
        guard let event = NSApp.currentEvent else { return }
        if event.type == .rightMouseUp || event.modifierFlags.contains(.control) {
            showMenu()
        } else {
            panel.toggle()
        }
    }

    private func showMenu() {
        let menu = NSMenu()
        let toggle = NSMenuItem(title: panel.isShown ? "Hide Board" : "Show Board",
                                action: #selector(toggleBoard), keyEquivalent: "")
        toggle.target = self
        menu.addItem(toggle)
        let shortcut = NSMenuItem(title: "Shortcut: \(HotKeySettings.shared.display)", action: nil, keyEquivalent: "")
        shortcut.isEnabled = false
        menu.addItem(shortcut)
        menu.addItem(.separator())
        let settings = NSMenuItem(title: "Settings…", action: #selector(openSettings), keyEquivalent: ",")
        settings.target = self
        menu.addItem(settings)
        menu.addItem(.separator())
        let quit = NSMenuItem(title: "Quit Chalky", action: #selector(quit), keyEquivalent: "q")
        quit.target = self
        menu.addItem(quit)

        statusItem.menu = menu
        statusItem.button?.performClick(nil)
        statusItem.menu = nil
    }

    @objc private func toggleBoard() { panel.toggle() }

    @objc func openSettings() {
        if settingsWindow == nil {
            let w = NSWindow(contentRect: .zero, styleMask: [.titled, .closable], backing: .buffered, defer: false)
            w.title = "Chalky Settings"
            w.contentView = NSHostingView(rootView: SettingsView())
            w.isReleasedWhenClosed = false
            w.level = NSWindow.Level(rawValue: NSWindow.Level.floating.rawValue + 1)
            w.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]
            w.center()
            settingsWindow = w
        }
        NSApp.activate(ignoringOtherApps: true)
        settingsWindow?.makeKeyAndOrderFront(nil)
    }

    @objc private func quit() {
        store.saveNow()
        NSApp.terminate(nil)
    }
}
