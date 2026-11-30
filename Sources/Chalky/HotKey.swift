import AppKit
import Carbon.HIToolbox
import SwiftUI

/// Global hotkey via Carbon's RegisterEventHotKey (needs no Accessibility permission).
@MainActor
final class HotKeyManager {
    static let shared = HotKeyManager()
    var handler: (() -> Void)?
    private var ref: EventHotKeyRef?
    private var installed = false

    @discardableResult
    func register(keyCode: UInt32, modifiers: UInt32) -> Bool {
        if !installed {
            var spec = EventTypeSpec(eventClass: OSType(kEventClassKeyboard), eventKind: UInt32(kEventHotKeyPressed))
            InstallEventHandler(GetApplicationEventTarget(), { _, _, _ in
                Task { @MainActor in HotKeyManager.shared.handler?() }
                return noErr
            }, 1, &spec, nil, nil)
            installed = true
        }
        if let r = ref { UnregisterEventHotKey(r); ref = nil }
        let id = EventHotKeyID(signature: OSType(0x4752_4244), id: 1) // 'GRBD'
        return RegisterEventHotKey(keyCode, modifiers, id, GetApplicationEventTarget(), 0, &ref) == noErr
    }
}

/// The user's chosen shortcut, persisted in UserDefaults.
@MainActor
final class HotKeySettings: ObservableObject {
    static let shared = HotKeySettings()

    @Published private(set) var keyCode: UInt32
    @Published private(set) var modifiers: UInt32
    @Published private(set) var keyLabel: String
    @Published var recording = false { didSet { recording ? startMonitor() : stopMonitor() } }
    @Published var error: String?

    private var monitor: Any?
    private let defaults = UserDefaults.standard

    private init() {
        if defaults.object(forKey: "hotKeyCode") != nil {
            keyCode = UInt32(defaults.integer(forKey: "hotKeyCode"))
            modifiers = UInt32(defaults.integer(forKey: "hotKeyMods"))
            keyLabel = defaults.string(forKey: "hotKeyLabel") ?? "?"
        } else {
            keyCode = UInt32(kVK_ANSI_G)
            modifiers = UInt32(cmdKey | optionKey)
            keyLabel = "G"
        }
    }

    var display: String {
        var s = ""
        if modifiers & UInt32(controlKey) != 0 { s += "⌃" }
        if modifiers & UInt32(optionKey) != 0 { s += "⌥" }
        if modifiers & UInt32(shiftKey) != 0 { s += "⇧" }
        if modifiers & UInt32(cmdKey) != 0 { s += "⌘" }
        return s + keyLabel
    }

    func applyStored() {
        if !HotKeyManager.shared.register(keyCode: keyCode, modifiers: modifiers) {
            error = "\(display) is already used by another app."
        }
    }

    func resetToDefault() {
        set(keyCode: UInt32(kVK_ANSI_G), modifiers: UInt32(cmdKey | optionKey), label: "G")
    }

    private func set(keyCode: UInt32, modifiers: UInt32, label: String) {
        let old = (self.keyCode, self.modifiers, self.keyLabel)
        self.keyCode = keyCode; self.modifiers = modifiers; self.keyLabel = label
        if HotKeyManager.shared.register(keyCode: keyCode, modifiers: modifiers) {
            error = nil
            defaults.set(Int(keyCode), forKey: "hotKeyCode")
            defaults.set(Int(modifiers), forKey: "hotKeyMods")
            defaults.set(label, forKey: "hotKeyLabel")
        } else {
            error = "\(display) is unavailable; kept the previous shortcut."
            (self.keyCode, self.modifiers, self.keyLabel) = old
            HotKeyManager.shared.register(keyCode: old.0, modifiers: old.1)
        }
    }

    private func startMonitor() {
        monitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { [weak self] e in
            guard let self else { return e }
            if e.keyCode == UInt16(kVK_Escape) { self.recording = false; return nil }
            let f = e.modifierFlags.intersection(.deviceIndependentFlagsMask)
            guard !f.isDisjoint(with: [.command, .control, .option]) else {
                self.error = "Include ⌘, ⌥ or ⌃ in the shortcut."
                return nil
            }
            var mods: UInt32 = 0
            if f.contains(.command) { mods |= UInt32(cmdKey) }
            if f.contains(.option) { mods |= UInt32(optionKey) }
            if f.contains(.control) { mods |= UInt32(controlKey) }
            if f.contains(.shift) { mods |= UInt32(shiftKey) }
            let label = Self.label(for: e)
            self.set(keyCode: UInt32(e.keyCode), modifiers: mods, label: label)
            self.recording = false
            return nil
        }
    }

    private func stopMonitor() {
        if let m = monitor { NSEvent.removeMonitor(m); monitor = nil }
    }

    private static func label(for e: NSEvent) -> String {
        switch Int(e.keyCode) {
        case kVK_Space: return "Space"
        case kVK_Return: return "↩"
        case kVK_Tab: return "⇥"
        case kVK_LeftArrow: return "←"
        case kVK_RightArrow: return "→"
        case kVK_UpArrow: return "↑"
        case kVK_DownArrow: return "↓"
        default:
            return (e.charactersIgnoringModifiers ?? "?").uppercased()
        }
    }
}

struct SettingsView: View {
    @ObservedObject var hotKey = HotKeySettings.shared
    @AppStorage(Haptics.defaultsKey) private var haptics = true
    @AppStorage(ChalkTexture.defaultsKey) private var texture = true

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            // Global hotkey
            VStack(alignment: .leading, spacing: 8) {
                HStack {
                    Text("Show / hide board")
                    Spacer()
                    Button(hotKey.recording ? "Type a shortcut…" : hotKey.display) {
                        hotKey.recording.toggle()
                    }
                    .frame(minWidth: 120)
                    Button("Reset") { hotKey.resetToDefault() }
                }
                Group {
                    if let err = hotKey.error {
                        Text(err).foregroundStyle(.red)
                    } else {
                        Text("Works from any app. Click it, then press a new combination (Esc cancels).")
                            .foregroundStyle(.secondary)
                    }
                }
                .font(.caption)

                Divider().padding(.vertical, 4)
                HStack {
                    VStack(alignment: .leading, spacing: 2) {
                        Text("Haptic feedback")
                        Text("Feel the chalk grain, eraser and snaps on a Force Touch trackpad.")
                            .font(.caption).foregroundStyle(.secondary)
                    }
                    Spacer()
                    Toggle("Haptic feedback", isOn: $haptics)
                        .toggleStyle(.switch)
                        .labelsHidden()
                }

                HStack {
                    VStack(alignment: .leading, spacing: 2) {
                        Text("Board texture")
                        Text("Fine sandpaper grit on the board. Off gives a plain, flat green.")
                            .font(.caption).foregroundStyle(.secondary)
                    }
                    Spacer()
                    Toggle("Board texture", isOn: $texture)
                        .toggleStyle(.switch)
                        .labelsHidden()
                }
            }
            .padding(20)

            Divider()

            // Every shortcut, one aligned list: action on the left, keys on the right.
            ScrollView {
                VStack(alignment: .leading, spacing: 18) {
                    ForEach(sections, id: \.title) { section in
                        VStack(alignment: .leading, spacing: 0) {
                            Text(section.title.uppercased())
                                .font(.system(size: 11, weight: .semibold))
                                .foregroundStyle(.secondary)
                                .padding(.bottom, 6)
                            ForEach(Array(section.rows.enumerated()), id: \.offset) { n, row in
                                if n > 0 { Divider().opacity(0.5) }
                                HStack(spacing: 12) {
                                    Text(row.action)
                                        .lineLimit(1)
                                    Spacer(minLength: 8)
                                    HStack(spacing: 4) {
                                        ForEach(Array(row.keys.enumerated()), id: \.offset) { k, key in
                                            if k > 0 { Text(row.pair ? "/" : "or").font(.caption).foregroundStyle(.tertiary) }
                                            KeyCap(key)
                                        }
                                    }
                                }
                                .frame(minHeight: 28)
                            }
                        }
                    }
                }
                .padding(20)
            }
            .frame(height: 440)
        }
        .frame(width: 440)
    }

    /// `pair`: the keys do opposite things (e.g. thinner / thicker), not alternatives.
    private struct Row {
        let action: String; let keys: [String]; var pair = false
    }
    private struct Section { let title: String; let rows: [Row] }

    private var sections: [Section] {
        [
            Section(title: "Board", rows: [
                Row(action: "Show / hide board", keys: [hotKey.display]),
                Row(action: "Hide board", keys: ["Esc", "⌘W"]),
            ]),
            Section(title: "Tools", rows: [
                Row(action: "Select & move", keys: ["V"]),
                Row(action: "Pen", keys: ["P"]),
                Row(action: "Chalk", keys: ["C"]),
                Row(action: "Eraser", keys: ["E"]),
                Row(action: "Text", keys: ["T"]),
                Row(action: "Shapes (press again to cycle)", keys: ["S"]),
                Row(action: "Fill shapes on / off", keys: ["F"]),
                Row(action: "Keep proportions, snap to 45°", keys: ["⇧ drag"]),
            ]),
            Section(title: "Style", rows: [
                Row(action: "Palette color", keys: ["1 – 8"]),
                Row(action: "Thinner / thicker", keys: ["[", "]"], pair: true),
            ]),
            Section(title: "Edit", rows: [
                Row(action: "Undo", keys: ["⌘Z"]),
                Row(action: "Redo", keys: ["⇧⌘Z", "⌘Y"]),
                Row(action: "Delete selection", keys: ["⌫"]),
                Row(action: "Select all", keys: ["⌘A"]),
                Row(action: "Add to selection", keys: ["⇧ click"]),
                Row(action: "Edit text", keys: ["Double-click"]),
            ]),
            Section(title: "View", rows: [
                Row(action: "Pan", keys: ["Two-finger scroll"]),
                Row(action: "Zoom", keys: ["Pinch", "⌘ scroll"]),
                Row(action: "Zoom in / out", keys: ["⌘=", "⌘−"], pair: true),
                Row(action: "Back to start", keys: ["⌘0"]),
                Row(action: "Helping lines", keys: ["G"]),
            ]),
            Section(title: "Rewind", rows: [
                Row(action: "Open Rewind", keys: ["R"]),
                Row(action: "Play / pause", keys: ["Space"]),
                Row(action: "Skip back / forward", keys: ["←", "→"], pair: true),
                Row(action: "Close Rewind", keys: ["Esc"]),
            ]),
            Section(title: "Export", rows: [
                Row(action: "Copy board as image", keys: ["⇧⌘C"]),
                Row(action: "Copy with transparent background", keys: ["⌥⇧⌘C"]),
            ]),
        ]
    }
}

/// A key (or gesture) drawn as a small keycap.
private struct KeyCap: View {
    let label: String
    init(_ label: String) { self.label = label }

    var body: some View {
        Text(label)
            .font(.system(size: 12, weight: .medium))
            .padding(.horizontal, 7)
            .frame(minWidth: 24, minHeight: 22)
            .background(RoundedRectangle(cornerRadius: 5).fill(Color.primary.opacity(0.08)))
            .overlay(RoundedRectangle(cornerRadius: 5).strokeBorder(Color.primary.opacity(0.15)))
    }
}
