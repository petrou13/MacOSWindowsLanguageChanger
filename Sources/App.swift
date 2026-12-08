import SwiftUI
import AppKit
import ServiceManagement
import UniformTypeIdentifiers

final class EngineRuntimeState: ObservableObject {
    let engine: LanguageEngine
    init(engine: LanguageEngine) { self.engine = engine }
}

final class AppModel: ObservableObject {
    let engine: LanguageEngine
    let runtime: EngineRuntimeState
    let appearance = MenuAppearance()
    let shortcuts: ShortcutConfiguration
    private var menuSignature = ""
    private var tokens: [NSObjectProtocol] = []
    @Published var expandedRDPGroups: Set<String> = []
    @Published var choosingRDPApp = false
    @Published var loginEnabled = false
    @Published var loginMessage = ""
    @Published var sample = ""
    @Published var tab: SettingsTab = .switching { didSet { updateDiagnosticVisibility() } }
    @Published var interfaceLanguage = WSInterfaceLanguage() {
        didSet {
            guard interfaceLanguage == "ru" || interfaceLanguage == "en" else { return }
            UserDefaults.standard.set(interfaceLanguage, forKey: "interfaceLanguage")
            appearance.error = ""
            engine.refreshLocalization()
        }
    }
    @Published var accessFocusRequest = 0
    @Published var diagnosticsShown = false
    private var mountedDiagnostics: Set<SettingsTab> = []
    func setDiagnosticMounted(_ mounted: Bool, on tab: SettingsTab) {
        if mounted { mountedDiagnostics.insert(tab) }
        else { mountedDiagnostics.remove(tab) }
        updateDiagnosticVisibility()
    }
    var settingsVisible = false {
        didSet {
            updateDiagnosticVisibility()
            if settingsVisible && !oldValue {
                runtime.objectWillChange.send()
                objectWillChange.send()
            }
        }
    }
    private func updateDiagnosticVisibility() {
        let visible = settingsVisible && mountedDiagnostics.contains(tab)
        if engine.diagnosticVisible != visible { engine.diagnosticVisible = visible }
    }
    init(engine: LanguageEngine = LanguageEngine()) {
        self.engine = engine
        runtime = EngineRuntimeState(engine: engine)
        shortcuts = ShortcutConfiguration(engine: engine)
        for name in ["LanguageEngineChanged", "LanguageRuntimeChanged"] {
        tokens.append(NotificationCenter.default.addObserver(forName: Notification.Name(name), object: engine, queue: .main) { [weak self] notification in
            guard let self else { return }
            if self.settingsVisible {
                self.runtime.objectWillChange.send()
                if notification.name.rawValue == "LanguageEngineChanged" { self.objectWillChange.send() }
            }
            let signature = "\(self.engine.languageCode)|\(self.engine.remote)|\(self.engine.enabled)|\(self.engine.localSwitchEnabled)|\(self.engine.listening)|\(self.engine.permitted)|\(self.engine.rdpActive)|\(self.engine.rdpClientFocused)|\(self.interfaceLanguage)"
            if signature != self.menuSignature {
                self.menuSignature=signature
                NotificationCenter.default.post(name: Notification.Name("LanguageMenuRefresh"), object: nil)
            }
        })
        }
        tokens.append(NotificationCenter.default.addObserver(forName: NSApplication.didBecomeActiveNotification, object: nil, queue: .main) { [weak self] _ in self?.recheck() })
        engine.start()
        recheck()
    }
    func recheck() {
        engine.recheck()
        loginEnabled = SMAppService.mainApp.status == .enabled
    }
    var accessModeName: String { engine.accessMode == 1 ? L("Универсальный доступ") : L("Мониторинг ввода") }
    func setAccessMode(_ mode: Int) {
        engine.accessMode = mode
        recheck()
    }
    func openSelectedAccess() {
        if engine.accessMode == 1 { engine.requestSystemSwitchPermission() }
        else { engine.requestPermission() }
    }
    func setLogin(_ enabled: Bool) {
        do {
            if enabled { try SMAppService.mainApp.register() } else { try SMAppService.mainApp.unregister() }
            loginMessage = ""
            if SMAppService.mainApp.status == .requiresApproval { SMAppService.openSystemSettingsLoginItems() }
        } catch { loginMessage = error.localizedDescription }
        loginEnabled = SMAppService.mainApp.status == .enabled
    }
    var status: String {
        if !engine.enabled { return L("Переключение на паузе") }
        if engine.rdpActive { return L("RDP: назначения клавиш включены") }
        if engine.rdpClientFocused {
            if engine.rdpLanguageEnabled || engine.rdpRemapEnabled || engine.rdpShortcutsEnabled { return L("RDP: обработчик недоступен") }
            return L("RDP: назначения выключены")
        }
        if engine.remote { return L("RDP: клавиши без изменений") }
        if !engine.localSwitchEnabled { return L("Переключение на паузе") }
        if !engine.permitted { return LF("Разрешите %@", accessModeName) }
        if !engine.listening { return L("Мониторинг недоступен — проверьте разрешение") }
        return L("Готово к переключению")
    }
    var shortcutName: String { ["Shift + Command", "Option + Shift", "Control + Shift"][engine.shortcut] }
    func keyboardSettings() { NSWorkspace.shared.open(URL(string: "x-apple.systempreferences:com.apple.Keyboard-Settings.extension")!) }
}

final class AppDelegate: NSObject, NSApplicationDelegate, NSWindowDelegate, NSMenuDelegate {
    var model: AppModel!
    var item: NSStatusItem!
    var window: NSWindow!
    var refreshToken: NSObjectProtocol?
    func applicationDidFinishLaunching(_ notification: Notification) {
        let ownVersion = Int(Bundle.main.object(forInfoDictionaryKey: "CFBundleVersion") as? String ?? "0") ?? 0
        let others = NSRunningApplication.runningApplications(withBundleIdentifier: Bundle.main.bundleIdentifier!).filter { $0.processIdentifier != ProcessInfo.processInfo.processIdentifier }
        for other in others {
            let otherVersion = other.bundleURL.flatMap { Bundle(url: $0) }.flatMap { $0.object(forInfoDictionaryKey: "CFBundleVersion") as? String }.flatMap(Int.init) ?? 0
            if otherVersion > ownVersion || other.bundleURL == Bundle.main.bundleURL {
                other.activate(options: [.activateIgnoringOtherApps])
                NSApp.terminate(nil); return
            }
            // If the user opens an installed copy of the same version, let THAT
            // copy run rather than silently keeping a different build path alive.
            other.terminate()
        }
        model = AppModel()
        item = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
        item.button?.image = NSImage(systemSymbolName: "keyboard", accessibilityDescription: "MacOSWindowsLanguageChanger")
        item.button?.imagePosition = .imageLeading
        refreshToken = NotificationCenter.default.addObserver(forName: Notification.Name("LanguageMenuRefresh"), object: nil, queue: .main) { [weak self] _ in self?.refreshMenu() }
        refreshMenu()
        if !UserDefaults.standard.bool(forKey: "openedV212") {
            UserDefaults.standard.set(true, forKey: "openedV212")
            showSettings(nil)
        }
    }
    private var mainMenuLanguage=""
    func configureMainMenu() {
        mainMenuLanguage=model.interfaceLanguage
    let mainMenu=NSMenu(), appMenu=NSMenu(), editMenu=NSMenu(title:L("Редактирование"))
        let appItem=NSMenuItem(title:"MacOSWindowsLanguageChanger",action:nil,keyEquivalent:"")
        appItem.submenu=appMenu; mainMenu.addItem(appItem)
        let settingsItem=appMenu.addItem(withTitle:L("Настройки…"),action:#selector(showSettings(_:)),keyEquivalent:","); settingsItem.target=self
        appMenu.addItem(.separator())
        let quit=appMenu.addItem(withTitle:L("Завершить «MacOSWindowsLanguageChanger»"),action:#selector(NSApplication.terminate(_:)),keyEquivalent:"q"); quit.target=NSApp
        let editItem=NSMenuItem(title:L("Редактирование"),action:nil,keyEquivalent:""); editItem.submenu=editMenu; mainMenu.addItem(editItem)
        for (title,selector,key) in [("Отменить действие","undo:","z"),("Вырезать","cut:","x"),("Копировать","copy:","c"),("Вставить","paste:","v"),("Выделить всё","selectAll:","a")] { editMenu.addItem(withTitle:L(title),action:Selector(selector),keyEquivalent:key) }
        NSApp.mainMenu=mainMenu
    }
    func refreshMenu() {
        guard item != nil, model != nil else { return }
        if mainMenuLanguage != model.interfaceLanguage { configureMainMenu() }
        let appearance = model.appearance
        item.isVisible = appearance.enabled
        item.button?.image = appearance.image
        item.button?.imagePosition = .imageLeading
        let iconText = appearance.iconKind == 1 ? appearance.emojiLabel : ""
        let language = appearance.showLanguage ? (model.engine.remote ? "RDP" : model.engine.languageCode) : ""
        item.button?.title = [iconText, language].filter { !$0.isEmpty }.joined(separator: " ")
        if item.button?.image != nil && !language.isEmpty { item.button?.title = " " + language }
        item.button?.toolTip = model.status
        if item.menu == nil {
            let menu = NSMenu()
            menu.delegate = self
            menuNeedsUpdate(menu)
            item.menu = menu
        }
    }
    func menuNeedsUpdate(_ menu: NSMenu) {
        // Build current commands only when the user opens the menu. Updating
        // the status label after every language change must not rebuild it.
        menu.removeAllItems()
        menu.addItem(withTitle: model.status, action: nil, keyEquivalent: "")
        menu.addItem(.separator())
        let settings = menu.addItem(withTitle: L("Настройки…"), action: #selector(showSettings(_:)), keyEquivalent: ","); settings.target = self
        let pause = menu.addItem(withTitle: model.engine.enabled ? L("Пауза") : L("Продолжить"), action: #selector(togglePause(_:)), keyEquivalent: ""); pause.target = self
        if !model.engine.remote {
            let sources = NSMenu()
            for source in model.engine.inputSources {
                guard let id = source["id"], let name = source["name"] else { continue }
                let row = sources.addItem(withTitle: name, action: #selector(selectSource(_:)), keyEquivalent: "")
                row.target = self; row.representedObject = id
                row.state = id == model.engine.currentSourceID ? .on : .off
            }
            let parent = menu.addItem(withTitle: L("Раскладка"), action: nil, keyEquivalent: "")
            parent.submenu = sources
        }
        menu.addItem(.separator())
        menu.addItem(withTitle: L("Завершить «MacOSWindowsLanguageChanger»"), action: #selector(NSApplication.terminate(_:)), keyEquivalent: "q")
    }
    func windowWillClose(_ notification: Notification) { model.settingsVisible = false }
    func windowDidMiniaturize(_ notification: Notification) { model.settingsVisible = false }
    func windowDidDeminiaturize(_ notification: Notification) { updateSettingsVisibility() }
    func windowDidBecomeKey(_ notification: Notification) {
        updateSettingsVisibility()
        if model.settingsVisible { model.runtime.objectWillChange.send() }
    }
    func windowDidChangeOcclusionState(_ notification: Notification) { updateSettingsVisibility() }
    private func updateSettingsVisibility() {
        guard let window else { model.settingsVisible = false; return }
        model.settingsVisible = window.isVisible && !window.isMiniaturized && (window.isKeyWindow || window.occlusionState.contains(.visible))
    }
    @objc func showSettings(_ sender: Any?) {
        if window == nil {
            // A menu-only launch must not build an invisible SwiftUI form and
            // initialize its text-input/appearance services for the whole session.
            let host = NSHostingController(rootView: SettingsView(model: model))
            window = NSWindow(contentViewController: host)
            window.delegate = self
            window.title = "MacOSWindowsLanguageChanger"
            window.styleMask = [.titled, .closable, .miniaturizable, .resizable]
            window.setContentSize(NSSize(width: 740, height: 690))
            window.contentMinSize = NSSize(width: 640, height: 560)
            window.isReleasedWhenClosed = false
            window.center()
        }
        NSApp.activate(ignoringOtherApps: true)
        window.makeKeyAndOrderFront(nil)
        updateSettingsVisibility()
        model.recheck()
    }
    @objc func togglePause(_ sender: Any?) { model.engine.enabled.toggle() }
    @objc func selectSource(_ sender: NSMenuItem) { if let id = sender.representedObject as? String { model.engine.selectSource(id) } }
    func applicationWillTerminate(_ notification: Notification) { model?.engine.stop() }
    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool { showSettings(nil); return true }
}
#if !WS_ENERGY_TESTS
@main
struct ApplicationEntry {
    static func main() {
        let app = NSApplication.shared
        app.setActivationPolicy(.accessory)
        let delegate = AppDelegate()
        app.delegate = delegate
        withExtendedLifetime(delegate) { app.run() }
    }
}
#endif
