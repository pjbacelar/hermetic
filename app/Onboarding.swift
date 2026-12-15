// Hermetic welcome tour. Opens on first launch (and from ⋯ > Welcome Tour…): permissions, pick what
// ⌃⌥⌘N opens, open a window with it, move it around, save a layout, done. Every step ticks itself off
// by watching the engine's shortcut counters (state.usage), so people learn by doing, not reading.
//
// Look: a small pane of frosted glass at the right edge of the screen, white and silver on whatever is
// behind it. One idea per screen, one line of text, the shortcut as big glass keycaps.
import AppKit
import SwiftUI

/// Where "Buy Me a Coffee" goes.
let coffeeURL = URL(string: "https://buymeacoffee.com/pjbacelar")!

extension Notification.Name { static let startTour = Notification.Name("HermeticStartTour") }

enum TourStep: Int, CaseIterable, Comparable {
    case welcome, permissions, choose, tryIt, organize, save, done
    static func < (a: Self, b: Self) -> Bool { a.rawValue < b.rawValue }
    /// The steps shown in the progress dots.
    static let counted: [TourStep] = [.permissions, .choose, .tryIt, .organize, .save]
}

/// White, at a few strengths: the whole palette of the tour.
enum Glass {
    static let text = Color.white
    static let soft = Color.white.opacity(0.62)
    static let faint = Color.white.opacity(0.38)
    static let fill = Color.white.opacity(0.10)
    static let fillHi = Color.white.opacity(0.18)
    static let line = Color.white.opacity(0.22)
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
        .onAppear { if !tourDone || UserDefaults.standard.object(forKey: "tourStartStep") != nil { touring = true } }
        .onReceive(NotificationCenter.default.publisher(for: .startTour)) { _ in
            withAnimation(.easeInOut(duration: 0.3)) { touring = true }
        }
    }
}

/// While touring, the window is a small see-through pane that floats in the middle of the screen. Afterwards it's a normal settings window again.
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
            let size = touring ? NSSize(width: 460, height: 580) : NSSize(width: 820, height: 760)
            let vf = (w.screen ?? NSScreen.main)?.visibleFrame ?? NSRect(x: 0, y: 0, width: 1440, height: 900)
            let origin = NSPoint(x: vf.midX - size.width / 2, y: vf.midY - size.height / 2) // centred
            w.level = touring ? .floating : .normal
            w.titleVisibility = touring ? .hidden : .visible
            w.titlebarAppearsTransparent = touring
            w.isOpaque = !touring
            w.backgroundColor = touring ? .clear : .windowBackgroundColor
            w.isMovableByWindowBackground = touring
            w.toolbar?.isVisible = !touring
            w.titleVisibility = touring ? .hidden : .visible // after the toolbar: showing it again resets this
            if touring { w.styleMask.insert(.fullSizeContentView) } else { w.styleMask.remove(.fullSizeContentView) }
            w.setFrame(NSRect(origin: origin, size: size), display: true, animate: !first)
            // SwiftUI puts the title back when it updates the toolbar: hide it again once that's done
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.3) { if v.applied == true { w.titleVisibility = .hidden } }
        }
    }
}

/// Frosted glass that blurs whatever is behind the window, and stays frosted when it isn't focused.
struct FrostedGlass: NSViewRepresentable {
    func makeNSView(context: Context) -> NSVisualEffectView {
        let v = NSVisualEffectView()
        let raw = UserDefaults.standard.object(forKey: "tourMaterial") as? Int
        v.material = raw.flatMap(NSVisualEffectView.Material.init(rawValue:)) ?? .hudWindow
        v.blendingMode = .behindWindow
        v.state = .active
        return v
    }
    func updateNSView(_ v: NSVisualEffectView, context: Context) {}
}

// MARK: - The tour

struct TourView: View {
    @EnvironmentObject var store: Store
    @AppStorage("tourDone") private var tourDone = false
    let finish: () -> Void

    /// `--args -tourStartStep 4` opens the tour at that step (for screenshots and testing).
    @State private var step: TourStep = TourStep(rawValue: UserDefaults.standard.integer(forKey: "tourStartStep")) ?? .welcome
    @State private var forward = true
    @State private var baseline: [String: Double] = [:] // shortcut counters when the step began
    @State private var baseLayouts: Set<String> = []
    @State private var snapped = false
    @State private var showFinal = false
    @State private var movesDone = 0
    private let poll = Timer.publish(every: 0.5, on: .main, in: .common).autoconnect()

    private var usage: [String: Double] { store.state?.usage ?? [:] }
    private func did(_ id: String) -> Bool { usage[id, default: 0] > baseline[id, default: 0] }
    // Nothing counts until the step has a baseline from the engine (else old presses look new).
    private var opened: Int { snapped ? Int(usage["newTerminal", default: 0] - baseline["newTerminal", default: 0]) : 0 }
    private var newLayout: Layout? { snapped ? store.state?.layouts.first { !baseLayouts.contains($0.id) } : nil }
    private var accessibility: Bool { store.state?.perms?.accessibility ?? false }

    var body: some View {
        ZStack {
            FrostedGlass()
            LinearGradient(colors: [.white.opacity(0.10), .white.opacity(0.02), .clear], startPoint: .top, endPoint: .bottom)
            VStack(spacing: 0) {
                TourDots(step: step)
                    .padding(.top, 34)
                    .opacity(step == .welcome || step == .done ? 0 : 1)
                ZStack {
                    content
                        .id(step)
                        .transition(.asymmetric(
                            insertion: .offset(x: forward ? 40 : -40).combined(with: .opacity),
                            removal: .offset(x: forward ? -40 : 40).combined(with: .opacity)))
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                footer
            }
            if showFinal {
                Color.black.opacity(0.25).transition(.opacity)
                FinalCard(openSettings: { done() })
                    .transition(.scale(scale: 0.9).combined(with: .opacity))
            }
        }
        .ignoresSafeArea()
        .toolbarBackground(.hidden, for: .windowToolbar)
        .navigationTitle("")
        .foregroundStyle(Glass.text)
        .environment(\.colorScheme, .dark)
        .tint(.white)
        .onReceive(poll) { _ in store.refresh() }
        .onChange(of: store.state != nil) { _, has in if has && !snapped { snapshot() } } // the engine answered after the step began
        .onAppear { snapshot() }
        // Steps that are done by doing them move on by themselves, after a beat to see the tick.
        .onChange(of: allowed) { _, ok in if ok && step == .permissions { advance(from: .permissions, after: 0.9) } }
        .onChange(of: opened) { _, n in if n > 0 && step == .tryIt { advance(from: .tryIt, after: 1.6) } }
        .onChange(of: movesDone) { _, n in if n >= tourMoves.count && step == .organize { advance(from: .organize, after: 2.4) } }
        .onChange(of: newLayout?.id) { _, id in if id != nil && step == .save { advance(from: .save, after: 2.2) } }
    }

    @ViewBuilder private var content: some View {
        switch step {
        case .welcome: WelcomeStep()
        case .permissions: PermissionsStep()
        case .choose: ChooseStep()
        case .tryIt: TryStep(opened: opened)
        case .organize: OrganizeStep(usage: usage, baseline: baseline, done: $movesDone)
        case .save: SaveStep(saved: newLayout)
        case .done: DoneStep {
            DispatchQueue.main.asyncAfter(deadline: .now() + 2.4) {
                withAnimation(.spring(response: 0.5, dampingFraction: 0.82)) { showFinal = true }
            }
        }
        }
    }

    // MARK: Footer

    private var footer: some View {
        HStack {
            if step == .welcome {
                Button("Skip") { done() }.buttonStyle(QuietButton())
            } else if step != .done {
                Button { go(-1) } label: { Image(systemName: "chevron.left") }.buttonStyle(QuietButton())
            }
            Spacer()
            if let skip = skipLabel { Button(skip) { go(1) }.buttonStyle(QuietButton()).padding(.trailing, 6) }
            if step != .done {
                Button(primaryLabel) { go(1) }
                    .buttonStyle(PillButton())
                    .keyboardShortcut(.defaultAction)
                    .disabled(!canContinue)
            }
        }
        .padding(.horizontal, 24)
        .padding(.bottom, 22)
        .frame(height: 70)
    }

    private var primaryLabel: String {
        switch step {
        case .welcome: "Start"
        case .save where newLayout != nil: "Finish"
        default: "Continue"
        }
    }

    private var canContinue: Bool {
        switch step {
        case .permissions: accessibility
        case .tryIt: opened > 0
        case .organize: movesDone >= 2
        case .save: newLayout != nil
        default: true
        }
    }

    private var skipLabel: String? {
        switch step {
        case .tryIt where opened == 0, .organize where movesDone < 2, .save where newLayout == nil: "Skip"
        default: nil
        }
    }

    private var allowed: Bool { (store.state?.perms?.accessibility ?? false) && (store.state?.perms?.screenRecording ?? false) }

    /// Next step after `delay`, unless the person already moved on (or back) by then.
    private func advance(from s: TourStep, after delay: Double) {
        DispatchQueue.main.asyncAfter(deadline: .now() + delay) { if step == s && canContinue { go(1) } }
    }

    private func go(_ d: Int) {
        guard let next = TourStep(rawValue: step.rawValue + d) else { return }
        forward = d > 0
        withAnimation(.spring(response: 0.45, dampingFraction: 0.88)) { step = next }
        snapshot()
        if next == .permissions && d > 0 && allowed { advance(from: .permissions, after: 1.4) } // already allowed
    }

    private func snapshot() {
        snapped = store.state != nil
        baseline = usage
        baseLayouts = Set((store.state?.layouts ?? []).map(\.id))
        movesDone = 0
    }

    private func done() {
        tourDone = true
        showFinal = false
        finish()
    }
}

// MARK: - Steps

/// Title and one line. That's all the reading a step asks for.
struct StepText: View {
    let title: String
    let line: String
    var body: some View {
        VStack(spacing: 8) {
            Text(title).font(.system(size: 24, weight: .semibold, design: .rounded))
                .multilineTextAlignment(.center)
                .contentTransition(.opacity)
            Text(line).font(.system(size: 13)).foregroundStyle(Glass.soft)
                .multilineTextAlignment(.center).fixedSize(horizontal: false, vertical: true)
                .frame(maxWidth: 340)
        }
    }
}

struct WelcomeStep: View {
    @State private var appeared = false
    var body: some View {
        VStack(spacing: 30) {
            Spacer(minLength: 0)
            ZStack {
                AssemblingGrid().frame(width: 300, height: 156)
                Image(nsImage: NSApp.applicationIconImage)
                    .resizable().frame(width: 84, height: 84)
                    .shadow(color: .black.opacity(0.35), radius: 18, y: 8)
                    .scaleEffect(appeared ? 1 : 0.5)
                    .opacity(appeared ? 1 : 0)
            }
            StepText(title: "Welcome to Hermetic", line: "Every window on a grid, every move one shortcut away.")
                .opacity(appeared ? 1 : 0)
                .offset(y: appeared ? 0 : 10)
            Spacer(minLength: 0)
        }
        .onAppear { withAnimation(.spring(response: 0.7, dampingFraction: 0.75).delay(0.4)) { appeared = true } }
    }
}

struct PermissionsStep: View {
    @EnvironmentObject var store: Store
    var body: some View {
        let p = store.state?.perms ?? Perms()
        VStack(spacing: 26) {
            Spacer(minLength: 0)
            GlassIcon(symbol: "hand.raised", size: 64)
            StepText(title: "Allow Hermetic", line: "Turn on Hammerspoon in the list that opens.")
            VStack(spacing: 8) {
                permRow("Accessibility", "accessibility", p.accessibility)
                permRow("Screen Recording", "screenRecording", p.screenRecording, optional: true)
            }
            .frame(width: 320)
            Spacer(minLength: 0)
        }
    }

    private func permRow(_ title: String, _ which: String, _ ok: Bool, optional: Bool = false) -> some View {
        HStack {
            Text(title).font(.system(size: 13, weight: .medium))
            if optional { Text("optional").font(.system(size: 11)).foregroundStyle(Glass.faint) }
            Spacer()
            if ok {
                Image(systemName: "checkmark").font(.system(size: 13, weight: .bold))
                    .transition(.scale.combined(with: .opacity))
            } else {
                Button("Allow") { store.send(["type": "perm", "which": which], refreshAfter: false) }
                    .buttonStyle(PillButton(small: true))
            }
        }
        .padding(.horizontal, 14).frame(height: 44)
        .glassPanel(radius: 12, lit: ok)
        .animation(.spring(response: 0.4, dampingFraction: 0.7), value: ok)
    }
}

// MARK: Choose what ⌃⌥⌘N opens

struct AppOption: Hashable { let bundleID: String; let name: String }

/// The four things ⌃⌥⌘N can open, each with the apps people are likely to have for it.
enum WindowRole: String, CaseIterable, Identifiable {
    case browser, note, email, terminal, other
    var id: String { rawValue }
    var title: String {
        switch self { case .browser: "Browser"; case .note: "Note"; case .email: "Email"; case .terminal: "Terminal"; case .other: "Other" }
    }
    var hint: String {
        switch self {
        case .browser: "A new browser window, at the URL if you set one."
        case .note: "A new note in your notes app."
        case .email: "A new message in your mail app."
        case .terminal: "A new terminal window, running the command if you set one."
        case .other: "A new window of any app (⌘N in that app)."
        }
    }
    var candidates: [AppOption] {
        switch self {
        case .browser: [.init(bundleID: "com.apple.Safari", name: "Safari"), .init(bundleID: "com.google.Chrome", name: "Google Chrome"),
                        .init(bundleID: "company.thebrowser.Browser", name: "Arc"), .init(bundleID: "com.brave.Browser", name: "Brave"),
                        .init(bundleID: "org.mozilla.firefox", name: "Firefox"), .init(bundleID: "com.microsoft.edgemac", name: "Microsoft Edge"),
                        .init(bundleID: "com.vivaldi.Vivaldi", name: "Vivaldi"), .init(bundleID: "com.operasoftware.Opera", name: "Opera")]
        case .note: [.init(bundleID: "com.apple.Notes", name: "Notes"), .init(bundleID: "md.obsidian", name: "Obsidian"),
                     .init(bundleID: "net.shinyfrog.bear", name: "Bear"), .init(bundleID: "com.lukilabs.lukiapp", name: "Craft"),
                     .init(bundleID: "notion.id", name: "Notion"), .init(bundleID: "com.apple.TextEdit", name: "TextEdit")]
        case .email: [.init(bundleID: "com.apple.mail", name: "Mail"), .init(bundleID: "com.microsoft.Outlook", name: "Microsoft Outlook"),
                      .init(bundleID: "com.readdle.SparkDesktop", name: "Spark"), .init(bundleID: "com.mimestream.Mimestream", name: "Mimestream"),
                      .init(bundleID: "it.bloop.airmail2", name: "Airmail")]
        case .terminal: [.init(bundleID: "com.apple.Terminal", name: "Terminal"), .init(bundleID: "com.googlecode.iterm2", name: "iTerm"),
                         .init(bundleID: "com.mitchellh.ghostty", name: "Ghostty"), .init(bundleID: "dev.warp.Warp-Stable", name: "Warp"),
                         .init(bundleID: "com.github.wez.wezterm", name: "WezTerm"), .init(bundleID: "net.kovidgoyal.kitty", name: "kitty"),
                         .init(bundleID: "org.alacritty", name: "Alacritty")]
        case .other: []
        }
    }
    var installed: [AppOption] { candidates.filter { NSWorkspace.shared.urlForApplication(withBundleIdentifier: $0.bundleID) != nil } }
    var defaultApp: AppOption {
        if self == .browser, let b = defaultBrowser() { return b }
        if self == .other { return AppOption(bundleID: "", name: "Choose an app") }
        return installed.first ?? candidates[0]
    }
    /// The app the settings name for this role, or its default.
    func app(_ nw: NewWindow) -> AppOption {
        WindowRole.current(nw) == self ? AppOption(bundleID: nw.bundleID, name: nw.appName) : defaultApp
    }
    /// Which role the settings are: the saved one, else worked out from older settings.
    static func current(_ nw: NewWindow) -> WindowRole {
        if let r = WindowRole(rawValue: nw.role) { return r }
        if nw.kind == "command" { return .terminal }
        return allCases.first { $0.candidates.contains { $0.bundleID == nw.bundleID } } ?? .other
    }
}

/// Every app on this Mac (Applications, Utilities, system apps, ~/Applications), by name.
enum AllApps {
    static let list: [AppOption] = {
        let fm = FileManager.default
        let home = fm.homeDirectoryForCurrentUser.path
        var seen = Set<String>(), out: [AppOption] = []
        func scan(_ dir: String, depth: Int) {
            guard let items = try? fm.contentsOfDirectory(atPath: dir) else { return }
            for item in items {
                let path = (dir as NSString).appendingPathComponent(item)
                if item.hasSuffix(".app") {
                    guard let id = Bundle(path: path)?.bundleIdentifier, !seen.contains(id), id != "io.github.pjbacelar.hermetic" else { continue }
                    seen.insert(id)
                    out.append(AppOption(bundleID: id, name: fm.displayName(atPath: path).replacingOccurrences(of: ".app", with: "")))
                } else if depth > 0, (try? URL(fileURLWithPath: path).resourceValues(forKeys: [.isDirectoryKey]))?.isDirectory == true {
                    scan(path, depth: depth - 1) // folders like Utilities or Setapp
                }
            }
        }
        for d in ["/Applications", "/System/Applications", home + "/Applications"] { scan(d, depth: 1) }
        return out.sorted { $0.name.localizedCaseInsensitiveCompare($1.name) == .orderedAscending }
    }()
}

func defaultBrowser() -> AppOption? {
    guard let url = NSWorkspace.shared.urlForApplication(toOpen: URL(string: "https://example.com")!),
          let id = Bundle(url: url)?.bundleIdentifier else { return nil }
    return AppOption(bundleID: id, name: FileManager.default.displayName(atPath: url.path).replacingOccurrences(of: ".app", with: ""))
}

func pickOtherApp() -> AppOption? {
    let panel = NSOpenPanel()
    panel.directoryURL = URL(fileURLWithPath: "/Applications")
    panel.allowedContentTypes = [.application]
    panel.canChooseDirectories = false
    panel.prompt = "Choose"
    guard panel.runModal() == .OK, let url = panel.url, let id = Bundle(url: url)?.bundleIdentifier else { return nil }
    return AppOption(bundleID: id, name: FileManager.default.displayName(atPath: url.path).replacingOccurrences(of: ".app", with: ""))
}

extension Store {
    func sendNewWindow(role: WindowRole, app: AppOption, command: String, url: String) {
        let cmd = command.trimmingCharacters(in: .whitespaces)
        send(["type": "setting", "name": "newWindow", "value": [
            "role": role.rawValue, "kind": role == .terminal && !cmd.isEmpty ? "command" : "app",
            "bundleID": app.bundleID, "appName": app.name, "command": command, "url": url,
        ] as [String: Any]])
    }
}

let commandSuggestions = ["claude", "htop", "npm run dev"]

struct ChooseStep: View {
    @EnvironmentObject var store: Store
    @State private var role: WindowRole = .terminal
    @State private var app: AppOption = WindowRole.terminal.defaultApp
    @State private var command = ""
    @State private var url = ""
    @State private var loaded = false

    private var newKey: Action? { store.state?.actions.first { $0.id == "newTerminal" } }

    var body: some View {
        VStack(spacing: 22) {
            Spacer(minLength: 0)
            GlassKeys(mods: newKey?.mods ?? ["ctrl", "alt", "cmd"], key: newKey?.key ?? "n", size: 34)
            StepText(title: "What should it open?", line: "A new window, in the first empty spot.")
            HStack(spacing: 8) {
                ForEach(WindowRole.allCases) { r in
                    ChoiceTile(icon: AppIcons.icon(r == role ? app.bundleID : r.defaultApp.bundleID), title: r.title,
                               selected: role == r) { select(r) }
                }
            }
            VStack(spacing: 8) {
                if role == .other { AppList(selected: app) { a in app = a; push() } } else { appMenu }
                switch role {
                case .browser: GlassField(prompt: "Open a URL (optional)", text: $url)
                case .terminal:
                    GlassField(prompt: "Run a command (optional)", text: $command, mono: true)
                    HStack(spacing: 6) {
                        ForEach(commandSuggestions, id: \.self) { s in
                            Button(s) { command = command == s ? "" : s }.buttonStyle(ChipButton(on: command == s))
                        }
                    }
                default: EmptyView()
                }
            }
            .id(role)
            .transition(.opacity)
            .frame(height: 150, alignment: .top)
            Spacer(minLength: 0)
        }
        .animation(.spring(response: 0.4, dampingFraction: 0.82), value: role)
        .onAppear(perform: load)
        .onChange(of: store.state != nil) { _, _ in load() }
        .onChange(of: command) { _, _ in if loaded { push() } }
        .onChange(of: url) { _, _ in if loaded { push() } }
    }

    private var appMenu: some View {
        Menu {
            ForEach(role.installed, id: \.self) { a in Button(a.name) { app = a; push() } }
            Divider()
            Button("Other App…") { if let a = pickOtherApp() { app = a; push() } }
        } label: {
            HStack(spacing: 7) {
                if let icon = AppIcons.icon(app.bundleID) { Image(nsImage: icon).resizable().frame(width: 16, height: 16) }
                Text(app.name).font(.system(size: 12, weight: .medium))
                Image(systemName: "chevron.up.chevron.down").font(.system(size: 9, weight: .semibold)).foregroundStyle(Glass.soft)
            }
            .padding(.horizontal, 12).frame(height: 30)
            .glassPanel(radius: 15)
            .contentShape(Capsule())
        }
        .menuStyle(.button).buttonStyle(.plain).menuIndicator(.hidden).fixedSize()
    }

    private func load() {
        guard !loaded, let nw = store.state?.settings?.newWindow else { return }
        role = WindowRole.current(nw)
        app = role.app(nw)
        command = nw.command
        url = nw.url
        DispatchQueue.main.async { loaded = true }
    }

    private func select(_ r: WindowRole) {
        guard r != role else { return }
        role = r
        app = r.defaultApp
        if r != .other { push() } // Other waits for an app from the list
    }

    private func push() { store.sendNewWindow(role: role, app: app, command: command, url: url) }
}

/// Search every app on the Mac and pick one, right in the tour.
struct AppList: View {
    let selected: AppOption
    let pick: (AppOption) -> Void
    @State private var query = ""
    private var matches: [AppOption] {
        query.isEmpty ? AllApps.list : AllApps.list.filter { $0.name.localizedCaseInsensitiveContains(query) }
    }
    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: 6) {
                Image(systemName: "magnifyingglass").font(.system(size: 11)).foregroundStyle(Glass.faint)
                TextField("", text: $query, prompt: Text("Search apps").foregroundColor(Glass.faint))
                    .textFieldStyle(.plain).font(.system(size: 12))
            }
            .padding(.horizontal, 10).frame(height: 30)
            Rectangle().fill(Glass.line).frame(height: 1)
            ScrollViewReader { proxy in
                ScrollView {
                    LazyVStack(spacing: 0) {
                        ForEach(matches, id: \.self) { a in
                            Button { pick(a) } label: {
                                HStack(spacing: 8) {
                                    if let icon = AppIcons.icon(a.bundleID) { Image(nsImage: icon).resizable().frame(width: 16, height: 16) }
                                    Text(a.name).font(.system(size: 12)).lineLimit(1)
                                    Spacer()
                                    if a.bundleID == selected.bundleID { Image(systemName: "checkmark").font(.system(size: 10, weight: .bold)) }
                                }
                                .padding(.horizontal, 10).frame(height: 26)
                                .background(a.bundleID == selected.bundleID ? Glass.fillHi : .clear)
                                .contentShape(Rectangle())
                            }
                            .buttonStyle(.plain)
                            .id(a.bundleID)
                        }
                    }
                }
                .onAppear { if !selected.bundleID.isEmpty { proxy.scrollTo(selected.bundleID, anchor: .center) } }
            }
        }
        .frame(width: 300, height: 140)
        .glassPanel(radius: 12)
        .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
    }
}

struct GlassField: View {
    let prompt: String
    @Binding var text: String
    var mono = false
    var body: some View {
        TextField("", text: $text, prompt: Text(prompt).foregroundColor(Glass.faint))
            .textFieldStyle(.plain).font(.system(size: 13, design: mono ? .monospaced : .default))
            .multilineTextAlignment(.center)
            .padding(.horizontal, 12).frame(width: 280, height: 32)
            .glassPanel(radius: 10)
    }
}

struct ChoiceTile: View {
    let icon: NSImage?
    let title: String
    let selected: Bool
    let action: () -> Void
    @State private var hover = false

    var body: some View {
        Button(action: action) {
            VStack(spacing: 8) {
                if let icon {
                    Image(nsImage: icon).resizable().frame(width: 40, height: 40)
                } else {
                    Image(systemName: "square.grid.2x2").font(.system(size: 22, weight: .light)).frame(width: 40, height: 40)
                }
                Text(title).font(.system(size: 12, weight: .medium)).foregroundStyle(selected ? Glass.text : Glass.soft)
            }
            .frame(width: 76, height: 88)
            .glassPanel(radius: 16, lit: selected, hover: hover)
            .scaleEffect(selected ? 1.04 : 1)
            .contentShape(Rectangle())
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

    var body: some View {
        VStack(spacing: 28) {
            Spacer(minLength: 0)
            MiniScreen(windows: Array(MiniScreen.cells.prefix(min(opened, 4))), focus: opened - 1)
                .frame(width: 240, height: 136)
            GlassKeys(mods: a?.mods ?? ["ctrl", "alt", "cmd"], key: a?.key ?? "n", hint: opened == 0, lit: opened > 0, flash: opened)
            StepText(title: opened == 0 ? "Press it" : "There it is",
                     line: opened == 0 ? "Anywhere. Hermetic finds the spot." : "Nice. Next, move it around.")
            Spacer(minLength: 0)
        }
        .animation(.spring(response: 0.5, dampingFraction: 0.78), value: opened)
    }
}

// MARK: Organize: one move at a time

struct Move { let title: String; let ids: [String] }
let tourMoves: [Move] = [
    .init(title: "Move it", ids: ["moveLeft", "moveRight"]),
    .init(title: "Make it taller", ids: ["heightUp", "heightDown"]),
    .init(title: "Make it wider", ids: ["wider"]),
    .init(title: "Make it narrower", ids: ["narrower"]),
    .init(title: "Centre it", ids: ["centerHalf"]),
]

struct OrganizeStep: View {
    @EnvironmentObject var store: Store
    let usage: [String: Double]
    let baseline: [String: Double]
    @Binding var done: Int
    @State private var index = 0
    @State private var sim = SimWindow()
    @State private var seen: [String: Double] = [:]
    @State private var flash = 0
    @State private var primed = false
    @State private var completing = -1

    private var move: Move { tourMoves[min(index, tourMoves.count - 1)] }
    private var finished: Bool { index >= tourMoves.count }
    private func action(_ id: String) -> Action? { store.state?.actions.first { $0.id == id } }

    var body: some View {
        VStack(spacing: 26) {
            Spacer(minLength: 0)
            MiniScreen(windows: [sim.cell], focus: 0).frame(width: 240, height: 136)
            Group {
                if finished {
                    StepText(title: "That's the grid", line: "Hold ⌃⌥⌘ and drag one window onto another to swap them.")
                } else {
                    VStack(spacing: 22) {
                        moveKeys
                        StepText(title: move.title, line: "\(index + 1) of \(tourMoves.count)")
                    }
                }
            }
            .id(index)
            .transition(.opacity.combined(with: .offset(y: 8)))
            Spacer(minLength: 0)
        }
        .onAppear { seen = usage; primed = store.state != nil }
        .onChange(of: usage) { _, now in
            if !primed { seen = now; primed = true; return } // first answer from the engine: not a move
            for (id, n) in now where n > seen[id, default: 0] {
                withAnimation(.spring(response: 0.4, dampingFraction: 0.75)) { sim.apply(id) }
                if !finished && move.ids.contains(id) { complete() }
            }
            seen = now
        }
    }

    /// One set of modifiers, then each key (⌃⌥⌘ ← →), when the move's shortcuts share modifiers.
    @ViewBuilder private var moveKeys: some View {
        let acts = move.ids.compactMap(action).filter { !$0.key.isEmpty }
        if let first = acts.first, acts.allSatisfy({ sig($0.mods, "") == sig(first.mods, "") }) {
            GlassKeys(mods: first.mods, keys: acts.map(\.key), size: 46, hint: false, flash: flash)
        } else {
            HStack(spacing: 12) { ForEach(acts) { a in GlassKeys(mods: a.mods, key: a.key, size: 40, hint: false, flash: flash) } }
        }
    }

    private func complete() {
        guard completing != index else { return } // pressing ← then → counts once
        completing = index
        flash += 1
        done += 1
        let at = index
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.7) {
            guard index == at else { return }
            withAnimation(.spring(response: 0.45, dampingFraction: 0.85)) { index += 1 }
        }
    }
}

/// A pretend window on a 4 x 2 grid that copies what the real shortcuts do.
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
        VStack(spacing: 28) {
            Spacer(minLength: 0)
            if let saved, !saved.key.isEmpty {
                GlassKeys(mods: saved.mods, key: saved.key, hint: false, lit: true)
                StepText(title: "Saved “\(saved.name)”", line: "Press it any time to bring it back.")
            } else if saved != nil {
                GlassIcon(symbol: "checkmark", size: 64)
                StepText(title: "Saved", line: "Give it a shortcut in Saved Layouts.")
            } else {
                GlassKeys(mods: a?.mods ?? ["ctrl", "alt", "cmd"], key: a?.key ?? "=")
                StepText(title: "Save the layout", line: "Name it, and one shortcut brings it all back.")
            }
            Spacer(minLength: 0)
        }
        .animation(.spring(response: 0.5, dampingFraction: 0.8), value: saved?.id)
    }
}

// MARK: Done

struct DoneStep: View {
    let onShown: () -> Void
    @State private var appeared = false
    var body: some View {
        ZStack {
            Confetti()
            VStack(spacing: 26) {
                Spacer(minLength: 0)
                ZStack {
                    Circle().fill(Glass.fill).frame(width: 120, height: 120)
                        .overlay(Circle().strokeBorder(Glass.line))
                        .scaleEffect(appeared ? 1 : 0.3)
                    Image(systemName: "checkmark").font(.system(size: 42, weight: .semibold))
                        .scaleEffect(appeared ? 1 : 0.2)
                }
                StepText(title: "Complete", line: "You're all set.")
                    .opacity(appeared ? 1 : 0)
                Spacer(minLength: 0)
            }
        }
        .onAppear {
            withAnimation(.spring(response: 0.6, dampingFraction: 0.62).delay(0.1)) { appeared = true }
            onShown()
        }
    }
}

struct FinalCard: View {
    let openSettings: () -> Void
    var body: some View {
        VStack(spacing: 18) {
            Image(systemName: "cup.and.saucer").font(.system(size: 30, weight: .light))
            VStack(spacing: 6) {
                Text("Enjoying Hermetic?").font(.system(size: 18, weight: .semibold, design: .rounded))
                Text("It's free. A coffee keeps it going.").font(.system(size: 12)).foregroundStyle(Glass.soft)
            }
            VStack(spacing: 8) {
                Button { NSWorkspace.shared.open(coffeeURL) } label: { Text("Buy Me a Coffee") }
                    .buttonStyle(PillButton(full: true))
                Button("Open Settings", action: openSettings)
                    .buttonStyle(PillButton(full: true, quiet: true))
                    .keyboardShortcut(.defaultAction)
            }
        }
        .padding(24)
        .frame(width: 290)
        .background(RoundedRectangle(cornerRadius: 22, style: .continuous).fill(.ultraThinMaterial))
        .glassPanel(radius: 22)
        .shadow(color: .black.opacity(0.3), radius: 30, y: 12)
    }
}

// MARK: - Pieces

extension View {
    /// A pane of glass: a faint white fill and a hairline edge that's brighter at the top.
    func glassPanel(radius: CGFloat, lit: Bool = false, hover: Bool = false) -> some View {
        let shape = RoundedRectangle(cornerRadius: radius, style: .continuous)
        return background(shape.fill(lit ? Glass.fillHi : Color.white.opacity(hover ? 0.14 : 0.07)))
            .overlay(shape.strokeBorder(LinearGradient(colors: [.white.opacity(lit ? 0.7 : 0.32), .white.opacity(lit ? 0.25 : 0.08)],
                                                       startPoint: .top, endPoint: .bottom), lineWidth: 1))
    }
}

/// White pill, dark text. Keeps its look when the window isn't focused (mid-tour, the window people
/// just opened has focus, and stock prominent buttons would turn grey and look disabled).
struct PillButton: ButtonStyle {
    var full = false
    var quiet = false
    var small = false
    @Environment(\.isEnabled) private var enabled
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(.system(size: small ? 12 : 13, weight: .semibold))
            .foregroundStyle(quiet ? Color.white : Color.black.opacity(0.85))
            .frame(minWidth: full || small ? nil : 96, maxWidth: full ? .infinity : nil)
            .padding(.horizontal, small ? 12 : 18).padding(.vertical, small ? 5 : 9)
            .background(Capsule().fill(quiet ? Glass.fill : Color.white.opacity(0.92)))
            .overlay(Capsule().strokeBorder(Color.white.opacity(quiet ? 0.25 : 0)))
            .opacity(enabled ? (configuration.isPressed ? 0.75 : 1) : 0.3)
            .scaleEffect(configuration.isPressed ? 0.97 : 1)
            .animation(.easeOut(duration: 0.12), value: configuration.isPressed)
            .animation(.easeOut(duration: 0.2), value: enabled)
            .contentShape(Capsule())
    }
}

struct QuietButton: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(.system(size: 13, weight: .medium))
            .foregroundStyle(Glass.soft.opacity(configuration.isPressed ? 0.6 : 1))
            .padding(8)
            .contentShape(Rectangle())
    }
}

struct ChipButton: ButtonStyle {
    let on: Bool
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(.system(size: 11, design: .monospaced))
            .foregroundStyle(on ? Glass.text : Glass.soft)
            .padding(.horizontal, 9).padding(.vertical, 4)
            .glassPanel(radius: 8, lit: on)
            .opacity(configuration.isPressed ? 0.7 : 1)
    }
}

struct GlassIcon: View {
    let symbol: String
    let size: CGFloat
    var body: some View {
        Image(systemName: symbol).font(.system(size: size * 0.42, weight: .light))
            .frame(width: size, height: size)
            .glassPanel(radius: size * 0.28)
    }
}

struct TourDots: View {
    let step: TourStep
    var body: some View {
        HStack(spacing: 6) {
            ForEach(TourStep.counted, id: \.self) { s in
                Capsule()
                    .fill(s <= step ? Color.white.opacity(0.9) : Color.white.opacity(0.2))
                    .frame(width: s == step ? 22 : 6, height: 6)
            }
        }
        .animation(.spring(response: 0.45, dampingFraction: 0.78), value: step)
    }
}

/// The shortcut as glass keycaps. With `hint`, the keys press one after another, hold and let go, to
/// show the order. `flash` bumps when the shortcut was used: the keys light up white and bounce.
struct GlassKeys: View {
    let mods: [String]
    var keys: [String]
    var size: CGFloat = 54
    var hint = true
    var lit = false   // stays lit (the shortcut is done)
    var flash = 0     // bump for a short glow and a bounce
    @State private var bounce = false
    @State private var glow = false

    init(mods: [String], key: String, size: CGFloat = 54, hint: Bool = true, lit: Bool = false, flash: Int = 0) {
        self.init(mods: mods, keys: [key], size: size, hint: hint, lit: lit, flash: flash)
    }
    init(mods: [String], keys: [String], size: CGFloat = 54, hint: Bool = true, lit: Bool = false, flash: Int = 0) {
        self.mods = mods; self.keys = keys; self.size = size; self.hint = hint; self.lit = lit; self.flash = flash
    }

    private var labels: [String] {
        modOrder.filter(mods.contains).compactMap { modSym[$0] } + keys.filter { !$0.isEmpty }.map { keySym[$0] ?? $0.uppercased() }
    }

    private func joiner(_ t: String) -> some View {
        Text(t).font(.system(size: size * 0.34, weight: .light, design: .rounded)).foregroundStyle(Glass.soft)
            .padding(.horizontal, size * 0.04)
    }

    /// Each cap, and whether it's held down on the real keyboard right now.
    private var caps: [(label: String, held: () -> Bool)] {
        let flags: [String: NSEvent.ModifierFlags] = ["ctrl": .control, "alt": .option, "shift": .shift, "cmd": .command]
        let m = modOrder.filter(mods.contains).map { mod in
            (label: modSym[mod] ?? mod, held: { NSEvent.modifierFlags.contains(flags[mod] ?? []) })
        }
        let k = keys.filter { !$0.isEmpty }.map { key in
            (label: keySym[key] ?? key.uppercased(), held: {
                guard let code = keyCodes[key] else { return false }
                return CGEventSource.keyState(.combinedSessionState, key: code)
            })
        }
        return m + k
    }

    var body: some View {
        TimelineView(.animation(minimumInterval: 1 / 30)) { ctx in
            let all = caps
            let n = all.count
            let tick = Int(ctx.date.timeIntervalSinceReferenceDate / 0.32) % (n + 4)
            let anyHeld = all.contains { $0.held() }
            let modCount = modOrder.filter(mods.contains).count
            HStack(spacing: size * 0.16) {
                ForEach(Array(all.enumerated()), id: \.offset) { i, c in
                    // "+" between the modifiers and the key, "/" between alternative keys (⌃⌥⌘ + ← / →)
                    if i == modCount && modCount > 0 { joiner("+") } else if i > modCount { joiner("/") }
                    let held = c.held()
                    // a real press wins; the hint only plays while nothing is held
                    GlassKey(label: c.label, size: size,
                             pressed: held || (hint && !anyHeld && tick >= i && tick < n + 1), lit: lit || glow)
                }
            }
        }
        .scaleEffect(bounce ? 1.07 : 1)
        .onChange(of: flash) { _, _ in
            glow = true
            withAnimation(.spring(response: 0.2, dampingFraction: 0.45)) { bounce = true }
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.18) {
                withAnimation(.spring(response: 0.35, dampingFraction: 0.65)) { bounce = false }
            }
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.6) { glow = false }
        }
    }
}

/// Hammerspoon key names -> macOS virtual key codes, to see if a key is held right now.
let keyCodes: [String: CGKeyCode] = [
    "a": 0, "s": 1, "d": 2, "f": 3, "h": 4, "g": 5, "z": 6, "x": 7, "c": 8, "v": 9, "b": 11, "q": 12, "w": 13, "e": 14,
    "r": 15, "y": 16, "t": 17, "1": 18, "2": 19, "3": 20, "4": 21, "6": 22, "5": 23, "=": 24, "9": 25, "7": 26, "-": 27,
    "8": 28, "0": 29, "]": 30, "o": 31, "u": 32, "[": 33, "i": 34, "p": 35, "l": 37, "j": 38, "'": 39, "k": 40, ";": 41,
    "\\": 42, ",": 43, "/": 44, "n": 45, "m": 46, ".": 47, "space": 49, "return": 36, "tab": 48,
    "left": 123, "right": 124, "down": 125, "up": 126,
]

struct GlassKey: View {
    let label: String
    let size: CGFloat
    let pressed: Bool
    let lit: Bool
    var body: some View {
        let shape = RoundedRectangle(cornerRadius: size * 0.22, style: .continuous)
        ZStack {
            shape.fill(Color.black.opacity(0.25)).offset(y: size * 0.07) // the key's side
            let white = pressed || lit
            shape.fill(white ? Color.white.opacity(0.95) : Color.white.opacity(0.12))
                .background(shape.fill(.ultraThinMaterial))
                .overlay(shape.strokeBorder(LinearGradient(colors: [.white.opacity(0.6), .white.opacity(0.1)],
                                                           startPoint: .top, endPoint: .bottom), lineWidth: 1))
                .overlay(Text(label).font(.system(size: size * 0.38, weight: .medium, design: .rounded))
                    .foregroundStyle(white ? Color.black.opacity(0.85) : Color.white))
                .offset(y: pressed ? size * 0.07 : 0)
        }
        .frame(width: label.count > 1 ? size * 1.7 : size, height: size)
        .shadow(color: (pressed || lit) ? .white.opacity(0.45) : .clear, radius: 14)
        .animation(.easeOut(duration: 0.12), value: pressed)
        .animation(.spring(response: 0.35, dampingFraction: 0.65), value: lit)
    }
}

/// A little screen with a 4 x 2 grid. Windows are cells; the focused one is the brightest.
struct MiniScreen: View {
    struct Cell: Hashable { var c, r, w, h: Int }
    static let cells: [Cell] = [.init(c: 0, r: 0, w: 1, h: 1), .init(c: 1, r: 0, w: 1, h: 1),
                                .init(c: 2, r: 0, w: 1, h: 1), .init(c: 3, r: 0, w: 1, h: 1)]
    let windows: [Cell]
    var focus = 0
    var body: some View {
        GeometryReader { geo in
            let pad: CGFloat = 7
            let cw = (geo.size.width - pad * 2) / 4, ch = (geo.size.height - pad * 2) / 2
            ZStack(alignment: .topLeading) {
                Color.clear.glassPanel(radius: 14)
                ForEach(0..<8, id: \.self) { i in
                    RoundedRectangle(cornerRadius: 6, style: .continuous)
                        .strokeBorder(Color.white.opacity(0.12), style: StrokeStyle(lineWidth: 1, dash: [3, 3]))
                        .frame(width: cw - 4, height: ch - 4)
                        .offset(x: pad + CGFloat(i % 4) * cw + 2, y: pad + CGFloat(i / 4) * ch + 2)
                }
                ForEach(Array(windows.enumerated()), id: \.offset) { i, w in
                    RoundedRectangle(cornerRadius: 7, style: .continuous)
                        .fill(Color.white.opacity(i == focus ? 0.8 : 0.25))
                        .shadow(color: .white.opacity(i == focus ? 0.35 : 0), radius: 10)
                        .frame(width: CGFloat(w.w) * cw - 4, height: CGFloat(w.h) * ch - 4)
                        .offset(x: pad + CGFloat(w.c) * cw + 2, y: pad + CGFloat(w.r) * ch + 2)
                        .transition(.scale(scale: 0.3).combined(with: .opacity))
                }
            }
        }
    }
}

/// The welcome picture: glass cells spring in one by one, then a window hops between them.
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
                        Color.clear.glassPanel(radius: 10)
                            .frame(width: cw - 8, height: ch - 8)
                            .scaleEffect(i < shown ? 1 : 0.5)
                            .opacity(i < shown ? 1 : 0)
                            .offset(x: CGFloat(i % 4) * cw + 4, y: CGFloat(i / 4) * ch + 4)
                    }
                    if shown >= 8 {
                        RoundedRectangle(cornerRadius: 10, style: .continuous)
                            .fill(Color.white.opacity(0.22))
                            .overlay(RoundedRectangle(cornerRadius: 10, style: .continuous).strokeBorder(.white.opacity(0.7), lineWidth: 1))
                            .frame(width: CGFloat(hop.w) * cw - 8, height: CGFloat(hop.h) * ch - 8)
                            .offset(x: CGFloat(hop.c) * cw + 4, y: CGFloat(hop.r) * ch + 4)
                            .animation(.spring(response: 0.5, dampingFraction: 0.75), value: hop)
                            .transition(.opacity)
                    }
                }
            }
        }
        .onAppear {
            for i in 1...8 {
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.06 * Double(i)) {
                    withAnimation(.spring(response: 0.45, dampingFraction: 0.68)) { shown = i }
                }
            }
        }
    }
}

/// A one-shot burst of white and silver confetti. Each piece catches the light as it turns.
struct Confetti: View {
    private struct Bit { var x, vx, vy, spin, size, alpha, tone: Double; var round: Bool }
    @State private var start = Date()
    private let bits: [Bit] = (0..<80).map { _ in
        Bit(x: Double.random(in: 0.35...0.65), vx: Double.random(in: -0.42...0.42), vy: Double.random(in: -1.2 ... -0.55),
            spin: Double.random(in: -7...7), size: Double.random(in: 4...9), alpha: Double.random(in: 0.45...0.95),
            tone: Double.random(in: 0.72...1), round: Double.random(in: 0...1) < 0.3)
    }
    var body: some View {
        TimelineView(.animation) { ctx in
            let t = ctx.date.timeIntervalSince(start)
            Canvas { g, size in
                guard t < 3.4 else { return }
                for b in bits {
                    let x = (b.x + b.vx * t) * size.width
                    let y = size.height * 0.4 + (b.vy * t + 0.85 * t * t) * size.height
                    let turn = b.spin * t
                    var c = g
                    c.opacity = b.alpha * max(0, 1 - max(0, t - 2.4))
                    c.translateBy(x: x, y: y)
                    c.rotate(by: .radians(turn))
                    c.scaleBy(x: 1, y: max(0.15, abs(cos(turn * 0.8)))) // flips like paper
                    let shine = b.tone * (0.75 + 0.25 * abs(sin(turn)))   // silver catching the light
                    let r = CGRect(x: -b.size / 2, y: -b.size / 4, width: b.size, height: b.round ? b.size : b.size / 2)
                    let piece = b.round ? Path(ellipseIn: r) : Path(r)
                    c.fill(piece, with: .color(Color(white: shine)))
                    c.stroke(piece, with: .color(.black.opacity(0.12)), lineWidth: 0.5)
                }
            }
        }
        .allowsHitTesting(false)
        .onAppear { start = Date() }
    }
}
