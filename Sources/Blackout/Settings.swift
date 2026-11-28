import AppKit
import BlackoutCore
import ServiceManagement

final class SettingsViewController: NSViewController {
    weak var delegate: AppDelegate?
    var fields: [String: (NSTextField, ShortcutRecorder)] = [:]
    var rows: [String: NSStackView] = [:]
    var inputControls: [String: InputControls] = [:]
    /// Remembered monitors that aren't connected: shown read-only with Forget, but their saved names and shortcuts
    /// still count in the conflict checks, because they would clash once plugged back in.
    var notConnected: [ShortcutConflicts.Assignment] = []
    var notConnectedGroup: NSStackView?
    var forgetAllButton: NSButton?
    var systemWarnings: [String: String] = [:]
    var nameWarnings: [String: String] = [:]
    let displayIdentifier = DisplayIdentifier()
    let feedback = NSTextField(wrappingLabelWithString: "")
    let login = NSButton(checkboxWithTitle: "Launch Blackout at login", target: nil, action: nil)
    let loginStatus = NSTextField(wrappingLabelWithString: "")
    init(delegate: AppDelegate) {
        self.delegate = delegate
        super.init(nibName: nil, bundle: nil)
    }
    required init?(coder: NSCoder) { fatalError("init(coder:) is not supported") }
    override func loadView() {
        view = NSView(frame: NSRect(x: 0, y: 0, width: 650, height: 420))
        view.setAccessibilityIdentifier("blackout.settings")
        let stack = NSStackView()
        stack.orientation = .vertical
        stack.alignment = .leading
        stack.spacing = 14
        stack.translatesAutoresizingMaskIntoConstraints = false
        view.addSubview(stack)
        NSLayoutConstraint.activate([
            stack.leadingAnchor.constraint(equalTo: view.leadingAnchor, constant: 26),
            stack.trailingAnchor.constraint(equalTo: view.trailingAnchor, constant: -26),
            stack.topAnchor.constraint(equalTo: view.topAnchor, constant: 24),
            stack.bottomAnchor.constraint(lessThanOrEqualTo: view.bottomAnchor, constant: -20),
        ])
        let title = NSTextField(labelWithString: "Your monitors. One shortcut away.")
        title.font = .boldSystemFont(ofSize: 20)
        stack.addArrangedSubview(title)
        let help = NSTextField(
            wrappingLabelWithString:
                "A shortcut disconnects a monitor from macOS, or switches its input to your other computer. The last active display stays on."
        )
        help.textColor = .secondaryLabelColor
        stack.addArrangedSubview(help)
        do {
            if let d = delegate {
                let online = (try? d.backend.onlineUUIDs()) ?? []
                let disabled = d.store.disabledUUIDs
                let groups = try MonitorPolicy.settingsGroups(
                    d.backend.enumerate(store: d.store), online: online, disabled: disabled)
                for monitor in groups.editable {
                    let container = editorRow(for: monitor, delegate: d, online: online, disabled: disabled)
                    stack.addArrangedSubview(container)
                    rows[monitor.uuid] = container
                }
                if groups.editable.isEmpty {
                    let empty = NSTextField(labelWithString: "No monitors connected.")
                    empty.textColor = .secondaryLabelColor
                    stack.addArrangedSubview(empty)
                }
                if !groups.notConnected.isEmpty {
                    stack.addArrangedSubview(notConnectedRows(for: groups.notConnected, store: d.store))
                }
            }
        } catch { feedback.stringValue = error.localizedDescription }
        let hint = NSTextField(
            wrappingLabelWithString:
                "Click a shortcut, then press the keys: a letter or digit with ⌃, ⌥ or ⌘ (⇧ optional). Esc cancels; Delete clears. Reconnect All always uses ⌃⌥0. Keys refer to US physical key positions."
        )
        hint.font = .systemFont(ofSize: 11)
        hint.textColor = .secondaryLabelColor
        stack.addArrangedSubview(hint)
        let save = NSButton(title: "Save Changes", target: self, action: #selector(saveChanges))
        save.bezelStyle = .rounded
        save.setAccessibilityIdentifier("blackout.save")
        stack.addArrangedSubview(save)
        feedback.font = .systemFont(ofSize: 12)
        feedback.setAccessibilityIdentifier("blackout.feedback")
        feedback.stringValue = delegate?.shortcutError ?? ""
        stack.addArrangedSubview(feedback)
        let line = NSBox()
        line.boxType = .separator
        line.widthAnchor.constraint(equalToConstant: 590).isActive = true
        stack.addArrangedSubview(line)
        login.target = self
        login.action = #selector(loginChanged)
        login.setAccessibilityIdentifier("blackout.launchAtLogin")
        stack.addArrangedSubview(login)
        loginStatus.font = .systemFont(ofSize: 11)
        loginStatus.textColor = .secondaryLabelColor
        loginStatus.setAccessibilityIdentifier("blackout.loginStatus")
        stack.addArrangedSubview(loginStatus)
        refreshLogin()
        view.frame.size.height = Self.height(editable: fields.count, notConnected: notConnected.count)
        evaluateConflicts(showSummary: false)
        refreshInputs()
    }
    /// About 72 points per full editor (or the "No monitors connected." line), and 34 per one-line row
    /// plus 34 for the "Not connected" header when that group is shown.
    static func height(editable: Int, notConnected: Int) -> CGFloat {
        let editors = max(editable, 1) * 72
        let stale = notConnected == 0 ? 0 : 34 + notConnected * 34
        return CGFloat(325 + editors + stale)
    }

    /// The two-line editor for a monitor Blackout can act on: name, shortcut, status and Identify, then what the
    /// shortcut does. Registers the fields and input controls that saving and the conflict checks use.
    func editorRow(for monitor: MonitorRecord, delegate d: AppDelegate, online: Set<String>, disabled: Set<String>)
        -> NSStackView
    {
        let row = NSStackView()
        row.orientation = .horizontal
        row.spacing = 12
        let name = NSTextField(string: monitor.alias)
        name.setAccessibilityIdentifier("monitor.name.\(monitor.uuid)")
        name.setAccessibilityLabel("\(monitor.alias) monitor name")
        name.widthAnchor.constraint(equalToConstant: 180).isActive = true
        name.delegate = self
        let shortcut = ShortcutRecorder(spec: d.store.shortcut(for: monitor.uuid))
        shortcut.setAccessibilityIdentifier("monitor.shortcut.\(monitor.uuid)")
        shortcut.setAccessibilityLabel("\(monitor.alias) shortcut")
        shortcut.widthAnchor.constraint(equalToConstant: 190).isActive = true
        shortcut.onChange = { [weak self] _ in self?.evaluateConflicts() }
        shortcut.onRecordingChange = { [weak d] recording in
            if recording { d?.hotkeys.suspend() } else { d?.hotkeys.resume() }
        }
        let status =
            disabled.contains(monitor.uuid)
            ? "Off (Blackout)"
            : monitor.active ? "Connected" : online.contains(monitor.uuid) ? "Inactive" : "Not connected"
        let state = NSTextField(labelWithString: status)
        state.textColor = .secondaryLabelColor
        state.widthAnchor.constraint(equalToConstant: 100).isActive = true
        row.addArrangedSubview(name)
        row.addArrangedSubview(shortcut)
        row.addArrangedSubview(state)
        if MonitorPolicy.canIdentify(monitor, disabled: disabled) {
            let identify = NSButton(title: "Identify", target: self, action: #selector(identifyMonitor(_:)))
            identify.bezelStyle = .rounded
            identify.identifier = NSUserInterfaceItemIdentifier(monitor.uuid)
            identify.setAccessibilityIdentifier("monitor.identify.\(monitor.uuid)")
            identify.setAccessibilityLabel("Identify \(monitor.alias)")
            identify.toolTip = "Outline this monitor in red for a moment."
            row.addArrangedSubview(identify)
        }
        let container = NSStackView(views: [row])
        container.orientation = .vertical
        container.alignment = .leading
        container.spacing = 6
        let controls = InputControls(uuid: monitor.uuid, target: self, action: #selector(inputControlsChanged(_:)))
        controls.load(setting: d.store.inputSwitch(for: monitor.uuid), inputs: d.store.knownInputs(for: monitor.uuid))
        if !monitor.active || disabled.contains(monitor.uuid) {
            controls.setUnavailable(
                "Connect this monitor to change what its shortcut does.", note: "Reconnect to change")
        }
        container.addArrangedSubview(controls.row)
        inputControls[monitor.uuid] = controls
        fields[monitor.uuid] = (name, shortcut)
        return container
    }

    /// The "Not connected" group: a header with Forget All, then one read-only line per monitor with Forget.
    /// Records the monitors in notConnected so the conflict checks still see their names and shortcuts.
    func notConnectedRows(for monitors: [MonitorRecord], store: PreferencesStore) -> NSStackView {
        let group = NSStackView()
        group.orientation = .vertical
        group.alignment = .leading
        group.spacing = 8
        let header = NSStackView()
        header.orientation = .horizontal
        header.spacing = 12
        let heading = NSTextField(labelWithString: "Not connected")
        heading.font = .boldSystemFont(ofSize: NSFont.smallSystemFontSize)
        // As wide as the name and shortcut columns below, so Forget All sits above the Forget buttons.
        heading.widthAnchor.constraint(equalToConstant: 382).isActive = true
        header.addArrangedSubview(heading)
        let forgetAll = NSButton(title: "Forget All", target: self, action: #selector(forgetAllMonitors(_:)))
        forgetAll.bezelStyle = .rounded
        forgetAll.setAccessibilityIdentifier("monitor.forgetAll")
        forgetAll.setAccessibilityLabel("Forget all monitors that aren't connected")
        forgetAll.toolTip = "Remove every monitor listed here that isn't connected."
        forgetAll.isHidden = monitors.count < 2
        header.addArrangedSubview(forgetAll)
        group.addArrangedSubview(header)
        for monitor in monitors {
            let spec = store.shortcut(for: monitor.uuid)
            let row = NSStackView()
            row.orientation = .horizontal
            row.spacing = 12
            let name = NSTextField(labelWithString: monitor.alias)
            name.lineBreakMode = .byTruncatingTail
            name.widthAnchor.constraint(equalToConstant: 180).isActive = true
            let shortcut = NSTextField(labelWithString: spec?.display ?? "No shortcut")
            shortcut.textColor = .secondaryLabelColor
            shortcut.widthAnchor.constraint(equalToConstant: 190).isActive = true
            let forget = NSButton(title: "Forget", target: self, action: #selector(forgetMonitor(_:)))
            forget.bezelStyle = .rounded
            forget.identifier = NSUserInterfaceItemIdentifier(monitor.uuid)
            forget.setAccessibilityIdentifier("monitor.forget.\(monitor.uuid)")
            forget.setAccessibilityLabel("Forget \(monitor.alias)")
            forget.toolTip = "Remove this monitor's name and shortcut. It comes back with defaults if connected again."
            row.addArrangedSubview(name)
            row.addArrangedSubview(shortcut)
            row.addArrangedSubview(forget)
            group.addArrangedSubview(row)
            rows[monitor.uuid] = row
            notConnected.append((id: monitor.uuid, name: monitor.alias, spec: spec))
        }
        notConnectedGroup = group
        forgetAllButton = forgetAll
        return group
    }

    /// Reads each connected monitor's current input and input list over DDC in the background.
    func refreshInputs() {
        guard let d = delegate else { return }
        let disabled = d.store.disabledUUIDs
        let live = Set(((try? d.backend.enumerate(store: d.store, remember: false)) ?? []).filter(\.active).map(\.uuid))
        for (uuid, controls) in inputControls where live.contains(uuid) && !disabled.contains(uuid) {
            controls.setChecking()
            DispatchQueue.global(qos: .userInitiated).async { [weak self, backend = d.backend, store = d.store] in
                let result = Result { try backend.inputInfo(uuid: uuid, store: store) }
                DispatchQueue.main.async {
                    guard let self, let controls = self.inputControls[uuid] else { return }
                    switch result {
                    case .success(let info):
                        // While Blackout has the monitor on the other computer, its current input isn't the Mac's.
                        let away = store.switchedUUIDs.contains(uuid)
                        controls.update(inputs: info.inputs, detectedMacInput: away ? nil : info.current)
                    case .failure(let error):
                        controls.setUnavailable("DDC isn't available: \(error.localizedDescription)")
                    }
                }
            }
        }
    }
    @objc func inputControlsChanged(_ sender: NSPopUpButton) {
        guard let uuid = sender.identifier?.rawValue else { return }
        inputControls[uuid]?.userChanged(sender)
    }
    // Flags duplicates, the reserved key and standard app shortcuts like ⌘C (blocking),
    // plus enabled macOS shortcuts, other Command-only combinations and repeated names (warning only).
    func evaluateConflicts(showSummary: Bool = true) {
        guard let d = delegate else { return }
        let rows = fields.map { (id: $0.key, name: $0.value.0.stringValue, spec: $0.value.1.spec) }
        let duplicates = ShortcutConflicts.find(rows, others: notConnected)
        systemWarnings = [:]
        nameWarnings = NameConflicts.find(
            rows.map { (id: $0.id, name: $0.name) }, others: notConnected.map { (id: $0.id, name: $0.name) })
        for (id, pair) in fields {
            pair.0.textColor = nameWarnings[id] == nil ? .controlTextColor : .systemOrange
            pair.0.toolTip = nameWarnings[id]
        }
        for row in rows {
            let recorder = fields[row.id]!.1
            if let message = duplicates[row.id] {
                recorder.setConflict(message, severity: .error)
                continue
            }
            let system = row.spec.flatMap { d.hotkeys.systemConflict(for: $0) ?? ShortcutConflicts.appWarning(for: $0) }
            if let system { systemWarnings[row.id] = system }
            recorder.setConflict(system, severity: .warning)
        }
        guard showSummary else { return }
        let messages = rows.sorted { $0.name < $1.name }.flatMap { row -> [String] in
            let found = [duplicates[row.id] ?? systemWarnings[row.id], nameWarnings[row.id]].compactMap { $0 }
            return found.map { "\(row.name): \($0)" }
        }
        if messages.isEmpty {
            feedback.textColor = .secondaryLabelColor
            feedback.stringValue = "No conflicts. Save Changes to apply."
        } else {
            feedback.textColor = duplicates.isEmpty ? .systemOrange : .systemRed
            feedback.stringValue = messages.joined(separator: "\n")
        }
    }
    @objc func saveChanges() {
        guard let d = delegate else { return }
        var specs: [String: ShortcutSpec?] = [:]
        for (uuid, pair) in fields {
            guard !pair.0.stringValue.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
                fail("Give every monitor a name.")
                return
            }
            specs[uuid] = pair.1.spec
        }
        let conflicts = ShortcutConflicts.find(
            fields.map { (id: $0.key, name: $0.value.0.stringValue, spec: $0.value.1.spec) }, others: notConnected)
        guard conflicts.isEmpty else {
            evaluateConflicts()
            return
        }
        var inputSettings: [String: InputSwitchSetting?] = [:]
        for (uuid, controls) in inputControls where controls.isEditable {
            let name = fields[uuid]?.0.stringValue ?? "Monitor"
            guard let setting = controls.chosenSetting() else {
                if d.store.switchedUUIDs.contains(uuid) {
                    fail(
                        "\(name) is on the other computer. Bring it back to the Mac before changing what its shortcut does."
                    )
                    return
                }
                inputSettings[uuid] = .some(nil)
                continue
            }
            guard setting.macInput != setting.otherInput else {
                fail("\(name): the Mac's input and the other computer's input must be different.")
                return
            }
            inputSettings[uuid] = .some(setting)
        }
        do {
            let monitors = try d.backend.actionableMonitors(store: d.store)
            let errors = d.configureHotkeys(monitors: monitors, overrides: specs)
            guard errors.isEmpty else {
                fail(errors.joined(separator: "\n"))
                return
            }
            for (uuid, pair) in fields {
                d.store.setAlias(pair.0.stringValue, for: uuid)
                d.store.setShortcut(pair.1.spec, for: uuid)
            }
            for (uuid, setting) in inputSettings { d.store.setInputSwitch(setting, for: uuid) }
            d.updateShortcutError([])
            d.buildMenu()
            evaluateConflicts(showSummary: false)
            if systemWarnings.isEmpty && nameWarnings.isEmpty {
                feedback.textColor = .systemGreen
                feedback.stringValue = "Saved. Shortcuts are active."
            } else {
                var lines: [String] = []
                if !systemWarnings.isEmpty {
                    lines.append("Saved, but these may clash with other shortcuts:")
                    lines += systemWarnings.values.sorted()
                }
                if !nameWarnings.isEmpty {
                    let shared = Set(nameWarnings.keys.compactMap { fields[$0]?.0.stringValue }).sorted()
                    lines.append("Saved, but more than one monitor is named \(shared.joined(separator: ", ")).")
                }
                feedback.textColor = .systemOrange
                feedback.stringValue = lines.joined(separator: "\n")
            }
        } catch { fail(error.localizedDescription) }
    }
    @objc func identifyMonitor(_ sender: NSButton) {
        guard let uuid = sender.identifier?.rawValue else { return }
        let name = fields[uuid]?.0.stringValue.trimmingCharacters(in: .whitespacesAndNewlines).nilIfEmpty ?? "Monitor"
        if !displayIdentifier.identify(uuid: uuid, name: name) {
            fail("\(name) isn't on the desktop right now, so it can't be outlined.")
        }
    }
    @objc func forgetMonitor(_ sender: NSButton) {
        guard let d = delegate, let uuid = sender.identifier?.rawValue, let window = view.window else { return }
        let name = notConnected.first(where: { $0.id == uuid })?.name ?? "this monitor"
        let alert = NSAlert()
        alert.messageText = "Forget \(name)?"
        alert.informativeText =
            "Its name and shortcut will be removed. If it's connected again, Blackout adds it back with default settings."
        alert.addButton(withTitle: "Forget")
        alert.addButton(withTitle: "Cancel")
        alert.beginSheetModal(for: window) { [weak self] response in
            guard response == .alertFirstButtonReturn, let self else { return }
            do {
                try d.backend.forget(uuid: uuid, store: d.store)
                self.removeNotConnected(uuid)
                self.finishForgetting(window: window)
                self.feedback.textColor = .secondaryLabelColor
                self.feedback.stringValue = "Forgot \(name)."
            } catch { self.fail(error.localizedDescription) }
        }
    }
    @objc func forgetAllMonitors(_ sender: NSButton) {
        guard let d = delegate, let window = view.window, !notConnected.isEmpty else { return }
        let targets = notConnected
        let alert = NSAlert()
        alert.messageText = "Forget \(targets.count) monitors that aren't connected?"
        alert.informativeText =
            "Their names and shortcuts will be removed. If one is connected again, Blackout adds it back with default settings."
        alert.addButton(withTitle: "Forget All")
        alert.addButton(withTitle: "Cancel")
        alert.beginSheetModal(for: window) { [weak self] response in
            guard response == .alertFirstButtonReturn, let self else { return }
            var forgotten = 0
            var errors: [String] = []
            for target in targets {
                do {
                    try d.backend.forget(uuid: target.id, store: d.store)
                    self.removeNotConnected(target.id)
                    forgotten += 1
                } catch { errors.append("\(target.name): \(error.localizedDescription)") }
            }
            self.finishForgetting(window: window)
            if errors.isEmpty {
                self.feedback.textColor = .secondaryLabelColor
                self.feedback.stringValue = "Forgot \(forgotten) monitors."
            } else {
                self.fail(errors.joined(separator: "\n"))
            }
        }
    }
    /// Drops a forgotten monitor's row, and the "Not connected" group once it is empty.
    func removeNotConnected(_ uuid: String) {
        notConnected.removeAll { $0.id == uuid }
        rows.removeValue(forKey: uuid)?.removeFromSuperview()
        forgetAllButton?.isHidden = notConnected.count < 2
        if notConnected.isEmpty {
            notConnectedGroup?.removeFromSuperview()
            notConnectedGroup = nil
            forgetAllButton = nil
        }
    }
    /// After Forget or Forget All: fits the window to what is left and refreshes shortcuts, menu and warnings.
    func finishForgetting(window: NSWindow) {
        guard let d = delegate else { return }
        let height = Self.height(editable: fields.count, notConnected: notConnected.count)
        window.setContentSize(NSSize(width: window.contentLayoutRect.width, height: height))
        if let monitors = try? d.backend.actionableMonitors(store: d.store) {
            d.updateShortcutError(d.configureHotkeys(monitors: monitors))
        }
        d.buildMenu()
        evaluateConflicts(showSummary: false)
    }
    func fail(_ message: String) {
        feedback.textColor = .systemRed
        feedback.stringValue = message
    }
    func refreshLogin() {
        let status = SMAppService.mainApp.status
        login.state = (status == .enabled || status == .requiresApproval) ? .on : .off
        switch status {
        case .enabled: loginStatus.stringValue = "Enabled. Blackout will start when you sign in."
        case .requiresApproval:
            loginStatus.stringValue = "Waiting for approval in System Settings → General → Login Items."
        case .notRegistered: loginStatus.stringValue = "Off. Enable this if you want Blackout to start automatically."
        default: loginStatus.stringValue = "Login item is unavailable. Keep Blackout in Applications."
        }
    }
    @objc func loginChanged() {
        do {
            if login.state == .on { try SMAppService.mainApp.register() } else { try SMAppService.mainApp.unregister() }
            refreshLogin()
        } catch {
            fail("Login setting: \(error.localizedDescription)")
            refreshLogin()
        }
    }
    override func viewWillAppear() {
        super.viewWillAppear()
        refreshLogin()
    }
    override func viewWillDisappear() {
        super.viewWillDisappear()
        for (_, recorder) in fields.values { recorder.stopRecording() }
        displayIdentifier.dismissAll()
    }
}

extension SettingsViewController: NSTextFieldDelegate {
    /// Re-checks names as they are typed, so a repeated name is flagged before saving.
    func controlTextDidChange(_ obj: Notification) { evaluateConflicts() }
}

/// The per-monitor "what does the shortcut do" line: disconnect, or switch between the Mac's and another input.
final class InputControls {
    let row = NSStackView()
    private let mode = NSPopUpButton()
    private let mac = NSPopUpButton()
    private let other = NSPopUpButton()
    private let note = NSTextField(labelWithString: "")
    private let macLabel = NSTextField(labelWithString: "Mac")
    private let otherLabel = NSTextField(labelWithString: "Other")
    private var inputs: [UInt8] = []
    private var saved: InputSwitchSetting?
    private var detectedMac: UInt8?
    private var otherChosen = false
    private(set) var isEditable = false

    init(uuid: String, target: AnyObject, action: Selector) {
        mode.addItems(withTitles: ["Shortcut disconnects", "Shortcut switches input"])
        for (popup, width, key) in [(mode, 190.0, "mode"), (mac, 120.0, "mac"), (other, 120.0, "other")] {
            popup.identifier = NSUserInterfaceItemIdentifier(uuid)
            popup.setAccessibilityIdentifier("monitor.input.\(key).\(uuid)")
            popup.target = target
            popup.action = action
            popup.widthAnchor.constraint(equalToConstant: width).isActive = true
        }
        mode.setAccessibilityLabel("Shortcut action")
        mode.toolTip =
            "Disconnect: windows move to your other screens and the panel stays powered. Switch input: the monitor shows your other computer over DDC and windows stay put."
        mac.setAccessibilityLabel("Mac's input")
        other.setAccessibilityLabel("Other computer's input")
        mac.toolTip = "The input your Mac is connected to. Blackout detects it; change it if it's wrong."
        other.toolTip = "The input your other computer is connected to."
        note.font = .systemFont(ofSize: 11)
        note.textColor = .secondaryLabelColor
        for label in [macLabel, otherLabel] { label.textColor = .secondaryLabelColor }
        row.orientation = .horizontal
        row.spacing = 8
        for view in [mode, macLabel, mac, otherLabel, other, note] { row.addArrangedSubview(view) }
    }

    func load(setting: InputSwitchSetting?, inputs: [UInt8]) {
        saved = setting
        mode.selectItem(at: setting == nil ? 0 : 1)
        update(inputs: inputs, detectedMacInput: nil)
    }

    /// Fills the input lists. The Mac's input is the saved one if any, otherwise the input the monitor shows now.
    func update(inputs newInputs: [UInt8], detectedMacInput: UInt8?) {
        var list = newInputs
        for code in [saved?.macInput, saved?.otherInput, detectedMacInput].compactMap({ $0 }) where !list.contains(code)
        {
            list.append(code)
        }
        inputs = list
        if let detectedMacInput { detectedMac = detectedMacInput }
        let macInput = saved?.macInput ?? detectedMac
        fill(mac, selecting: macInput)
        let chosenOther = otherChosen ? selectedCode(other) : nil
        let otherInput =
            saved?.otherInput ?? chosenOther
            ?? macInput.flatMap { InputSwitchPolicy.defaultOtherInput(inputs: list, macInput: $0) }
        fill(other, selecting: otherInput)
        // Until the Mac's input is known (saved or detected), a popup's default first item could be mistaken for it.
        isEditable = list.count >= 2 && macInput != nil
        note.stringValue = isEditable ? "" : "Checking monitor…"
        refreshEnabled()
    }

    func setChecking() {
        if inputs.count < 2 { note.stringValue = "Checking monitor…" }
    }

    /// Dims the line. Without a note, says "DDC unavailable" unless a saved setting is shown.
    func setUnavailable(_ reason: String, note text: String? = nil) {
        isEditable = false
        note.stringValue = text ?? (saved == nil ? "DDC unavailable" : "")
        row.toolTip = reason
        refreshEnabled()
    }

    /// A popup changed by the user; remembers an explicit "Other" choice across background refreshes.
    func userChanged(_ popup: NSPopUpButton) {
        if popup === other { otherChosen = true }
        refreshEnabled()
    }

    func refreshEnabled() {
        mode.isEnabled = isEditable
        let switching = isEditable && mode.indexOfSelectedItem == 1
        mac.isEnabled = switching
        other.isEnabled = switching
        // The input popups only mean something when the shortcut switches input; the row's stack drops hidden views.
        let showInputs = mode.indexOfSelectedItem == 1
        for view in [macLabel, mac, otherLabel, other] { view.isHidden = !showInputs }
    }

    /// nil when the shortcut should disconnect.
    func chosenSetting() -> InputSwitchSetting? {
        guard mode.indexOfSelectedItem == 1, let macInput = selectedCode(mac), let otherInput = selectedCode(other)
        else {
            return nil
        }
        return InputSwitchSetting(macInput: macInput, otherInput: otherInput)
    }

    private func fill(_ popup: NSPopUpButton, selecting code: UInt8?) {
        popup.removeAllItems()
        for input in inputs {
            popup.addItem(withTitle: DDC.inputName(input))
            popup.lastItem?.tag = Int(input)
        }
        if let code, let index = inputs.firstIndex(of: code) { popup.selectItem(at: index) }
    }

    private func selectedCode(_ popup: NSPopUpButton) -> UInt8? {
        popup.selectedItem.map { UInt8(truncatingIfNeeded: $0.tag) }
    }
}
