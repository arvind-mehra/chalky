import SwiftUI

struct ToolbarView: View {
    @ObservedObject var store: BoardStore
    @State private var showShapes = false
    @State private var showColors = false
    @State private var showWidths = false

    var body: some View {
        Group {
            if let rw = store.rewind {
                RewindBar(rewind: rw)
            } else {
                tools
            }
        }
        .padding(.horizontal, 8)
        .padding(.vertical, 5)
        .background(
            Capsule().fill(Color.black.opacity(0.45))
                .overlay(Capsule().strokeBorder(Color.white.opacity(0.12)))
        )
        .overlay(alignment: .bottom) {
            if let t = store.toast {
                Text(t)
                    .font(.system(size: 12, weight: .medium))
                    .padding(.horizontal, 10).padding(.vertical, 4)
                    .background(Capsule().fill(Color.black.opacity(0.7)))
                    .offset(y: 30)
                    .transition(.opacity)
            }
        }
        .animation(.easeInOut(duration: 0.15), value: store.toast)
        .foregroundStyle(.white)
        .fixedSize()
        .padding(.bottom, 34) // room for the toast
    }

    private var tools: some View {
        HStack(spacing: 2) {
            toolButton(.select, "cursorarrow", "Select & move (V)")
            toolButton(.pen, "pencil.tip", "Pen: smooth line (P)")
            toolButton(.chalk, "scribble.variable", "Chalk: dry, grainy stroke (C)")
            toolButton(.eraser, "eraser", "Eraser (E)")
            toolButton(.text, "textformat", "Text (T)")
            shapeButton
            divider
            colorButton
            widthButton
            divider
            iconButton("arrow.uturn.backward", "Undo (⌘Z)") { store.undo() }
                .disabled(!store.canUndo)
            iconButton("arrow.uturn.forward", "Redo (⇧⌘Z)") { store.redo() }
                .disabled(!store.canRedo)
            iconButton("memories", "Rewind: replay how this board was drawn (R)") {
                store.canvas?.openRewind()
            }
            divider
            iconButton("squareshape.split.3x3", "Helping lines: dotted grid (G)", active: store.showGrid) {
                store.showGrid.toggle()
            }
            iconButton("scope", "Back to start: origin at 100% (⌘0)") { store.canvas?.resetView() }
            moreMenu
        }
    }

    /// Less frequent actions, kept off the bar (and the destructive Clear one step away).
    private var moreMenu: some View {
        Menu {
            Button("Copy Board as Image") { store.canvas?.copyImage() }
                .keyboardShortcut("c", modifiers: [.command, .shift])
            Button("Copy Transparent Image") { store.canvas?.copyImage(transparent: true) }
                .keyboardShortcut("c", modifiers: [.command, .shift, .option])
            Divider()
            Button("Clear Board…") { store.canvas?.confirmClear() }
            Divider()
            Button("Settings & Shortcuts…") { NSApp.sendAction(#selector(AppDelegate.openSettings), to: nil, from: nil) }
        } label: {
            Image(systemName: "ellipsis")
                .font(.system(size: 13, weight: .semibold))
                .frame(width: 26, height: 26)
                .contentShape(Rectangle())
        }
        .menuStyle(.borderlessButton)
        .menuIndicator(.hidden)
        .fixedSize()
        .help("More: copy image, clear board, settings")
    }

    // MARK: Pieces

    private var divider: some View {
        Rectangle().fill(Color.white.opacity(0.18)).frame(width: 1, height: 18).padding(.horizontal, 4)
    }

    private func toolButton(_ tool: Tool, _ symbol: String, _ help: String) -> some View {
        iconButton(symbol, help, active: store.tool == tool) { store.tool = tool }
    }

    private func iconButton(_ symbol: String, _ help: String, active: Bool = false,
                            action: @escaping () -> Void) -> some View {
        Button(action: action) {
            cell(active: active) {
                Image(systemName: symbol).font(.system(size: 13, weight: .medium))
            }
        }
        .buttonStyle(.plain)
        .help(help)
    }

    /// A 26pt toolbar cell, optionally highlighted.
    private func cell<Content: View>(active: Bool, @ViewBuilder _ content: () -> Content) -> some View {
        content()
            .frame(width: 26, height: 26)
            .background(RoundedRectangle(cornerRadius: 7).fill(active ? Color.white.opacity(0.22) : .clear))
            .contentShape(Rectangle())
    }

    // MARK: Shapes

    private var isShapeTool: Bool { if case .shape = store.tool { return true }; return false }

    private var shapeButton: some View {
        Button { showShapes.toggle() } label: {
            PickerLabel(active: isShapeTool) {
                Image(systemName: store.lastShape.symbol).font(.system(size: 13, weight: .medium))
            }
        }
        .buttonStyle(.plain)
        .help("Shapes (S)")
        .popover(isPresented: $showShapes, arrowEdge: .bottom) { shapesPicker }
    }

    // MARK: Colors

    private var colorButton: some View {
        Button { showColors.toggle() } label: {
            PickerLabel(active: false) {
                Circle()
                    .fill(Color(nsColor: store.color.nsColor))
                    .frame(width: 13, height: 13)
                    .padding(2)
                    .overlay(Circle().strokeBorder(Color.white.opacity(0.35), lineWidth: 1))
            }
        }
        .buttonStyle(.plain)
        .help("Color (1–8)")
        .popover(isPresented: $showColors, arrowEdge: .bottom) {
            VStack(spacing: 8) {
                LazyVGrid(columns: Array(repeating: GridItem(.fixed(28), spacing: 6), count: 4), spacing: 6) {
                    ForEach(Array(BoardStore.palette.enumerated()), id: \.offset) { i, c in
                        Button {
                            store.color = c
                            showColors = false
                        } label: {
                            Circle()
                                .fill(Color(nsColor: c.nsColor))
                                .frame(width: 22, height: 22)
                                .overlay(Circle().strokeBorder(Color.primary,
                                                               lineWidth: c.isClose(to: store.color) ? 2 : 0)
                                            .padding(-3))
                                .frame(width: 28, height: 28)
                                .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                        .help("Color \(i + 1)")
                    }
                }
                Button {
                    showColors = false
                    ColorPanelBridge.shared.open(for: store)
                } label: {
                    HStack(spacing: 6) {
                        Circle()
                            .fill(AngularGradient(colors: [.red, .yellow, .green, .cyan, .blue, .purple, .red],
                                                  center: .center))
                            .frame(width: 14, height: 14)
                        Text("Custom…").font(.system(size: 12))
                    }
                    .frame(maxWidth: .infinity)
                }
                .buttonStyle(.bordered)
            }
            .padding(10)
            .frame(width: 150)
        }
    }

    // MARK: Thickness

    private var widthButton: some View {
        Button { showWidths.toggle() } label: {
            PickerLabel(active: false) {
                Capsule()
                    .fill(Color.white)
                    .frame(width: 16, height: Self.previewHeight(store.width))
                    .rotationEffect(.degrees(-35))
            }
        }
        .buttonStyle(.plain)
        .help("Thickness ([ and ])")
        .popover(isPresented: $showWidths, arrowEdge: .bottom) { widthsPicker }
    }

    // MARK: Picker panels (internal so the self-test can render them)

    var shapesPicker: some View {
            VStack(alignment: .leading, spacing: 8) {
                // Shapes share the full picker width evenly, so the row has no gap at the end.
                HStack(spacing: 0) {
                    ForEach(ShapeKind.allCases) { k in
                        Button {
                            store.tool = .shape(k)
                            showShapes = false
                        } label: {
                            cell(active: store.tool == .shape(k)) {
                                Image(systemName: k.symbol).font(.system(size: 14, weight: .medium))
                            }
                            .frame(maxWidth: .infinity, minHeight: 30)
                            .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                        .help(k.label)
                    }
                }
                .frame(maxWidth: .infinity)
                Toggle("Fill shapes (F)", isOn: $store.fillShapes)
                    .toggleStyle(.checkbox)
                    .font(.system(size: 12))
                Text("Hold ⇧ to keep proportions or snap to 45°")
                    .font(.system(size: 10)).foregroundStyle(.secondary)
            }
            .padding(10)
        }

    var widthsPicker: some View {
            VStack(spacing: 2) {
                ForEach(BoardStore.widths, id: \.self) { w in
                    Button {
                        store.width = w
                        showWidths = false
                    } label: {
                        HStack(spacing: 10) {
                            // Every line is the same length with only slightly rounded ends,
                            // so the left and right edges line up exactly for all sizes.
                            RoundedRectangle(cornerRadius: min(w / 2, 3))
                                .fill(Color(nsColor: store.color.nsColor))
                                .frame(width: 84, height: w)
                            Text("\(Int(w))")
                                .font(.system(size: 11, design: .monospaced))
                                .foregroundStyle(.secondary)
                                .frame(width: 20, alignment: .trailing)
                        }
                        .padding(.horizontal, 8)
                        .frame(height: max(w + 10, 24))
                        .background(RoundedRectangle(cornerRadius: 6)
                            .fill(store.width == w ? Color.primary.opacity(0.15) : .clear))
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                }
            }
            .padding(8)
        }

    /// Maps stroke widths (2–24) to a legible 1.5–7pt line in the toolbar.
    static func previewHeight(_ w: CGFloat) -> CGFloat {
        min(7, max(1.5, 1 + w * 0.26))
    }
}

/// Dropdown-style toolbar button: icon + centered chevron on a soft rounded background.
private struct PickerLabel<Content: View>: View {
    var active: Bool
    @ViewBuilder var content: Content
    @State private var hovering = false

    var body: some View {
        HStack(spacing: 3) {
            content.frame(width: 18, height: 18)
            Image(systemName: "chevron.down")
                .font(.system(size: 7, weight: .bold))
                .opacity(0.55)
        }
        .padding(.leading, 5)
        .padding(.trailing, 6)
        .frame(height: 26)
        .background(
            RoundedRectangle(cornerRadius: 7)
                .fill(Color.white.opacity(active ? 0.22 : (hovering ? 0.14 : 0.07)))
        )
        .contentShape(Rectangle())
        .onHover { hovering = $0 }
    }
}

/// Playback controls shown in place of the toolbar while Rewind is open.
struct RewindBar: View {
    @ObservedObject var rewind: RewindController
    @State private var confirmClear = false

    var body: some View {
        HStack(spacing: 8) {
            Button { rewind.togglePlay() } label: {
                Image(systemName: rewind.playing ? "pause.fill" : "play.fill")
                    .font(.system(size: 13, weight: .semibold))
                    .frame(width: 26, height: 26)
                    .background(RoundedRectangle(cornerRadius: 7).fill(Color.white.opacity(0.14)))
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .help("Play / pause (Space)")

            Slider(value: Binding(get: { rewind.position }, set: { rewind.scrub(to: $0) }),
                   in: 0...max(rewind.total, 0.001))
                .controlSize(.small)
                .tint(Color.white.opacity(0.85))
                .frame(width: 150)

            Text("\(time(rewind.position / rewind.speed)) / \(time(rewind.total / rewind.speed))")
                .font(.system(size: 11, design: .monospaced))
                .foregroundStyle(.white.opacity(0.75))
                .lineLimit(1)
                .fixedSize()

            Menu {
                ForEach(RewindController.speeds, id: \.self) { s in
                    Button { rewind.speed = s } label: {
                        if s == rewind.speed { Label("\(Int(s))×", systemImage: "checkmark") } else { Text("\(Int(s))×") }
                    }
                }
            } label: {
                Text("\(Int(rewind.speed))×").font(.system(size: 12, weight: .semibold, design: .monospaced))
            }
            .menuStyle(.borderlessButton)
            .menuIndicator(.hidden)
            .fixedSize()
            .help("Playback speed")

            divider

            if let p = rewind.exportProgress {
                ProgressView(value: p).progressViewStyle(.linear).frame(width: 90)
                Text("Exporting…").font(.system(size: 11)).foregroundStyle(.white.opacity(0.75))
            } else {
                Menu {
                    Button("Export Image (PNG)…") { rewind.export(.png) }
                    Button("Export GIF…") { rewind.export(.gif) }
                    Button(rewind.transparent ? "Export Video (MOV, transparent)…" : "Export Video (MP4)…") {
                        rewind.export(.video)
                    }
                    Divider()
                    Toggle("Transparent background", isOn: $rewind.transparent)
                    Toggle("Chalky watermark", isOn: $rewind.watermark)
                } label: {
                    Label("Export", systemImage: "square.and.arrow.up").font(.system(size: 12, weight: .medium))
                }
                .menuStyle(.borderlessButton)
                .fixedSize()
                .help("Export a time-lapse to share")
            }

            Button { confirmClear = true } label: {
                Label("Clear", systemImage: "trash")
                    .font(.system(size: 12, weight: .medium))
                    .foregroundStyle(Color(red: 1, green: 0.55, blue: 0.55))
                    .padding(.horizontal, 8).frame(height: 26)
                    .background(RoundedRectangle(cornerRadius: 7).fill(Color.red.opacity(0.16)))
                    .contentShape(Rectangle())
                    .fixedSize()
            }
            .buttonStyle(.plain)
            .help("Clear Rewind history: start recording fresh (your drawings stay)")
            .disabled(rewind.exportProgress != nil)

            Button("Restore") { rewind.restore() }
                .buttonStyle(.plain)
                .font(.system(size: 12, weight: .medium))
                .padding(.horizontal, 8).frame(height: 26)
                .background(RoundedRectangle(cornerRadius: 7).fill(Color.white.opacity(0.14)))
                .help("Make the board look like this moment (undoable)")
                .disabled(rewind.exportProgress != nil)

            Button { rewind.close() } label: {
                Image(systemName: "xmark").font(.system(size: 12, weight: .bold)).frame(width: 26, height: 26)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .help("Back to the board (Esc)")
            .disabled(rewind.exportProgress != nil)
        }
        .alert("Clear Rewind history?", isPresented: $confirmClear) {
            Button("Clear", role: .destructive) { rewind.clearHistory() }
            Button("Cancel", role: .cancel) {}
        } message: {
            Text("Your drawings stay on the board, but you won't be able to replay how they were made. This can't be undone.")
        }
    }

    private var divider: some View {
        Rectangle().fill(Color.white.opacity(0.18)).frame(width: 1, height: 18)
    }

    private func time(_ seconds: Double) -> String {
        let s = Int(seconds.rounded())
        return String(format: "%d:%02d", s / 60, s % 60)
    }
}
