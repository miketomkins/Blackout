import Foundation

public struct MonitorRecord: Codable, Equatable {
    public let uuid: String
    public var alias: String
    public var x: Int
    public var y: Int
    public var isBuiltIn: Bool
    public var displayID: UInt32
    public var active: Bool
    public init(
        uuid: String, alias: String, x: Int, isBuiltIn: Bool, displayID: UInt32 = 0, active: Bool = true, y: Int = 0
    ) {
        self.uuid = uuid
        self.alias = alias
        self.x = x
        self.y = y
        self.isBuiltIn = isBuiltIn
        self.displayID = displayID
        self.active = active
    }
}

public enum MonitorPolicy {
    public static func canDisable(target: MonitorRecord, active: [MonitorRecord]) -> Bool {
        guard !target.isBuiltIn, active.contains(where: { $0.uuid == target.uuid && $0.active }) else { return false }
        // Actual OS state wins over a stale saved ownership flag.
        return active.filter { $0.active }.count > 1
    }
    /// Blackout can act on a monitor right now only if macOS reports it online or Blackout itself disconnected it.
    /// The menu and the global shortcuts cover only these; a remembered monitor that is unplugged is left out.
    public static func isActionable(uuid: String, online: Set<String>, disabled: Set<String>) -> Bool {
        online.contains(uuid) || disabled.contains(uuid)
    }
    /// Only a monitor that is not online and that Blackout did not disconnect may be forgotten:
    /// an online one would be re-added at once, and a Blackout-disconnected one needs its saved address to come back.
    public static func canForget(uuid: String, online: Set<String>, disabled: Set<String>) -> Bool {
        !isActionable(uuid: uuid, online: online, disabled: disabled)
    }
    /// Only a monitor that is part of the desktop has a screen to outline.
    public static func canIdentify(_ monitor: MonitorRecord, disabled: Set<String>) -> Bool {
        monitor.active && !disabled.contains(monitor.uuid)
    }
    /// Settings' two groups of external monitors, each in the order given: the ones Blackout can act on, which get
    /// the full editor, and the remembered ones that aren't connected, which get a one-line row with Forget.
    public static func settingsGroups(_ monitors: [MonitorRecord], online: Set<String>, disabled: Set<String>)
        -> (editable: [MonitorRecord], notConnected: [MonitorRecord])
    {
        let externals = monitors.filter { !$0.isBuiltIn }
        let editable = externals.filter { isActionable(uuid: $0.uuid, online: online, disabled: disabled) }
        let notConnected = externals.filter { !isActionable(uuid: $0.uuid, online: online, disabled: disabled) }
        return (editable: editable, notConnected: notConnected)
    }
}

/// A monitor in "Switch input" mode: its shortcut moves it between the Mac's input and the other computer's.
public struct InputSwitchSetting: Equatable {
    public var macInput: UInt8
    public var otherInput: UInt8
    public init(macInput: UInt8, otherInput: UInt8) {
        self.macInput = macInput
        self.otherInput = otherInput
    }
}

public enum InputSwitchPolicy {
    /// Where a toggle sends the monitor: away if it's showing the Mac, otherwise back to the Mac.
    /// Without a reading, Blackout's own record of having sent it away decides.
    public static func toggleTarget(current: UInt8?, setting: InputSwitchSetting, switched: Bool) -> UInt8 {
        if let current { return current == setting.macInput ? setting.otherInput : setting.macInput }
        return switched ? setting.macInput : setting.otherInput
    }
    /// USB-C if offered (the usual second-computer cable), else the first listed input that isn't the Mac's.
    public static func defaultOtherInput(inputs: [UInt8], macInput: UInt8) -> UInt8? {
        let candidates = inputs.filter { $0 != macInput }
        return candidates.contains(0x1B) ? 0x1B : candidates.first
    }
}

public struct ShortcutSpec: Codable, Equatable, Hashable {
    public struct Modifiers: OptionSet, Codable, Hashable {
        public let rawValue: Int
        public init(rawValue: Int) { self.rawValue = rawValue }
        public static let control = Modifiers(rawValue: 1), option = Modifiers(rawValue: 2),
            command = Modifiers(rawValue: 4), shift = Modifiers(rawValue: 8)
    }
    public var modifiers: Modifiers
    public var key: String
    public init(modifiers: Modifiers, key: String) {
        self.modifiers = modifiers
        self.key = key.lowercased()
    }
    public static let keyCodes: [String: UInt32] = [
        "a": 0, "s": 1, "d": 2, "f": 3, "h": 4, "g": 5, "z": 6, "x": 7, "c": 8, "v": 9, "b": 11, "q": 12, "w": 13,
        "e": 14, "r": 15, "y": 16, "t": 17, "1": 18, "2": 19, "3": 20, "4": 21, "6": 22, "5": 23, "9": 25, "7": 26,
        "8": 28, "0": 29, "o": 31, "u": 32, "i": 34, "p": 35, "l": 37, "j": 38, "k": 40, "n": 45, "m": 46,
    ]
    public var keyCode: UInt32? { Self.keyCodes[key] }
    public static func parse(_ text: String) -> ShortcutSpec? {
        let parts = text.lowercased().split(separator: "+", omittingEmptySubsequences: false).map {
            $0.trimmingCharacters(in: .whitespaces)
        }
        guard let key = parts.last, keyCodes[key] != nil else { return nil }
        var mods: Modifiers = []
        for part in parts.dropLast() {
            switch part {
            case "ctrl", "control": mods.insert(.control)
            case "alt", "option", "opt": mods.insert(.option)
            case "cmd", "command": mods.insert(.command)
            case "shift": mods.insert(.shift)
            default: return nil
            }
        }
        guard !mods.intersection([.control, .option, .command]).isEmpty else { return nil }
        return ShortcutSpec(modifiers: mods, key: key)
    }
    public var canonical: String {
        [
            modifiers.contains(.control) ? "ctrl" : nil, modifiers.contains(.option) ? "alt" : nil,
            modifiers.contains(.command) ? "cmd" : nil, modifiers.contains(.shift) ? "shift" : nil, key,
        ].compactMap { $0 }.joined(separator: "+")
    }
    public var display: String {
        [
            modifiers.contains(.control) ? "⌃" : "", modifiers.contains(.option) ? "⌥" : "",
            modifiers.contains(.command) ? "⌘" : "", modifiers.contains(.shift) ? "⇧" : "", key.uppercased(),
        ].joined()
    }
    public static func validate(_ specs: [ShortcutSpec]) -> Bool {
        Set(specs).count == specs.count && specs.allSatisfy { parse($0.canonical) == $0 }
    }
    public static let reconnectAll = ShortcutSpec(modifiers: [.control, .option], key: "0")
    /// Builds a spec from a recorded key press; nil for keys or modifier sets Blackout cannot register.
    public static func recorded(keyCode: UInt32, modifiers: Modifiers) -> ShortcutSpec? {
        guard let key = keyCodes.first(where: { $0.value == keyCode })?.key else { return nil }
        return parse(ShortcutSpec(modifiers: modifiers, key: key).canonical)
    }
}

public enum ShortcutConflicts {
    /// One monitor's shortcut as the checks see it: an id, the name used in messages, and the shortcut if any.
    public typealias Assignment = (id: String, name: String, spec: ShortcutSpec?)
    /// Standard menu shortcuts found in nearly every Mac app. A global hotkey fires before any app's menu,
    /// so claiming one of these would break it everywhere. Symbolic macOS hotkeys are checked separately.
    public static let standardAppShortcuts: [ShortcutSpec: String] = {
        let cmd: [String: String] = [
            "a": "Select All", "b": "Bold", "c": "Copy", "f": "Find", "g": "Find Next", "h": "Hide", "i": "Italic",
            "m": "Minimize", "n": "New", "o": "Open", "p": "Print", "q": "Quit", "s": "Save", "t": "New Tab",
            "u": "Underline", "v": "Paste", "w": "Close Window", "x": "Cut", "z": "Undo",
        ]
        let cmdShift: [String: String] = [
            "z": "Redo", "s": "Save As", "g": "Find Previous", "n": "New Folder", "t": "Reopen Closed Tab",
        ]
        let cmdOption: [String: String] = [
            "h": "Hide Others", "m": "Minimize All", "w": "Close All", "v": "Move (Finder)",
        ]
        let ctrlCmd: [String: String] = ["f": "Full Screen", "q": "Lock Screen", "d": "Look Up"]
        var result: [ShortcutSpec: String] = [:]
        let groups: [(ShortcutSpec.Modifiers, [String: String])] = [
            ([.command], cmd), ([.command, .shift], cmdShift), ([.command, .option], cmdOption),
            ([.control, .command], ctrlCmd),
        ]
        for (mods, table) in groups {
            for (key, name) in table { result[ShortcutSpec(modifiers: mods, key: key)] = name }
        }
        return result
    }()
    /// Non-blocking caution for Command-only combinations apps commonly use (for example ⌘1 for tabs).
    public static func appWarning(for spec: ShortcutSpec) -> String? {
        guard standardAppShortcuts[spec] == nil, spec.modifiers == .command || spec.modifiers == [.command, .shift]
        else { return nil }
        return "\(spec.display) is often used by apps; Blackout would take it over in every app."
    }
    /// Maps each conflicting id to a message: duplicates within the set, the reserved Reconnect All key,
    /// or a standard app shortcut such as ⌘C.
    public static func find(_ assignments: [(id: String, name: String, spec: ShortcutSpec?)]) -> [String: String] {
        var result: [String: String] = [:]
        for a in assignments {
            guard let spec = a.spec else { continue }
            if spec == .reconnectAll {
                result[a.id] = "\(spec.display) is reserved for Reconnect All."
                continue
            }
            if let name = standardAppShortcuts[spec] {
                result[a.id] = "\(spec.display) is \(name) in most apps; a global shortcut would replace it everywhere."
                continue
            }
            let others = assignments.filter { $0.id != a.id && $0.spec == spec }.map(\.name)
            if !others.isEmpty { result[a.id] = "\(spec.display) is also used by \(others.joined(separator:", "))." }
        }
        return result
    }
    /// Checks the assignments being edited against each other and against `others`, monitors whose saved shortcut
    /// stays as it is (in Settings, the ones that aren't connected). Only the edited ids get a message.
    public static func find(_ assignments: [Assignment], others: [Assignment]) -> [String: String] {
        let ids = Set(assignments.map { $0.id })
        return find(assignments + others).filter { ids.contains($0.key) }
    }
}

public enum NameConflicts {
    /// One monitor's name as the check sees it.
    public typealias Entry = (id: String, name: String)
    /// The form two names are compared in: trimmed and case-insensitive.
    public static func normalized(_ name: String) -> String {
        name.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
    }
    /// Maps each id whose non-empty name another row also has to a warning. Non-blocking: duplicates may already
    /// be saved, and refusing to save would stop every other edit until they are renamed or forgotten.
    public static func find(_ rows: [(id: String, name: String)]) -> [String: String] {
        var counts: [String: Int] = [:]
        for row in rows { counts[normalized(row.name), default: 0] += 1 }
        var result: [String: String] = [:]
        for row in rows {
            let key = normalized(row.name)
            if !key.isEmpty && counts[key, default: 0] > 1 { result[row.id] = "Another monitor has the same name." }
        }
        return result
    }
    /// Like find(_:), but `others` only count as names already taken: warnings are given for `rows` alone.
    public static func find(_ rows: [Entry], others: [Entry]) -> [String: String] {
        let ids = Set(rows.map { $0.id })
        return find(rows + others).filter { ids.contains($0.key) }
    }
}

public final class PreferencesStore {
    public static let suite = "com.miketomkins.Blackout.preferences"
    private let defaults: UserDefaults
    public init(suiteName: String = PreferencesStore.suite) {
        defaults = UserDefaults(suiteName: suiteName)!
        defaults.synchronize()
    }
    public func reload() { defaults.synchronize() }
    private func save() { defaults.synchronize() }
    public var disabledUUIDs: Set<String> { Set(defaults.stringArray(forKey: "disabledUUIDs") ?? []) }
    public func setDisabled(uuid: String, disabled: Bool) {
        var ids = disabledUUIDs
        if disabled { ids.insert(uuid) } else { ids.remove(uuid) }
        defaults.set(Array(ids).sorted(), forKey: "disabledUUIDs")
        save()
    }
    public func alias(for uuid: String, fallback: String) -> String {
        (defaults.dictionary(forKey: "aliases")?[uuid] as? String) ?? fallback
    }
    public func setAlias(_ alias: String, for uuid: String) {
        let name = alias.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !name.isEmpty else { return }
        var d = allAliases()
        d[uuid] = String(name.prefix(60))
        defaults.set(d, forKey: "aliases")
        save()
    }
    public func allAliases() -> [String: String] { defaults.dictionary(forKey: "aliases") as? [String: String] ?? [:] }
    /// True once a shortcut was saved for this monitor, including an explicit "none" (stored as "").
    public func hasShortcutSetting(for uuid: String) -> Bool { defaults.dictionary(forKey: "shortcuts")?[uuid] != nil }
    public func shortcut(for uuid: String) -> ShortcutSpec? {
        guard let s = defaults.dictionary(forKey: "shortcuts")?[uuid] as? String else { return nil }
        return ShortcutSpec.parse(s)
    }
    public func setShortcut(_ spec: ShortcutSpec?, for uuid: String) {
        var d = defaults.dictionary(forKey: "shortcuts") as? [String: String] ?? [:]
        d[uuid] = spec?.canonical ?? ""
        defaults.set(d, forKey: "shortcuts")
        save()
    }
    public var knownMonitors: [MonitorRecord] {
        guard let data = defaults.data(forKey: "knownMonitors") else { return [] }
        return (try? JSONDecoder().decode([MonitorRecord].self, from: data)) ?? []
    }
    public func remember(_ monitors: [MonitorRecord]) {
        var records = Dictionary(uniqueKeysWithValues: knownMonitors.map { ($0.uuid, $0) })
        for m in monitors { records[m.uuid] = m }
        if let data = try? JSONEncoder().encode(Array(records.values).sorted { $0.uuid < $1.uuid }) {
            defaults.set(data, forKey: "knownMonitors")
            save()
        }
    }
    /// Removes a monitor's saved record, name and shortcut. Check MonitorPolicy.canForget first.
    /// nil means the monitor's shortcut disconnects it (the default).
    public func inputSwitch(for uuid: String) -> InputSwitchSetting? {
        guard let pair = (defaults.dictionary(forKey: "inputSwitch") as? [String: [Int]])?[uuid], pair.count == 2 else {
            return nil
        }
        return InputSwitchSetting(
            macInput: UInt8(truncatingIfNeeded: pair[0]), otherInput: UInt8(truncatingIfNeeded: pair[1]))
    }
    public func setInputSwitch(_ setting: InputSwitchSetting?, for uuid: String) {
        var all = defaults.dictionary(forKey: "inputSwitch") as? [String: [Int]] ?? [:]
        all[uuid] = setting.map { [Int($0.macInput), Int($0.otherInput)] }
        defaults.set(all, forKey: "inputSwitch")
        if setting == nil { setSwitched(uuid: uuid, switched: false) }
        save()
    }
    /// Monitors Blackout has sent to the other computer; Reconnect All and Quit bring these back.
    public var switchedUUIDs: Set<String> { Set(defaults.stringArray(forKey: "switchedUUIDs") ?? []) }
    public func setSwitched(uuid: String, switched: Bool) {
        var ids = switchedUUIDs
        if switched { ids.insert(uuid) } else { ids.remove(uuid) }
        defaults.set(Array(ids).sorted(), forKey: "switchedUUIDs")
        save()
    }
    /// The input a monitor showed before Blackout disconnected it, restored after reconnecting: with another
    /// computer live on a second input, the monitor won't come back to the Mac on its own.
    public func returnInput(for uuid: String) -> UInt8? {
        ((defaults.dictionary(forKey: "returnInputs") as? [String: Int])?[uuid]).map { UInt8(truncatingIfNeeded: $0) }
    }
    public func setReturnInput(_ input: UInt8?, for uuid: String) {
        var all = defaults.dictionary(forKey: "returnInputs") as? [String: Int] ?? [:]
        all[uuid] = input.map(Int.init)
        defaults.set(all, forKey: "returnInputs")
        save()
    }
    /// Input codes the monitor listed in its capabilities, cached so Settings opens instantly.
    public func knownInputs(for uuid: String) -> [UInt8] {
        ((defaults.dictionary(forKey: "knownInputs") as? [String: [Int]])?[uuid] ?? []).map {
            UInt8(truncatingIfNeeded: $0)
        }
    }
    public func setKnownInputs(_ inputs: [UInt8], for uuid: String) {
        var all = defaults.dictionary(forKey: "knownInputs") as? [String: [Int]] ?? [:]
        all[uuid] = inputs.isEmpty ? nil : inputs.map(Int.init)
        defaults.set(all, forKey: "knownInputs")
        save()
    }
    public func forget(uuid: String) {
        let records = knownMonitors.filter { $0.uuid != uuid }
        if let data = try? JSONEncoder().encode(records) { defaults.set(data, forKey: "knownMonitors") }
        var aliases = allAliases()
        aliases[uuid] = nil
        defaults.set(aliases, forKey: "aliases")
        var shortcuts = defaults.dictionary(forKey: "shortcuts") as? [String: String] ?? [:]
        shortcuts[uuid] = nil
        defaults.set(shortcuts, forKey: "shortcuts")
        setInputSwitch(nil, for: uuid)
        setKnownInputs([], for: uuid)
        setReturnInput(nil, for: uuid)
        save()
    }
    /// Names and shortcuts for monitors seen for the first time. A saved name or shortcut is never changed.
    /// `online` lists the monitors connected now (nil: all of `monitors`); only those can become Left and Right.
    public func seedDefaults(_ monitors: [MonitorRecord], online: Set<String>? = nil) {
        let externals = monitors.filter { !$0.isBuiltIn }.sorted { $0.x == $1.x ? $0.uuid < $1.uuid : $0.x < $1.x }
        let onlineIDs = online ?? Set(monitors.map(\.uuid))
        let saved = allAliases()
        var names = Set(saved.values.map(NameConflicts.normalized))
        // Left and Right only for exactly two connected monitors, both new, while neither name is taken.
        let present = externals.filter { onlineIDs.contains($0.uuid) }
        let fresh = present.count == 2 && present.allSatisfy { saved[$0.uuid] == nil }
        var sides: [String: (name: String, key: String)] = [:]
        if fresh && !names.contains("left") && !names.contains("right") {
            sides[present[0].uuid] = (name: "Left", key: "l")
            sides[present[1].uuid] = (name: "Right", key: "r")
        }
        // Never hand out a key that is already taken: one duplicate would make the whole set unregistrable.
        var used = Set(externals.compactMap { shortcut(for: $0.uuid) }).union([.reconnectAll])
        for (index, m) in externals.enumerated() {
            if saved[m.uuid] == nil {
                var name = sides[m.uuid]?.name ?? ""
                if name.isEmpty {
                    // The lowest "Display N" no saved name uses, so two monitors never share a default name.
                    var number = 1
                    while names.contains(NameConflicts.normalized("Display \(number)")) { number += 1 }
                    name = "Display \(number)"
                }
                setAlias(name, for: m.uuid)
                names.insert(NameConflicts.normalized(name))
            }
            if !hasShortcutSetting(for: m.uuid) {
                let digit = index < 9 ? [String(index + 1)] : []
                let preferred = sides[m.uuid].map { [$0.key] } ?? digit
                let candidates = (preferred + (1...9).map(String.init)).map {
                    ShortcutSpec(modifiers: [.control, .option], key: $0)
                }
                if let spec = candidates.first(where: { !used.contains($0) }) {
                    setShortcut(spec, for: m.uuid)
                    used.insert(spec)
                }
            }
        }
    }
}
