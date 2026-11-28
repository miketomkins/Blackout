import Foundation

/// One monitor's row in the menu-bar menu, as plain data so the rules can be checked without AppKit.
public struct MonitorMenuRow: Equatable {
    /// The mark the row shows: a checkmark on the Mac's desktop, none when Blackout disconnected the monitor,
    /// a dash when a Switch input monitor is on the other computer.
    public enum State: Equatable {
        case on
        case off
        case away
    }
    public var uuid: String
    /// The monitor's name only; the state is shown by the mark, not by a verb.
    public var title: String
    public var state: State
    /// Where an away monitor is, such as "On USB-C"; nil otherwise.
    public var detail: String?
    public var isEnabled: Bool
    /// What a click does, or why the row is dimmed; the menu uses it as the tooltip and accessibility help.
    public var help: String?
    public init(uuid: String, title: String, state: State, detail: String?, isEnabled: Bool, help: String?) {
        self.uuid = uuid
        self.title = title
        self.state = state
        self.detail = detail
        self.isEnabled = isEnabled
        self.help = help
    }
    /// The title with the detail inline, for macOS before 14.4 where menu items have no subtitle: "Right (on USB-C)".
    public var titleWithDetail: String {
        guard let detail else { return title }
        return "\(title) (\(detail.prefix(1).lowercased())\(detail.dropFirst()))"
    }
}

public enum MonitorMenu {
    public static let lastActiveDisplayHelp = "The last active display stays on."

    /// Builds the menu's monitor rows. Pass backend.actionableMonitors with built-in displays included: they get no
    /// row, because they can never be toggled, but they still count toward the last active display.
    /// inputSwitch holds the Switch input setting of each monitor in that mode; a monitor without one disconnects.
    public static func rows(
        monitors: [MonitorRecord], switched: Set<String>, inputSwitch: [String: InputSwitchSetting], busy: Bool
    ) -> [MonitorMenuRow] {
        let activeCount = monitors.filter(\.active).count
        var rows: [MonitorMenuRow] = []
        for display in monitors where !display.isBuiltIn {
            let name = display.alias
            var state: MonitorMenuRow.State = display.active ? .on : .off
            var detail: String?
            let isEnabled: Bool
            var help: String?
            if let setting = inputSwitch[display.uuid] {
                // Switch input mode: the display stays on the desktop, so the last-display guard doesn't apply.
                isEnabled = !busy && display.active
                if switched.contains(display.uuid) {
                    state = .away
                    detail = "On \(DDC.inputName(setting.otherInput))"
                    if isEnabled { help = "Bring \(name) back to \(DDC.inputName(setting.macInput))" }
                } else if isEnabled {
                    help = "Send \(name) to \(DDC.inputName(setting.otherInput))"
                }
            } else {
                isEnabled = !busy && (!display.active || activeCount > 1)
                if !display.active {
                    help = "Reconnect \(name)"
                } else if activeCount > 1 {
                    help = "Disconnect \(name)"
                } else {
                    help = lastActiveDisplayHelp
                }
            }
            let row = MonitorMenuRow(
                uuid: display.uuid, title: name, state: state, detail: detail, isEnabled: isEnabled,
                help: busy ? nil : help)
            rows.append(row)
        }
        return rows
    }

    /// Whether Reconnect All has anything to do: an external monitor in the list is not active, or Blackout sent a
    /// monitor to the other computer. Pass the same list as rows.
    public static func canReconnectAll(monitors: [MonitorRecord], switched: Set<String>) -> Bool {
        !switched.isEmpty || monitors.contains { !$0.isBuiltIn && !$0.active }
    }
}
