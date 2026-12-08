import AppKit
import Combine

@main
struct ModelEnergyTests {
    static func main() {
        let engine = ModelEnergyEngine()
        let model = AppModel(engine: engine)
        var updates = 0
        let token = model.objectWillChange.sink { updates += 1 }
        var runtimeUpdates = 0
        let runtimeToken = model.runtime.objectWillChange.sink { runtimeUpdates += 1 }
        var menuUpdates = 0
        let menuToken = NotificationCenter.default.addObserver(forName: Notification.Name("LanguageMenuRefresh"), object: nil, queue: nil) { _ in menuUpdates += 1 }
        func engineEvent() { NotificationCenter.default.post(name: Notification.Name("LanguageEngineChanged"), object: engine) }
        func runtimeEvent() { NotificationCenter.default.post(name: Notification.Name("LanguageRuntimeChanged"), object: engine) }
        for _ in 0..<1000 { engineEvent() }
        for _ in 0..<1000 { runtimeEvent() }
        precondition(updates == 0 && runtimeUpdates == 0, "Hidden settings and labels must not redraw after engine events")
        let priorMenuUpdates = menuUpdates
        engine.testLanguageCode = "RU"
        runtimeEvent()
        precondition(updates == 0 && menuUpdates == priorMenuUpdates + 1, "Language in the menu must still update while settings are hidden")
        model.settingsVisible = true
        precondition(updates > 0 && runtimeUpdates == 1, "Showing settings must refresh both the form and live labels")
        updates = 0
        runtimeUpdates = 0
        for i in 0..<1000 {
            engine.testLanguageCode = i % 2 == 0 ? "EN" : "RU"
            runtimeEvent()
        }
        precondition(updates == 0 && runtimeUpdates == 1000, "Language/diagnostic changes must update live labels without invalidating the entire form")
        for _ in 0..<10 { engineEvent() }
        precondition(updates == 10, "Visible settings must retain live engine updates")
        model.settingsVisible = false
        updates = 0
        for _ in 0..<1000 { engineEvent() }
        let hiddenRuntimeUpdates = runtimeUpdates
        for _ in 0..<1000 { runtimeEvent() }
        precondition(updates == 0 && runtimeUpdates == hiddenRuntimeUpdates, "Closing/occluding settings must stop both kinds of redraws again")
        model.settingsVisible = true
        model.setDiagnosticMounted(true, on: .switching)
        precondition(engine.diagnosticVisible)
        model.setDiagnosticMounted(false, on: .switching)
        precondition(!engine.diagnosticVisible)
        model.tab = .remote
        precondition(!engine.diagnosticVisible, "A collapsed RDP diagnostic must stay idle")
        model.setDiagnosticMounted(true, on: .remote)
        precondition(engine.diagnosticVisible)
        model.settingsVisible = false
        precondition(!engine.diagnosticVisible)
        model.settingsVisible = true
        precondition(engine.diagnosticVisible && runtimeUpdates > hiddenRuntimeUpdates)
        let delegate = AppDelegate()
        delegate.model = model
        let menu = NSMenu()
        delegate.menuNeedsUpdate(menu)
        func selectedSource() -> String? {
            menu.items.compactMap(\.submenu).flatMap(\.items).first { $0.state == .on }?.representedObject as? String
        }
        precondition(selectedSource() == "test.ru")
        engine.testLanguageCode = "EN"
        runtimeEvent()
        delegate.menuNeedsUpdate(menu)
        precondition(selectedSource() == "test.en", "Opening the menu must use the actual current input source")
        precondition(menu.items.filter { $0.title == L("Настройки…") }.count == 1, "Repeated opens must not duplicate commands")
        withExtendedLifetime(token) {}
        withExtendedLifetime(runtimeToken) {}
        NotificationCenter.default.removeObserver(menuToken)
        print("PASS: hidden settings and labels stay idle; 1,000 visible runtime changes -> zero whole-form invalidations; configuration updates, reopen refresh and current menu selection preserved. No input monitoring.")
    }
}
