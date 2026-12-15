// Hermetic: native settings app for the Hermetic window manager. The engine is Hammerspoon, bundled
// inside this app at Contents/Library/Hammerspoon.app, running ~/.hammerspoon/init.lua.
// Talks to the engine through the `hs` CLI: reads Hermetic.stateJSON(), sends messages with Hermetic.msg64().
// Build: ./build.sh

import AppKit
import SwiftUI
import UniformTypeIdentifiers

// MARK: - Bridge

enum Engine {
    static let bundledApp = Bundle.main.bundleURL.appendingPathComponent("Contents/Library/Hammerspoon.app")
    /// The engine runs from a copy outside this bundle: macOS won't honour Screen Recording for an app
    /// nested inside another app. The copy is byte for byte, so its signature and permissions match.
    static let installedApp = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
        .appendingPathComponent("Hermetic/Hammerspoon.app")
    static let hsPath = [installedApp.appendingPathComponent("Contents/Frameworks/hs/hs").path,
                         bundledApp.appendingPathComponent("Contents/Frameworks/hs/hs").path,
                         "/opt/homebrew/bin/hs", "/usr/local/bin/hs"]
        .first { FileManager.default.isExecutableFile(atPath: $0) } ?? "/opt/homebrew/bin/hs"

    /// Puts the engine config in place on first run: ~/.hammerspoon/init.lua and hermetic/ link to
    /// the copies inside this app. Existing files are left alone (a dev setup links them to the repo).
    static func installConfig() {
        let fm = FileManager.default
        let dir = fm.homeDirectoryForCurrentUser.appendingPathComponent(".hammerspoon")
        let src = Bundle.main.resourceURL!.appendingPathComponent("engine")
        try? fm.createDirectory(at: dir, withIntermediateDirectories: true)
        for name in ["init.lua", "hermetic"] {
            let dst = dir.appendingPathComponent(name)
            if (try? fm.destinationOfSymbolicLink(atPath: dst.path)) == nil && fm.fileExists(atPath: dst.path) { continue }
            if (try? fm.destinationOfSymbolicLink(atPath: dst.path)) != nil {
                // keep links that point somewhere real (e.g. a repo checkout); repair broken ones
                if fm.fileExists(atPath: dst.path) { continue }
                try? fm.removeItem(at: dst)
            }
            try? fm.createSymbolicLink(at: dst, withDestinationURL: src.appendingPathComponent(name))
        }
    }

    /// Copies the bundled engine out when it's missing or a different version, then starts it if it
    /// isn't running (no window, no Dock icon).
    static func ensureRunning() {
        installConfig()
        let fm = FileManager.default
        guard fm.fileExists(atPath: bundledApp.path) else { return }
        func version(_ u: URL) -> String? { Bundle(url: u)?.object(forInfoDictionaryKey: "CFBundleVersion") as? String }
        let running = NSRunningApplication.runningApplications(withBundleIdentifier: "org.hammerspoon.Hammerspoon")
        if version(installedApp) != version(bundledApp) {
            running.forEach { $0.terminate() }
            for _ in 0..<40 where running.contains(where: { !$0.isTerminated }) { Thread.sleep(forTimeInterval: 0.1) }
            try? fm.createDirectory(at: installedApp.deletingLastPathComponent(), withIntermediateDirectories: true)
            try? fm.removeItem(at: installedApp)
            let ditto = Process()
            ditto.executableURL = URL(fileURLWithPath: "/usr/bin/ditto")
            ditto.arguments = [bundledApp.path, installedApp.path]
            try? ditto.run(); ditto.waitUntilExit()
        } else if !running.isEmpty { return }
        let cfg = NSWorkspace.OpenConfiguration()
        cfg.activates = false
        cfg.addsToRecentItems = false
        NSWorkspace.shared.openApplication(at: installedApp, configuration: cfg)
    }

    static func run(_ lua: String) -> String? {
        let p = Process()
        p.executableURL = URL(fileURLWithPath: hsPath)
        p.arguments = ["-q", "-t", "3", "-c", lua]
        let out = Pipe()
        p.standardOutput = out
        p.standardError = Pipe()
        do { try p.run() } catch { return nil }
        DispatchQueue.global().asyncAfter(deadline: .now() + 6) { if p.isRunning { p.terminate() } }
        let data = out.fileHandleForReading.readDataToEndOfFile()
        p.waitUntilExit()
        return String(data: data, encoding: .utf8)
    }

    static func state() -> EngineState? {
        guard let raw = run("return Hermetic.stateJSON()"),
              let a = raw.firstIndex(of: "{"), let b = raw.lastIndex(of: "}") else { return nil }
        return try? JSONDecoder().decode(EngineState.self, from: Data(raw[a...b].utf8))
    }

    static func send(_ msg: [String: Any]) {
        guard let data = try? JSONSerialization.data(withJSONObject: msg) else { return }
        _ = run("return Hermetic.msg64('\(data.base64EncodedString())')")
    }
}

// MARK: - Model (decoding is lenient: Lua encodes empty arrays as {} and numbers as floats)

extension KeyedDecodingContainer {
    func strings(_ k: Key) -> [String] { (try? decode([String].self, forKey: k)) ?? [] }
    func num(_ k: Key, _ d: Double = 0) -> Double { (try? decode(Double.self, forKey: k)) ?? d }
    func str(_ k: Key, _ d: String = "") -> String { (try? decode(String.self, forKey: k)) ?? d }
    func bool(_ k: Key, _ d: Bool = false) -> Bool { (try? decode(Bool.self, forKey: k)) ?? d }
    func list<T: Decodable>(_ k: Key) -> [T] { (try? decode([T].self, forKey: k)) ?? [] }
}

struct Action: Decodable, Identifiable {
    var id, group, name, desc, key, defaultKey: String
    var mods: [String]; var enabled, system: Bool
    enum K: String, CodingKey { case id, group, name, desc, key, defaultKey, mods, enabled, system }
    init(from d: Decoder) throws {
        let c = try d.container(keyedBy: K.self)
        id = c.str(.id); group = c.str(.group); name = c.str(.name); desc = c.str(.desc)
        key = c.str(.key); defaultKey = c.str(.defaultKey); mods = c.strings(.mods)
        enabled = c.bool(.enabled, true); system = c.bool(.system)
    }
}

struct LayoutItem: Decodable, Hashable {
    var app, bundleID, kind: String; var area: [Double]
    enum K: String, CodingKey { case app, bundleID, kind, area }
    init(from d: Decoder) throws {
        let c = try d.container(keyedBy: K.self)
        app = c.str(.app); bundleID = c.str(.bundleID); kind = c.str(.kind, "main")
        area = (try? c.decode([Double].self, forKey: .area)) ?? [0, 0, 1, 1]
    }
}

struct Variant: Decodable, Identifiable, Hashable {
    var id: String; var monitors: [String]; var cols, rows: Double; var items: [LayoutItem]
    enum K: String, CodingKey { case id, monitors, cols, rows, items }
    init(from d: Decoder) throws {
        let c = try d.container(keyedBy: K.self)
        id = c.str(.id); monitors = c.strings(.monitors); cols = c.num(.cols, 8); rows = c.num(.rows, 2); items = c.list(.items)
    }
}

struct Layout: Decodable, Identifiable {
    var id, name, key: String; var mods: [String]
    var enabled, minimizeOthers, system: Bool; var variants: [Variant]
    enum K: String, CodingKey { case id, name, key, mods, enabled, minimizeOthers, system, variants }
    init(from d: Decoder) throws {
        let c = try d.container(keyedBy: K.self)
        id = c.str(.id); name = c.str(.name); key = c.str(.key); mods = c.strings(.mods)
        enabled = c.bool(.enabled, true); minimizeOthers = c.bool(.minimizeOthers, true); system = c.bool(.system)
        variants = c.list(.variants)
    }
    var allMonitors: [String] { variants.flatMap(\.monitors) }
}

struct Screen: Decodable, Identifiable, Hashable {
    var name: String; var cols, rows, gap, w, h: Double; var connected, builtin: Bool
    var id: String { name }
    enum K: String, CodingKey { case name, cols, rows, gap, w, h, connected, builtin }
    init(from d: Decoder) throws {
        let c = try d.container(keyedBy: K.self)
        name = c.str(.name); cols = c.num(.cols, 4); rows = c.num(.rows, 2); gap = c.num(.gap, 16)
        w = c.num(.w, 16); h = c.num(.h, 9); connected = c.bool(.connected, true); builtin = c.bool(.builtin)
    }
}

struct NewWindow: Decodable, Equatable {
    var kind = "app", bundleID = "com.apple.Terminal", appName = "Terminal", command = "", role = "", url = ""
    enum K: String, CodingKey { case kind, bundleID, appName, command, role, url }
    init() {}
    init(from d: Decoder) throws {
        let c = try d.container(keyedBy: K.self)
        kind = c.str(.kind, "app"); bundleID = c.str(.bundleID, "com.apple.Terminal")
        appName = c.str(.appName, "Terminal"); command = c.str(.command); role = c.str(.role); url = c.str(.url)
    }
}

struct Settings: Decodable {
    var animation, swapAnimation, cornerRadius, ghostScale: Double
    var startAtLogin, menuBarIcon, fitMinWidths, dragEnabled: Bool; var dragMods: [String]
    var newWindow = NewWindow()
    enum K: String, CodingKey { case animation, swapAnimation, cornerRadius, ghostScale, startAtLogin, menuBarIcon, fitMinWidths, dragEnabled, dragMods, newWindow }
    init(from d: Decoder) throws {
        let c = try d.container(keyedBy: K.self)
        animation = c.num(.animation, 0.075); swapAnimation = c.num(.swapAnimation, 0.18)
        cornerRadius = c.num(.cornerRadius, 16); ghostScale = c.num(.ghostScale, 0.5)
        startAtLogin = c.bool(.startAtLogin, true); menuBarIcon = c.bool(.menuBarIcon, true)
        fitMinWidths = c.bool(.fitMinWidths, true)
        dragEnabled = c.bool(.dragEnabled, true); dragMods = c.strings(.dragMods)
        newWindow = (try? c.decode(NewWindow.self, forKey: .newWindow)) ?? NewWindow()
    }
}

struct Perms: Decodable { var accessibility = false; var screenRecording = false }

struct EngineState: Decodable {
    var actions: [Action]; var layouts: [Layout]; var screens: [Screen]
    var settings: Settings?; var perms: Perms?; var version, hsVersion: String
    var usage: [String: Double] = [:] // how often each shortcut ran since the engine started (welcome tour)
    enum K: String, CodingKey { case actions, layouts, screens, settings, perms, version, hsVersion, usage }
    init(from d: Decoder) throws {
        let c = try d.container(keyedBy: K.self)
        actions = c.list(.actions); layouts = c.list(.layouts); screens = c.list(.screens)
        settings = try? c.decode(Settings.self, forKey: .settings); perms = try? c.decode(Perms.self, forKey: .perms)
        version = c.str(.version, "1.0"); hsVersion = c.str(.hsVersion)
        usage = (try? c.decode([String: Double].self, forKey: .usage)) ?? [:]
    }
}

@MainActor
final class Store: ObservableObject {
    @Published var state: EngineState?
    @Published var offline = false
    @Published var selectedMonitor: String = ""
    @Published var recording: String? = nil   // action id or "layout:<id>"
    private var timer: Timer?

    init() {
        refresh()
        timer = Timer.scheduledTimer(withTimeInterval: 2, repeats: true) { [weak self] _ in
            Task { @MainActor in if self?.recording == nil { self?.refresh() } }
        }
    }

    func refresh() {
        DispatchQueue.global(qos: .userInitiated).async {
            let s = Engine.state()
            DispatchQueue.main.async {
                if let s { self.state = s; self.offline = false; self.fixMonitor() } else { self.offline = true }
            }
        }
    }

    func send(_ msg: [String: Any], refreshAfter: Bool = true) {
        DispatchQueue.global(qos: .userInitiated).async {
            Engine.send(msg)
            if refreshAfter { DispatchQueue.main.async { self.refresh() } }
        }
    }

    private func fixMonitor() {
        guard let screens = state?.screens, !screens.isEmpty else { return }
        if !screens.contains(where: { $0.name == selectedMonitor }) {
            selectedMonitor = (screens.first { $0.connected && !$0.builtin } ?? screens[0]).name
        }
    }

    var monitor: Screen? { state?.screens.first { $0.name == selectedMonitor } }

    /// How many enabled actions/layouts use the same shortcut.
    var bindingCounts: [String: Int] {
        var c: [String: Int] = [:]
        for a in state?.actions ?? [] where a.enabled && !a.key.isEmpty { c[sig(a.mods, a.key), default: 0] += 1 }
        for l in state?.layouts ?? [] where l.enabled && !l.key.isEmpty { c[sig(l.mods, l.key), default: 0] += 1 }
        return c
    }
}

extension Color { static let hermetic = Color(red: 0.545, green: 0.361, blue: 0.965) } // #8b5cf6

// MARK: - Shortcut helpers

let modOrder = ["ctrl", "alt", "shift", "cmd"]
let modSym = ["ctrl": "⌃", "alt": "⌥", "shift": "⇧", "cmd": "⌘"]
let keySym = ["up": "↑", "down": "↓", "left": "←", "right": "→", "space": "Space", "return": "↩", "tab": "⇥",
              "home": "Home", "end": "End", "pageup": "PgUp", "pagedown": "PgDn"]

func sig(_ mods: [String], _ key: String) -> String { modOrder.filter(mods.contains).joined(separator: "+") + "|" + key }
func shortcutLabel(_ mods: [String], _ key: String) -> String {
    guard !key.isEmpty else { return "" }
    return modOrder.filter(mods.contains).compactMap { modSym[$0] }.joined() + (keySym[key] ?? key.uppercased())
}

/// NSEvent -> Hammerspoon key name.
func hsKey(_ e: NSEvent) -> String? {
    let special: [UInt16: String] = [123: "left", 124: "right", 125: "down", 126: "up", 49: "space", 36: "return",
        48: "tab", 115: "home", 119: "end", 116: "pageup", 121: "pagedown",
        122: "f1", 120: "f2", 99: "f3", 118: "f4", 96: "f5", 97: "f6", 98: "f7", 100: "f8", 101: "f9", 109: "f10", 103: "f11", 111: "f12"]
    if let s = special[e.keyCode] { return s }
    guard let ch = e.characters(byApplyingModifiers: [])?.lowercased(), ch.count == 1 else { return nil }
    return ch
}
func hsMods(_ e: NSEvent) -> [String] {
    var m: [String] = []
    if e.modifierFlags.contains(.control) { m.append("ctrl") }
    if e.modifierFlags.contains(.option) { m.append("alt") }
    if e.modifierFlags.contains(.shift) { m.append("shift") }
    if e.modifierFlags.contains(.command) { m.append("cmd") }
    return m
}

/// A shortcut drawn as separate keycaps, like macOS Keyboard Shortcuts settings.
struct KeyCaps: View {
    let mods: [String]
    let key: String
    var drag = false // modifiers + a drag: shows "+ ✋" instead of a key
    var body: some View {
        HStack(spacing: 3) {
            ForEach(modOrder.filter(mods.contains), id: \.self) { cap(Text(modSym[$0] ?? $0)) }
            if drag {
                Text("+").font(.system(size: 12, weight: .medium)).foregroundStyle(.secondary).padding(.horizontal, 1)
                cap(Text(Image(systemName: "hand.draw")))
            } else {
                cap(Text(keySym[key] ?? key.uppercased()), wide: (keySym[key] ?? key).count > 1)
            }
        }
    }
    private func cap(_ t: Text, wide: Bool = false) -> some View {
        t
            .font(.system(size: 12, weight: .medium))
            .frame(minWidth: 20, minHeight: 20)
            .padding(.horizontal, wide ? 5 : 0)
            .background(RoundedRectangle(cornerRadius: 5, style: .continuous).fill(.quaternary))
            .overlay(RoundedRectangle(cornerRadius: 5, style: .continuous).strokeBorder(.separator, lineWidth: 0.5))
    }
}

/// Click to record. While recording, the engine's hotkeys are off so the keys reach us.
struct ShortcutRecorder: View {
    @EnvironmentObject var store: Store
    let id: String
    let mods: [String]
    let key: String
    let conflict: Bool
    let onSet: ([String]?, String) -> Void
    @State private var monitor: Any?

    var isRecording: Bool { store.recording == id }

    var body: some View {
        Button {
            isRecording ? stop() : start()
        } label: {
            Group {
                if isRecording { Text("Press keys…").foregroundStyle(Color.hermetic) }
                else if key.isEmpty { Text("Not set").foregroundStyle(.secondary) }
                else { KeyCaps(mods: mods, key: key).foregroundStyle(conflict ? Color.red : Color.primary) }
            }
            .font(.system(size: 12, weight: .medium))
            .frame(minWidth: 110, minHeight: 24)
        }
        .buttonStyle(.plain)
        .padding(.horizontal, 6).padding(.vertical, 3)
        .background(RoundedRectangle(cornerRadius: 8, style: .continuous)
            .strokeBorder(isRecording ? Color.hermetic : (conflict ? Color.red.opacity(0.7) : Color.clear), lineWidth: 1.5))
        .contentShape(Rectangle())
        .help(conflict ? "Same shortcut as another action" : "Click to record a new shortcut")
        .onDisappear { if isRecording { stop() } }
    }

    private func start() {
        if store.recording != nil { return }
        store.recording = id
        store.send(["type": "recordStart"], refreshAfter: false)
        monitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { e in
            let m = hsMods(e)
            if e.keyCode == 53 && m.isEmpty { stop(); return nil }                       // Esc: cancel
            if (e.keyCode == 51 || e.keyCode == 117) && m.isEmpty { onSet(nil, ""); stop(); return nil } // Delete: clear
            if let k = hsKey(e) { onSet(m, k); stop() }
            return nil
        }
    }

    private func stop() {
        if let monitor { NSEvent.removeMonitor(monitor) }
        monitor = nil
        store.recording = nil
        store.send(["type": "recordEnd"])
    }
}

/// Click, then hold the modifier keys you want and let go. Esc cancels.
struct ModifierRecorder: View {
    @EnvironmentObject var store: Store
    let mods: [String]
    let onSet: ([String]) -> Void
    @State private var monitor: Any?
    @State private var held: [String] = []
    var isRecording: Bool { store.recording == "dragMods" }

    var body: some View {
        Button { isRecording ? stop() : start() } label: {
            Group {
                if isRecording {
                    if held.isEmpty { Text("Hold keys…").foregroundStyle(Color.hermetic) }
                    else { KeyCaps(mods: held, key: "", drag: true).foregroundStyle(Color.hermetic) }
                } else { KeyCaps(mods: mods, key: "", drag: true) }
            }
            .font(.system(size: 12, weight: .medium))
            .frame(minWidth: 110, minHeight: 24)
        }
        .buttonStyle(.plain)
        .padding(.horizontal, 6).padding(.vertical, 3)
        .background(RoundedRectangle(cornerRadius: 8, style: .continuous)
            .strokeBorder(isRecording ? Color.hermetic : Color.clear, lineWidth: 1.5))
        .contentShape(Rectangle())
        .help("Click, then hold the keys to use while dragging")
        .onDisappear { if isRecording { stop() } }
    }

    private func start() {
        if store.recording != nil { return }
        store.recording = "dragMods"
        held = []
        monitor = NSEvent.addLocalMonitorForEvents(matching: [.flagsChanged, .keyDown]) { e in
            if e.type == .keyDown { if e.keyCode == 53 { stop() }; return nil }
            let now = hsMods(e)
            if now.isEmpty {
                if !held.isEmpty { onSet(held) }
                stop()
            } else if now.count >= held.count { held = now }
            return nil
        }
    }

    private func stop() {
        if let monitor { NSEvent.removeMonitor(monitor) }
        monitor = nil
        held = []
        store.recording = nil
    }
}

// MARK: - Shared views

/// Coloured tile in the app icon's glass style: a deep vertical gradient of the colour, a soft inner
/// shadow and a hairline white rim. Content on top is translucent white.
struct GlassTile: View {
    let color: Color
    let size: CGFloat
    var radius: CGFloat? = nil
    var body: some View {
        let shape = RoundedRectangle(cornerRadius: radius ?? size * 0.26, style: .continuous)
        shape
            .fill(color.shadow(.inner(color: .black.opacity(0.35), radius: size * 0.05, x: -size * 0.02, y: size * 0.03)))
            .overlay(shape.fill(LinearGradient(colors: [.white.opacity(0.08), .black.opacity(0.28)], startPoint: .top, endPoint: .bottom)))
            .overlay(shape.strokeBorder(.white.opacity(0.2), lineWidth: 0.6))
            .frame(width: size > 0 ? size : nil, height: size > 0 ? size : nil)
    }
}

struct IconTile: View {
    let symbol: String
    let color: Color
    var size: CGFloat = 22
    var animate = false
    var body: some View {
        GlassTile(color: color, size: size)
            .overlay {
                Image(systemName: symbol)
                    .font(.system(size: size * 0.54, weight: .semibold))
                    .foregroundStyle(.white.opacity(0.88))
                    .shadow(color: .white.opacity(0.35), radius: 0.5)
                    .symbolEffect(.bounce, value: animate)
            }
    }
}

struct MonitorPicker: View {
    @EnvironmentObject var store: Store
    var body: some View {
        Picker("Monitor", selection: $store.selectedMonitor) {
            ForEach(store.state?.screens ?? []) { s in
                Text(s.connected ? s.name : "\(s.name) (not connected)")
                    .foregroundStyle(s.connected ? .primary : .secondary)
                    .tag(s.name)
            }
        }
        .pickerStyle(.menu)
    }
}

/// The monitor drawn at its real shape, split into the grid.
struct GridPreview: View {
    let w, h: Double
    let cols, rows: Int
    let gap: Double
    @State private var ready = false // no animation while the page loads, only on real changes
    var body: some View {
        GeometryReader { geo in
            let g = max(2, gap * geo.size.width / max(w, 1) * 1.6)
            let cw = (geo.size.width - g * Double(cols + 1)) / Double(cols)
            let ch = (geo.size.height - g * Double(rows + 1)) / Double(rows)
            ZStack(alignment: .topLeading) {
                ForEach(0..<rows, id: \.self) { r in
                    ForEach(0..<cols, id: \.self) { c in
                        RoundedRectangle(cornerRadius: 4, style: .continuous)
                            .fill(Color.hermetic.opacity(0.28))
                            .overlay(Text(cellName(c, r)).font(.system(size: 10, weight: .bold)).foregroundStyle(Color.hermetic))
                            .frame(width: max(cw, 1), height: max(ch, 1))
                            .offset(x: g + Double(c) * (cw + g), y: g + Double(r) * (ch + g))
                    }
                }
            }
            .animation(ready ? .snappy : nil, value: cols)
            .animation(ready ? .snappy : nil, value: rows)
            .transaction { if !ready { $0.disablesAnimations = true } }
        }
        .onAppear { DispatchQueue.main.asyncAfter(deadline: .now() + 0.6) { ready = true } }
        .aspectRatio(w / max(h, 1), contentMode: .fit)
        .background(RoundedRectangle(cornerRadius: 10, style: .continuous).fill(.quaternary.opacity(0.5)))
        .overlay(RoundedRectangle(cornerRadius: 10, style: .continuous).strokeBorder(.separator))
    }
}

func cellName(_ c: Int, _ r: Int) -> String {
    let letters = Array("ABCDEFGHIJKLMNOP")
    return "\(c < letters.count ? String(letters[c]) : "?")\(r + 1)"
}

func appColor(_ name: String) -> Color {
    var h = 0
    for u in name.unicodeScalars { h = (h * 31 + Int(u.value)) % 360 }
    return Color(hue: Double((h + 250) % 360) / 360, saturation: 0.55, brightness: 0.78)
}

/// App icon for a bundle id (cached).
enum AppIcons {
    static var cache: [String: NSImage] = [:]
    static func icon(_ bid: String) -> NSImage? {
        if let i = cache[bid] { return i }
        guard let url = NSWorkspace.shared.urlForApplication(withBundleIdentifier: bid) else { return nil }
        let i = NSWorkspace.shared.icon(forFile: url.path)
        cache[bid] = i
        return i
    }
}

/// Each window slot drawn as a cell at its real size, all in one neutral color, with the app's icon.
struct LayoutPreview: View {
    let layout: Variant
    let w, h: Double
    var compact = false
    var body: some View {
        GeometryReader { geo in
            let cols = max(layout.cols, 1), rows = max(layout.rows, 1)
            let cw = geo.size.width / cols, ch = geo.size.height / rows
            let gap: Double = compact ? 1.5 : 3
            ZStack(alignment: .topLeading) {
                ForEach(0..<Int(cols * rows), id: \.self) { i in
                    RoundedRectangle(cornerRadius: compact ? 2 : 3)
                        .strokeBorder(style: StrokeStyle(lineWidth: 1, dash: [3, 3]))
                        .foregroundStyle(.separator)
                        .frame(width: max(cw - gap * 2, 1), height: max(ch - gap * 2, 1))
                        .offset(x: Double(i % Int(cols)) * cw + gap, y: Double(i / Int(cols)) * ch + gap)
                }
                ForEach(Array(layout.items.enumerated()), id: \.offset) { _, it in
                    let a = it.area.count == 4 ? it.area : [0, 0, 1, 1]
                    let cellW = a[2] * cw - gap * 2, cellH = a[3] * ch - gap * 2
                    RoundedRectangle(cornerRadius: compact ? 3 : 6, style: .continuous)
                        .fill(Color.hermetic.opacity(0.32))
                        .overlay(RoundedRectangle(cornerRadius: compact ? 3 : 6, style: .continuous)
                            .strokeBorder(Color.hermetic.opacity(0.6), lineWidth: 1))
                        .overlay {
                            VStack(spacing: 3) {
                                if let img = AppIcons.icon(it.bundleID) {
                                    Image(nsImage: img).resizable().frame(width: min(compact ? 14 : 28, cellW * 0.6), height: min(compact ? 14 : 28, cellW * 0.6))
                                }
                                if !compact && cellH > 50 && cellW > 44 {
                                    Text(it.app).font(.system(size: 10, weight: .medium)).lineLimit(1).minimumScaleFactor(0.7)
                                        .foregroundStyle(.secondary).padding(.horizontal, 2)
                                }
                            }
                        }
                        .frame(width: max(cellW, 1), height: max(cellH, 1))
                        .offset(x: a[0] * cw + gap, y: a[1] * ch + gap)
                }
            }
        }
        .aspectRatio(w / max(h, 1), contentMode: .fit)
        .padding(compact ? 2 : 4)
        .background(RoundedRectangle(cornerRadius: compact ? 4 : 8, style: .continuous).fill(.quaternary.opacity(0.5)))
    }
}

// MARK: - Animated action icons
// A tiny screen (4 x 2 grid) on the action's colored tile, with the window doing the action.
// Ported from the web panel's SVG animations. Coordinates are in a 40 x 40 box.

struct Track {
    var values: [Double]
    var times: [Double]? = nil   // keyTimes 0...1; nil = evenly spaced
    var discrete = false
    func at(_ t: Double) -> Double {
        let n = values.count
        guard n > 1 else { return values.first ?? 0 }
        if discrete { return values[min(n - 1, Int(t * Double(n)))] }
        let kt = times ?? (0..<n).map { Double($0) / Double(n - 1) }
        for i in 0..<(n - 1) where t >= kt[i] && t <= kt[i + 1] {
            let span = kt[i + 1] - kt[i]
            var f = span > 0 ? (t - kt[i]) / span : 1
            f = f < 0.5 ? 4 * f * f * f : 1 - pow(-2 * f + 2, 3) / 2   // ease in-out
            return values[i] + (values[i + 1] - values[i]) * f
        }
        return values[n - 1]
    }
}

enum Shape { case rect, outline, circle, plus }

struct Part {
    var shape: Shape = .rect
    var x, y, w, h: Double
    var alpha = 1.0
    var tx: Track? = nil, ty: Track? = nil, tw: Track? = nil, th: Track? = nil, ta: Track? = nil
}

struct IconSpec { var dur: Double; var parts: [Part] }

func keys(_ v: [Double], _ k: [Double]) -> Track { Track(values: v, times: k) }
func steps(_ v: [Double]) -> Track { Track(values: v, discrete: true) }

let K3 = [0, 0.33, 0.66, 1.0], KC = [0, 0.35, 0.8, 1.0], KN = [0, 0.3, 0.85, 1.0], KS = [0, 0.2, 0.5, 0.8, 1.0]

let iconSpecs: [String: IconSpec] = [
    "heightUp": IconSpec(dur: 3, parts: [Part(x: 12.6, y: 20.6, w: 6.8, h: 10.8,
        ty: keys([20.6, 8.6, 8.6, 20.6], K3), th: keys([10.8, 22.8, 10.8, 10.8], K3))]),
    "heightDown": IconSpec(dur: 3, parts: [Part(x: 12.6, y: 8.6, w: 6.8, h: 10.8,
        ty: keys([8.6, 8.6, 20.6, 8.6], K3), th: keys([10.8, 22.8, 10.8, 10.8], K3))]),
    "moveRight": IconSpec(dur: 4, parts: [Part(x: 4.6, y: 8.6, w: 6.8, h: 10.8,
        tx: steps([4.6, 12.6, 20.6, 28.6, 4.6, 12.6, 20.6, 28.6]), ty: steps([8.6, 8.6, 8.6, 8.6, 20.6, 20.6, 20.6, 20.6]))]),
    "moveLeft": IconSpec(dur: 4, parts: [Part(x: 28.6, y: 20.6, w: 6.8, h: 10.8,
        tx: steps([28.6, 20.6, 12.6, 4.6, 28.6, 20.6, 12.6, 4.6]), ty: steps([20.6, 20.6, 20.6, 20.6, 8.6, 8.6, 8.6, 8.6]))]),
    "wider": IconSpec(dur: 3.2, parts: [Part(x: 4.6, y: 8.6, w: 6.8, h: 10.8, tw: steps([6.8, 14.8, 22.8, 30.8]))]),
    "narrower": IconSpec(dur: 3.2, parts: [Part(x: 4.6, y: 8.6, w: 30.8, h: 10.8, tw: steps([30.8, 22.8, 14.8, 6.8]))]),
    "centerHalf": IconSpec(dur: 3, parts: [Part(x: 4.6, y: 12, w: 9, h: 12,
        tx: keys([4.6, 12.6, 12.6, 4.6], KC), ty: keys([12, 8.6, 8.6, 12], KC),
        tw: keys([9, 14.8, 14.8, 9], KC), th: keys([12, 22.8, 22.8, 12], KC))]),
    "tileColumns": IconSpec(dur: 3, parts: [
        Part(x: 8, y: 11, w: 14, h: 10, tx: keys([8, 4.6, 4.6, 8], KC), ty: keys([11, 8.6, 8.6, 11], KC),
             tw: keys([14, 9.5, 9.5, 14], KC), th: keys([10, 22.8, 22.8, 10], KC)),
        Part(x: 15, y: 16, w: 14, h: 10, alpha: 0.7, tx: keys([15, 15.3, 15.3, 15], KC), ty: keys([16, 8.6, 8.6, 16], KC),
             tw: keys([14, 9.5, 9.5, 14], KC), th: keys([10, 22.8, 22.8, 10], KC)),
        Part(x: 21, y: 10, w: 13, h: 9, alpha: 0.45, tx: keys([21, 26, 26, 21], KC), ty: keys([10, 8.6, 8.6, 10], KC),
             tw: keys([13, 9.5, 9.5, 13], KC), th: keys([9, 22.8, 22.8, 9], KC)),
    ]),
    "newTerminal": IconSpec(dur: 2.4, parts: [
        Part(x: 4.6, y: 8.6, w: 6.8, h: 10.8, alpha: 0.4),
        Part(x: 12.6, y: 8.6, w: 6.8, h: 10.8, alpha: 0.4),
        Part(x: 24, y: 14, w: 0, h: 0, tx: keys([24, 20.6, 20.6, 20.6], KN), ty: keys([14, 8.6, 8.6, 8.6], KN),
             tw: keys([0, 6.8, 6.8, 6.8], KN), th: keys([0, 10.8, 10.8, 10.8], KN), ta: keys([0, 1, 1, 0], KN)),
    ]),
    "recordWindow": IconSpec(dur: 1.6, parts: [
        Part(x: 8.6, y: 10.6, w: 22.8, h: 18.8, alpha: 0.4),
        Part(shape: .outline, x: 7.4, y: 9.4, w: 25.2, h: 21.2, ta: Track(values: [0.3, 1, 0.3])),
        Part(shape: .circle, x: 27, y: 14.5, w: 2.6, h: 2.6, ta: Track(values: [1, 0.25, 1, 0.25, 1])),
    ]),
    "saveLayout": IconSpec(dur: 2.6, parts: [
        Part(x: 4.6, y: 8.6, w: 14.8, h: 22.8),
        Part(x: 20.6, y: 8.6, w: 14.8, h: 10.8, alpha: 0.7),
        Part(x: 20.6, y: 20.6, w: 14.8, h: 10.8, alpha: 0.45),
        Part(shape: .plus, x: 31, y: 27, w: 6, h: 6, ta: keys([0, 0, 1, 1, 0], [0, 0.35, 0.5, 0.9, 1])),
    ]),
    "dragSwap": IconSpec(dur: 3.2, parts: [
        Part(x: 4.6, y: 8.6, w: 14.8, h: 22.8, alpha: 0.4, tx: keys([4.6, 4.6, 20.6, 20.6, 4.6], KS)),
        Part(x: 20.6, y: 8.6, w: 14.8, h: 22.8, tx: keys([20.6, 20.6, 4.6, 4.6, 20.6], KS)),
    ]),
]

struct AnimatedIcon: View {
    let id: String
    let color: Color
    var size: CGFloat = 32

    var body: some View {
        let spec = iconSpecs[id]
        TimelineView(.animation(minimumInterval: 1 / 30, paused: spec == nil && id != "recordWindow" && id != "screenshotWindow")) { tl in
            Canvas { ctx, sz in
                let k = sz.width / 40
                func r(_ x: Double, _ y: Double, _ w: Double, _ h: Double) -> CGRect { CGRect(x: x * k, y: y * k, width: w * k, height: h * k) }
                let now = tl.date.timeIntervalSinceReferenceDate
                if id == "recordWindow" { // live dot: solid centre, a ring that breathes out
                    let t = now.truncatingRemainder(dividingBy: 1.6) / 1.6
                    ctx.stroke(Path(ellipseIn: r(8, 8, 24, 24)), with: .color(.white.opacity(0.28)), lineWidth: 2 * k)
                    let pr = 7 + 9 * t
                    ctx.stroke(Path(ellipseIn: r(20 - pr, 20 - pr, pr * 2, pr * 2)), with: .color(.white.opacity(0.55 * (1 - t))), lineWidth: 1.4 * k)
                    let dot = Path(ellipseIn: r(13.5, 13.5, 13, 13))
                    ctx.fill(dot, with: .color(.white.opacity(0.92 - 0.25 * abs(sin(t * .pi)))))
                    return
                }
                if id == "screenshotWindow" { // camera: glass body, solid lens, a flash now and then
                    let t = now.truncatingRemainder(dividingBy: 2.2) / 2.2
                    let bump = Path(roundedRect: r(14, 8, 12, 5.5), cornerRadius: 2 * k)
                    let body = Path(roundedRect: r(5, 11.5, 30, 21), cornerRadius: 5 * k)
                    ctx.fill(bump, with: .color(.white.opacity(0.34)))
                    ctx.fill(body, with: .color(.white.opacity(0.3)))
                    ctx.stroke(body, with: .color(.white.opacity(0.6)), lineWidth: 0.6)
                    ctx.fill(Path(ellipseIn: r(13.5, 15.5, 13, 13)), with: .color(.white.opacity(0.95)))
                    ctx.fill(Path(ellipseIn: r(17, 19, 6, 6)), with: .color(.black.opacity(0.18)))
                    let flash = t > 0.62 && t < 0.78 ? sin((t - 0.62) / 0.16 * .pi) : 0
                    if flash > 0 { ctx.fill(Path(roundedRect: r(0, 0, 40, 40), cornerRadius: 9 * k), with: .color(.white.opacity(0.55 * flash))) }
                    return
                }
                // screen frame + grid
                ctx.stroke(Path(roundedRect: r(2.5, 6.5, 35, 27), cornerRadius: 4.5 * k), with: .color(.white.opacity(0.24)), lineWidth: 2 * k)
                var grid = Path()
                for x in [12.0, 20, 28] { grid.move(to: CGPoint(x: x * k, y: 8 * k)); grid.addLine(to: CGPoint(x: x * k, y: 32 * k)) }
                grid.move(to: CGPoint(x: 4 * k, y: 20 * k)); grid.addLine(to: CGPoint(x: 36 * k, y: 20 * k))
                ctx.stroke(grid, with: .color(.white.opacity(0.16)), style: StrokeStyle(lineWidth: 0.6, dash: [1.5 * k, 1.5 * k]))
                guard let spec else { return }
                let t = tl.date.timeIntervalSinceReferenceDate.truncatingRemainder(dividingBy: spec.dur) / spec.dur
                for p in spec.parts {
                    let x = p.tx?.at(t) ?? p.x, y = p.ty?.at(t) ?? p.y
                    let w = p.tw?.at(t) ?? p.w, h = p.th?.at(t) ?? p.h
                    let a = p.alpha * (p.ta?.at(t) ?? 1)
                    switch p.shape {
                    case .rect:
                        let part = Path(roundedRect: r(x, y, w, h), cornerRadius: 2.2 * k)
                        ctx.fill(part, with: .color(.white.opacity(0.34 * a)))
                        ctx.stroke(part, with: .color(.white.opacity(0.6 * a)), lineWidth: 0.6)
                    case .outline:
                        ctx.stroke(Path(roundedRect: r(x, y, w, h), cornerRadius: 2.5 * k), with: .color(.white.opacity(a)), lineWidth: 1.4 * k)
                    case .circle:
                        ctx.fill(Path(ellipseIn: r(x - w, y - h, w * 2, h * 2)), with: .color(Color(red: 1, green: 0.3, blue: 0.3).opacity(a)))
                    case .plus:
                        ctx.fill(Path(ellipseIn: r(x - w, y - h, w * 2, h * 2)), with: .color(Color(red: 0.2, green: 0.8, blue: 0.4).opacity(a)))
                        var pl = Path()
                        pl.move(to: CGPoint(x: x * k, y: (y - 3) * k)); pl.addLine(to: CGPoint(x: x * k, y: (y + 3) * k))
                        pl.move(to: CGPoint(x: (x - 3) * k, y: y * k)); pl.addLine(to: CGPoint(x: (x + 3) * k, y: y * k))
                        ctx.stroke(pl, with: .color(.white.opacity(a)), style: StrokeStyle(lineWidth: 1.6 * k, lineCap: .round))
                    }
                }
            }
        }
        .frame(width: size, height: size)
        .background(GlassTile(color: color, size: size, radius: size * 0.24))
    }
}

// MARK: - Number slider
/// Slider without tick marks plus an editable number field. Rounds to `step`; commits on release or Return.
struct NumberSlider: View {
    @Binding var value: Double
    let range: ClosedRange<Double>
    var step: Double = 1
    var unit: String = ""
    var width: CGFloat = 200
    var stepper = true
    let commit: (Double) -> Void

    private func clean(_ v: Double) -> Double {
        min(range.upperBound, max(range.lowerBound, (v / step).rounded() * step))
    }

    var body: some View {
        HStack(spacing: 8) {
            Slider(value: Binding(get: { value }, set: { value = clean($0) }), in: range) { editing in
                if !editing { commit(value) }
            }
            .frame(width: width)
            TextField("", value: Binding(get: { value }, set: { value = clean($0) }), format: .number.precision(.fractionLength(0)))
                .textFieldStyle(.roundedBorder)
                .multilineTextAlignment(.trailing)
                .monospacedDigit()
                .frame(width: 52)
                .onSubmit { commit(value) }
            if stepper {
                Stepper("", value: Binding(get: { value }, set: { value = clean($0); commit(value) }), in: range, step: step)
                    .labelsHidden()
            }
            Text(unit).foregroundStyle(.secondary).frame(width: 24, alignment: .leading) // always reserved, so rows line up
        }
    }
}

// MARK: - Pages

enum Page: String, CaseIterable, Identifiable {
    case grid = "Grid", windows = "Windows", layouts = "Saved Layouts", permissions = "Permissions", updates = "Updates"
    var id: String { rawValue }
    var symbol: String {
        switch self { case .grid: "square.grid.2x2.fill"; case .layouts: "rectangle.3.group.fill"; case .windows: "macwindow"; case .permissions: "hand.raised.fill"; case .updates: "arrow.down.circle.fill" }
    }
    var color: Color { switch self { case .grid: .hermetic; case .layouts: .blue; case .windows: .gray; case .permissions: .orange; case .updates: .green } }
    var blurb: String {
        switch self {
        case .grid: "Split each monitor into columns and rows. Keyboard moves, New Window and layouts snap to it."
        case .layouts: "Arrange your apps once and bring them back with a shortcut. Layouts only move windows that are already open."
        case .windows: "Shortcuts for moving, resizing, opening and recording windows."
        case .permissions: "Hermetic runs on Hammerspoon. macOS needs to allow Hammerspoon to control and see your windows."
        case .updates: "Keep Hermetic up to date with new features and fixes."
        }
    }
}

struct PageHeader: View {
    let page: Page
    var body: some View {
        Section {
            VStack(spacing: 8) {
                IconTile(symbol: page.symbol, color: page.color, size: 56)
                Text(page.rawValue).font(.title.bold())
                Text(page.blurb).font(.callout).foregroundStyle(.secondary).multilineTextAlignment(.center)
                    .frame(maxWidth: 460)
            }
            .frame(maxWidth: .infinity)
            .padding(.vertical, 10)
        }
    }
}

struct GridPage: View {
    @EnvironmentObject var store: Store
    @State private var gap: Double = 16
    @State private var cols: Double = 4
    @State private var rows: Double = 2
    var body: some View {
        Form {
            PageHeader(page: .grid)
            if let m = store.monitor {
                Section {
                    MonitorPicker()
                    LabeledContent("Resolution", value: m.connected ? "\(Int(m.w)) × \(Int(m.h))" : "Not connected · last seen \(Int(m.w)) × \(Int(m.h))")
                }
                Section {
                    LabeledContent("Columns") {
                        NumberSlider(value: $cols, range: 1...16, stepper: true) { send(m, "cols", $0) }
                    }
                    LabeledContent("Rows") {
                        NumberSlider(value: $rows, range: 1...6, stepper: true) { send(m, "rows", $0) }
                    }
                    LabeledContent("Padding") {
                        NumberSlider(value: $gap, range: 0...64, unit: "px", stepper: true) { send(m, "gap", $0) }
                    }
                    GridPreview(w: m.w, h: m.h, cols: Int(cols), rows: Int(rows), gap: gap)
                        .frame(maxWidth: .infinity)
                        .saturation(m.connected ? 1 : 0)
                        .opacity(m.connected ? 1 : 0.55)
                        .padding(.vertical, 6)
                } footer: {
                    HStack {
                        Text("Each monitor keeps its own columns, rows and padding.")
                        Spacer()
                        if !m.connected {
                            Button("Forget this monitor") { store.send(["type": "forgetMonitor", "name": m.name]) }
                        }
                    }
                }
                .onAppear { sync(m) }
                .onChange(of: store.selectedMonitor) { if let m = store.monitor { sync(m) } }
            }
        }
        .formStyle(.grouped)
    }

    private func sync(_ m: Screen) { gap = m.gap; cols = m.cols; rows = m.rows }
    private func send(_ m: Screen, _ field: String, _ v: Double) {
        store.send(["type": "monitor", "name": m.name, "field": field, "value": v])
    }
}

@MainActor func previewScreen(_ store: Store, _ monitors: [String]) -> Screen? {
    let screens = store.state?.screens ?? []
    for n in monitors where n != "all" { if let s = screens.first(where: { $0.name == n }) { return s } }
    return screens.first { $0.connected && !$0.builtin } ?? screens.first
}

func displaysLabel(_ monitors: [String]) -> String {
    monitors.contains("all") ? "All Displays" : monitors.joined(separator: ", ")
}

/// The variation to preview: the one for a connected external monitor, else the first.
@MainActor func mainVariant(_ store: Store, _ L: Layout) -> Variant? {
    let screens = store.state?.screens ?? []
    return L.variants.first { v in v.monitors.contains { m in screens.contains { $0.name == m && $0.connected } } }
        ?? L.variants.first
}

struct LayoutsPage: View {
    @EnvironmentObject var store: Store
    @State private var path: [String] = []

    var body: some View {
        NavigationStack(path: $path) {
            Form {
                PageHeader(page: .layouts)
                Section {
                    LabeledContent {
                        Menu("Save Current Windows…") {
                            ForEach((store.state?.screens ?? []).filter(\.connected)) { s in
                                Button("Windows on \(s.name)") { store.send(["type": "layoutCapture", "monitor": s.name]) }
                            }
                        }
                        .fixedSize()
                    } label: {
                        Text("New Layout")
                        Text(saveHint).font(.caption)
                    }
                }
                Section("Layouts") {
                    let all = store.state?.layouts ?? []
                    if all.isEmpty {
                        VStack(alignment: .leading, spacing: 4) {
                            Text("No saved layouts yet.")
                            Text("Some ideas: chat on the left, browser in the middle, terminals stacked on the right. One terminal per column for a wall of agents. Editor wide on the left, docs and preview on the right.")
                                .font(.caption).foregroundStyle(.secondary)
                        }
                    }
                    ForEach(all) { L in LayoutRow(layout: L) { path.append(L.id) } }
                }
            }
            .formStyle(.grouped)
            .navigationDestination(for: String.self) { id in
                if let L = store.state?.layouts.first(where: { $0.id == id }) {
                    LayoutEditor(layout: L) { if !path.isEmpty { path.removeLast() } }
                } else {
                    ContentUnavailableView("Layout not found", systemImage: "rectangle.3.group")
                }
            }
        }
    }

    var saveHint: String {
        if let a = store.state?.actions.first(where: { $0.id == "saveLayout" }), a.enabled, !a.key.isEmpty {
            return "Arrange your windows, then save them. Or press \(shortcutLabel(a.mods, a.key)) anywhere."
        }
        return "Arrange your windows on a monitor, then save them."
    }
}

struct LayoutRow: View {
    @EnvironmentObject var store: Store
    let layout: Layout
    let edit: () -> Void
    @State private var confirmDelete = false

    var body: some View {
        let v = mainVariant(store, layout)
        let mon = v.flatMap { previewScreen(store, $0.monitors) }
        HStack(spacing: 12) {
            if let v {
                LayoutPreview(layout: v, w: mon?.w ?? 16, h: mon?.h ?? 10, compact: true).frame(width: 92, height: 46)
            }
            VStack(alignment: .leading, spacing: 2) {
                Text(layout.name)
                Text(layout.variants.count > 1
                     ? "\(layout.variants.count) variations · " + displaysLabel(layout.allMonitors)
                     : displaysLabel(layout.allMonitors))
                    .font(.caption).foregroundStyle(.secondary).lineLimit(1)
            }
            Spacer()
            if layout.key.isEmpty { Text("No shortcut").font(.caption).foregroundStyle(.tertiary) }
            else { KeyCaps(mods: layout.mods, key: layout.key) }
            Menu {
                Button("Edit…", action: edit)
                Button("Apply Now") { store.send(["type": "layoutApply", "id": layout.id], refreshAfter: false) }
                Divider()
                Button("Delete…", role: .destructive) { confirmDelete = true }
            } label: { Image(systemName: "ellipsis.circle") }
            .menuStyle(.borderlessButton)
            .menuIndicator(.hidden)
            .fixedSize()
        }
        .contentShape(Rectangle())
        .onTapGesture(count: 2, perform: edit)
        .trackpadSwipe(width: 150) { close in
            SwipeButton(title: "Edit", symbol: "pencil", color: .hermetic) { close(); edit() }
            SwipeButton(title: "Delete", symbol: "trash", color: .red) { close(); confirmDelete = true }
        }
        .confirmationDialog("Delete “\(layout.name)”?", isPresented: $confirmDelete) {
            Button("Delete", role: .destructive) { store.send(["type": "layoutDelete", "id": layout.id]) }
        } message: { Text("All its variations and its shortcut go away. This can't be undone.") }
    }
}

// MARK: - Trackpad swipe actions
/// Two-finger swipe left on a row slides it over to show actions on the right, like Mail.
/// Swipe right, click the row or move away to close.
struct SwipeButton: View {
    let title: String, symbol: String, color: Color
    let action: () -> Void
    var body: some View {
        Button(action: action) {
            VStack(spacing: 3) {
                Image(systemName: symbol).font(.system(size: 13, weight: .semibold))
                Text(title).font(.caption2.weight(.semibold))
            }
            .foregroundStyle(.white.opacity(0.92))
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .background(GlassTile(color: color, size: 0, radius: 8))
        }
        .buttonStyle(.plain)
    }
}

struct TrackpadSwipe<Actions: View>: ViewModifier {
    let width: CGFloat
    @ViewBuilder let actions: (@escaping () -> Void) -> Actions
    @State private var offset: CGFloat = 0
    @State private var start: CGFloat = 0
    @State private var hovering = false
    @State private var dragging = false
    @State private var monitor: Any?

    func body(content: Content) -> some View {
        content
            .offset(x: offset)
            .overlay(alignment: .trailing) {
                HStack(spacing: 6) { actions { close() } }
                    .padding(.vertical, 2)
                    .frame(width: width - 8)
                    .offset(x: width + offset)
                    .opacity(offset < -4 ? 1 : 0)
            }
            .clipped()
            .simultaneousGesture(TapGesture().onEnded { if offset != 0 { close() } })
            .onHover { h in hovering = h; if h { install() } else if !dragging { close(); remove() } }
            .onDisappear { remove() }
    }

    func close() { withAnimation(.snappy) { offset = 0 } }

    func install() {
        guard monitor == nil else { return }
        monitor = NSEvent.addLocalMonitorForEvents(matching: .scrollWheel) { e in
            if e.momentumPhase != [] { return dragging ? nil : e }
            if e.phase == .began {
                dragging = hovering && abs(e.scrollingDeltaX) > abs(e.scrollingDeltaY)
                start = offset
                return dragging ? nil : e
            }
            guard dragging else { return e }
            if e.phase == .changed {
                let dx = e.isDirectionInvertedFromDevice ? e.scrollingDeltaX : -e.scrollingDeltaX
                offset = min(0, max(-width * 1.2, offset + dx))
            } else if e.phase == .ended || e.phase == .cancelled {
                dragging = false
                withAnimation(.snappy) { offset = offset < -width * 0.4 ? -width : 0 }
                if !hovering { remove() }
            }
            return nil
        }
    }

    func remove() { if let m = monitor { NSEvent.removeMonitor(m); monitor = nil } }
}

extension View {
    func trackpadSwipe<A: View>(width: CGFloat, @ViewBuilder actions: @escaping (@escaping () -> Void) -> A) -> some View {
        modifier(TrackpadSwipe(width: width, actions: actions))
    }
}

/// Edits a copy of the layout; nothing is saved until Apply Changes.
struct LayoutEditor: View {
    @EnvironmentObject var store: Store
    let layout: Layout
    let back: () -> Void

    @State private var name = ""
    @State private var mods: [String] = []
    @State private var key = ""
    @State private var minimize = true
    @State private var variantMonitors: [String: [String]] = [:]   // variation id -> displays
    @State private var removed: Set<String> = []
    @State private var loaded = false
    @State private var askLeave = false
    @State private var confirmDelete = false

    var kept: [Variant] { layout.variants.filter { !removed.contains($0.id) } }

    var dirty: Bool {
        guard loaded else { return false }
        if name != layout.name || mods != layout.mods || key != layout.key || minimize != layout.minimizeOthers || !removed.isEmpty { return true }
        return layout.variants.contains { Set(variantMonitors[$0.id] ?? $0.monitors) != Set($0.monitors) }
    }

    /// Two variations can't claim the same display.
    var overlap: String? {
        var seen: [String: Int] = [:]
        for v in kept { for m in variantMonitors[v.id] ?? v.monitors { seen[m, default: 0] += 1 } }
        if let m = seen.first(where: { $0.value > 1 })?.key { return m == "all" ? "All Displays" : m }
        return nil
    }

    var body: some View {
        let conflict = !key.isEmpty && conflicts(mods, key)
        Form {
            Section {
                TextField("Name", text: $name)
                LabeledContent {
                    ShortcutRecorder(id: "edit:" + layout.id, mods: mods, key: key, conflict: conflict) { m, k in
                        if let m { mods = m }
                        key = k
                    }
                } label: {
                    Text("Shortcut")
                    if conflict { Text("Same shortcut as another action.").foregroundStyle(.red) }
                    else { Text("One shortcut for every variation. It uses the one for the screen you're on.") }
                }
                Toggle("Minimise other windows", isOn: $minimize)
            }
            ForEach(Array(kept.enumerated()), id: \.element.id) { i, v in
                let mons = variantMonitors[v.id] ?? v.monitors
                let screen = previewScreen(store, mons)
                Section {
                    LayoutPreview(layout: v, w: screen?.w ?? 16, h: screen?.h ?? 10)
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 4)
                    DisplaysPicker(monitors: Binding(get: { mons }, set: { variantMonitors[v.id] = $0 }))
                    if kept.count > 1 {
                        Button("Remove This Variation", role: .destructive) { removed.insert(v.id) }
                    }
                } header: {
                    Text(kept.count > 1 ? "Variation \(i + 1) · \(Int(v.cols)) × \(Int(v.rows))" : "Layout · \(Int(v.cols)) × \(Int(v.rows))")
                } footer: {
                    if i == kept.count - 1 {
                        Text("To add a variation for another monitor, arrange your windows there and use Save New Layout, then pick “Variation of \(layout.name)”.")
                    }
                }
            }
            Section {
                if let o = overlap {
                    Label("Two variations use \(o). Each display can only have one.", systemImage: "exclamationmark.triangle.fill")
                        .foregroundStyle(.orange)
                }
                HStack {
                    Button("Delete Layout…", role: .destructive) { confirmDelete = true }
                    Spacer()
                    Button("Apply Now") { store.send(["type": "layoutApply", "id": layout.id], refreshAfter: false) }
                        .disabled(dirty)
                        .help(dirty ? "Apply your changes first" : "Arrange the windows with this layout")
                    Button("Apply Changes") { applyChanges() }
                        .buttonStyle(.borderedProminent)
                        .disabled(!dirty || overlap != nil)
                        .keyboardShortcut(.defaultAction)
                }
            }
        }
        .formStyle(.grouped)
        .navigationTitle(name.isEmpty ? layout.name : name)
        .navigationBarBackButtonHidden(true)
        .toolbar {
            ToolbarItem(placement: .navigation) {
                Button { dirty ? (askLeave = true) : back() } label: { Label("Saved Layouts", systemImage: "chevron.left") }
                    .help("Back to Saved Layouts")
            }
        }
        .onAppear {
            guard !loaded else { return }
            name = layout.name; mods = layout.mods; key = layout.key; minimize = layout.minimizeOthers
            loaded = true
        }
        .alert("Apply your changes?", isPresented: $askLeave) {
            if overlap == nil { Button("Apply Changes") { applyChanges(); back() } }
            Button("Discard Changes", role: .destructive) { back() }
            Button("Keep Editing", role: .cancel) {}
        } message: {
            Text("You changed “\(layout.name)” but didn't apply it yet.")
        }
        .confirmationDialog("Delete “\(layout.name)”?", isPresented: $confirmDelete) {
            Button("Delete", role: .destructive) { store.send(["type": "layoutDelete", "id": layout.id]); back() }
        } message: { Text("All its variations and its shortcut go away.") }
    }

    private func conflicts(_ m: [String], _ k: String) -> Bool {
        let me = sig(m, k)
        if (store.state?.actions ?? []).contains(where: { $0.enabled && sig($0.mods, $0.key) == me }) { return true }
        return (store.state?.layouts ?? []).contains { $0.id != layout.id && !$0.key.isEmpty && sig($0.mods, $0.key) == me }
    }

    private func applyChanges() {
        let vs: [[String: Any]] = kept.map { ["id": $0.id, "monitors": variantMonitors[$0.id] ?? $0.monitors] }
        store.send(["type": "layoutUpdate", "id": layout.id, "name": name.isEmpty ? layout.name : name,
                    "mods": mods, "key": key, "minimizeOthers": minimize, "variants": vs])
        removed = []
        variantMonitors = [:]
    }
}

struct DisplaysPicker: View {
    @EnvironmentObject var store: Store
    @Binding var monitors: [String]
    var body: some View {
        let isAll = monitors.contains("all")
        let screens = store.state?.screens ?? []
        let extra = monitors.filter { n in n != "all" && !screens.contains { $0.name == n } }
        LabeledContent("Displays") {
            VStack(alignment: .leading, spacing: 4) {
                Toggle("All Displays", isOn: Binding(get: { isAll }, set: { on in
                    monitors = on ? ["all"] : [screens.first { $0.connected && !$0.builtin }?.name ?? screens.first?.name ?? "all"]
                }))
                ForEach(screens.map { ($0.name, $0.connected) } + extra.map { ($0, false) }, id: \.0) { n, connected in
                    Toggle(isOn: Binding(
                        get: { isAll || monitors.contains(n) },
                        set: { on in
                            let cur = monitors.filter { $0 != "all" }
                            let next = on ? cur + [n] : cur.filter { $0 != n }
                            monitors = next.isEmpty ? ["all"] : next
                        })) {
                        HStack(spacing: 4) {
                            Text(n)
                            if !connected { Text("Not connected").font(.caption).foregroundStyle(.tertiary) }
                        }
                        .foregroundStyle(connected ? .primary : .secondary)
                    }
                    .disabled(isAll)
                    .opacity(connected ? 1 : 0.6)
                }
            }
            .toggleStyle(.checkbox)
        }
    }
}

/// What ⌃⌥⌘N opens: an app's new window, or a command run in a new Terminal window.
/// What ⌃⌥⌘N opens, on the Windows page: Browser, Note, Email or Terminal, which app, and the optional
/// URL (browser) or command (terminal). Same choices as the welcome tour.
struct NewWindowOptions: View {
    @EnvironmentObject var store: Store
    @State private var command = ""
    @State private var url = ""
    var body: some View {
        let nw = store.state?.settings?.newWindow ?? NewWindow()
        let role = WindowRole.current(nw)
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                Text("Opens").foregroundStyle(.secondary)
                Spacer()
                Picker("", selection: Binding(get: { role }, set: { r in
                    if r == .other {
                        if let a = pickOtherApp() { store.sendNewWindow(role: .other, app: a, command: command, url: url) }
                    } else {
                        store.sendNewWindow(role: r, app: r.defaultApp, command: command, url: url)
                    }
                })) {
                    ForEach(WindowRole.allCases) { Text($0.title).tag($0) }
                }
                .pickerStyle(.segmented).labelsHidden().fixedSize()
            }
            HStack {
                Text("App").foregroundStyle(.secondary)
                Spacer()
                if let img = AppIcons.icon(nw.bundleID) { Image(nsImage: img).resizable().frame(width: 18, height: 18) }
                if role == .other {
                    Text(nw.appName)
                    Button("Choose…") {
                        if let a = pickOtherApp() { store.sendNewWindow(role: .other, app: a, command: command, url: url) }
                    }
                } else {
                Menu(nw.appName) {
                    ForEach(role.installed, id: \.self) { a in
                        Button(a.name) { store.sendNewWindow(role: role, app: a, command: command, url: url) }
                    }
                    Divider()
                    Button("Other App…") {
                        if let a = pickOtherApp() { store.sendNewWindow(role: role, app: a, command: command, url: url) }
                    }
                }
                .fixedSize()
                }
            }
            if role == .browser {
                HStack {
                    Text("URL").foregroundStyle(.secondary)
                    Spacer()
                    TextField("", text: $url, prompt: Text("Optional"))
                        .labelsHidden().textFieldStyle(.roundedBorder).frame(width: 240)
                        .onChange(of: url) { _, v in store.sendNewWindow(role: role, app: role.app(nw), command: command, url: v) }
                }
            }
            if role == .terminal {
                HStack {
                    Text("Command").foregroundStyle(.secondary)
                    Spacer()
                    TextField("", text: $command, prompt: Text("Optional"))
                        .labelsHidden().textFieldStyle(.roundedBorder).font(.system(.body, design: .monospaced)).frame(width: 240)
                        .onChange(of: command) { _, v in store.sendNewWindow(role: role, app: role.app(nw), command: v, url: url) }
                }
            }
            Text(role.hint).font(.caption).foregroundStyle(.secondary)
        }
        .padding(.leading, 46)
        .onAppear { command = nw.command; url = nw.url }
    }
}

struct ActionRow: View {
    @EnvironmentObject var store: Store
    let action: Action
    let counts: [String: Int]
    @State private var hover = false

    static let symbols: [String: (String, Color)] = [
        "heightUp": ("rectangle.tophalf.inset.filled", .hermetic),
        "heightDown": ("rectangle.bottomhalf.inset.filled", .hermetic),
        "moveLeft": ("arrow.left.square.fill", .indigo),
        "moveRight": ("arrow.right.square.fill", .indigo),
        "wider": ("arrow.left.and.right.square.fill", .blue),
        "narrower": ("arrow.right.and.line.vertical.and.arrow.left", .blue),
        "centerHalf": ("rectangle.center.inset.filled", .teal),
        "newTerminal": ("terminal.fill", .gray),
        "recordWindow": ("record.circle", .red),
        "screenshotWindow": ("camera.viewfinder", .orange),
        "saveLayout": ("rectangle.3.group.fill", .green),
    ]

    var body: some View {
        let conflict = action.enabled && !action.key.isEmpty && (counts[sig(action.mods, action.key)] ?? 0) > 1
        let isDefault = action.key == action.defaultKey && modOrder.filter(action.mods.contains) == ["ctrl", "alt", "cmd"]
        let (sym, color) = Self.symbols[action.id] ?? ("macwindow", .gray)
        HStack(spacing: 12) {
            AnimatedIcon(id: action.id, color: color, size: 34)
            VStack(alignment: .leading, spacing: 2) {
                Text(action.name)
                Text(action.desc).font(.caption).foregroundStyle(.secondary)
                if conflict { Text("Same shortcut as another action. Only one of them will run.").font(.caption).foregroundStyle(.red) }
                else if action.system { Text("macOS also uses this shortcut.").font(.caption).foregroundStyle(.orange) }
            }
            .opacity(action.enabled ? 1 : 0.5)
            Spacer()
            if !isDefault {
                Button { store.send(["type": "resetKey", "id": action.id]) } label: { Image(systemName: "arrow.uturn.backward") }
                    .buttonStyle(.borderless).help("Back to default")
            }
            ShortcutRecorder(id: action.id, mods: action.mods, key: action.key, conflict: conflict) { m, k in
                var msg: [String: Any] = ["type": "setKey", "id": action.id, "key": k]
                if let m { msg["mods"] = m }
                store.send(msg)
            }
            .disabled(!action.enabled)
            Toggle("", isOn: Binding(get: { action.enabled }, set: { store.send(["type": "setKey", "id": action.id, "enabled": $0]) }))
                .toggleStyle(.switch).labelsHidden().controlSize(.small)
        }
        .contentShape(Rectangle())
        .onHover { hover = $0 }
    }
}

struct WindowsPage: View {
    @EnvironmentObject var store: Store
    @State private var anim = 75.0
    @State private var swap = 180.0
    @State private var corners = 16.0
    @State private var ghost = 50.0
    @State private var hoverDrag = false

    var body: some View {
        let actions = store.state?.actions ?? []
        let groups = actions.reduce(into: [String]()) { if !$0.contains($1.group) { $0.append($1.group) } }
        let counts = store.bindingCounts
        Form {
            PageHeader(page: .windows)
            ForEach(groups, id: \.self) { g in
                Section(g) {
                    ForEach(actions.filter { $0.group == g }) { a in
                        ActionRow(action: a, counts: counts)
                        if a.id == "newTerminal" { NewWindowOptions() }
                    }
                }
            }
            if let s = store.state?.settings {
                Section {
                    HStack(spacing: 12) {
                        AnimatedIcon(id: "dragSwap", color: .orange, size: 34)
                        VStack(alignment: .leading, spacing: 2) {
                            Text("Drag to swap")
                            Text("Hold these keys and drag a window onto another. They swap position and size.")
                                .font(.caption).foregroundStyle(.secondary)
                        }
                        Spacer()
                        ModifierRecorder(mods: s.dragMods) { store.send(["type": "setting", "name": "dragMods", "value": $0]) }
                            .disabled(!s.dragEnabled)
                        Toggle("", isOn: Binding(get: { s.dragEnabled }, set: { store.send(["type": "setting", "name": "dragEnabled", "value": $0]) }))
                            .toggleStyle(.switch).labelsHidden().controlSize(.small)
                    }
                    .onHover { hoverDrag = $0 }
                } header: { Text("Mouse") }

                Section("Columns") {
                    Toggle(isOn: Binding(get: { s.fitMinWidths }, set: { store.send(["type": "setting", "name": "fitMinWidths", "value": $0]) })) {
                        Text("Make room for wide windows")
                        Text("When a window can't get as narrow as its column, that column widens to fit it and the other columns share what's left.")
                    }
                }

                Section("Look and Feel") {
                    slider("Move speed", "Animation for keyboard moves. 0 turns it off.", $anim, 0...500, 5, "ms", "animation", 1000)
                    slider("Swap speed", "Animation for drag to swap.", $swap, 0...600, 10, "ms", "swapAnimation", 1000)
                    slider("Window corners", "Matches the outline and drag preview to macOS window corners.", $corners, 0...40, 1, "px", "cornerRadius", 1)
                    slider("Drag preview size", "Size of the window picture while dragging.", $ghost, 20...100, 5, "%", "ghostScale", 100)
                    Toggle("Open at login", isOn: Binding(get: { s.startAtLogin }, set: { store.send(["type": "setting", "name": "startAtLogin", "value": $0]) }))
                    Toggle(isOn: Binding(get: { s.menuBarIcon }, set: { store.send(["type": "setting", "name": "menuBarIcon", "value": $0]) })) {
                        Text("Menu bar icon")
                        Text("Quick access to settings, recording and layouts.")
                    }
                }
                .onAppear {
                    anim = s.animation * 1000; swap = s.swapAnimation * 1000; corners = s.cornerRadius; ghost = s.ghostScale * 100
                }

                Section("Settings File") {
                    LabeledContent {
                        HStack {
                            Button("Import…") { importSettings() }
                            Button("Export…") { exportSettings() }
                        }
                    } label: {
                        Text("Back up or move your settings")
                        Text("Shortcuts, layouts, grids and look and feel in one JSON file. Importing replaces what you have now.")
                    }
                }
            }
        }
        .formStyle(.grouped)
    }

    private func exportSettings() {
        let panel = NSSavePanel()
        panel.allowedContentTypes = [.json]
        panel.nameFieldStringValue = "hermetic-settings-\(Date().formatted(.iso8601.year().month().day())).json"
        guard panel.runModal() == .OK, let url = panel.url else { return }
        store.send(["type": "exportSettings", "path": url.path], refreshAfter: false)
    }

    private func importSettings() {
        let panel = NSOpenPanel()
        panel.allowedContentTypes = [.json]
        panel.allowsMultipleSelection = false
        guard panel.runModal() == .OK, let url = panel.url else { return }
        let alert = NSAlert()
        alert.messageText = "Replace your settings with \(url.lastPathComponent)?"
        alert.informativeText = "Your shortcuts, layouts and grids will be replaced. Export first if you want to keep them."
        alert.addButton(withTitle: "Import")
        alert.addButton(withTitle: "Cancel")
        guard alert.runModal() == .alertFirstButtonReturn else { return }
        store.send(["type": "importSettings", "path": url.path])
        DispatchQueue.main.asyncAfter(deadline: .now() + 2.5) { store.refresh() } // the engine reloads
    }

    private func slider(_ title: String, _ desc: String, _ v: Binding<Double>, _ range: ClosedRange<Double>, _ step: Double,
                        _ unit: String, _ name: String, _ scale: Double) -> some View {
        LabeledContent {
            NumberSlider(value: v, range: range, step: step, unit: unit) { val in
                store.send(["type": "setting", "name": name, "value": val / scale])
            }
        } label: {
            Text(title)
            Text(desc)
        }
    }
}

struct PermissionsPage: View {
    @EnvironmentObject var store: Store
    var body: some View {
        let p = store.state?.perms ?? Perms()
        Form {
            PageHeader(page: .permissions)
            Section {
                row("Accessibility", "Needed to move and resize windows, and for every shortcut.",
                    "accessibility", "figure.wave.circle.fill", .blue, p.accessibility)
                row("Screen Recording", "Needed for the window picture while dragging and for recording a window.",
                    "screenRecording", "record.circle.fill", .red, p.screenRecording)
            } footer: {
                Text("Turn on Hammerspoon in the list that opens. If macOS asks, quit and reopen Hammerspoon. This page updates by itself.")
            }
        }
        .formStyle(.grouped)
    }

    private func row(_ title: String, _ desc: String, _ which: String, _ sym: String, _ color: Color, _ ok: Bool) -> some View {
        HStack(spacing: 12) {
            IconTile(symbol: sym, color: color, size: 28)
            VStack(alignment: .leading, spacing: 2) {
                Text(title)
                Text(desc).font(.caption).foregroundStyle(.secondary)
            }
            Spacer()
            if ok {
                Label("Allowed", systemImage: "checkmark.circle.fill")
                    .labelStyle(.titleAndIcon).foregroundStyle(.green).font(.callout.weight(.medium))
            } else {
                Button("Open Permissions…") { store.send(["type": "perm", "which": which], refreshAfter: false) }
                    .buttonStyle(.borderedProminent)
            }
        }
        .padding(.vertical, 2)
    }
}

struct UpdatesPage: View {
    @EnvironmentObject var store: Store
    @AppStorage("autoCheck") private var autoCheck = true
    @AppStorage("lastChecked") private var lastChecked: Double = 0
    @State private var checking = false
    @State private var latest: String? = nil
    @State private var failed = false

    private static let releases = URL(string: "https://github.com/pjbacelar/hermetic/releases/latest")!
    private static let api = URL(string: "https://api.github.com/repos/pjbacelar/hermetic/releases/latest")!
    private var current: String { Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "1.0" }
    private var newer: Bool { latest.map { $0.compare(current, options: .numeric) == .orderedDescending } ?? false }

    private let notes: [(String, String, [String])] = [
        ("1.2", "15 Dec 2026", ["Welcome tour: allow, pick what ⌃⌥⌘N opens, open a window, move it, save a layout",
                                "⌃⌥⌘N opens a Browser (optional URL), Note, Email, Terminal (optional command) or any other app",
                                "Hermetic's own windows stay out of empty cells, layouts and minimizing"]),
        ("1.1", "15 Dec 2026", ["Make room for wide windows: columns widen for windows that can't get as narrow as a column",
                                "Export and import your settings as a JSON file", "No built-in layouts: save your own",
                                "Ready-built app on GitHub Releases, Apple silicon and Intel", "Check for updates looks at GitHub Releases"]),
        ("1.0", "16 Nov 2026", ["Native settings app", "Saved layouts per display", "Record a window", "Drag to swap with live preview"]),
    ]

    private var status: String {
        if checking { return "Checking for updates…" }
        if failed { return "Couldn't reach GitHub. Try again later." }
        if newer, let latest { return "Version \(latest) is available." }
        if latest != nil { return "Hermetic is up to date." }
        return "Version \(current)"
    }

    private func check() {
        checking = true
        var req = URLRequest(url: Self.api, timeoutInterval: 15)
        req.setValue("application/vnd.github+json", forHTTPHeaderField: "Accept")
        let current = current
        URLSession.shared.dataTask(with: req) { data, resp, _ in
            let json = data.flatMap { try? JSONSerialization.jsonObject(with: $0) as? [String: Any] }
            var tag = (json?["tag_name"] as? String).map { $0.hasPrefix("v") ? String($0.dropFirst()) : $0 }
            if tag == nil, (resp as? HTTPURLResponse)?.statusCode == 404 { tag = current } // no releases yet
            DispatchQueue.main.async {
                checking = false
                failed = tag == nil
                if let tag { latest = tag; lastChecked = Date().timeIntervalSince1970 }
            }
        }.resume()
    }

    var body: some View {
        Form {
            PageHeader(page: .updates)
            Section {
                HStack(spacing: 12) {
                    Image(nsImage: NSApp.applicationIconImage).resizable().frame(width: 40, height: 40)
                    VStack(alignment: .leading, spacing: 2) {
                        Text("Hermetic \(current)").font(.headline)
                        Text(status).foregroundStyle(.secondary)
                    }
                    Spacer()
                    if checking { ProgressView().controlSize(.small) }
                    if newer {
                        Button("Download") { NSWorkspace.shared.open(Self.releases) }.buttonStyle(.borderedProminent)
                    } else {
                        Button("Check for Updates") { check() }.disabled(checking)
                    }
                }
                LabeledContent("Last checked", value: lastChecked == 0 ? "Never"
                    : Date(timeIntervalSince1970: lastChecked).formatted(date: .abbreviated, time: .shortened))
                LabeledContent("Engine", value: "Hammerspoon \(store.state?.hsVersion ?? "")")
            }
            Section {
                Toggle(isOn: $autoCheck) {
                    Text("Check for updates automatically")
                    Text("Once a day, when this page opens. Updates are downloads from GitHub Releases.")
                }
            }
            Section("What's New") {
                ForEach(notes, id: \.0) { v, date, items in
                    VStack(alignment: .leading, spacing: 4) {
                        HStack { Text("Version \(v)").font(.headline); Spacer(); Text(date).foregroundStyle(.secondary) }
                        ForEach(items, id: \.self) { Text("• \($0)").foregroundStyle(.secondary) }
                    }
                    .padding(.vertical, 2)
                }
            }
            Section {
                Text(LocalizedStringKey("Powered by [Hammerspoon](https://www.hammerspoon.org) \(store.state?.hsVersion ?? ""), MIT License, Copyright (c) 2014-2025 Hammerspoon contributors. [Licenses](\(Bundle.main.resourceURL!.appendingPathComponent("Licenses").absoluteString))"))
                    .font(.caption).foregroundStyle(.secondary).tint(.secondary)
                    .frame(maxWidth: .infinity, alignment: .center)
            }
        }
        .formStyle(.grouped)
        .onAppear { if autoCheck && Date().timeIntervalSince1970 - lastChecked > 86_400 { check() } }
    }
}

// MARK: - Window

struct SidebarHeader: View {
    let version: String
    var body: some View {
        HStack(spacing: 10) {
            Image(nsImage: NSApp.applicationIconImage).resizable().frame(width: 38, height: 38)
            VStack(alignment: .leading, spacing: 0) {
                Text("Hermetic").font(.headline)
                Text("Version \(version)").font(.caption).foregroundStyle(.secondary)
            }
        }
        .padding(.vertical, 6)
    }
}

struct ContentView: View {
    @EnvironmentObject var store: Store
    @State private var page: Page? = .grid
    @State private var columns: NavigationSplitViewVisibility = .all
    @State private var showPermAlert = false
    @State private var alerted = false

    var body: some View {
        NavigationSplitView(columnVisibility: $columns) {
            List(selection: $page) {
                SidebarHeader(version: store.state?.version ?? "1.0")
                    .selectionDisabled()
                Section {
                    ForEach(Page.allCases) { p in
                        HStack {
                            Label { Text(p.rawValue) } icon: { IconTile(symbol: p.symbol, color: p.color) }
                            if p == .permissions && missingPerms {
                                Spacer()
                                Image(systemName: "exclamationmark.triangle.fill").foregroundStyle(.yellow)
                            }
                        }
                        .tag(p)
                    }
                }
            }
            .navigationSplitViewColumnWidth(min: 200, ideal: 220, max: 280)
        } detail: {
            Group {
                if store.state == nil {
                    ContentUnavailableView(store.offline ? "Hermetic engine not running" : "Loading…",
                        systemImage: store.offline ? "exclamationmark.triangle" : "hourglass",
                        description: Text(store.offline ? "Starting the engine… If this stays, quit Hermetic and open it again." : ""))
                } else {
                    switch page ?? .grid {
                    case .grid: GridPage()
                    case .layouts: LayoutsPage()
                    case .windows: WindowsPage()
                    case .permissions: PermissionsPage()
                    case .updates: UpdatesPage()
                    }
                }
            }
            .navigationTitle((page ?? .grid).rawValue)
            .toolbar {
                ToolbarItem(placement: .primaryAction) {
                    Menu {
                        Button("Welcome Tour…") { NotificationCenter.default.post(name: .startTour, object: nil) }
                        Divider()
                        Button("Reload Engine") { store.send(["type": "reload"]); _ = Engine.run("hs.reload()") }
                        Divider()
                        Button("Reset to Defaults…", role: .destructive) { store.send(["type": "resetAll"]) }
                    } label: { Image(systemName: "ellipsis.circle") }
                }
            }
        }
        .tint(.hermetic)
        .accentColor(.hermetic)
        .alert("Hermetic needs permissions", isPresented: $showPermAlert) {
            Button("Open Permissions") { page = .permissions }
            Button("Later", role: .cancel) {}
        } message: {
            Text(permMessage)
        }
        .onChange(of: missingPerms) { if missingPerms && !alerted { alerted = true; showPermAlert = true } }
        .onAppear { if missingPerms { alerted = true; showPermAlert = true } }
    }

    var missingPerms: Bool {
        guard let p = store.state?.perms else { return false }
        return !p.accessibility || !p.screenRecording
    }
    var permMessage: String {
        let p = store.state?.perms ?? Perms()
        var parts: [String] = []
        if !p.accessibility { parts.append("Accessibility is off, so shortcuts and window moves don't work.") }
        if !p.screenRecording { parts.append("Screen Recording is off, so dragging shows an icon instead of the window, and recording doesn't work.") }
        return parts.joined(separator: " ")
    }

}

// MARK: - Zoom from / to the menu bar icon
// The engine writes the icon's frame (top-left origin) to MenuIconFrame before launching us.

enum MenuZoom {
    static func iconRect() -> NSRect? {
        guard let s = UserDefaults.standard.string(forKey: "MenuIconFrame") else { return nil }
        let p = s.split(separator: ",").compactMap { Double($0) }
        guard p.count == 4, let primary = NSScreen.screens.first else { return nil }
        return NSRect(x: p[0], y: primary.frame.height - p[1] - p[3], width: p[2], height: p[3])
    }

    static func snapshot(_ w: NSWindow) -> NSImage? {
        guard let v = w.contentView?.superview ?? w.contentView,
              let rep = v.bitmapImageRepForCachingDisplay(in: v.bounds) else { return nil }
        v.cacheDisplay(in: v.bounds, to: rep)
        let img = NSImage(size: v.bounds.size)
        img.addRepresentation(rep)
        return img
    }

    static func ghost(_ img: NSImage, _ frame: NSRect) -> NSWindow {
        let g = NSWindow(contentRect: frame, styleMask: .borderless, backing: .buffered, defer: false)
        g.isOpaque = false; g.backgroundColor = .clear; g.hasShadow = true
        g.level = .floating; g.ignoresMouseEvents = true; g.isReleasedWhenClosed = false
        let iv = NSImageView(frame: NSRect(origin: .zero, size: frame.size))
        iv.image = img; iv.imageScaling = .scaleAxesIndependently; iv.autoresizingMask = [.width, .height]
        iv.wantsLayer = true; iv.layer?.cornerRadius = 16; iv.layer?.masksToBounds = true
        g.contentView = iv
        return g
    }

    static func open(_ w: NSWindow) {
        guard let icon = iconRect() else { return }
        w.alphaValue = 0
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.08) { // let SwiftUI lay the window out first
            guard let img = snapshot(w) else { w.alphaValue = 1; return }
            let g = ghost(img, icon)
            g.alphaValue = 0.25
            g.orderFrontRegardless()
            NSAnimationContext.runAnimationGroup({ ctx in
                ctx.duration = 0.3
                ctx.timingFunction = CAMediaTimingFunction(controlPoints: 0.2, 0.9, 0.3, 1)
                g.animator().setFrame(w.frame, display: true)
                g.animator().alphaValue = 1
            }, completionHandler: {
                w.alphaValue = 1
                g.orderOut(nil)
            })
        }
    }

    static func close(_ w: NSWindow, done: @escaping () -> Void) {
        guard let icon = iconRect(), let img = snapshot(w) else { done(); return }
        let g = ghost(img, w.frame)
        g.orderFrontRegardless()
        w.alphaValue = 0
        NSAnimationContext.runAnimationGroup({ ctx in
            ctx.duration = 0.24
            ctx.timingFunction = CAMediaTimingFunction(controlPoints: 0.5, 0, 0.9, 0.5)
            g.animator().setFrame(icon, display: true)
            g.animator().alphaValue = 0.15
        }, completionHandler: {
            g.orderOut(nil)
            done()
        })
    }
}

/// Hooks the hosting NSWindow once: close-only chrome, zoom-in on open, zoom-out on close (button or ⌘W).
struct WindowHook: NSViewRepresentable {
    final class HookView: NSView {
        private var done = false
        private var keyMonitor: Any?
        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            guard let w = window, !done else { return }
            done = true
            w.standardWindowButton(.miniaturizeButton)?.isHidden = true
            w.standardWindowButton(.zoomButton)?.isHidden = true
            if let close = w.standardWindowButton(.closeButton) {
                close.target = self
                close.action = #selector(closeWindow)
            }
            keyMonitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { [weak self] e in
                if e.modifierFlags.intersection(.deviceIndependentFlagsMask) == .command, e.charactersIgnoringModifiers == "w" {
                    self?.closeWindow(); return nil
                }
                return e
            }
            MenuZoom.open(w)
        }
        @objc func closeWindow() {
            guard let w = window else { return }
            MenuZoom.close(w) { NSApp.terminate(nil) }
        }
    }
    func makeNSView(context: Context) -> HookView { HookView() }
    func updateNSView(_ v: HookView, context: Context) {}
}

final class AppDelegate: NSObject, NSApplicationDelegate {
    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool { true }
    func applicationDidFinishLaunching(_ notification: Notification) {
        Engine.ensureRunning()
        NSApp.activate(ignoringOtherApps: true)
    }
}

@main
struct HermeticApp: App {
    @NSApplicationDelegateAdaptor(AppDelegate.self) var delegate
    @StateObject private var store = Store()

    var body: some Scene {
        Window("Hermetic", id: "main") {
            RootView()
                .environmentObject(store)
                .background(WindowHook())
        }
        .defaultSize(width: 820, height: 760)
        .windowToolbarStyle(.unified)
        .commands { CommandGroup(replacing: .newItem) {} }
    }
}
