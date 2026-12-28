import AppKit
import SwiftTerm
import SwiftUI
import UserNotifications

enum BackgroundOpacity: Int, CaseIterable {
    case translucent = 70, subtle = 85, solid = 100

    static let key = "backgroundOpacityPercent"
    static var current =
        testing ? .solid : BackgroundOpacity(rawValue: UserDefaults.standard.integer(forKey: key)) ?? .translucent
    var alpha: CGFloat { CGFloat(rawValue) / 100 }
}

enum CRTProfile: String, CaseIterable {
    case classic, balanced, comfort

    var defaults: (glow: Double, scanlines: Double, grain: CGFloat) {
        switch self {
        case .classic: return (1, 0.18, 1)
        case .balanced: return (0.65, 0.12, 0.65)
        case .comfort: return (0.35, 0.07, 0.30)
        }
    }
}

var crtProfile: CRTProfile =
    testing
    ? .classic : (UserDefaults.standard.string(forKey: "crtProfile").flatMap(CRTProfile.init(rawValue:)) ?? .balanced)

func profileKey(_ key: String) -> String {
    crtProfile == .classic ? key : crtProfile.rawValue + "." + key
}
var defaultFontSize: CGFloat { crtProfile == .classic ? 16 : 17 }
var defaultGlow: Double { crtProfile.defaults.glow }
var defaultScanlines: Double { crtProfile.defaults.scanlines }
var preferredFontSize: CGFloat { min(28, max(11, value(profileKey("fontSize"), defaultFontSize))) }

private func value(_ key: String, _ fallback: Double) -> Double {
    testing ? fallback : (UserDefaults.standard.object(forKey: key) as? Double ?? fallback)
}
var preferredSpacing: Double { min(1.5, max(1, value("lineSpacing", 1.15))) }
var glowLevel: Double { min(1.5, max(0, value(profileKey("glowLevel"), defaultGlow))) }
var scanlineOpacity: Double { min(0.4, max(0, value(profileKey("scanlines"), defaultScanlines))) }

enum Shortcuts {
    static var defaults = [String: (String, NSEvent.ModifierFlags)]()
    static var items: [NSMenuItem] {
        [session, edit, viewMenu].flatMap { $0.items }.filter { $0.identifier?.rawValue == "PromptCommand" }
    }
    static func load() {
        for item in items {
            defaults[item.title] = (item.keyEquivalent, item.keyEquivalentModifierMask)
            if let key = UserDefaults.standard.string(forKey: "key." + item.title), key.count == 1 {
                item.keyEquivalent = key
                item.keyEquivalentModifierMask = NSEvent.ModifierFlags(
                    rawValue: UInt(UserDefaults.standard.integer(forKey: "flags." + item.title)))
            }
        }
    }
    static func set(_ item: NSMenuItem, key: String, flags: NSEvent.ModifierFlags) -> Bool {
        guard
            key.isEmpty
                || ![appMenu, session, edit, viewMenu, jump].flatMap({ $0.items }).contains(where: {
                    $0 !== item && $0.keyEquivalent == key && $0.keyEquivalentModifierMask == flags
                })
        else { return false }
        item.keyEquivalent = key
        item.keyEquivalentModifierMask = flags
        UserDefaults.standard.set(key, forKey: "key." + item.title)
        UserDefaults.standard.set(Int(flags.rawValue), forKey: "flags." + item.title)
        return true
    }
}

private final class ShortcutButton: NSButton {
    let actions = NSPopUpButton()
    let keys = NSPopUpButton()
    let modifiers = NSPopUpButton()
    let status = NSTextField(labelWithString: "")
    let flags: [NSEvent.ModifierFlags] = [
        .command, [.command, .shift], [.command, .option], [.command, .control],
    ]
    func setup() {
        actions.addItems(withTitles: Shortcuts.items.map { $0.title })
        keys.addItems(withTitles: Array("ABCDEFGHIJKLMNOPQRSTUVWXYZ0123456789").map(String.init))
        modifiers.addItems(withTitles: ["⌘", "⇧⌘", "⌥⌘", "⌃⌘"])
        actions.target = self
        actions.action = #selector(show)
        target = self
        action = #selector(bindKey)
        title = "Assign"
        bezelStyle = .rounded
        status.textColor = inkColor
        status.font = displayFont(12)
        show()
    }
    @objc func show() {
        let item = Shortcuts.items[actions.indexOfSelectedItem]
        let index = flags.firstIndex(of: item.keyEquivalentModifierMask) ?? 0
        modifiers.selectItem(at: index)
        keys.selectItem(withTitle: item.keyEquivalent.uppercased())
        status.stringValue =
            item.keyEquivalent.isEmpty
            ? "Unassigned"
            : "Current   " + (modifiers.titleOfSelectedItem ?? "") + item.keyEquivalent.uppercased()
    }
    @objc func bindKey() {
        let item = Shortcuts.items[actions.indexOfSelectedItem]
        if Shortcuts.set(
            item, key: keys.titleOfSelectedItem!.lowercased(), flags: flags[modifiers.indexOfSelectedItem])
        {
            show()
        } else {
            status.stringValue = "Shortcut already in use"
        }
    }
}

private final class SettingValue: NSTextField {
    @objc func displayValue(_ sender: NSSlider) {
        stringValue =
            sender.tag == 0
            ? String(format: "%.0f pt", sender.doubleValue)
            : String(format: "%.0f%%", sender.doubleValue * 100)
    }
}

private struct MessageSettings: View {
    @ObservedObject private var inbox = FeishuInbox.shared

    var body: some View {
        HStack(spacing: 12) {
            Text("Messages").font(Font(displayFont(14))).foregroundColor(Color(nsColor: inkColor))
            Spacer()
            if inbox.busy {
                Text("Connecting…")
            } else if inbox.mailbox != nil {
                Toggle("Banners", isOn: Binding(get: { inbox.banners }, set: { _ in inbox.toggleBanners() }))
                    .toggleStyle(.checkbox)
                Button(inbox.loading ? "Refreshing…" : "Refresh", action: inbox.refresh)
                    .disabled(inbox.loading)
            } else {
                Text("Connect in the sidebar (⌥⌘B)").foregroundStyle(.secondary)
            }
            if !inbox.busy && (inbox.mailbox != nil || inbox.message != nil) {
                Button("Disconnect…") {
                    let alert = NSAlert()
                    alert.messageText = "Disconnect Lark from lumen?"
                    alert.informativeText = "This signs you out of Messages on this Mac."
                    alert.addButton(withTitle: "Cancel")
                    alert.addButton(withTitle: "Disconnect")
                    if alert.runModal() == .alertSecondButtonReturn { inbox.disconnect() }
                }
            }
        }
        .onAppear { inbox.tick() }
    }
}

extension Console {
    @objc func chooseOpacity(_ sender: NSMenuItem) {
        guard let value = BackgroundOpacity(rawValue: sender.tag) else { return }
        setOpacity(value)
    }

    private func setOpacity(_ value: BackgroundOpacity) {
        BackgroundOpacity.current = value
        if !testing { UserDefaults.standard.set(value.rawValue, forKey: BackgroundOpacity.key) }
        delegate.consoles.forEach { $0.applyOpacity() }
        updateChecks()
    }

    func applyOpacity() {
        guard let window else { return }
        let value = BackgroundOpacity.current
        // Composite the dark background once, below the CRT filters. Keep foreground
        // glyphs, selections and explicitly colored cells at their original alpha.
        window.isOpaque = value == .solid
        let solid = value == .solid
        window.backgroundColor = solid ? screenColor : .clear
        backdrop.isHidden = solid
        tint.isHidden = solid
        tint.layer?.backgroundColor = screenColor.withAlphaComponent(value.alpha).cgColor
        for pane in sessions { pane.terminal.backgroundOpacity = value == .solid ? 1 : 0 }
        needsDisplay = true
    }

    func applyAppearance() {
        overlay?.isHidden = UserDefaults.standard.bool(forKey: "reading")
        overlay?.needsDisplay = true
        overlay?.updateDrift()
        contentFilters = phosphorFilters()
        needsDisplay = true
    }

    @objc func settings() {
        let panel = NSAlert()
        panel.messageText = "lumen Settings · " + crtProfile.rawValue.capitalized
        panel.window.appearance = displayAppearance
        panel.window.backgroundColor = screenColor
        let box = NSView(frame: R(x: 0, y: 0, width: 454, height: 374))
        let messages = NSHostingView(rootView: MessageSettings())
        messages.sizingOptions = []
        messages.frame = R(x: 0, y: 337, width: 454, height: 28)
        box.addSubview(messages)
        let rows = [
            ("Font size", Double(fontSize), 11.0, 28.0), ("Line spacing", preferredSpacing, 1, 1.5),
            ("Glow", glowLevel, 0, 1.5), ("Scanlines", scanlineOpacity, 0, 0.4),
        ]
        var sliders = [NSSlider]()
        for (i, row) in rows.enumerated() {
            let label = NSTextField(labelWithString: row.0)
            let y = 267 - i * 36
            label.frame = R(x: 0, y: y, width: 138, height: 24)
            label.font = displayFont(14)
            label.textColor = inkColor
            box.addSubview(label)
            let slider = NSSlider(value: row.1, minValue: row.2, maxValue: row.3, target: nil, action: nil)
            let number = SettingValue(labelWithString: "")
            number.font = displayFont(13)
            number.textColor = brightInk
            number.alignment = .right
            number.frame = R(x: 382, y: y, width: 70, height: 24)
            box.addSubview(number)
            slider.tag = i
            slider.target = number
            slider.action = #selector(SettingValue.displayValue(_:))
            slider.isContinuous = true
            number.displayValue(slider)
            slider.frame = R(x: 140, y: y, width: 240, height: 24)
            slider.setAccessibilityLabel(row.0)
            slider.trackFillColor = inkColor
            sliders.append(slider)
            box.addSubview(slider)
        }
        let notify = NSButton(checkboxWithTitle: "Bounce Dock icon after long jobs", target: nil, action: nil)
        notify.state = UserDefaults.standard.bool(forKey: "notify") ? .on : .off
        notify.frame = R(x: 0, y: 118, width: 422, height: 24)
        box.addSubview(notify)
        let banners = NSButton(
            checkboxWithTitle: "Notify when a background job finishes (10s+)", target: nil, action: nil)
        banners.frame = R(x: 0, y: 88, width: 445, height: 24)
        let hadBanners = UserDefaults.standard.bool(forKey: "banners")
        banners.state = hadBanners ? .on : .off
        box.addSubview(banners)
        let button = ShortcutButton()
        button.setup()
        for (control, x, width) in [
            (button.actions as NSView, 0, 222), (button.modifiers, 224, 78), (button.keys, 304, 60),
            (button, 366, 86),
        ] {
            control.frame = R(x: x, y: 42, width: width, height: 28)
            box.addSubview(control)
        }
        button.status.frame = R(x: 4, y: 10, width: 420, height: 22)
        box.addSubview(button.status)
        let saturn = NSButton(title: "Saturn…", target: self, action: #selector(saturnSettings))
        saturn.bezelStyle = .rounded
        saturn.frame = R(x: 358, y: 301, width: 96, height: 28)
        let keyLabel = NSTextField(labelWithString: "OpenAI API key")
        keyLabel.font = displayFont(14)
        keyLabel.textColor = inkColor
        keyLabel.frame = R(x: 0, y: 302, width: 250, height: 24)
        box.addSubview(keyLabel)
        box.addSubview(saturn)
        panel.accessoryView = box
        panel.addButton(withTitle: "Done")
        panel.addButton(withTitle: "Restore Defaults")
        let reset = panel.runModal() == .alertSecondButtonReturn
        let store = UserDefaults.standard
        if reset {
            setOpacity(.translucent)
            for key in ["reading", profileKey("softGlow"), "phosphorVariation"] { store.removeObject(forKey: key) }
            for item in Shortcuts.items {
                if let (key, flags) = Shortcuts.defaults[item.title] {
                    item.keyEquivalent = key
                    item.keyEquivalentModifierMask = flags
                }
                store.removeObject(forKey: "key." + item.title)
                store.removeObject(forKey: "flags." + item.title)
            }
        }
        let size = reset ? defaultFontSize : sliders[0].doubleValue.rounded()
        store.set(size, forKey: profileKey("fontSize"))
        store.set(reset ? 1.15 : sliders[1].doubleValue, forKey: "lineSpacing")
        store.set(reset ? defaultGlow : sliders[2].doubleValue, forKey: profileKey("glowLevel"))
        store.set(reset ? defaultScanlines : sliders[3].doubleValue, forKey: profileKey("scanlines"))
        store.set(!reset && notify.state == .on, forKey: "notify")
        if !testing {
            let requested = !reset && banners.state == .on
            if requested && !hadBanners {
                UNUserNotificationCenter.current().requestAuthorization(options: [.alert]) { granted, _ in
                    store.set(granted, forKey: "banners")
                    if !granted {
                        DispatchQueue.main.async {
                            let alert = NSAlert()
                            alert.messageText = "Notifications unavailable"
                            alert.informativeText =
                                "Check System Settings → Notifications → lumen. Dock bounce is available separately."
                            alert.runModal()
                        }
                    }
                }
            } else {
                store.set(requested, forKey: "banners")
            }
        }
        for console in delegate.consoles {
            console.fontSize = size
            console.sessions.forEach {
                $0.terminal.lineSpacing = preferredSpacing
                $0.setSize(size)
            }
            console.applyAppearance()
        }
        updateChecks()
    }

    @objc func tmux() {
        let alert = NSAlert()
        alert.messageText = "Attach or start a local tmux session"
        alert.informativeText = "Attached sessions reconnect at launch. Detach with Control-B, then D."
        let name = NSTextField(frame: R(x: 0, y: 0, width: 290, height: 24))
        name.stringValue = "work"
        alert.accessoryView = name
        alert.addButton(withTitle: "Open in New Tab")
        alert.addButton(withTitle: "Cancel")
        guard alert.runModal() == .alertFirstButtonReturn else { return }
        guard Shell.validSessionName(name.stringValue) else { NSSound.beep(); return }
        shell.updateDirectory()
        openTab(shell.directory, persistent: name.stringValue)
    }
}
