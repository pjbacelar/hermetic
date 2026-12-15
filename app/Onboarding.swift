// Hermetic welcome tour. Opens on first launch (and from ⋯ > Welcome Tour…): permissions, pick what
// ⌃⌥⌘N opens, open a window with it, move it around, save a layout, done. Every step ticks itself off
// by watching the engine's shortcut counters (state.usage), so people learn by doing, not reading.
import AppKit
import SwiftUI

/// Where "Buy Me a Coffee" goes.
let coffeeURL = URL(string: "https://buymeacoffee.com/pjbacelar")!

extension Notification.Name { static let startTour = Notification.Name("HermeticStartTour") }

enum TourStep: Int, CaseIterable, Comparable {
    case welcome, permissions, choose, tryIt, organize, save, done
    static func < (a: Self, b: Self) -> Bool { a.rawValue < b.rawValue }
    /// The steps shown in the progress bar.
    static let counted: [TourStep] = [.permissions, .choose, .tryIt, .organize, .save]
}

// MARK: - Root: the tour or the settings

struct RootView: View {
    @EnvironmentObject var store: Store
    @AppStorage("tourDone") private var tourDone = false
    @State private var touring = false

    var body: some View {
        Group {
            if touring {
                TourView { withAnimation(.easeInOut(duration: 0.3)) { touring = false } }
                    .transition(.opacity)
            } else {
                ContentView()
                    .frame(minWidth: 720, minHeight: 520)
                    .transition(.opacity)
            }
        }
        .background(TourWindow(touring: touring))
        .onAppear { if !tourDone { touring = true } }
        .onReceive(NotificationCenter.default.publisher(for: .startTour)) { _ in
            withAnimation(.easeInOut(duration: 0.3)) { touring = true }
        }
    }
}

/// While touring, the window is small, floats at the right edge of the screen (so the windows people
/// open and move stay in view) and has no title. Afterwards it goes back to a normal settings window.
struct TourWindow: NSViewRepresentable {
    let touring: Bool
    final class V: NSView { var applied: Bool? }
    func makeNSView(context: Context) -> V { V() }
    func updateNSView(_ v: V, context: Context) {
        let touring = touring
        DispatchQueue.main.async {
            guard let w = v.window, v.applied != touring else { return }
            let first = v.applied == nil
            v.applied = touring
            if first && !touring { return } // a normal launch: leave the window where SwiftUI put it
            let size = touring ? NSSize(width: 580, height: 700) : NSSize(width: 820, height: 760)
            let vf = (w.screen ?? NSScreen.main)?.visibleFrame ?? NSRect(x: 0, y: 0, width: 1440, height: 900)
            let origin = touring
                ? NSPoint(x: vf.maxX - size.width - 32, y: vf.midY - size.height / 2)
                : NSPoint(x: vf.midX - size.width / 2, y: vf.midY - size.height / 2)
            w.level = touring ? .floating : .normal
            w.titleVisibility = touring ? .hidden : .visible
            w.titlebarAppearsTransparent = touring
            w.setFrame(NSRect(origin: origin, size: size), display: true, animate: !first)
        }
    }
}

// MARK: - The tour

struct TourView: View {
    @EnvironmentObject var store: Store
    @AppStorage("tourDone") private var tourDone = false
    let finish: () -> Void

    @State private var step: TourStep = .welcome
    @State private var forward = true
    @State private var baseline: [String: Double] = [:] // shortcut counters when the step began
    @State private var baseLayouts: Set<String> = []
    @State private var showFinal = false
    private let poll = Timer.publish(every: 0.5, on: .main, in: .common).autoconnect()

    private var usage: [String: Double] { store.state?.usage ?? [:] }
    private func times(_ id: String) -> Int { Int(usage[id, default: 0] - baseline[id, default: 0]) }
    private func did(_ ids: String...) -> Bool { ids.contains { times($0) > 0 } }
    private var newLayout: Layout? { store.state?.layouts.first { !baseLayouts.contains($0.id) } }
    private var accessibility: Bool { store.state?.perms?.accessibility ?? false }

    private var organizeDone: Int {
        [did("moveLeft", "moveRight"), did("heightUp", "heightDown"), did("wider", "narrower"), did("centerHalf")]
            .filter { $0 }.count
    }

    var body: some View {
        ZStack {
            TourBackground()
            VStack(spacing: 0) {
                TourProgress(step: step)
                    .padding(.top, 40)
                    .opacity(step == .welcome || step == .done ? 0 : 1)
                ZStack {
                    content
                        .id(step)
                        .transition(.asymmetric(
                            insertion: .move(edge: forward ? .trailing : .leading).combined(with: .opacity),
                            removal: .move(edge: forward ? .leading : .trailing).combined(with: .opacity)))
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .clipped()
                footer
            }
            if showFinal {
                Color.black.opacity(0.35).ignoresSafeArea().transition(.opacity)
                FinalCard(openSettings: { done() })
                    .transition(.scale(scale: 0.85).combined(with: .opacity))
            }
        }
        .tint(.hermetic)
        .onReceive(poll) { _ in store.refresh() }
        .onAppear { snapshot() }
    }

    @ViewBuilder private var content: some View {
        switch step {
        case .welcome: WelcomeStep()
        case .permissions: PermissionsStep()
        case .choose: ChooseStep()
        case .tryIt: TryStep(opened: times("newTerminal"))
        case .organize: OrganizeStep(usage: usage, baseline: baseline)
        case .save: SaveStep(saved: newLayout)
        case .done: DoneStep(onShown: {
            DispatchQueue.main.asyncAfter(deadline: .now() + 1.6) {
                withAnimation(.spring(response: 0.45, dampingFraction: 0.8)) { showFinal = true }
            }
        })
        }
    }

    // MARK: Footer

    private var footer: some View {
        HStack {
            if step == .welcome {
                Button("Skip Tour") { done() }.buttonStyle(.plain).foregroundStyle(.secondary)
            } else if step != .done {
                Button { go(-1) } label: { Label("Back", systemImage: "chevron.left") }
                    .buttonStyle(.plain).foregroundStyle(.secondary)
            }
            Spacer()
            if let skip = skipLabel {
                Button(skip) { go(1) }.buttonStyle(.plain).foregroundStyle(.secondary).padding(.trailing, 12)
            }
            if step != .done {
                Button { go(1) } label: {
                    Text(primaryLabel).frame(minWidth: 110)
                }
                .buttonStyle(.borderedProminent).controlSize(.large)
                .keyboardShortcut(.defaultAction)
                .disabled(!canContinue)
            }
        }
        .padding(.horizontal, 28)
        .padding(.bottom, 24)
        .frame(height: 76)
    }

    private var primaryLabel: String {
        switch step {
        case .welcome: "Get Started"
        case .save: newLayout == nil ? "Continue" : "Finish"
        default: "Continue"
        }
    }

    private var canContinue: Bool {
        switch step {
        case .permissions: accessibility
        case .tryIt: did("newTerminal")
        case .organize: organizeDone >= 2
        case .save: newLayout != nil
        default: true
        }
    }

    /// Steps that can be passed without doing them.
    private var skipLabel: String? {
        switch step {
        case .tryIt where !did("newTerminal"): "Skip"
        case .organize where organizeDone < 2: "Skip"
        case .save where newLayout == nil: "Skip"
        default: nil
        }
    }

    private func go(_ d: Int) {
        guard let next = TourStep(rawValue: step.rawValue + d) else { return }
        forward = d > 0
        withAnimation(.spring(response: 0.5, dampingFraction: 0.86)) { step = next }
        snapshot()
    }

    private func snapshot() {
        baseline = usage
        baseLayouts = Set((store.state?.layouts ?? []).map(\.id))
    }

    private func done() {
        tourDone = true
        showFinal = false
        finish()
    }
}

// MARK: - Steps

struct StepHeader: View {
    let title: String
    let text: String
    var body: some View {
        VStack(spacing: 10) {
            Text(title).font(.system(size: 26, weight: .bold, design: .rounded)).multilineTextAlignment(.center)
            Text(text).font(.system(size: 14)).foregroundStyle(.secondary).multilineTextAlignment(.center)
                .fixedSize(horizontal: false, vertical: true)
                .frame(maxWidth: 440)
        }
    }
}

struct WelcomeStep: View {
    @State private var appeared = false
    var body: some View {
        VStack(spacing: 28) {
            Spacer(minLength: 0)
            ZStack {
                AssemblingGrid().frame(width: 360, height: 190)
                Image(nsImage: NSApp.applicationIconImage)
                    .resizable().frame(width: 96, height: 96)
                    .shadow(color: .hermetic.opacity(0.5), radius: 24, y: 8)
                    .scaleEffect(appeared ? 1 : 0.4)
                    .opacity(appeared ? 1 : 0)
                    .offset(y: appeared ? -8 : 20)
            }
            StepHeader(title: "Welcome to Hermetic",
                       text: "Every window snaps to a grid, and every move is one shortcut away. Let's set up your first window. It takes about a minute.")
                .opacity(appeared ? 1 : 0)
                .offset(y: appeared ? 0 : 12)
            Spacer(minLength: 0)
        }
        .padding(.horizontal, 36)
        .onAppear { withAnimation(.spring(response: 0.7, dampingFraction: 0.7).delay(0.35)) { appeared = true } }
    }
}

struct PermissionsStep: View {
    @EnvironmentObject var store: Store
    var body: some View {
        let p = store.state?.perms ?? Perms()
        VStack(spacing: 26) {
            Spacer(minLength: 0)
            IconTile(symbol: "hand.raised.fill", color: .orange, size: 64)
            StepHeader(title: "Let Hermetic move your windows",
                       text: "Hermetic runs on Hammerspoon. macOS asks you to allow it once. Turn on Hammerspoon in the list that opens, then come back here.")
            VStack(spacing: 10) {
                permRow("Accessibility", "Required. Moves windows and runs every shortcut.",
                        "accessibility", "figure.wave.circle.fill", .blue, p.accessibility)
                permRow("Screen Recording", "Optional. The window picture while dragging, screenshots and recording.",
                        "screenRecording", "record.circle.fill", .red, p.screenRecording)
            }
            .frame(maxWidth: 460)
            Spacer(minLength: 0)
        }
        .padding(.horizontal, 36)
    }

    private func permRow(_ title: String, _ desc: String, _ which: String, _ sym: String, _ color: Color, _ ok: Bool) -> some View {
        HStack(spacing: 12) {
            IconTile(symbol: sym, color: color, size: 30)
            VStack(alignment: .leading, spacing: 2) {
                Text(title).font(.system(size: 13, weight: .semibold))
                Text(desc).font(.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            }
            Spacer()
            if ok {
                Image(systemName: "checkmark.circle.fill").font(.system(size: 22)).foregroundStyle(.green)
                    .transition(.scale.combined(with: .opacity))
            } else {
                Button("Allow…") { store.send(["type": "perm", "which": which], refreshAfter: false) }
            }
        }
        .padding(12)
        .background(RoundedRectangle(cornerRadius: 12, style: .continuous).fill(.background.opacity(0.6)))
        .overlay(RoundedRectangle(cornerRadius: 12, style: .continuous).strokeBorder(ok ? .green.opacity(0.5) : .clear))
        .animation(.spring(response: 0.4, dampingFraction: 0.7), value: ok)
    }
}

// MARK: Choose what ⌃⌥⌘N opens

struct NewWindowChoice: Identifiable {
    let id: String
    let title: String
    let detail: String
    let bundleID: String
    let appName: String
    var command: String? = nil // set: runs this in a new Terminal window
    var installed: Bool { NSWorkspace.shared.urlForApplication(withBundleIdentifier: bundleID) != nil }
}

let newWindowChoices: [NewWindowChoice] = [
    .init(id: "terminal", title: "New Terminal Window", detail: "A fresh shell", bundleID: "com.apple.Terminal", appName: "Terminal"),
    .init(id: "command", title: "Terminal + Command", detail: "Runs a command for you", bundleID: "com.apple.Terminal",
          appName: "Terminal", command: "claude"),
    .init(id: "note", title: "New Note", detail: "Notes", bundleID: "com.apple.Notes", appName: "Notes"),
    .init(id: "email", title: "New Email", detail: "Mail", bundleID: "com.apple.mail", appName: "Mail"),
    .init(id: "safari", title: "New Safari Window", detail: "Safari", bundleID: "com.apple.Safari", appName: "Safari"),
    .init(id: "chrome", title: "New Chrome Window", detail: "Google Chrome", bundleID: "com.google.Chrome", appName: "Google Chrome"),
    .init(id: "textedit", title: "New Text Document", detail: "TextEdit", bundleID: "com.apple.TextEdit", appName: "TextEdit"),
]

let commandSuggestions = ["claude", "htop", "npm run dev", "git status"]

struct ChooseStep: View {
    @EnvironmentObject var store: Store
    @State private var command = ""
    @State private var picked: String? = nil // shows the choice right away, before the engine answers

    private var nw: NewWindow { store.state?.settings?.newWindow ?? NewWindow() }
    private var selected: String {
        if let picked { return picked }
        if nw.kind == "command" { return "command" }
        return newWindowChoices.first { $0.command == nil && $0.bundleID == nw.bundleID }?.id ?? "other"
    }
    private var newKey: Action? { store.state?.actions.first { $0.id == "newTerminal" } }

    var body: some View {
        VStack(spacing: 20) {
            HStack(spacing: 10) {
                Text("What should").font(.system(size: 26, weight: .bold, design: .rounded))
                KeyCaps(mods: newKey?.mods ?? ["ctrl", "alt", "cmd"], key: newKey?.key ?? "n").scaleEffect(1.25).padding(.horizontal, 8)
                Text("open?").font(.system(size: 26, weight: .bold, design: .rounded))
            }
            .padding(.top, 18)
            Text("One shortcut opens a new window in the first empty spot on your screen. Pick what it opens. You can change it any time in Windows.")
                .font(.system(size: 14)).foregroundStyle(.secondary).multilineTextAlignment(.center).frame(maxWidth: 440)
            LazyVGrid(columns: [GridItem(.flexible(), spacing: 10), GridItem(.flexible(), spacing: 10)], spacing: 10) {
                ForEach(newWindowChoices.filter(\.installed)) { c in
                    ChoiceCard(icon: AppIcons.icon(c.bundleID), title: c.title, detail: c.detail,
                               badge: c.command != nil ? "chevron.left.forwardslash.chevron.right" : nil,
                               selected: selected == c.id) { choose(c) }
                }
                ChoiceCard(icon: nil, title: selected == "other" ? "New \(nw.appName) Window" : "Other App…",
                           detail: selected == "other" ? "Click to pick another" : "Any app with ⌘N",
                           badge: nil, selected: selected == "other") { chooseOther() }
            }
            .frame(maxWidth: 480)
            if selected == "command" {
                VStack(alignment: .leading, spacing: 8) {
                    TextField("Command", text: $command)
                        .textFieldStyle(.roundedBorder).font(.system(.body, design: .monospaced))
                        .onChange(of: command) { _, v in send(["kind": "command", "command": v]) }
                    HStack(spacing: 6) {
                        ForEach(commandSuggestions, id: \.self) { s in
                            Button(s) { command = s }
                                .buttonStyle(.bordered).controlSize(.small).font(.system(.caption, design: .monospaced))
                        }
                    }
                }
                .frame(maxWidth: 480)
                .transition(.move(edge: .top).combined(with: .opacity))
            }
            Spacer(minLength: 0)
        }
        .padding(.horizontal, 36)
        .animation(.spring(response: 0.4, dampingFraction: 0.8), value: selected)
        .onAppear { command = nw.command.isEmpty ? "claude" : nw.command }
    }

    private func choose(_ c: NewWindowChoice) {
        picked = c.id
        if c.command != nil {
            send(["kind": "command", "command": command.isEmpty ? (c.command ?? "") : command])
        } else {
            send(["kind": "app", "bundleID": c.bundleID, "appName": c.appName])
        }
        DispatchQueue.main.asyncAfter(deadline: .now() + 1.5) { picked = nil }
    }

    private func chooseOther() {
        let panel = NSOpenPanel()
        panel.directoryURL = URL(fileURLWithPath: "/Applications")
        panel.allowedContentTypes = [.application]
        panel.canChooseDirectories = false
        panel.prompt = "Choose"
        guard panel.runModal() == .OK, let url = panel.url, let id = Bundle(url: url)?.bundleIdentifier else { return }
        let name = FileManager.default.displayName(atPath: url.path).replacingOccurrences(of: ".app", with: "")
        picked = "other"
        send(["kind": "app", "bundleID": id, "appName": name])
        DispatchQueue.main.asyncAfter(deadline: .now() + 1.5) { picked = nil }
    }

    private func send(_ v: [String: Any]) { store.send(["type": "setting", "name": "newWindow", "value": v]) }
}

struct ChoiceCard: View {
    let icon: NSImage?
    let title: String
    let detail: String
    let badge: String?
    let selected: Bool
    let action: () -> Void
    @State private var hover = false

    var body: some View {
        Button(action: action) {
            HStack(spacing: 10) {
                ZStack(alignment: .bottomTrailing) {
                    if let icon {
                        Image(nsImage: icon).resizable().frame(width: 34, height: 34)
                    } else {
                        IconTile(symbol: "plus", color: .gray, size: 30).frame(width: 34, height: 34)
                    }
                    if let badge {
                        Image(systemName: badge).font(.system(size: 8, weight: .bold)).foregroundStyle(.white)
                            .frame(width: 16, height: 16).background(Circle().fill(Color.hermetic)).offset(x: 4, y: 4)
                    }
                }
                VStack(alignment: .leading, spacing: 1) {
                    Text(title).font(.system(size: 13, weight: .semibold)).lineLimit(1)
                    Text(detail).font(.caption).foregroundStyle(.secondary).lineLimit(1)
                }
                Spacer(minLength: 0)
                Image(systemName: selected ? "checkmark.circle.fill" : "circle")
                    .font(.system(size: 16))
                    .foregroundStyle(selected ? Color.hermetic : Color.secondary.opacity(0.4))
                    .contentTransition(.symbolEffect(.replace))
            }
            .padding(10)
            .contentShape(Rectangle())
            .background(RoundedRectangle(cornerRadius: 12, style: .continuous)
                .fill(selected ? Color.hermetic.opacity(0.14) : Color.primary.opacity(hover ? 0.07 : 0.04)))
            .overlay(RoundedRectangle(cornerRadius: 12, style: .continuous)
                .strokeBorder(selected ? Color.hermetic : Color.primary.opacity(0.08), lineWidth: selected ? 1.5 : 1))
            .scaleEffect(selected ? 1.02 : 1)
        }
        .buttonStyle(.plain)
        .onHover { hover = $0 }
        .animation(.easeOut(duration: 0.15), value: hover)
    }
}

// MARK: Try it

struct TryStep: View {
    @EnvironmentObject var store: Store
    let opened: Int
    private var a: Action? { store.state?.actions.first { $0.id == "newTerminal" } }
    private var what: String {
        let nw = store.state?.settings?.newWindow ?? NewWindow()
        return nw.kind == "command" ? "a Terminal running \(nw.command)" : "a new \(nw.appName) window"
    }

    var body: some View {
        VStack(spacing: 24) {
            Spacer(minLength: 0)
            MiniScreen(windows: opened > 0 ? Array(MiniScreen.cells.prefix(min(opened, 4))) : [], focus: opened - 1)
                .frame(width: 300, height: 170)
            StepHeader(title: opened > 0 ? "There it is" : "Open your first window",
                       text: opened > 0
                        ? "Hermetic put it in the first empty spot. Press it again for another one, two or three windows make the next step more fun."
                        : "Press the shortcut below, anywhere. Hermetic opens \(what) in the first empty spot on your screen.")
            BigKeys(mods: a?.mods ?? ["ctrl", "alt", "cmd"], key: a?.key ?? "n", hint: opened == 0, flash: opened)
            StatusLine(done: opened > 0,
                       waiting: "Waiting for the shortcut…",
                       success: opened == 1 ? "1 window opened" : "\(opened) windows opened")
            Spacer(minLength: 0)
        }
        .padding(.horizontal, 36)
        .animation(.spring(response: 0.5, dampingFraction: 0.75), value: opened)
    }
}

// MARK: Organize

struct OrganizeStep: View {
    @EnvironmentObject var store: Store
    let usage: [String: Double]
    let baseline: [String: Double]
    @State private var sim = SimWindow()
    @State private var seen: [String: Double] = [:]

    private func times(_ id: String) -> Int { Int(usage[id, default: 0] - baseline[id, default: 0]) }
    private func did(_ ids: [String]) -> Bool { ids.contains { times($0) > 0 } }
    private func action(_ id: String) -> Action? { store.state?.actions.first { $0.id == id } }

    var body: some View {
        VStack(spacing: 18) {
            MiniScreen(windows: [sim.cell], focus: 0)
                .frame(width: 260, height: 146)
                .padding(.top, 8)
            StepHeader(title: "Now move it around",
                       text: "The window you just opened has focus. Try a few of these, the list ticks itself off.")
            VStack(spacing: 6) {
                row("Move left or right", ["moveLeft", "moveRight"])
                row("Taller, or pick a row", ["heightUp", "heightDown"])
                row("Wider or narrower", ["wider", "narrower"])
                row("Centre, then cycle the width", ["centerHalf"])
                dragRow
            }
            .frame(maxWidth: 460)
            Spacer(minLength: 0)
        }
        .padding(.horizontal, 36)
        .onAppear { seen = usage }
        .onChange(of: usage) { _, now in
            for (id, n) in now where n > seen[id, default: 0] {
                withAnimation(.spring(response: 0.4, dampingFraction: 0.75)) { sim.apply(id) }
            }
            seen = now
        }
    }

    private func row(_ title: String, _ ids: [String]) -> some View {
        let done = did(ids)
        return HStack(spacing: 10) {
            CheckDot(done: done)
            Text(title).font(.system(size: 13, weight: done ? .medium : .regular)).foregroundStyle(done ? .primary : .secondary)
            Spacer()
            HStack(spacing: 6) {
                ForEach(ids, id: \.self) { id in
                    if let a = action(id), !a.key.isEmpty { KeyCaps(mods: a.mods, key: a.key) }
                }
            }
        }
        .padding(.horizontal, 12).padding(.vertical, 8)
        .background(RoundedRectangle(cornerRadius: 10, style: .continuous).fill(done ? Color.green.opacity(0.08) : Color.primary.opacity(0.04)))
        .animation(.spring(response: 0.35, dampingFraction: 0.7), value: done)
    }

    private var dragRow: some View {
        let done = did(["dragSwap"])
        let mods = store.state?.settings?.dragMods ?? ["ctrl", "alt", "cmd"]
        return HStack(spacing: 10) {
            CheckDot(done: done)
            VStack(alignment: .leading, spacing: 1) {
                Text("Drag one window onto another").font(.system(size: 13, weight: done ? .medium : .regular))
                    .foregroundStyle(done ? .primary : .secondary)
                Text("Bonus: they swap places. Needs two windows.").font(.caption).foregroundStyle(.tertiary)
            }
            Spacer()
            KeyCaps(mods: mods, key: "", drag: true)
        }
        .padding(.horizontal, 12).padding(.vertical, 8)
        .background(RoundedRectangle(cornerRadius: 10, style: .continuous).fill(done ? Color.green.opacity(0.08) : Color.primary.opacity(0.04)))
        .animation(.spring(response: 0.35, dampingFraction: 0.7), value: done)
    }
}

/// A pretend window on a 4 x 2 grid that copies what the real shortcuts do, so the illustration
/// moves along with the user.
struct SimWindow {
    var c = 0, r = 0, w = 1, h = 1
    var cell: MiniScreen.Cell { .init(c: c, r: r, w: w, h: h) }
    mutating func apply(_ id: String) {
        let cols = 4, rows = 2
        switch id {
        case "moveRight": if c + w < cols { c += 1 } else { c = 0; if h < rows { r = (r + 1) % rows } }
        case "moveLeft": if c > 0 { c -= 1 } else { c = cols - w; if h < rows { r = (r + rows - 1) % rows } }
        case "heightUp": if h < rows { r = 0; h = rows } else { r = 0; h = 1 }
        case "heightDown": if h < rows { r = 0; h = rows } else { r = rows - 1; h = 1 }
        case "wider": w = min(cols, w + 1); c = min(c, cols - w)
        case "narrower": w = max(1, w - 1)
        case "centerHalf": w = w == 2 ? 4 : 2; c = (cols - w) / 2; r = 0; h = rows
        default: break
        }
    }
}

// MARK: Save a layout

struct SaveStep: View {
    @EnvironmentObject var store: Store
    let saved: Layout?
    private var a: Action? { store.state?.actions.first { $0.id == "saveLayout" } }

    var body: some View {
        VStack(spacing: 24) {
            Spacer(minLength: 0)
            Group {
                if let saved, let v = saved.variants.first {
                    LayoutPreview(layout: v, w: 16, h: 9)
                        .frame(width: 300, height: 169)
                        .transition(.scale(scale: 0.8).combined(with: .opacity))
                } else {
                    IconTile(symbol: "rectangle.3.group.fill", color: .blue, size: 72)
                        .transition(.scale.combined(with: .opacity))
                }
            }
            StepHeader(title: saved == nil ? "Save it as a layout" : "Saved “\(saved?.name ?? "")”",
                       text: saved == nil
                        ? "Happy with how things look? Press the shortcut below, give the layout a name, and one shortcut brings it back any time."
                        : (saved?.key.isEmpty == false
                            ? "Press \(shortcutLabel(saved?.mods ?? [], saved?.key ?? "")) to bring it back. Try it after moving things around."
                            : "Find it in Saved Layouts to give it a shortcut."))
            if saved == nil {
                BigKeys(mods: a?.mods ?? ["ctrl", "alt", "cmd"], key: a?.key ?? "=", hint: true, flash: 0)
            } else if let saved, !saved.key.isEmpty {
                BigKeys(mods: saved.mods, key: saved.key, hint: false, flash: 1)
            }
            StatusLine(done: saved != nil, waiting: "Waiting for a new layout…", success: "Layout saved")
            Spacer(minLength: 0)
        }
        .padding(.horizontal, 36)
        .animation(.spring(response: 0.5, dampingFraction: 0.75), value: saved?.id)
    }
}

// MARK: Done

struct DoneStep: View {
    let onShown: () -> Void
    @State private var appeared = false
    var body: some View {
        ZStack {
            Confetti()
            VStack(spacing: 22) {
                Spacer(minLength: 0)
                ZStack {
                    Circle().fill(Color.hermetic.opacity(0.18)).frame(width: 140, height: 140)
                        .scaleEffect(appeared ? 1 : 0.2)
                    Circle().fill(Color.hermetic).frame(width: 96, height: 96)
                        .shadow(color: .hermetic.opacity(0.6), radius: 20, y: 6)
                        .scaleEffect(appeared ? 1 : 0.2)
                    Image(systemName: "checkmark").font(.system(size: 44, weight: .bold)).foregroundStyle(.white)
                        .scaleEffect(appeared ? 1 : 0.1)
                        .rotationEffect(.degrees(appeared ? 0 : -30))
                }
                StepHeader(title: "Complete!",
                           text: "You opened a window with one shortcut, moved it around the grid and saved a layout. That's the whole idea.")
                    .opacity(appeared ? 1 : 0)
                HStack(spacing: 8) {
                    Recap(symbol: "plus.rectangle", text: "New window")
                    Recap(symbol: "arrow.left.and.right", text: "Move")
                    Recap(symbol: "rectangle.3.group", text: "Layouts")
                    Recap(symbol: "hand.draw", text: "Swap")
                }
                .opacity(appeared ? 1 : 0)
                .offset(y: appeared ? 0 : 10)
                Spacer(minLength: 0)
            }
            .padding(.horizontal, 36)
        }
        .onAppear {
            withAnimation(.spring(response: 0.6, dampingFraction: 0.6).delay(0.1)) { appeared = true }
            onShown()
        }
    }
}

struct Recap: View {
    let symbol: String
    let text: String
    var body: some View {
        Label(text, systemImage: symbol)
            .font(.system(size: 12, weight: .medium))
            .padding(.horizontal, 10).padding(.vertical, 6)
            .background(Capsule().fill(Color.primary.opacity(0.06)))
    }
}

struct FinalCard: View {
    let openSettings: () -> Void
    @State private var steam = false
    var body: some View {
        VStack(spacing: 16) {
            ZStack {
                Circle().fill(Color.yellow.opacity(0.18)).frame(width: 84, height: 84)
                Image(systemName: "cup.and.saucer.fill").font(.system(size: 36)).foregroundStyle(.yellow)
                    .offset(y: steam ? -2 : 2)
            }
            .onAppear { withAnimation(.easeInOut(duration: 1.2).repeatForever()) { steam = true } }
            Text("Enjoying Hermetic?").font(.system(size: 20, weight: .bold, design: .rounded))
            Text("It's free and open source. If it saves you a few minutes a day, a coffee keeps it going.")
                .font(.system(size: 13)).foregroundStyle(.secondary).multilineTextAlignment(.center)
                .fixedSize(horizontal: false, vertical: true)
            VStack(spacing: 8) {
                Button { NSWorkspace.shared.open(coffeeURL) } label: {
                    Label("Buy Me a Coffee", systemImage: "cup.and.saucer.fill").frame(maxWidth: .infinity)
                }
                .buttonStyle(.borderedProminent).tint(.yellow).foregroundStyle(.black).controlSize(.large)
                Button(action: openSettings) { Text("Open Settings").frame(maxWidth: .infinity) }
                    .buttonStyle(.bordered).controlSize(.large)
                    .keyboardShortcut(.defaultAction)
            }
        }
        .padding(26)
        .frame(width: 340)
        .background(RoundedRectangle(cornerRadius: 22, style: .continuous).fill(.regularMaterial))
        .overlay(RoundedRectangle(cornerRadius: 22, style: .continuous).strokeBorder(.white.opacity(0.12)))
        .shadow(color: .black.opacity(0.35), radius: 30, y: 12)
    }
}

// MARK: - Pieces

struct TourBackground: View {
    @State private var drift = false
    var body: some View {
        ZStack {
            Rectangle().fill(.background)
            Circle().fill(Color.hermetic.opacity(0.22)).frame(width: 420).blur(radius: 90)
                .offset(x: drift ? -120 : -60, y: drift ? -230 : -190)
            Circle().fill(Color.blue.opacity(0.12)).frame(width: 360).blur(radius: 90)
                .offset(x: drift ? 150 : 110, y: drift ? 240 : 280)
        }
        .ignoresSafeArea()
        .onAppear { withAnimation(.easeInOut(duration: 9).repeatForever()) { drift = true } }
    }
}

struct TourProgress: View {
    let step: TourStep
    var body: some View {
        HStack(spacing: 6) {
            ForEach(TourStep.counted, id: \.self) { s in
                Capsule()
                    .fill(s <= step ? Color.hermetic : Color.primary.opacity(0.12))
                    .frame(width: s == step ? 28 : 8, height: 8)
            }
        }
        .animation(.spring(response: 0.45, dampingFraction: 0.75), value: step)
    }
}

struct CheckDot: View {
    let done: Bool
    var body: some View {
        Image(systemName: done ? "checkmark.circle.fill" : "circle")
            .font(.system(size: 18))
            .foregroundStyle(done ? Color.green : Color.secondary.opacity(0.5))
            .contentTransition(.symbolEffect(.replace))
            .symbolEffect(.bounce, value: done)
    }
}

struct StatusLine: View {
    let done: Bool
    let waiting: String
    let success: String
    @State private var pulse = false
    var body: some View {
        HStack(spacing: 8) {
            if done {
                Image(systemName: "checkmark.circle.fill").foregroundStyle(.green)
                    .transition(.scale.combined(with: .opacity))
            } else {
                Circle().fill(Color.hermetic).frame(width: 8, height: 8)
                    .scaleEffect(pulse ? 1.5 : 0.8).opacity(pulse ? 0.4 : 1)
                    .onAppear { withAnimation(.easeInOut(duration: 0.8).repeatForever()) { pulse = true } }
            }
            Text(done ? success : waiting).font(.system(size: 13, weight: .medium)).foregroundStyle(done ? .primary : .secondary)
                .contentTransition(.numericText())
        }
        .animation(.spring(response: 0.4, dampingFraction: 0.7), value: done)
    }
}

/// The shortcut as big keycaps. With `hint`, the keys press down one after another, hold, and let go,
/// to show the order. `flash` bumps when the shortcut was used: the keys glow green and bounce.
struct BigKeys: View {
    let mods: [String]
    let key: String
    var hint = true
    var flash = 0
    @State private var bounce = false

    private var labels: [String] {
        modOrder.filter(mods.contains).compactMap { modSym[$0] } + (key.isEmpty ? [] : [keySym[key] ?? key.uppercased()])
    }

    var body: some View {
        TimelineView(.periodic(from: .now, by: 0.32)) { ctx in
            let n = labels.count
            let tick = Int(ctx.date.timeIntervalSinceReferenceDate / 0.32) % (n + 4)
            HStack(spacing: 10) {
                ForEach(Array(labels.enumerated()), id: \.offset) { i, l in
                    BigKey(label: l, pressed: hint && tick >= i && tick < n + 1, lit: flash > 0)
                }
            }
        }
        .scaleEffect(bounce ? 1.08 : 1)
        .onChange(of: flash) { _, _ in
            withAnimation(.spring(response: 0.2, dampingFraction: 0.4)) { bounce = true }
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.18) {
                withAnimation(.spring(response: 0.35, dampingFraction: 0.6)) { bounce = false }
            }
        }
    }
}

struct BigKey: View {
    let label: String
    let pressed: Bool
    let lit: Bool
    var body: some View {
        let shape = RoundedRectangle(cornerRadius: 11, style: .continuous)
        let wide = label.count > 1
        ZStack {
            shape.fill(Color.black.opacity(0.35)).offset(y: 4) // the key's side
            shape
                .fill(LinearGradient(colors: lit ? [Color.green.opacity(0.55), Color.green.opacity(0.35)]
                                                : [Color(white: 0.32), Color(white: 0.22)],
                                     startPoint: .top, endPoint: .bottom))
                .overlay(shape.strokeBorder(.white.opacity(lit ? 0.4 : 0.14), lineWidth: 1))
                .overlay(Text(label).font(.system(size: 22, weight: .semibold, design: .rounded)).foregroundStyle(.white))
                .offset(y: pressed ? 4 : 0)
        }
        .frame(width: wide ? 96 : 58, height: 58)
        .shadow(color: lit ? .green.opacity(0.45) : .clear, radius: 12)
        .animation(.easeOut(duration: 0.12), value: pressed)
        .animation(.spring(response: 0.35, dampingFraction: 0.6), value: lit)
    }
}

/// A little monitor with a 4 x 2 grid. Windows are cells; the focused one is highlighted.
struct MiniScreen: View {
    struct Cell: Hashable { var c, r, w, h: Int }
    static let cells: [Cell] = [.init(c: 0, r: 0, w: 1, h: 1), .init(c: 1, r: 0, w: 1, h: 1),
                                .init(c: 2, r: 0, w: 1, h: 1), .init(c: 3, r: 0, w: 1, h: 1)]
    let windows: [Cell]
    var focus = 0
    var body: some View {
        GeometryReader { geo in
            let pad: CGFloat = 8, bar: CGFloat = 10
            let gw = geo.size.width - pad * 2, gh = geo.size.height - pad * 2 - bar
            let cw = gw / 4, ch = gh / 2
            ZStack(alignment: .topLeading) {
                RoundedRectangle(cornerRadius: 12, style: .continuous).fill(Color.black.opacity(0.35))
                RoundedRectangle(cornerRadius: 12, style: .continuous).strokeBorder(.white.opacity(0.12))
                Rectangle().fill(.white.opacity(0.08)).frame(height: bar).clipShape(UnevenRoundedRectangle(topLeadingRadius: 12, topTrailingRadius: 12))
                ForEach(0..<8, id: \.self) { i in
                    RoundedRectangle(cornerRadius: 5)
                        .strokeBorder(.white.opacity(0.1), style: StrokeStyle(lineWidth: 1, dash: [3, 3]))
                        .frame(width: cw - 4, height: ch - 4)
                        .offset(x: pad + CGFloat(i % 4) * cw + 2, y: pad + bar + CGFloat(i / 4) * ch + 2)
                }
                ForEach(Array(windows.enumerated()), id: \.offset) { i, w in
                    RoundedRectangle(cornerRadius: 6, style: .continuous)
                        .fill(i == focus ? Color.hermetic.opacity(0.85) : Color.white.opacity(0.22))
                        .overlay(alignment: .topLeading) {
                            HStack(spacing: 2.5) {
                                ForEach(0..<3, id: \.self) { _ in Circle().fill(.white.opacity(0.6)).frame(width: 4, height: 4) }
                            }
                            .padding(5)
                        }
                        .shadow(color: i == focus ? .hermetic.opacity(0.5) : .clear, radius: 8)
                        .frame(width: CGFloat(w.w) * cw - 4, height: CGFloat(w.h) * ch - 4)
                        .offset(x: pad + CGFloat(w.c) * cw + 2, y: pad + bar + CGFloat(w.r) * ch + 2)
                        .transition(.scale(scale: 0.3).combined(with: .opacity))
                }
            }
        }
    }
}

/// The welcome picture: grid cells spring in one by one, then a window hops between them.
struct AssemblingGrid: View {
    @State private var shown = 0
    private let hops: [MiniScreen.Cell] = [.init(c: 0, r: 0, w: 1, h: 2), .init(c: 1, r: 0, w: 2, h: 2),
                                           .init(c: 3, r: 0, w: 1, h: 1), .init(c: 3, r: 1, w: 1, h: 1),
                                           .init(c: 1, r: 0, w: 2, h: 1)]
    var body: some View {
        GeometryReader { geo in
            let cw = geo.size.width / 4, ch = geo.size.height / 2
            TimelineView(.periodic(from: .now, by: 1.1)) { ctx in
                let hop = hops[Int(ctx.date.timeIntervalSinceReferenceDate / 1.1) % hops.count]
                ZStack(alignment: .topLeading) {
                    ForEach(0..<8, id: \.self) { i in
                        RoundedRectangle(cornerRadius: 10, style: .continuous)
                            .fill(Color.primary.opacity(0.06))
                            .overlay(RoundedRectangle(cornerRadius: 10, style: .continuous).strokeBorder(Color.primary.opacity(0.1)))
                            .frame(width: cw - 8, height: ch - 8)
                            .scaleEffect(i < shown ? 1 : 0.5)
                            .opacity(i < shown ? 1 : 0)
                            .offset(x: CGFloat(i % 4) * cw + 4, y: CGFloat(i / 4) * ch + 4)
                    }
                    if shown >= 8 {
                        RoundedRectangle(cornerRadius: 10, style: .continuous)
                            .fill(Color.hermetic.opacity(0.35))
                            .overlay(RoundedRectangle(cornerRadius: 10, style: .continuous).strokeBorder(Color.hermetic, lineWidth: 1.5))
                            .frame(width: CGFloat(hop.w) * cw - 8, height: CGFloat(hop.h) * ch - 8)
                            .offset(x: CGFloat(hop.c) * cw + 4, y: CGFloat(hop.r) * ch + 4)
                            .animation(.spring(response: 0.5, dampingFraction: 0.72), value: hop)
                            .transition(.opacity)
                    }
                }
            }
        }
        .onAppear {
            for i in 1...8 {
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.06 * Double(i)) {
                    withAnimation(.spring(response: 0.45, dampingFraction: 0.65)) { shown = i }
                }
            }
        }
    }
}

/// A one-shot burst of confetti in the brand colours, drawn on a Canvas.
struct Confetti: View {
    private struct Bit { var x, vx, vy, spin, size: Double; var color: Color; var round: Bool }
    @State private var start = Date()
    private let bits: [Bit] = (0..<90).map { _ in
        Bit(x: Double.random(in: 0.3...0.7), vx: Double.random(in: -0.45...0.45), vy: Double.random(in: -1.25 ... -0.6),
            spin: Double.random(in: -8...8), size: Double.random(in: 5...10),
            color: [Color.hermetic, .yellow, .blue, .pink, .green, .orange].randomElement()!, round: Bool.random())
    }
    var body: some View {
        TimelineView(.animation) { ctx in
            let t = ctx.date.timeIntervalSince(start)
            Canvas { g, size in
                guard t < 3.2 else { return }
                for b in bits {
                    let x = (b.x + b.vx * t) * size.width
                    let y = size.height * 0.42 + (b.vy * t + 0.9 * t * t) * size.height
                    var c = g
                    c.opacity = max(0, 1 - max(0, t - 2.2))
                    c.translateBy(x: x, y: y)
                    c.rotate(by: .radians(b.spin * t))
                    let r = CGRect(x: -b.size / 2, y: -b.size / 4, width: b.size, height: b.round ? b.size : b.size / 2)
                    c.fill(b.round ? Path(ellipseIn: r) : Path(r), with: .color(b.color))
                }
            }
        }
        .allowsHitTesting(false)
        .onAppear { start = Date() }
    }
}
