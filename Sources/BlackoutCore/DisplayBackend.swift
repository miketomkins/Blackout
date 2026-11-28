import AppKit
import ApplicationServices
import CoreGraphics
import Darwin
import Foundation

// Private Apple ABI independently verified against displayplacer's Header.h,
// git blob f8bf91b07f795d9fa6ed145bab7511a7c2527b69. Original implementation.
@_silgen_name("CGDisplayCreateUUIDFromDisplayID") private func displayUUID(_ id: CGDirectDisplayID) -> Unmanaged<
    CFUUID
>?
@_silgen_name("CGSConfigureDisplayEnabled") private func configureEnabled(
    _ config: CGDisplayConfigRef, _ id: CGDirectDisplayID, _ enabled: Bool
) -> Int32

public enum BlackoutError: LocalizedError, CustomStringConvertible {
    case unsafe(String)
    case unavailable(String)
    case failed(String)
    public var description: String {
        switch self {
        case .unsafe(let s), .unavailable(let s), .failed(let s): return s
        }
    }
    public var errorDescription: String? { description }
}

public protocol DisplayHardware {
    func snapshot() throws -> [MonitorRecord]
    func identity(for id: UInt32) -> String?
    func apply(id: UInt32, enabled: Bool) throws
}

public final class NativeDisplayHardware: DisplayHardware {
    public init() {}
    public func identity(for id: UInt32) -> String? {
        guard let uuid = displayUUID(id)?.takeRetainedValue() else { return nil }
        return CFUUIDCreateString(nil, uuid) as String?
    }
    public func snapshot() throws -> [MonitorRecord] {
        var ids = [CGDirectDisplayID](repeating: 0, count: 64)
        var count: UInt32 = 0
        let error = CGGetOnlineDisplayList(64, &ids, &count)
        guard error == .success else { throw BlackoutError.failed("Cannot read display state (\(error.rawValue)).") }
        // A display can briefly report no UUID around wake or reconfiguration. Skip it rather than fail the
        // whole list; undercounting active displays only makes the last-display guard more conservative.
        return ids.prefix(Int(count)).compactMap { id in
            guard let uuid = identity(for: id) else { return nil }
            let b = CGDisplayBounds(id)
            return MonitorRecord(
                uuid: uuid, alias: "Display", x: Int(b.origin.x), isBuiltIn: CGDisplayIsBuiltin(id) != 0, displayID: id,
                active: CGDisplayIsActive(id) != 0, y: Int(b.origin.y))
        }
    }
    public func apply(id: UInt32, enabled: Bool) throws {
        var config: CGDisplayConfigRef?
        let begin = CGBeginDisplayConfiguration(&config)
        guard begin == .success, let config else {
            throw BlackoutError.failed("Cannot begin display change (\(begin.rawValue)).")
        }
        let changed = configureEnabled(config, id, enabled)
        guard changed == 0 else {
            CGCancelDisplayConfiguration(config)
            throw BlackoutError.failed("macOS refused the display change (\(changed)). The monitor may be unplugged.")
        }
        let committed = CGCompleteDisplayConfiguration(config, .forSession)
        guard committed == .success else {
            throw BlackoutError.failed("macOS could not commit the display change (\(committed.rawValue)).")
        }
    }
}

public final class DisplayBackend {
    private let hardware: DisplayHardware
    private let lockPath: String
    private let settleTimeout: TimeInterval
    private let lockTimeout: TimeInterval
    private let ddcChannel: (MonitorRecord) -> DDCTransport?
    private let ddcSleep: (UInt32) -> Void
    public init(
        hardware: DisplayHardware = NativeDisplayHardware(), lockPath: String? = nil, settleTimeout: TimeInterval = 3,
        lockTimeout: TimeInterval = DisplayBackend.defaultLockTimeout,
        ddcChannel: @escaping (MonitorRecord) -> DDCTransport? = { NativeDDCTransport.forDisplay($0.displayID) },
        ddcSleep: @escaping (UInt32) -> Void = { usleep($0) }
    ) {
        self.hardware = hardware
        self.settleTimeout = settleTimeout
        self.lockTimeout = lockTimeout
        self.ddcChannel = ddcChannel
        self.ddcSleep = ddcSleep
        self.lockPath = lockPath ?? (NSHomeDirectory() + "/Library/Application Support/Blackout/display.lock")
    }
    /// Live displays merged with every remembered monitor, including ones that are not plugged in.
    public func enumerate(store: PreferencesStore, remember: Bool = true) throws -> [MonitorRecord] {
        try inventory(store: store, remember: remember).all
    }
    /// Monitors Blackout can act on right now (MonitorPolicy.isActionable): online, or disconnected by Blackout.
    /// The menu and the global shortcuts use this; Settings and the CLI use enumerate, which also lists unplugged ones.
    public func actionableMonitors(store: PreferencesStore) throws -> [MonitorRecord] {
        let found = try inventory(store: store, remember: true)
        let disabled = store.disabledUUIDs
        return found.all.filter { MonitorPolicy.isActionable(uuid: $0.uuid, online: found.online, disabled: disabled) }
    }
    /// The monitors Reconnect All and --connect-all try: actionable, not active and not built in. A remembered monitor
    /// that is unplugged is left out, because reconnecting it can only fail after waiting for macOS to confirm.
    public func monitorsToReconnect(store: PreferencesStore) throws -> [MonitorRecord] {
        try actionableMonitors(store: store).filter { !$0.active && !$0.isBuiltIn }
    }
    private typealias Inventory = (all: [MonitorRecord], online: Set<String>)
    /// One snapshot gives both the merged list and the set macOS reports online, so the two always agree.
    private func inventory(store: PreferencesStore, remember: Bool) throws -> Inventory {
        store.reload()
        let live = try hardware.snapshot()
        var known = Dictionary(uniqueKeysWithValues: store.knownMonitors.map { ($0.uuid, $0) })
        for key in Array(known.keys) { known[key]?.active = false }
        for m in live { known[m.uuid] = m }
        var all = Array(known.values).sorted { $0.x == $1.x ? $0.uuid < $1.uuid : $0.x < $1.x }
        if remember {
            store.seedDefaults(all, online: Set(live.map(\.uuid)))
            store.remember(all)
        }
        all = all.map { m in
            var value = m
            value.alias = store.alias(for: m.uuid, fallback: m.alias)
            return value
        }
        return (all: all, online: Set(live.map(\.uuid)))
    }
    /// UUIDs macOS currently reports online, including asleep or inactive displays.
    public func onlineUUIDs() throws -> Set<String> { Set(try hardware.snapshot().map(\.uuid)) }
    public func forget(uuid: String, store: PreferencesStore) throws {
        try withLock {
            store.reload()
            guard !store.disabledUUIDs.contains(uuid) else {
                throw BlackoutError.unsafe("Blackout disconnected this monitor. Reconnect it before forgetting it.")
            }
            guard MonitorPolicy.canForget(uuid: uuid, online: try onlineUUIDs(), disabled: store.disabledUUIDs) else {
                throw BlackoutError.unsafe(
                    "This monitor is connected. Only monitors that aren't connected can be forgotten.")
            }
            store.forget(uuid: uuid)
        }
    }
    /// Clears "Blackout turned this off" for monitors macOS reports active again. Display changes are session-scoped
    /// (.forSession in NativeDisplayHardware.apply), so after a logout or restart every monitor comes back on its own.
    public func clearStaleDisabled(store: PreferencesStore) throws {
        try withLock {
            store.reload()
            let active = Set(try hardware.snapshot().filter(\.active).map(\.uuid))
            for uuid in store.disabledUUIDs where active.contains(uuid) {
                store.setDisabled(uuid: uuid, disabled: false)
            }
        }
    }
    public func setEnabled(uuid: String, enabled: Bool, store: PreferencesStore) throws {
        try change(uuid: uuid, desired: enabled, store: store)
    }
    public func toggle(uuid: String, store: PreferencesStore) throws {
        try change(uuid: uuid, desired: nil, store: store)
    }
    private func change(uuid: String, desired: Bool?, store: PreferencesStore) throws {
        try withLock {
            store.reload()
            let live = try hardware.snapshot()
            let current = live.first { $0.uuid == uuid }
            let enabled = desired ?? !(current?.active ?? false)
            guard let target = current ?? store.knownMonitors.first(where: { $0.uuid == uuid }) else {
                throw BlackoutError.unavailable(
                    "Monitor is not known. Connect it normally once so Blackout can identify it.")
            }
            guard target.displayID != 0 else {
                throw BlackoutError.unavailable("No saved display address. Reconnect the monitor normally first.")
            }
            if enabled, current?.active == true {
                store.setDisabled(uuid: uuid, disabled: false)
                return
            }
            if !enabled {
                guard MonitorPolicy.canDisable(target: target, active: live) else {
                    throw BlackoutError.unsafe(
                        "The last active display must stay on. Built-in displays are also protected.")
                }
                guard hardware.identity(for: target.displayID) == uuid else {
                    throw BlackoutError.unsafe("Monitor identity changed; nothing was disconnected.")
                }
            } else {
                // A macOS-disconnected display has no live UUID. Only connect may
                // use its saved runtime ID, never disconnect. Reject recycled IDs.
                if let conflict = live.first(where: { $0.displayID == target.displayID }), conflict.uuid != uuid {
                    throw BlackoutError.unsafe(
                        "The monitor address belongs to a different display. Reconnect it normally first.")
                }
                if let identity = hardware.identity(for: target.displayID), identity != uuid {
                    throw BlackoutError.unsafe("Saved monitor identity no longer matches.")
                }
            }
            store.remember(live + (current == nil ? [target] : []))
            if !enabled { recordReturnInput(for: target, store: store) }
            if !enabled { store.setDisabled(uuid: uuid, disabled: true) }
            do { try hardware.apply(id: target.displayID, enabled: enabled) } catch {
                if !enabled, (try? hardware.snapshot().contains(where: { $0.uuid == uuid && $0.active })) == true {
                    store.setDisabled(uuid: uuid, disabled: false)
                }
                throw error
            }
            // The change is already applied: a snapshot failing mid-reconfiguration means "not confirmed yet", not an error.
            let end = Date().addingTimeInterval(settleTimeout)
            var latest = try? hardware.snapshot()
            while latest.map({ $0.contains(where: { $0.uuid == uuid && $0.active }) != enabled }) ?? true, Date() < end
            {
                Thread.sleep(forTimeInterval: 0.08)
                latest = (try? hardware.snapshot()) ?? latest
            }
            guard let state = latest, state.contains(where: { $0.uuid == uuid && $0.active }) == enabled else {
                throw BlackoutError.failed(
                    "macOS did not confirm the change. Use Reconnect All or reconnect the cable if necessary.")
            }
            guard state.contains(where: { $0.active }) else {
                throw BlackoutError.failed("No active display was reported. Reconnect the monitor normally.")
            }
            store.setDisabled(uuid: uuid, disabled: !enabled)
            store.remember(state)
            if enabled, let monitor = state.first(where: { $0.uuid == uuid }) {
                restoreReturnInput(for: monitor, store: store)
            }
        }
    }
    // Best effort and silent: monitors without DDC simply keep today's behavior. These run inside withLock, so they
    // use the DDC engine directly rather than the locked input-switch methods.
    private func recordReturnInput(for monitor: MonitorRecord, store: PreferencesStore) {
        guard !store.switchedUUIDs.contains(monitor.uuid), let channel = ddcChannel(monitor) else { return }
        let input =
            store.inputSwitch(for: monitor.uuid)?.macInput
            ?? (try? DDC(transport: channel, sleep: ddcSleep).currentInput())
        store.setReturnInput(input, for: monitor.uuid)
    }
    private func restoreReturnInput(for monitor: MonitorRecord, store: PreferencesStore) {
        guard let wanted = store.returnInput(for: monitor.uuid) else { return }
        store.setReturnInput(nil, for: monitor.uuid)
        guard let channel = ddcChannel(monitor) else { return }
        let ddc = DDC(transport: channel, sleep: ddcSleep)
        if (try? ddc.currentInput()) != wanted { try? ddc.switchInput(to: wanted) }
    }
    // MARK: Input switching (DDC/CI)

    public struct InputInfo: Equatable {
        public let current: UInt8
        public let inputs: [UInt8]
    }

    /// Reads a monitor's current input and its input list. The list comes from the monitor's capabilities string,
    /// read once (about a second over DDC) and cached; later calls only read the current input.
    public func inputInfo(uuid: String, store: PreferencesStore) throws -> InputInfo {
        try withLock {
            let ddc = try ddcForLiveMonitor(uuid: uuid, store: store)
            let current = try ddc.currentInput()
            // The monitor can come back on its own (say the other computer sleeps and auto-input picks the Mac),
            // so a reading of the Mac's input outranks Blackout's record of having sent it away.
            if store.switchedUUIDs.contains(uuid), current == store.inputSwitch(for: uuid)?.macInput {
                store.setSwitched(uuid: uuid, switched: false)
            }
            var inputs = store.knownInputs(for: uuid)
            if inputs.isEmpty, let caps = try? ddc.capabilities() {
                let listed = DDC.inputs(fromCapabilities: caps)
                if !listed.isEmpty {
                    inputs = listed
                    store.setKnownInputs(listed, for: uuid)
                }
            }
            return InputInfo(current: current, inputs: inputs)
        }
    }

    /// Sends the monitor to the other computer, or back to the Mac if it's away. Returns the new input.
    @discardableResult public func toggleInput(uuid: String, store: PreferencesStore) throws -> UInt8 {
        try withLock {
            let setting = try inputSetting(uuid: uuid, store: store)
            let ddc = try ddcForLiveMonitor(uuid: uuid, store: store)
            let target = InputSwitchPolicy.toggleTarget(
                current: try? ddc.currentInput(), setting: setting, switched: store.switchedUUIDs.contains(uuid))
            try ddc.switchInput(to: target)
            store.setSwitched(uuid: uuid, switched: target != setting.macInput)
            return target
        }
    }

    /// Brings a monitor back to the Mac's input (Reconnect All, Quit). A monitor that isn't plugged into the Mac at
    /// all is skipped, not an error: it stays recorded as away, so Reconnect All brings it back once it's plugged in.
    public func returnInputToMac(uuid: String, store: PreferencesStore) throws {
        try withLock {
            let setting = try inputSetting(uuid: uuid, store: store)
            if !store.disabledUUIDs.contains(uuid), !(try onlineUUIDs().contains(uuid)) { return }
            let ddc = try ddcForLiveMonitor(uuid: uuid, store: store)
            try ddc.switchInput(to: setting.macInput)
            store.setSwitched(uuid: uuid, switched: false)
        }
    }

    private func inputSetting(uuid: String, store: PreferencesStore) throws -> InputSwitchSetting {
        store.reload()
        guard let setting = store.inputSwitch(for: uuid) else {
            throw BlackoutError.unavailable("This monitor isn't set to switch inputs. Choose Switch input in Settings.")
        }
        return setting
    }

    /// A DDC write only helps if the Mac is driving the monitor: a Blackout-disconnected display shows nothing on
    /// the Mac's input. So require the monitor to be on the desktop and not disconnected by Blackout.
    private func ddcForLiveMonitor(uuid: String, store: PreferencesStore) throws -> DDC {
        store.reload()
        guard !store.disabledUUIDs.contains(uuid) else {
            throw BlackoutError.unsafe("Blackout has this monitor disconnected. Reconnect it before switching inputs.")
        }
        guard let monitor = try hardware.snapshot().first(where: { $0.uuid == uuid && $0.active }) else {
            throw BlackoutError.unavailable("This monitor isn't on the Mac's desktop right now.")
        }
        guard let channel = ddcChannel(monitor) else {
            throw BlackoutError.unavailable("Blackout can't find this monitor's DDC connection.")
        }
        return DDC(transport: channel, sleep: ddcSleep)
    }

    /// How long a second operation waits before calling the first one stuck. It must outlast the longest legitimate
    /// hold: a change waits up to settleTimeout (3 s) for macOS, then a reconnect can restore the monitor's input
    /// over DDC (a read of up to ~0.5 s, then a switch verified for up to ~3 s), about 6.5 s in all.
    public static let defaultLockTimeout: TimeInterval = 10

    private func withLock<T>(_ body: () throws -> T) throws -> T {
        let parent = URL(fileURLWithPath: lockPath).deletingLastPathComponent()
        try FileManager.default.createDirectory(
            at: parent, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
        let fd = open(lockPath, O_CREAT | O_RDWR | O_NOFOLLOW, 0o600)
        guard fd >= 0 else { throw BlackoutError.failed("Cannot open display-operation lock.") }
        defer {
            flock(fd, LOCK_UN)
            close(fd)
        }
        let end = Date().addingTimeInterval(lockTimeout)
        while flock(fd, LOCK_EX | LOCK_NB) != 0 {
            guard Date() < end else { throw BlackoutError.failed("Another display operation is busy. Try again.") }
            Thread.sleep(forTimeInterval: 0.02)
        }
        return try body()
    }
}
