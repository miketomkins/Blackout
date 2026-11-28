import BlackoutCore
import CoreServices
import Foundation

var checks = 0
func check(_ condition: @autoclosure () -> Bool, _ message: String) {
    checks += 1
    if !condition() {
        fputs("FAIL: \(message)\n", stderr)
        exit(1)
    }
}

@main struct BlackoutTests {
    static func main() {
        let left = MonitorRecord(uuid: "left", alias: "Left", x: -3840, isBuiltIn: false)
        let right = MonitorRecord(uuid: "right", alias: "Right", x: 0, isBuiltIn: false)
        let other = MonitorRecord(uuid: "other", alias: "Other", x: 3840, isBuiltIn: false)
        check(MonitorPolicy.canDisable(target: right, active: [left, right]), "can disable one of two")
        check(
            !MonitorPolicy.canDisable(target: right, active: [left, other]),
            "cannot disable identity absent from fresh active snapshot")
        check(!MonitorPolicy.canDisable(target: right, active: [right]), "cannot disable last active")
        check(
            ShortcutSpec.parse("ctrl+alt+l") == ShortcutSpec(modifiers: [.control, .option], key: "l"), "parse shortcut"
        )
        check(ShortcutSpec.parse("ctrl+alt+?") == nil, "reject keys without a supported virtual keycode")
        check(ShortcutSpec.parse("shift+l") == nil, "reject shortcuts without control option or command")
        check(
            !ShortcutSpec.validate([
                ShortcutSpec(modifiers: [.control, .option], key: "l"),
                ShortcutSpec(modifiers: [.control, .option], key: "l"),
            ]), "reject duplicates")
        let suite = "com.miketomkins.Blackout.tests.\(UUID().uuidString)"
        let store = PreferencesStore(suiteName: suite)
        store.setAlias("Studio Right", for: "right")
        check(
            PreferencesStore(suiteName: suite).alias(for: "right", fallback: "missing") == "Studio Right",
            "alias survives new store")
        store.setDisabled(uuid: "right", disabled: true)
        check(
            PreferencesStore(suiteName: suite).disabledUUIDs.contains("right"), "disabled state survives store restart")
        store.setShortcut(ShortcutSpec(modifiers: [.control, .option], key: "r"), for: "right")
        check(PreferencesStore(suiteName: suite).shortcut(for: "right")?.key == "r", "shortcut survives new store")
        UserDefaults(suiteName: suite)?.removePersistentDomain(forName: suite)

        let seedSuite = "com.miketomkins.Blackout.tests.seed.\(UUID().uuidString)"
        let seeded = PreferencesStore(suiteName: seedSuite)
        let three = (0..<3).map { MonitorRecord(uuid: "m\($0)", alias: "", x: $0 * 1000, isBuiltIn: false) }
        seeded.seedDefaults(three)
        check(
            three.compactMap { seeded.shortcut(for: $0.uuid)?.key } == ["1", "2", "3"],
            "three monitors seed digits by position")
        let farLeft = MonitorRecord(uuid: "m3", alias: "", x: -5000, isBuiltIn: false)
        seeded.seedDefaults(three + [farLeft])
        let four = (three + [farLeft]).compactMap { seeded.shortcut(for: $0.uuid) }
        check(
            four.count == 4 && Set(four).count == 4 && ShortcutSpec.validate(four + [.reconnectAll]),
            "late monitor sorted first does not reuse a taken digit")
        let many = (0..<12).map { MonitorRecord(uuid: "n\($0)", alias: "", x: $0 * 1000 + 10000, isBuiltIn: false) }
        seeded.seedDefaults(three + [farLeft] + many)
        let all = (three + [farLeft] + many).compactMap { seeded.shortcut(for: $0.uuid) }
        check(
            all.count == 9 && ShortcutSpec.validate(all + [.reconnectAll]),
            "more than nine monitors never produce duplicate shortcuts")
        UserDefaults(suiteName: seedSuite)?.removePersistentDomain(forName: seedSuite)

        // Monitors arriving one at a time, in any order and at any position, each get the lowest free "Display N".
        let spots = [0, 2000, 1000, -1000, 3000, 1500]
        let orders = [[0, 1, 2, 3, 4, 5], [5, 4, 3, 2, 1, 0], [2, 0, 4, 1, 5, 3], [1, 3, 0, 5, 2, 4]]
        for (run, order) in orders.enumerated() {
            for onlyNew in [false, true] {
                let nameSuite = "com.miketomkins.Blackout.tests.names.\(UUID().uuidString)"
                let named = PreferencesStore(suiteName: nameSuite)
                var seen: [MonitorRecord] = []
                for spot in order {
                    let m = MonitorRecord(uuid: "u\(spot)", alias: "", x: spots[spot], isBuiltIn: false)
                    seen.append(m)
                    named.seedDefaults(seen, online: onlyNew ? Set([m.uuid]) : Set(seen.map(\.uuid)))
                    let names = seen.map { NameConflicts.normalized(named.alias(for: $0.uuid, fallback: "")) }
                    check(
                        Set(names) == Set((1...seen.count).map { "display \($0)" }),
                        "one-at-a-time seeding never repeats a default name (order \(run), step \(seen.count))")
                }
                UserDefaults(suiteName: nameSuite)?.removePersistentDomain(forName: nameSuite)
            }
        }

        let deskSuite = "com.miketomkins.Blackout.tests.desk.\(UUID().uuidString)"
        let desk = PreferencesStore(suiteName: deskSuite)
        let mac = MonitorRecord(uuid: "mac", alias: "", x: 0, isBuiltIn: true)
        let stale = MonitorRecord(uuid: "stale", alias: "", x: 500, isBuiltIn: false, active: false)
        let west = MonitorRecord(uuid: "west", alias: "", x: -1000, isBuiltIn: false)
        let east = MonitorRecord(uuid: "east", alias: "", x: 1000, isBuiltIn: false)
        desk.setAlias("Display 2", for: "stale")
        desk.seedDefaults([mac, stale, east, west], online: ["mac", "east", "west"])
        check(
            desk.alias(for: "west", fallback: "") == "Left" && desk.alias(for: "east", fallback: "") == "Right"
                && desk.alias(for: "stale", fallback: "") == "Display 2",
            "two online monitors are Left and Right despite a stale remembered one")
        check(
            desk.shortcut(for: "west")?.key == "l" && desk.shortcut(for: "east")?.key == "r",
            "the online pair gets the L and R shortcuts")
        desk.setAlias("Display 1", for: "east")
        desk.setAlias("Left", for: "stale")
        let newcomer = MonitorRecord(uuid: "newcomer", alias: "", x: 200, isBuiltIn: false)
        desk.seedDefaults([mac, stale, east, west, newcomer], online: ["mac", "east", "west", "newcomer"])
        check(
            desk.alias(for: "east", fallback: "") == "Display 1" && desk.alias(for: "stale", fallback: "") == "Left"
                && desk.alias(for: "west", fallback: "") == "Left",
            "names the user saved, even repeated ones, are never changed by seeding")
        check(desk.alias(for: "newcomer", fallback: "") == "Display 2", "a new monitor skips names already in use")
        UserDefaults(suiteName: deskSuite)?.removePersistentDomain(forName: deskSuite)

        let takenSuite = "com.miketomkins.Blackout.tests.taken.\(UUID().uuidString)"
        let taken = PreferencesStore(suiteName: takenSuite)
        let old = MonitorRecord(uuid: "old", alias: "", x: 0, isBuiltIn: false, active: false)
        taken.setAlias("LEFT", for: "old")
        taken.seedDefaults([old, east, west], online: ["east", "west"])
        let takenNames = [old, east, west].map { NameConflicts.normalized(taken.alias(for: $0.uuid, fallback: "")) }
        check(
            takenNames == ["left", "display 2", "display 1"],
            "with Left already in use, the online pair gets unique Display names")
        check(
            taken.shortcut(for: "west")?.key != "l" && taken.shortcut(for: "east")?.key != "r",
            "without a Left/Right pair, no L or R shortcut is seeded")
        UserDefaults(suiteName: takenSuite)?.removePersistentDomain(forName: takenSuite)

        let repeated = NameConflicts.find([
            (id: "a", name: "Display 2"), (id: "b", name: " display 2 "), (id: "c", name: "Left"),
            (id: "d", name: ""), (id: "e", name: "  "),
        ])
        check(
            repeated.keys.sorted() == ["a", "b"],
            "repeated names are flagged case-insensitively after trimming; empty names are not")
        let editedNames = NameConflicts.find(
            [(id: "a", name: "Display 2"), (id: "b", name: "Left")],
            others: [(id: "s", name: " display 2 "), (id: "t", name: "Desk"), (id: "u", name: "Desk")])
        check(
            editedNames.keys.sorted() == ["a"],
            "a name a not-connected monitor holds is flagged on the edited row only; others never get a warning")

        check(
            ShortcutSpec.recorded(keyCode: 37, modifiers: [.control, .option])
                == ShortcutSpec(modifiers: [.control, .option], key: "l"), "recorded key code maps to US physical key")
        check(ShortcutSpec.recorded(keyCode: 37, modifiers: [.shift]) == nil, "recorded shift-only press is rejected")
        check(
            ShortcutSpec.recorded(keyCode: 122, modifiers: [.control]) == nil,
            "recorded unsupported key (F1) is rejected")
        let l = ShortcutSpec(modifiers: [.control, .option], key: "l")
        let conflicts = ShortcutConflicts.find([
            (id: "a", name: "Left", spec: l), (id: "b", name: "Right", spec: l),
            (id: "c", name: "Other", spec: .reconnectAll), (id: "d", name: "None", spec: nil),
        ])
        check(
            conflicts["a"]?.contains("Right") == true && conflicts["b"]?.contains("Left") == true,
            "duplicate shortcut flags both monitors by name")
        check(
            conflicts["c"]?.contains("Reconnect All") == true && conflicts["d"] == nil && conflicts.count == 3,
            "reserved key flagged; cleared shortcut is not a conflict")
        let held: [ShortcutConflicts.Assignment] = [
            (id: "s", name: "Display 2", spec: l), (id: "t", name: "Desk", spec: .reconnectAll),
            (id: "u", name: "Projector", spec: ShortcutSpec.parse("ctrl+alt+p")!),
            (id: "v", name: "Old", spec: ShortcutSpec.parse("ctrl+alt+p")!),
        ]
        let againstHeld = ShortcutConflicts.find(
            [(id: "a", name: "Left", spec: l), (id: "b", name: "Right", spec: nil)], others: held)
        check(
            againstHeld.keys.sorted() == ["a"] && againstHeld["a"]?.contains("Display 2") == true,
            "a shortcut a not-connected monitor holds blocks the edited row and names that monitor")
        check(
            ShortcutConflicts.find([(id: "b", name: "Right", spec: nil)], others: held).isEmpty,
            "clashes among not-connected monitors alone give no message")

        let copy = ShortcutSpec.parse("cmd+c")!
        let standard = ShortcutConflicts.find([
            (id: "a", name: "Left", spec: copy), (id: "b", name: "Right", spec: ShortcutSpec.parse("cmd+shift+z")!),
        ])
        check(
            standard["a"]?.contains("Copy") == true && standard["b"]?.contains("Redo") == true,
            "standard app shortcuts like ⌘C and ⌘⇧Z block saving")
        check(
            ShortcutConflicts.find([(id: "a", name: "Left", spec: ShortcutSpec.parse("ctrl+alt+c")!)]).isEmpty,
            "⌃⌥C is not mistaken for ⌘C")
        check(
            ShortcutConflicts.appWarning(for: ShortcutSpec.parse("cmd+1")!) != nil
                && ShortcutConflicts.appWarning(for: copy) == nil
                && ShortcutConflicts.appWarning(for: ShortcutSpec.parse("ctrl+alt+cmd+k")!) == nil,
            "other Command-only keys warn; standard and multi-modifier keys do not")

        check(
            MonitorPolicy.canForget(uuid: "x", online: [], disabled: [])
                && !MonitorPolicy.canForget(uuid: "x", online: ["x"], disabled: [])
                && !MonitorPolicy.canForget(uuid: "x", online: [], disabled: ["x"]),
            "only offline monitors Blackout did not disconnect can be forgotten")
        check(
            MonitorPolicy.isActionable(uuid: "x", online: ["x"], disabled: [])
                && MonitorPolicy.isActionable(uuid: "x", online: [], disabled: ["x"])
                && MonitorPolicy.isActionable(uuid: "x", online: ["x"], disabled: ["x"])
                && !MonitorPolicy.isActionable(uuid: "x", online: [], disabled: [])
                && !MonitorPolicy.isActionable(uuid: "x", online: ["y"], disabled: ["z"]),
            "the menu and shortcuts cover online monitors and ones Blackout disconnected, nothing else")
        check(
            MonitorPolicy.canIdentify(right, disabled: []) && !MonitorPolicy.canIdentify(right, disabled: ["right"])
                && !MonitorPolicy.canIdentify(
                    MonitorRecord(uuid: "x", alias: "X", x: 0, isBuiltIn: false, active: false), disabled: []),
            "only active monitors Blackout has not turned off can be identified")
        let unplugged = MonitorRecord(uuid: "stale", alias: "Display 2", x: -1000, isBuiltIn: false, active: false)
        let parked = MonitorRecord(uuid: "parked", alias: "Desk", x: 100, isBuiltIn: false, active: false)
        let lid = MonitorRecord(uuid: "lid", alias: "Built-in", x: -2000, isBuiltIn: true, active: false)
        let groups = MonitorPolicy.settingsGroups(
            [lid, left, unplugged, parked, right, other], online: ["left", "right"], disabled: ["parked"])
        check(
            groups.editable.map(\.uuid) == ["left", "parked", "right"]
                && groups.notConnected.map(\.uuid) == ["stale", "other"],
            "Settings edits online and Blackout-disconnected monitors in order; the rest are not connected")
        check(
            MonitorPolicy.settingsGroups([lid, left], online: ["left"], disabled: []).notConnected.isEmpty,
            "a built-in display is in neither Settings group, and without stale records there is no second group")

        let mode = InputSwitchSetting(macInput: 0x0F, otherInput: 0x1B)
        check(
            InputSwitchPolicy.toggleTarget(current: 0x0F, setting: mode, switched: false) == 0x1B,
            "toggle from the Mac goes to the other computer")
        check(
            InputSwitchPolicy.toggleTarget(current: 0x1B, setting: mode, switched: false) == 0x0F,
            "toggle from elsewhere comes back to the Mac")
        check(
            InputSwitchPolicy.toggleTarget(current: 0x11, setting: mode, switched: false) == 0x0F,
            "an unexpected input also comes back to the Mac")
        check(
            InputSwitchPolicy.toggleTarget(current: nil, setting: mode, switched: true) == 0x0F
                && InputSwitchPolicy.toggleTarget(current: nil, setting: mode, switched: false) == 0x1B,
            "without a reading, the away record decides")
        check(
            InputSwitchPolicy.defaultOtherInput(inputs: [0x1B, 0x0F, 0x11], macInput: 0x0F) == 0x1B
                && InputSwitchPolicy.defaultOtherInput(inputs: [0x0F, 0x11], macInput: 0x0F) == 0x11
                && InputSwitchPolicy.defaultOtherInput(inputs: [0x0F], macInput: 0x0F) == nil,
            "default other input prefers USB-C")

        let clearSuite = "com.miketomkins.Blackout.tests.clear.\(UUID().uuidString)"
        let cleared = PreferencesStore(suiteName: clearSuite)
        let pair = [
            MonitorRecord(uuid: "left", alias: "", x: 0, isBuiltIn: false),
            MonitorRecord(uuid: "right", alias: "", x: 100, isBuiltIn: false),
        ]
        cleared.seedDefaults(pair)
        cleared.setShortcut(nil, for: "right")
        cleared.seedDefaults(pair)
        check(
            cleared.shortcut(for: "right") == nil && cleared.hasShortcutSetting(for: "right"),
            "a cleared shortcut is not re-seeded")
        UserDefaults(suiteName: clearSuite)?.removePersistentDomain(forName: clearSuite)
        updateChecks()
        quitPolicyChecks()
        menuRowChecks()
        print("Blackout core tests: PASS (\(checks) assertions)")
    }
}

func quitEvent(_ eventClass: AEEventClass, _ eventID: AEEventID, reason: OSType?) -> NSAppleEventDescriptor {
    let event = NSAppleEventDescriptor(
        eventClass: eventClass, eventID: eventID, targetDescriptor: nil,
        returnID: AEReturnID(kAutoGenerateReturnID), transactionID: AETransactionID(kAnyTransactionID))
    if let reason {
        event.setAttribute(NSAppleEventDescriptor(enumCode: reason), forKeyword: AEKeyword(kAEQuitReason))
    }
    return event
}

func quitPolicyChecks() {
    let core = AEEventClass(kCoreEventClass)
    let quit = AEEventID(kAEQuitApplication)
    check(!QuitPolicy.isSystemQuit(nil), "a Quit chosen in the app (no Apple event) is not a system quit")
    check(!QuitPolicy.isSystemQuit(quitEvent(core, quit, reason: nil)), "a scripted quit without a reason is not")
    let reasons: [OSType] = [
        OSType(kAELogOut), OSType(kAEReallyLogOut), OSType(kAERestart), OSType(kAEShutDown),
        OSType(kAEShowRestartDialog), OSType(kAEShowShutdownDialog),
    ]
    for reason in reasons {
        check(
            QuitPolicy.isSystemQuit(quitEvent(core, quit, reason: reason)),
            "loginwindow's quit with reason \(reason) is a system quit")
    }
    check(
        !QuitPolicy.isSystemQuit(quitEvent(core, AEEventID(kAEOpenApplication), reason: OSType(kAERestart))),
        "only the quit event counts, even if another event carries a reason")
}

func menuRowChecks() {
    let left = MonitorRecord(uuid: "left", alias: "Left", x: 0, isBuiltIn: false)
    let right = MonitorRecord(uuid: "right", alias: "Right", x: 3840, isBuiltIn: false)
    let leftOff = MonitorRecord(uuid: "left", alias: "Left", x: 0, isBuiltIn: false, active: false)
    let builtIn = MonitorRecord(uuid: "builtin", alias: "Built-in", x: -1512, isBuiltIn: true)
    let builtInOff = MonitorRecord(uuid: "builtin", alias: "Built-in", x: -1512, isBuiltIn: true, active: false)
    let mode = InputSwitchSetting(macInput: 0x0F, otherInput: 0x1B)
    check(DDC.inputName(0x0F) == "DisplayPort" && DDC.inputName(0x1B) == "USB-C", "input names used below")

    let both = MonitorMenu.rows(monitors: [left, right], switched: [], inputSwitch: [:], busy: false)
    check(both.map(\.title) == ["Left", "Right"], "rows show each monitor's name only")
    check(both.allSatisfy { $0.state == .on && $0.isEnabled }, "two active monitors are both checked and enabled")
    check(
        both.first?.help == "Disconnect Left" && both.first?.detail == nil,
        "an active monitor's help says Disconnect, with no detail")

    let oneOff = MonitorMenu.rows(monitors: [leftOff, right], switched: [], inputSwitch: [:], busy: false)
    check(
        oneOff.first?.state == .off && oneOff.first?.isEnabled == true && oneOff.first?.help == "Reconnect Left",
        "a monitor Blackout disconnected is unchecked and offers Reconnect")
    check(
        oneOff.last?.state == .on && oneOff.last?.isEnabled == false
            && oneOff.last?.help == "The last active display stays on.",
        "the last active display stays listed but dimmed, and says why")
    let alone = MonitorMenu.rows(monitors: [right], switched: [], inputSwitch: [:], busy: false)
    check(
        alone.count == 1 && alone.first?.isEnabled == false && alone.first?.help == MonitorMenu.lastActiveDisplayHelp,
        "a single external display cannot be disconnected")

    let withBuiltIn = MonitorMenu.rows(monitors: [builtIn, right], switched: [], inputSwitch: [:], busy: false)
    check(
        withBuiltIn.map(\.uuid) == ["right"] && withBuiltIn.first?.isEnabled == true
            && withBuiltIn.first?.help == "Disconnect Right",
        "the built-in display has no row but still counts, so the external can be disconnected")
    check(
        MonitorMenu.rows(monitors: [builtIn], switched: [], inputSwitch: [:], busy: false).isEmpty,
        "a built-in display alone gives no rows")

    let away = MonitorMenu.rows(monitors: [right], switched: ["right"], inputSwitch: ["right": mode], busy: false)
    let expectedAway = MonitorMenuRow(
        uuid: "right", title: "Right", state: .away, detail: "On USB-C", isEnabled: true,
        help: "Bring Right back to DisplayPort")
    check(away.last == expectedAway, "a switched monitor shows a dash, where it is, and Bring back as help")
    check(
        expectedAway.titleWithDetail == "Right (on USB-C)" && both.first?.titleWithDetail == "Left",
        "before macOS 14.4 the detail goes in the title")
    let onMac = MonitorMenu.rows(monitors: [right], switched: [], inputSwitch: ["right": mode], busy: false)
    check(
        onMac.first?.state == .on && onMac.first?.detail == nil && onMac.first?.isEnabled == true
            && onMac.first?.help == "Send Right to USB-C",
        "a Switch input monitor on the Mac is checked and enabled even as the last display")

    let busy = MonitorMenu.rows(
        monitors: [builtIn, leftOff, right], switched: ["right"], inputSwitch: ["right": mode], busy: true)
    check(
        busy.count == 2 && busy.allSatisfy { !$0.isEnabled && $0.help == nil },
        "while a change is running every row is dimmed")
    check(busy.last?.state == .away && busy.last?.detail == "On USB-C", "a dimmed row still shows its state")

    check(
        !MonitorMenu.canReconnectAll(monitors: [builtInOff, left, right], switched: []),
        "Reconnect All has nothing to do when every external monitor is on")
    check(
        MonitorMenu.canReconnectAll(monitors: [builtIn, leftOff, right], switched: []),
        "Reconnect All is available when a monitor is off")
    check(
        MonitorMenu.canReconnectAll(monitors: [left, right], switched: ["right"]),
        "Reconnect All is available when a monitor is away")
}
