//
//  AppSettings.swift
//  Stats
//
//  Created by Serhiy Mytrovtsiy on 15/04/2020.
//  Using Swift 5.0.
//  Running on macOS 10.15.
//
//  Copyright © 2020 Serhiy Mytrovtsiy. All rights reserved.
//

import Cocoa
import Kit

class ApplicationSettings: NSStackView {
    private let captureFixture = ProcessInfo.processInfo.environment["STATS_CAPTURE_FIXTURE"] == "1"
    private var diagnosticsButton: NSButton?
    
    private var updateIntervalValue: String {
        Store.shared.string(key: "update-interval", defaultValue: AppUpdateInterval.silent.rawValue)
    }
    
    private var temperatureUnitsValue: String {
        get { Store.shared.string(key: "temperature_units", defaultValue: "system") }
        set { Store.shared.set(key: "temperature_units", value: newValue) }
    }
    
    private var combinedModulesState: Bool {
        get { Store.shared.bool(key: "CombinedModules", defaultValue: false) }
        set { Store.shared.set(key: "CombinedModules", value: newValue) }
    }
    private var combinedModulesSpacing: String {
        get { Store.shared.string(key: "CombinedModules_spacing", defaultValue: "none") }
        set { Store.shared.set(key: "CombinedModules_spacing", value: newValue) }
    }
    private var combinedModulesSeparator: Bool {
        get { Store.shared.bool(key: "CombinedModules_separator", defaultValue: false) }
        set { Store.shared.set(key: "CombinedModules_separator", value: newValue) }
    }
    private var combinedModulesPopup: Bool {
        get { Store.shared.bool(key: "CombinedModules_popup", defaultValue: true) }
        set { Store.shared.set(key: "CombinedModules_popup", value: newValue) }
    }
    
    private var systemWidgetsUpdatesState: Bool {
        get {
            let userDefaults = UserDefaults(suiteName: "\(Bundle.main.object(forInfoDictionaryKey: "TeamId") as! String).eu.exelban.Stats.widgets")
            return userDefaults?.bool(forKey: "systemWidgetsUpdates_state") ?? false
        }
        set {
            let userDefaults = UserDefaults(suiteName: "\(Bundle.main.object(forInfoDictionaryKey: "TeamId") as! String).eu.exelban.Stats.widgets")
            userDefaults?.set(newValue, forKey: "systemWidgetsUpdates_state")
        }
    }
    
    private var keepMenuBarPosition: Bool {
        get { Store.shared.bool(key: "keep_menubar_positions", defaultValue: false) }
        set { Store.shared.set(key: "keep_menubar_positions", value: newValue) }
    }
    
    private var updateSelector: NSPopUpButton?
    private var menuBarPresetSelector: NSPopUpButton?
    private var remoteControlBtn: NSSwitch?
    private var remoteUpdatesBtn: NSSwitch?
    
    private var combinedModulesView: PreferencesSection?
    private var fanHelperView: PreferencesSection?
    private var fanSetupView: PreferencesSection?
    private var remoteView: PreferencesSection?
    
    private var fanSetupStatusField: NSTextField?
    private var fanSetupInstallButton: NSButton?
    private var opensAtLoginBtn: NSSwitch?
    private var menuReadoutElementSwitches: [NSSwitch] = []
    private var menuReadoutElementCapLabel: NSTextField?
    private var menuReadoutLayoutSelector: NSPopUpButton?
    
    private var updateWindow: UpdateWindow?
    private let moduleSelector: ModuleSelectorView = ModuleSelectorView()
    
    private var CPUeButton: NSButton?
    private var CPUpButton: NSButton?
    private var GPUButton: NSButton?
    
    private var CPUeTest: CPUeStressTest = CPUeStressTest()
    private var CPUpTest: CPUpStressTest = CPUpStressTest()
    private var GPUTest: GPUStressTest? = GPUStressTest()
    
    private var planField: NSTextField?
    
    init() {
        super.init(frame: NSRect(x: 0, y: 0, width: Constants.Settings.width, height: Constants.Settings.height))
        self.translatesAutoresizingMaskIntoConstraints = false
        
        let scrollView = ScrollableStackView(orientation: .vertical)
        scrollView.stackView.edgeInsets = NSEdgeInsets(
            top: 0,
            left: Constants.Settings.margin,
            bottom: Constants.Settings.margin,
            right: Constants.Settings.margin
        )
        scrollView.stackView.spacing = Constants.Settings.margin
        
        scrollView.stackView.addArrangedSubview(self.informationView())
        
        let selectedPreset = Store.shared.string(key: "menu_bar_preset", defaultValue: "Custom")
        self.menuBarPresetSelector = selectView(
            action: #selector(self.toggleMenuBarPreset),
            items: menuBarPresets.map { KeyValue_t(key: $0.name, value: $0.name) },
            selected: selectedPreset
        )
        self.updateSelector = selectView(
            action: #selector(self.toggleUpdateInterval),
            items: AppUpdateIntervals,
            selected: self.updateIntervalValue
        )
        self.menuReadoutLayoutSelector = selectView(
            action: #selector(self.toggleMenuReadoutLayout),
            items: [
                KeyValue_t(key: MenuReadoutLayout.horizontal.rawValue, value: "Horizontal"),
                KeyValue_t(key: MenuReadoutLayout.stacked.rawValue, value: "Stacked")
            ],
            selected: MenuReadoutLayoutSelection.current().rawValue
        )
        
        scrollView.stackView.addArrangedSubview(PreferencesSection([
            PreferencesRow(localizedString("Menu bar preset"), component: self.menuBarPresetSelector!),
            PreferencesRow(localizedString("Check for updates"), component: self.updateSelector!),
            PreferencesRow(localizedString("Temperature"), component: selectView(
                action: #selector(self.toggleTemperatureUnits),
                items: TemperatureUnits,
                selected: self.temperatureUnitsValue
            )),
            PreferencesRow(localizedString("Show icon in dock"), component: switchView(
                action: #selector(self.toggleDock),
                state: Store.shared.bool(key: "dockIcon", defaultValue: false)
            )),
            PreferencesRow(localizedString("Keep the menubar items position"), component: switchView(
                action: #selector(self.toggleMenuBarPosition),
                state: self.keepMenuBarPosition
            )),
            PreferencesRow(localizedString("macOS widgets"), component: switchView(
                action: #selector(self.toggleSystemWidgetsUpdatesState),
                state: self.systemWidgetsUpdatesState
            )),
            PreferencesRow(localizedString("Notify on attention alerts"), component: switchView(
                action: #selector(self.toggleAttentionAlerts),
                state: Store.shared.bool(key: AttentionNotifier.settingKey, defaultValue: true)
            )),
            PreferencesRow(localizedString("Menu bar readout"), component: self.menuReadoutElementsComponent()),
            PreferencesRow(localizedString("Readout layout"), component: self.menuReadoutLayoutSelector!)
        ]))
        
        // Fused onboarding: helper health and login-item in one place,
        // reachable long after first run. The Install button drives the
        // existing install() flow - the registration machinery itself is
        // untouched (it is healthy; see AGENTS.md).
        self.fanSetupStatusField = textView("", alignment: .right)
        self.fanSetupInstallButton = buttonView(#selector(self.installFanHelper), text: localizedString("Install"))
        let fanHelperComponent = NSStackView()
        fanHelperComponent.orientation = .horizontal
        fanHelperComponent.alignment = .centerY
        fanHelperComponent.spacing = Constants.Design.space2
        fanHelperComponent.addArrangedSubview(self.fanSetupStatusField!)
        fanHelperComponent.addArrangedSubview(self.fanSetupInstallButton!)
        self.opensAtLoginBtn = switchView(
            action: #selector(self.toggleLaunchAtLogin),
            state: self.captureFixture ? false : LaunchAtLogin.isEnabled
        )
        self.fanSetupView = PreferencesSection(title: localizedString("Fan control setup"), [
            PreferencesRow(localizedString("Fan helper"), component: fanHelperComponent),
            PreferencesRow(localizedString("Opens at login"), component: self.opensAtLoginBtn!)
        ])
        scrollView.stackView.addArrangedSubview(self.fanSetupView!)
        self.refreshFanSetup()
        
        self.combinedModulesView = PreferencesSection([
            PreferencesRow(localizedString("Combined modules"), component: switchView(
                action: #selector(self.toggleCombinedModules),
                state: self.combinedModulesState
            )),
            PreferencesRow(component: self.moduleSelector),
            PreferencesRow(localizedString("Spacing"), component: selectView(
                action: #selector(self.toggleCombinedModulesSpacing),
                items: CombinedModulesSpacings,
                selected: self.combinedModulesSpacing
            )),
            PreferencesRow(localizedString("Separator"), component: switchView(
                action: #selector(self.toggleCombinedModulesSeparator),
                state: self.combinedModulesSeparator
            )),
            PreferencesRow(localizedString("Combined details"), component: switchView(
                action: #selector(self.toggleCombinedModulesPopup),
                state: self.combinedModulesPopup
            ))
        ])
        scrollView.stackView.addArrangedSubview(self.combinedModulesView!)
        self.combinedModulesView?.setRowVisibility(1, newState: self.combinedModulesState)
        self.combinedModulesView?.setRowVisibility(2, newState: self.combinedModulesState)
        self.combinedModulesView?.setRowVisibility(3, newState: self.combinedModulesState)
        self.combinedModulesView?.setRowVisibility(4, newState: self.combinedModulesState)
        
        self.remoteControlBtn = switchView(
            action: #selector(self.toggleRemoteControlState),
            state: self.captureFixture ? false : SystemStats.shared.control
        )
        self.remoteUpdatesBtn = switchView(
            action: #selector(self.toggleRemoteUpdateState),
            state: self.captureFixture ? false : SystemStats.shared.update
        )
        self.planField = textView(self.captureFixture ? "Free" : (SystemStats.shared.plan?.rawValue.capitalized ?? "Free"))
        self.remoteView = PreferencesSection(title: localizedString("System Stats"), [
            PreferencesRow(localizedString("Authorization"), component: buttonView(#selector(self.loginToRemote), text: localizedString("Login"))),
            PreferencesRow(localizedString("Identificator"), component: textView(self.captureFixture ? "00000000-0000-0000-0000-000000000000" : SystemStats.shared.id.uuidString)),
            PreferencesRow(localizedString("Plan"), component: self.planField!),
            PreferencesRow(localizedString("Monitoring"), component: switchView(
                action: #selector(self.toggleRemoteMonitoringState),
                state: self.captureFixture ? false : SystemStats.shared.monitoring
            )),
            PreferencesRow(localizedString("Control"), component: self.remoteControlBtn!),
            PreferencesRow(localizedString("Update"), component: self.remoteUpdatesBtn!),
            PreferencesRow(component: buttonView(#selector(self.logoutFromRemote), text: localizedString("Logout"))),
            PreferencesRow(component: buttonView(#selector(self.deregisterFromRemote), text: localizedString("Deregister")))
        ])
        scrollView.stackView.addArrangedSubview(self.remoteView!)
        self.remoteView?.setRowVisibility(1, newState: false)
        self.remoteView?.setRowVisibility(2, newState: false)
        self.remoteView?.setRowVisibility(3, newState: false)
        self.remoteView?.setRowVisibility(4, newState: false)
        self.remoteView?.setRowVisibility(5, newState: false)
        self.remoteView?.setRowVisibility(6, newState: false)
        self.remoteView?.setRowVisibility(7, newState: false)
        
        scrollView.stackView.addArrangedSubview(PreferencesSection(title: localizedString("Settings"), [
            PreferencesRow(
                localizedString("Export settings"),
                component: buttonView(#selector(self.exportSettings), text: localizedString("Save"))
            ),
            PreferencesRow(
                localizedString("Import settings"),
                component: buttonView(#selector(self.importSettings), text: localizedString("Choose file"))
            ),
            PreferencesRow(
                localizedString("Reset settings"),
                component: buttonView(#selector(self.resetSettings), text: localizedString("Reset"))
            )
        ]))
        
        self.fanHelperView = PreferencesSection([
            PreferencesRow(
                localizedString("Uninstall fan helper"),
                component: buttonView(#selector(self.uninstallHelper), text: localizedString("Uninstall"))
            )
        ])
        scrollView.stackView.addArrangedSubview(self.fanHelperView!)
        if self.captureFixture {
            self.fanHelperView?.isHidden = true
        }
        
        self.addArrangedSubview(scrollView)
        
        let CPUeButton = buttonView(#selector(self.toggleCPUeStressTest), text: localizedString("Run"))
        let CPUpButton = buttonView(#selector(self.toggleCPUpStressTest), text: localizedString("Run"))
        let GPUButton = buttonView(#selector(self.toggleGPUStressTest), text: localizedString("Run"))
        
        self.CPUeButton = CPUeButton
        self.CPUpButton = CPUpButton
        self.GPUButton = GPUButton
        
        var tests = [
            PreferencesRow(localizedString("Efficiency cores"), component: CPUeButton),
            PreferencesRow(localizedString("Performance cores"), component: CPUpButton)
        ]
        if self.GPUTest != nil {
            tests.append(PreferencesRow(localizedString("GPU"), component: GPUButton))
        }
        
        #if arch(arm64)
        scrollView.stackView.addArrangedSubview(PreferencesSection(title: localizedString("Stress tests"), tests))
        #endif
        
        if !self.captureFixture {
            NotificationCenter.default.addObserver(self, selector: #selector(self.toggleUninstallHelperButton), name: .fanHelperState, object: nil)
            NotificationCenter.default.addObserver(self, selector: #selector(self.handleRemoteState), name: .remoteState, object: nil)
        }
    }
    
    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }
    
    deinit {
        NotificationCenter.default.removeObserver(self, name: .fanHelperState, object: nil)
    }
    
    internal func viewWillAppear() {
        self.refreshFanSetup()
        if self.captureFixture {
            // Synthetic capture state, supplied to the original controls without
            // constructing the helper, login-item service or remote client.
            self.opensAtLoginBtn?.state = .off
            self.remoteControlBtn?.state = .off
            self.remoteUpdatesBtn?.state = .off
            self.planField?.stringValue = "Free"
            self.setRemoteSettings(false)
        } else {
            self.opensAtLoginBtn?.state = LaunchAtLogin.isEnabled ? .on : .off
            self.remoteControlBtn?.state = SystemStats.shared.control ? .on : .off
            self.planField?.stringValue = SystemStats.shared.plan?.rawValue.capitalized ?? "Free"
            self.setRemoteSettings(SystemStats.shared.isAuthorized)
        }
        
        var idx = self.updateSelector?.indexOfSelectedItem ?? 0
        if let items = self.updateSelector?.menu?.items {
            for (i, item) in items.enumerated() {
                if let obj = item.representedObject as? String, obj == self.updateIntervalValue {
                    idx = i
                }
            }
        }
        self.updateSelector?.selectItem(at: idx)

        let presetName = Store.shared.string(key: "menu_bar_preset", defaultValue: "Custom")
        if let items = self.menuBarPresetSelector?.menu?.items,
           let index = items.firstIndex(where: { $0.representedObject as? String == presetName }) {
            self.menuBarPresetSelector?.selectItem(at: index)
        }
        if ProcessInfo.processInfo.environment["STATS_OPEN_PRESET_MENU"] == "1" {
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.5) { [weak self] in
                self?.menuBarPresetSelector?.performClick(nil)
            }
        }
    }
    
    private func informationView() -> NSView {
        let view = NSStackView()
        view.heightAnchor.constraint(equalToConstant: 250).isActive = true
        view.orientation = .vertical
        view.distribution = .fill
        view.alignment = .centerY
        view.spacing = 0
        
        let container: NSGridView = NSGridView()
        container.heightAnchor.constraint(equalToConstant: 210).isActive = true
        container.rowSpacing = 0
        container.yPlacement = .center
        container.xPlacement = .center
        
        let iconView: NSImageView = NSImageView(image: NSImage(named: NSImage.Name("AppIcon"))!)
        
        let statsName: NSTextField = TextView(frame: NSRect(x: 0, y: 0, width: view.frame.width, height: 22))
        statsName.alignment = .center
        statsName.font = NSFont.systemFont(ofSize: 20, weight: .regular)
        statsName.stringValue = isCustomBuild ? "Stats Custom" : "Stats"
        statsName.isSelectable = true
        
        let versionNumber = Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as! String
        let buildNumber = Bundle.main.object(forInfoDictionaryKey: "CFBundleVersion") as! String
        
        let statsVersion: NSTextField = TextView(frame: NSRect(x: 0, y: 0, width: view.frame.width, height: 16))
        statsVersion.alignment = .center
        statsVersion.font = NSFont.systemFont(ofSize: 12, weight: .regular)
        statsVersion.stringValue = "\(localizedString("Version")) \(versionNumber)"
        statsVersion.isSelectable = true
        statsVersion.toolTip = "\(localizedString("Build number")) \(buildNumber)"
        
        let updateButton: NSButton = NSButton()
        updateButton.title = isCustomBuild ? "Updates disabled for custom build" : localizedString("Check for update")
        updateButton.bezelStyle = .rounded
        updateButton.target = self
        updateButton.action = #selector(self.updateAction)
        updateButton.isEnabled = !isCustomBuild
        
        let diagnosticsButton: NSButton = NSButton()
        diagnosticsButton.title = localizedString("Copy diagnostics")
        diagnosticsButton.bezelStyle = .rounded
        diagnosticsButton.target = self
        diagnosticsButton.action = #selector(self.copyDiagnosticsAction)
        diagnosticsButton.toolTip = "Power state, raw SMC power keys, and recent menu bar watts samples — for bug reports."
        self.diagnosticsButton = diagnosticsButton
        
        container.addRow(with: [iconView])
        container.addRow(with: [statsName])
        container.addRow(with: [statsVersion])
        container.addRow(with: [updateButton])
        container.addRow(with: [diagnosticsButton])
        
        container.row(at: 1).height = 22
        container.row(at: 2).height = 20
        container.row(at: 3).height = 30
        container.row(at: 4).height = 30
        
        view.addArrangedSubview(container)
        
        return view
    }
    
    // MARK: - actions
    
    @objc private func copyDiagnosticsAction() {
        let report = PowerDiagnostics.snapshot()
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(report, forType: .string)
        if let button = self.diagnosticsButton, button.title != localizedString("Copied") {
            button.title = localizedString("Copied")
            DispatchQueue.main.asyncAfter(deadline: .now() + 2) { [weak button] in
                button?.title = localizedString("Copy diagnostics")
            }
        }
    }
    
    @objc private func updateAction() {
        guard !isCustomBuild else { return }

        updater.check(force: true, completion: { result, error in
            if error != nil {
                debug("error updater.check(): \(error!.localizedDescription)")
                return
            }
            
            guard let version: version_s = result else {
                debug("download error(): no version found")
                return
            }
            
            DispatchQueue.main.async(execute: {
                if self.updateWindow == nil {
                    let w = UpdateWindow()
                    w.onClose = { [weak settings = self] in settings?.updateWindow = nil }
                    self.updateWindow = w
                }
                self.updateWindow?.open(version, settingButton: true)
                return
            })
        })
    }
    
    @objc private func toggleUpdateInterval(_ sender: NSMenuItem) {
        guard let key = sender.representedObject as? String else { return }
        Store.shared.set(key: "update-interval", value: key)
    }

    @objc private func toggleMenuBarPreset(_ sender: NSMenuItem) {
        guard let name = sender.representedObject as? String,
              let preset = menuBarPresets.first(where: { $0.name == name }) else { return }
        applyMenuBarPreset(preset)
    }
    
    @objc private func toggleTemperatureUnits(_ sender: NSMenuItem) {
        guard let key = sender.representedObject as? String else { return }
        self.temperatureUnitsValue = key
    }
    
    @objc private func toggleDock(_ sender: NSButton) {
        let state = sender.state
        Store.shared.set(key: "dockIcon", value: state == NSControl.StateValue.on)
        let dockIconStatus = state == NSControl.StateValue.on ? NSApplication.ActivationPolicy.regular : NSApplication.ActivationPolicy.accessory
        NSApp.setActivationPolicy(dockIconStatus)
        if state == .off {
            NSApplication.shared.activate(ignoringOtherApps: true)
        }
    }
    
    @objc private func toggleLaunchAtLogin(_ sender: NSButton) {
        guard !self.captureFixture else { return }
        LaunchAtLogin.isEnabled = sender.state == NSControl.StateValue.on
        if !Store.shared.exist(key: "runAtLoginInitialized") {
            Store.shared.set(key: "runAtLoginInitialized", value: true)
        }
    }
    
    @objc private func toggleAttentionAlerts(_ sender: NSButton) {
        Store.shared.set(key: AttentionNotifier.settingKey, value: sender.state == .on)
        // Turning the setting ON is the user's explicit consent gesture:
        // warm the authorization now so the first real alert's banner is
        // not delayed (or dropped) behind an in-flight authorization
        // request. Turning OFF never prompts.
        if sender.state == .on {
            AttentionNotifier.requestAuthorizationIfNeeded()
        }
    }
    
    /// Element picker for the unified menu bar readout (DIS-2, DIS-5):
    /// four labeled switches gathered in the fixed
    /// watts→battery→temperature→time order and saved through
    /// MenuReadoutElements. The layout-aware cap lives in
    /// menuReadoutCap(): the write boundary truncates at three, but the
    /// stacked layout only fits two lines, so the UI refuses beyond the
    /// active cap instead of storing a set it cannot render. The unified
    /// controller re-reads the keys on its 1s tick, so changes take
    /// effect without a restart.
    private func menuReadoutElementsComponent() -> NSView {
        let elements: [MenuReadoutElement] = [.watts, .battery, .temperature, .time]
        let labels = ["Watts", "Battery %", "Temperature", "Time remaining"]
        let selected = Set(MenuReadoutElements.current())

        let toggles = NSStackView()
        toggles.orientation = .horizontal
        toggles.alignment = .centerY
        toggles.spacing = Constants.Design.space3
        for (element, label) in zip(elements, labels) {
            let pair = NSStackView()
            pair.orientation = .horizontal
            pair.alignment = .centerY
            pair.spacing = Constants.Design.space1
            let toggle = switchView(
                action: #selector(self.toggleMenuReadoutElement),
                state: selected.contains(element)
            )
            pair.addArrangedSubview(toggle)
            let caption = textView(localizedString(label))
            caption.font = NSFont.systemFont(ofSize: 12, weight: .regular)
            pair.addArrangedSubview(caption)
            toggles.addArrangedSubview(pair)
            self.menuReadoutElementSwitches.append(toggle)
        }

        let component = NSStackView()
        component.orientation = .vertical
        component.alignment = .trailing
        component.spacing = 2
        component.addArrangedSubview(toggles)
        let cap = textView(localizedString("Maximum 3 readouts"))
        cap.font = NSFont.systemFont(ofSize: 11, weight: .regular)
        cap.textColor = .secondaryLabelColor
        cap.isHidden = true
        component.addArrangedSubview(cap)
        self.menuReadoutElementCapLabel = cap
        return component
    }

    /// The active element cap depends on the layout: stacked renders one
    /// segment per line and three lines do not fit the menu bar at a
    /// readable size, so it allows at most two; horizontal allows three.
    private func menuReadoutCap() -> Int {
        MenuReadoutLayoutSelection.current() == .stacked ? 2 : 3
    }

    /// Reveal the caption with the copy matching the refusal reason —
    /// "Maximum 3 readouts" for the horizontal element cap, "Stacked
    /// fits 2 readouts" for the stacked cap (whether the refusal came
    /// from a checkbox or from choosing Stacked with too many checked).
    private func showReadoutCapCaption(stacked: Bool) {
        guard let cap = self.menuReadoutElementCapLabel else { return }
        cap.stringValue = stacked
            ? localizedString("Stacked fits 2 readouts")
            : localizedString("Maximum 3 readouts")
        cap.isHidden = false
    }

    /// The just-toggled switch is reverted when the change would exceed
    /// the active layout cap (the write boundary would otherwise accept
    /// a set the chosen layout cannot render, leaving the UI and the
    /// stored set disagreeing); the caption under the switches explains
    /// the refusal and hides again on the next accepted toggle.
    @objc private func toggleMenuReadoutElement(_ sender: NSSwitch) {
        let elements: [MenuReadoutElement] = [.watts, .battery, .temperature, .time]
        let selected = self.menuReadoutElementSwitches.enumerated().compactMap { pair in
            pair.element.state == .on ? elements[pair.offset] : nil
        }
        guard selected.count <= self.menuReadoutCap() else {
            sender.state = .off
            self.showReadoutCapCaption(stacked: MenuReadoutLayoutSelection.current() == .stacked)
            return
        }
        self.menuReadoutElementCapLabel?.isHidden = true
        MenuReadoutElements.save(selected)
    }

    /// Layout for the composed readout: horizontal joins the segments
    /// " · " on one line; stacked renders one segment per line. A single
    /// selected element renders identically in both, so there is no
    /// special handling for one-element sets. Choosing Stacked while
    /// more than two elements are checked is refused — the popup reverts
    /// to Horizontal — so the "stacked ⇒ ≤2 elements" invariant can
    /// never be stored via this UI.
    @objc private func toggleMenuReadoutLayout(_ sender: NSPopUpButton) {
        // selectView sets the action on the button, so the sender is the
        // NSPopUpButton, not the menu item — the value lives on the
        // selected item's representedObject.
        guard let raw = sender.selectedItem?.representedObject as? String,
              let layout = MenuReadoutLayout(rawValue: raw) else { return }
        if layout == .stacked {
            let checked = self.menuReadoutElementSwitches.filter({ $0.state == .on }).count
            guard checked <= 2 else {
                if let horizontal = self.menuReadoutLayoutSelector?.menu?.items.first(where: {
                    ($0.representedObject as? String) == MenuReadoutLayout.horizontal.rawValue
                }) {
                    self.menuReadoutLayoutSelector?.select(horizontal)
                }
                self.showReadoutCapCaption(stacked: true)
                return
            }
        }
        Store.shared.set(key: MenuReadoutLayoutSelection.storeKey, value: layout.rawValue)
    }
    
    // MARK: - fan control setup
    
    /// Live helper state for the fused section: text plus the install
    /// button label, or nil when the helper is healthy and no action
    /// is offered.
    private func fanSetupStatus() -> (text: String, action: String?) {
        if self.captureFixture {
            // Explicitly synthetic: never probe helper registration/reachability.
            return (localizedString("Not installed"), localizedString("Install"))
        }
        let helper = SMCHelper.shared
        if helper.fansControllable {
            return (localizedString("Installed and responding"), nil)
        }
        if helper.requiresApproval {
            return (localizedString("Waiting for approval in System Settings"), localizedString("Reinstall"))
        }
        if helper.isInstalled {
            return (localizedString("Registered but not responding"), localizedString("Reinstall"))
        }
        return (localizedString("Not installed"), localizedString("Install"))
    }
    
    private func refreshFanSetup() {
        let status = self.fanSetupStatus()
        self.fanSetupStatusField?.stringValue = status.text
        self.fanSetupInstallButton?.title = status.action ?? ""
        self.fanSetupInstallButton?.isHidden = status.action == nil
    }
    
    @objc private func installFanHelper() {
        guard !self.captureFixture else { return }
        self.fanSetupInstallButton?.isEnabled = false
        SMCHelper.shared.install { [weak self] state in
            DispatchQueue.main.async {
                // Reachability re-check publishes .fanHelperState, which
                // refreshes this section through the existing observer.
                SMCHelper.shared.refreshReachability()
                switch state {
                case .enabled:
                    self?.refreshFanSetup()
                case .requiresApproval:
                    // Present once; the user must flip the switch in
                    // System Settings — no retry loop from here.
                    self?.fanSetupStatusField?.stringValue = localizedString("Approve Stats in System Settings → Login Items")
                    self?.fanSetupInstallButton?.title = localizedString("Reinstall")
                    self?.fanSetupInstallButton?.isHidden = false
                case .failed:
                    self?.fanSetupStatusField?.stringValue = localizedString("Install did not complete — click Install to retry")
                    self?.fanSetupInstallButton?.title = localizedString("Install")
                    self?.fanSetupInstallButton?.isHidden = false
                }
                self?.fanSetupInstallButton?.isEnabled = true
            }
        }
    }
    
    @objc private func toggleCombinedModules(_ sender: NSButton) {
        self.combinedModulesState = sender.state == NSControl.StateValue.on
        self.combinedModulesView?.setRowVisibility(1, newState: self.combinedModulesState)
        self.combinedModulesView?.setRowVisibility(2, newState: self.combinedModulesState)
        self.combinedModulesView?.setRowVisibility(3, newState: self.combinedModulesState)
        self.combinedModulesView?.setRowVisibility(4, newState: self.combinedModulesState)
        self.combinedModulesView?.setRowVisibility(5, newState: self.combinedModulesState)
        self.combinedModulesView?.setRowVisibility(6, newState: self.combinedModulesState)
        NotificationCenter.default.post(name: .toggleOneView, object: nil, userInfo: nil)
    }
    
    @objc private func toggleCombinedModulesSpacing(_ sender: NSMenuItem) {
        guard let key = sender.representedObject as? String else { return }
        self.combinedModulesSpacing = key
        NotificationCenter.default.post(name: .moduleRearrange, object: nil, userInfo: nil)
    }
    
    @objc private func toggleCombinedModulesSeparator(_ sender: NSButton) {
        self.combinedModulesSeparator = sender.state == NSControl.StateValue.on
        NotificationCenter.default.post(name: .moduleRearrange, object: nil, userInfo: nil)
    }
    
    @objc private func toggleCombinedModulesPopup(_ sender: NSButton) {
        self.combinedModulesPopup = sender.state == NSControl.StateValue.on
        NotificationCenter.default.post(name: .combinedModulesPopup, object: nil, userInfo: nil)
    }
    
    @objc private func toggleMenuBarPosition(_ sender: NSButton) {
        self.keepMenuBarPosition = sender.state == NSControl.StateValue.on
    }
    
    @objc private func importSettings() {
        let panel = NSOpenPanel()
        panel.level = NSWindow.Level(rawValue: Int(CGWindowLevelForKey(.modalPanelWindow)))
        panel.begin { (result) in
            guard result.rawValue == NSApplication.ModalResponse.OK.rawValue else { return }
            if let url = panel.url {
                Store.shared.import(from: url)
            }
        }
    }
    
    @objc private func exportSettings() {
        let panel = NSSavePanel()
        panel.nameFieldStringValue = "Stats.plist"
        panel.showsTagField = false
        panel.level = NSWindow.Level(rawValue: Int(CGWindowLevelForKey(.modalPanelWindow)))
        panel.begin { (result) in
            guard result.rawValue == NSApplication.ModalResponse.OK.rawValue else { return }
            if let url = panel.url {
                Store.shared.export(to: url)
            }
        }
    }
    
    @objc private func resetSettings() {
        let alert = NSAlert()
        alert.messageText = localizedString("Reset settings")
        alert.informativeText = localizedString("Reset settings text")
        alert.alertStyle = .warning
        alert.addButton(withTitle: localizedString("Yes"))
        alert.addButton(withTitle: localizedString("No"))
        
        if alert.runModal() == .alertFirstButtonReturn {
            Store.shared.reset()
            restartApp(self)
        }
    }
    
    @objc private func toggleUninstallHelperButton(_ notification: Notification) {
        guard !self.captureFixture else { return }
        guard let state = notification.userInfo?["state"] as? Bool, let v = self.fanHelperView else {
            return
        }
        v.isHidden = !state
        self.refreshFanSetup()
    }
    
    @objc private func uninstallHelper() {
        guard !self.captureFixture else { return }
        SMCHelper.shared.uninstall()
    }
    
    @objc private func toggleCPUeStressTest() {
        if self.CPUeTest.isRunning {
            self.CPUeTest.stop()
            self.CPUeButton?.title = localizedString("Run")
        } else {
            self.CPUeTest.start()
            self.CPUeButton?.title = localizedString("Stop")
        }
    }
    
    @objc private func toggleCPUpStressTest() {
        if self.CPUpTest.isRunning {
            self.CPUpTest.stop()
            self.CPUpButton?.title = localizedString("Run")
        } else {
            self.CPUpTest.start()
            self.CPUpButton?.title = localizedString("Stop")
        }
    }
    
    @objc private func toggleGPUStressTest() {
        guard let test = self.GPUTest else { return }
        
        if test.isRunning {
            test.stop()
            self.GPUButton?.title = localizedString("Run")
        } else {
            test.start()
            self.GPUButton?.title = localizedString("Stop")
        }
    }
    
    @objc private func toggleRemoteMonitoringState(_ sender: NSButton) {
        guard !self.captureFixture else { return }
        SystemStats.shared.monitoring = sender.state == NSControl.StateValue.on
    }
    @objc private func toggleRemoteControlState(_ sender: NSButton) {
        guard !self.captureFixture else { return }
        if sender.state == .on {
            let alert = NSAlert()
            alert.messageText = localizedString("Warning")
            alert.informativeText = localizedString("It is not recommended to enable remote control unless you know what you are doing.")
            alert.alertStyle = .warning
            alert.addButton(withTitle: localizedString("Enable"))
            alert.addButton(withTitle: localizedString("Cancel"))
            let response = alert.runModal()
            if response == .alertFirstButtonReturn {
                SystemStats.shared.control = true
            } else {
                sender.state = .off
            }
        } else {
            SystemStats.shared.control = false
        }
    }
    @objc private func toggleRemoteUpdateState(_ sender: NSButton) {
        guard !self.captureFixture else { return }
        SystemStats.shared.update = sender.state == NSControl.StateValue.on
    }
    
    @objc private func handleRemoteState(_ notification: Notification) {
        guard !self.captureFixture else { return }
        guard let auth = notification.userInfo?["auth"] as? Bool else { return }
        self.setRemoteSettings(auth)
    }
    
    @objc private func loginToRemote() {
        guard !self.captureFixture else { return }
        SystemStats.shared.login()
    }
    
    @objc private func logoutFromRemote() {
        guard !self.captureFixture else { return }
        SystemStats.shared.logout()
    }
    
    @objc private func deregisterFromRemote() {
        guard !self.captureFixture else { return }
        let alert = NSAlert()
        alert.messageText = localizedString("Deregister")
        alert.informativeText = localizedString("Deregister text")
        alert.alertStyle = .warning
        alert.addButton(withTitle: localizedString("Yes"))
        alert.addButton(withTitle: localizedString("No"))
        
        if alert.runModal() == .alertFirstButtonReturn {
            SystemStats.shared.deregister()
        }
    }
    
    private func setRemoteSettings(_ auth: Bool) {
        DispatchQueue.main.async {
            if auth {
                self.remoteView?.setRowVisibility(1, newState: true)
                self.remoteView?.setRowVisibility(2, newState: true)
                self.remoteView?.setRowVisibility(3, newState: true)
                self.remoteView?.setRowVisibility(4, newState: true)
                self.remoteView?.setRowVisibility(5, newState: true)
                self.remoteView?.setRowVisibility(6, newState: true)
                self.remoteView?.setRowVisibility(7, newState: true)
                self.remoteView?.setRowVisibility(0, newState: false)
            } else {
                self.remoteView?.setRowVisibility(0, newState: true)
                self.remoteView?.setRowVisibility(1, newState: false)
                self.remoteView?.setRowVisibility(2, newState: false)
                self.remoteView?.setRowVisibility(3, newState: false)
                self.remoteView?.setRowVisibility(4, newState: false)
                self.remoteView?.setRowVisibility(5, newState: false)
                self.remoteView?.setRowVisibility(6, newState: false)
                self.remoteView?.setRowVisibility(7, newState: false)
            }
        }
    }
    
    @objc private func toggleSystemWidgetsUpdatesState(_ sender: NSButton) {
        self.systemWidgetsUpdatesState = sender.state == NSControl.StateValue.on
    }
}

private class ModuleSelectorView: NSStackView {
    init() {
        super.init(frame: NSRect(x: 0, y: 0, width: 0, height: Constants.Widget.height + (Constants.Settings.margin*2)))
        
        self.translatesAutoresizingMaskIntoConstraints = false
        self.edgeInsets = NSEdgeInsets(
            top: Constants.Settings.margin,
            left: Constants.Settings.margin,
            bottom: Constants.Settings.margin,
            right: Constants.Settings.margin
        )
        self.spacing = Constants.Settings.margin
        
        let background: NSVisualEffectView = {
            let view = NSVisualEffectView(frame: NSRect.zero)
            view.blendingMode = .withinWindow
            view.material = .contentBackground
            view.state = .active
            view.wantsLayer = true
            view.layer?.cornerRadius = Constants.Design.innerRadius
            return view
        }()
        
        var w = self.spacing
        modules.filter({ $0.available }).sorted(by: { $0.combinedPosition < $1.combinedPosition }).forEach { (m: Module) in
            let v = ModulePreview(id: m.name, icon: m.config.icon)
            self.addArrangedSubview(v)
            w += v.frame.width + self.spacing
        }
        
        if w < 20 {
            w = 20
        }
        
        self.addSubview(background, positioned: .below, relativeTo: .none)
        
        self.setFrameSize(NSSize(width: w, height: self.frame.height))
        background.setFrameSize(NSSize(width: w, height: self.frame.height))
        
        self.widthAnchor.constraint(equalToConstant: w).isActive = true
        self.heightAnchor.constraint(equalToConstant: self.frame.height).isActive = true
    }
    
    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }
    
    override func mouseDown(with event: NSEvent) {
        let location = convert(event.locationInWindow, from: nil)
        guard let targetIdx = self.views.firstIndex(where: { $0.hitTest(location) != nil }),
              let window = self.window, self.views[targetIdx].identifier != nil else {
            super.mouseDragged(with: event)
            return
        }
        
        let view = self.views[targetIdx]
        let copy = ViewCopy(view)
        copy.zPosition = 2
        copy.transform = CATransform3DMakeScale(0.9, 0.9, 1)
        
        // hide the original view, show the copy
        view.subviews.forEach({ $0.isHidden = true })
        self.layer?.addSublayer(copy)
        
        // hide the copy view, show the original
        defer {
            copy.removeFromSuperlayer()
            view.subviews.forEach({ $0.isHidden = false })
        }
        
        var newIdx = -1
        let originCenter = view.frame.midX
        let originX = view.frame.origin.x
        let p0 = convert(event.locationInWindow, from: nil).x
        
        window.trackEvents(matching: [.leftMouseDragged, .leftMouseUp], timeout: 1e6, mode: .eventTracking) { event, stop in
            guard let event = event else {
                stop.pointee = true
                return
            }
            
            if event.type == .leftMouseDragged {
                let p1 = self.convert(event.locationInWindow, from: nil).x
                let diff = p1 - p0
                
                CATransaction.begin()
                CATransaction.setDisableActions(true)
                copy.frame.origin.x = originX + diff
                CATransaction.commit()
                
                let reordered = self.views.map{
                    (view: $0, x: $0 !== view ? $0.frame.midX : originCenter + diff)
                }.sorted{ $0.x < $1.x }.map { $0.view }
                
                guard let nextIndex = reordered.firstIndex(of: view),
                      let prevIndex = self.views.firstIndex(of: view) else {
                    stop.pointee = true
                    return
                }
                
                if nextIndex != prevIndex {
                    newIdx = nextIndex
                    view.removeFromSuperviewWithoutNeedingDisplay()
                    self.insertArrangedSubview(view, at: newIdx)
                    self.layoutSubtreeIfNeeded()
                    
                    for (i, v) in self.views(in: .leading).compactMap({$0 as? ModulePreview}).enumerated() {
                        if let m = modules.first(where: { $0.name == v.identifier?.rawValue }) {
                            m.combinedPosition = i
                        }
                    }
                }
            } else {
                if newIdx != -1, let view = self.views[newIdx] as? ModulePreview, let id = view.identifier?.rawValue {
                    NotificationCenter.default.post(name: .moduleRearrange, object: nil, userInfo: ["id": id])
                }
                view.mouseUp(with: event)
                stop.pointee = true
            }
        }
    }
}

private class ModulePreview: NSStackView {
    private let imageView: NSImageView
    
    fileprivate init(id: String, icon: NSImage?) {
        self.imageView = NSImageView(frame: NSRect(origin: .zero, size: NSSize(width: Constants.Widget.height, height: Constants.Widget.height)))
        
        let size: CGSize = CGSize(width: Constants.Widget.height + (Constants.Widget.spacing * 2), height: Constants.Widget.height)
        super.init(frame: NSRect(x: 0, y: 0, width: size.width, height: size.height))
        
        self.wantsLayer = true
        self.layer?.cornerRadius = 2
        self.layer?.borderWidth = 1
        
        self.identifier = NSUserInterfaceItemIdentifier(rawValue: id)
        self.setAccessibilityElement(true)
        self.toolTip = id
        
        self.orientation = .vertical
        self.distribution = .fill
        self.alignment = .centerY
        self.spacing = 0
        
        self.imageView.image = icon
        self.imageView.contentTintColor = self.isDarkMode ? .textBackgroundColor : .textColor
        
        self.addArrangedSubview(self.imageView)
        
        self.addTrackingArea(NSTrackingArea(
            rect: NSRect(x: 0, y: 0, width: size.width, height: size.height),
            options: [NSTrackingArea.Options.activeAlways, NSTrackingArea.Options.mouseEnteredAndExited, NSTrackingArea.Options.activeInActiveApp],
            owner: self,
            userInfo: nil
        ))
        
        NSLayoutConstraint.activate([
            self.widthAnchor.constraint(equalToConstant: size.width),
            self.heightAnchor.constraint(equalToConstant: size.height)
        ])
    }
    
    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }
    
    override var wantsUpdateLayer: Bool { true }
    
    override func updateLayer() {
        super.updateLayer()
        self.layer?.borderColor = Constants.Design.separatorSubtle.cgColor
        self.layer?.backgroundColor = Constants.Design.surfaceElevated.cgColor
        self.imageView.contentTintColor = self.isDarkMode ? .textBackgroundColor : .textColor
    }
    
    override func mouseEntered(with: NSEvent) {
        NSCursor.pointingHand.set()
    }
    
    override func mouseExited(with: NSEvent) {
        NSCursor.arrow.set()
    }
}
